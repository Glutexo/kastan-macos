import AppKit
import Foundation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Prints a complete result document through the native macOS print dialog.
@MainActor
enum ResultPrinting {
    static func operation(for text: String, title: String) -> NSPrintOperation {
        let printInfo = NSPrintInfo.shared.copy() as! NSPrintInfo
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .automatic
        printInfo.isVerticallyCentered = false

        let width = max(1, printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 1))
        view.isVerticallyResizable = true
        view.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.black,
        ]))
        view.sizeToFit()

        let operation = NSPrintOperation(view: view, printInfo: printInfo)
        operation.jobTitle = title
        return operation
    }

    /// Paginates the same itinerary as printing and returns its PDF before presenting a save panel.
    static func pdfData(for text: String, title: String) throws -> Data {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: destination) }

        let operation = operation(for: text, title: title)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.printInfo.jobDisposition = .save
        operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = destination

        guard operation.run() else { throw PDFPrintError.cannotCreatePDF }
        return try Data(contentsOf: destination)
    }
}

/// Describes whether an IDOS PDF should open in the print dialog or be downloaded directly.
enum PDFExportAction: Equatable {
    case print
    case download

    static let printShortcut = KeyboardShortcut("p")

    static func preferred(for modifierFlags: NSEvent.ModifierFlags) -> Self {
        modifierFlags.contains(.option) ? .download : .print
    }

    var titleKey: String {
        switch self {
        case .print:
            "Print…"
        case .download:
            "Download PDF File"
        }
    }

    var title: LocalizedStringKey {
        LocalizedStringKey(titleKey)
    }

    /// Supplies the selected PDF operation to feedback shown outside the originating menu.
    var localizedTitle: String {
        AppLocalization.string(titleKey)
    }

    var systemImage: String {
        switch self {
        case .print:
            "printer"
        case .download:
            "arrow.down.doc"
        }
    }
}

/// Routes Command-P to a visible result popover, whose controls are hosted outside the window's command context.
struct PreviewPrintShortcut: NSViewRepresentable {
    let print: () -> Void

    func makeNSView(context: Context) -> AttachmentView {
        AttachmentView()
    }

    func updateNSView(_ view: AttachmentView, context: Context) {
        view.print = print
    }

    static func dismantleNSView(_ view: AttachmentView, coordinator: Void) {
        view.removeMonitor()
    }

    final class AttachmentView: NSView {
        var print: (() -> Void)?
        private var eventMonitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard let window else { return }

            let owner = window.parent ?? NSApplication.shared.keyWindow
            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak owner] event in
                let modifiers = event.modifierFlags.intersection([.command, .option, .shift, .control])
                let keyWindow = event.window ?? NSApplication.shared.keyWindow
                guard let self, let window = self.window, window.isVisible,
                      keyWindow === window || (owner != nil && keyWindow === owner),
                      modifiers == .command,
                      event.charactersIgnoringModifiers == String(PDFExportAction.printShortcut.key.character)
                else { return event }

                if !event.isARepeat {
                    self.print?()
                }
                return nil
            }
        }

        func removeMonitor() {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
                self.eventMonitor = nil
            }
        }
    }
}

/// Presents Print as the primary action and Download PDF File while Option is held.
struct PDFExportButton<Label: View>: View {
    let placement: OptionAlternateButtonPlacement
    let printShortcut: KeyboardShortcut?
    let perform: (PDFExportAction) -> Void
    let label: (PDFExportAction) -> Label

    init(
        placement: OptionAlternateButtonPlacement,
        printShortcut: KeyboardShortcut? = nil,
        perform: @escaping (PDFExportAction) -> Void,
        @ViewBuilder label: @escaping (PDFExportAction) -> Label
    ) {
        self.placement = placement
        self.printShortcut = printShortcut
        self.perform = perform
        self.label = label
    }

    var body: some View {
        OptionAlternateButton(
            placement: placement,
            primaryAction: PDFExportAction.print,
            alternateAction: PDFExportAction.download,
            primaryShortcut: printShortcut,
            title: { $0.title },
            perform: perform,
            label: label
        )
    }
}

/// Presents a generated IDOS PDF in the native print dialog.
@MainActor
protocol PDFPrinting {
    func print(pdfData: Data, suggestedFileName: String) throws
}

/// Prints the provider's PDF pages through PDFKit, including the system's PDF menu.
@MainActor
struct SystemPDFPrinter: PDFPrinting {
    func print(pdfData: Data, suggestedFileName: String) throws {
        guard NSPrintOperation.current == nil else { return }

        guard let document = PDFDocument(data: pdfData), document.pageCount > 0,
              let operation = document.printOperation(
                for: NSPrintInfo.shared.copy() as? NSPrintInfo,
                scalingMode: .pageScaleDownToFit,
                autoRotate: true
              ) else {
            throw PDFPrintError.invalidDocument
        }

        operation.jobTitle = (suggestedFileName as NSString).deletingPathExtension
        operation.showsPrintPanel = true
        withExtendedLifetime(document) {
            _ = operation.run()
        }
    }
}

/// Presents downloaded IDOS PDF data as a native user-selected file export.
@MainActor
protocol PDFExporting {
    func save(pdfData: Data, suggestedFileName: String) async throws
}

/// Uses the standard macOS save panel and writes only to the location explicitly chosen by the user.
@MainActor
struct WorkspacePDFExporter: PDFExporting {
    func save(pdfData: Data, suggestedFileName: String) async throws {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = suggestedFileName
        panel.title = AppLocalization.string("Download PDF File")

        guard panel.runModal() == .OK, let destination = panel.url else {
            return
        }

        let isSecurityScoped = destination.startAccessingSecurityScopedResource()
        defer {
            if isSecurityScoped {
                destination.stopAccessingSecurityScopedResource()
            }
        }
        try pdfData.write(to: destination, options: .atomic)
    }
}

enum PDFPrintError: LocalizedError {
    case invalidDocument
    case cannotCreatePDF

    var errorDescription: String? {
        switch self {
        case .invalidDocument:
            AppLocalization.string("The PDF could not be prepared for printing.")
        case .cannotCreatePDF:
            AppLocalization.string("The PDF could not be created.")
        }
    }
}

/// Produces readable route-based export names while removing characters that cannot belong to one file name.
enum ResultExportFileName {
    static func connection(from: String, to: String, pathExtension: String) -> String {
        var invalidCharacters = CharacterSet(charactersIn: "/:")
        invalidCharacters.formUnion(.newlines)
        let title = AppLocalization.string(
            "Connection %@ – %@",
            from.trimmingCharacters(in: .whitespacesAndNewlines),
            to.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        var trailingCharacters = CharacterSet.whitespacesAndNewlines
        trailingCharacters.insert(charactersIn: ".")
        let safeTitle = title
            .components(separatedBy: invalidCharacters)
            .joined(separator: "-")
            .trimmingCharacters(in: trailingCharacters)
        return "\(safeTitle).\(pathExtension)"
    }
}

/// Supplies a native PDF extension for the shared route-based export name.
enum PDFExportFileName {
    static func connection(from: String, to: String) -> String {
        ResultExportFileName.connection(
            from: from,
            to: to,
            pathExtension: "pdf"
        )
    }
}
