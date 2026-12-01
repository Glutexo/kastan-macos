import AppKit
import Kastan
import SwiftUI

extension NSToolbarItem.Identifier {
    static let dataSource = NSToolbarItem.Identifier("cz.glutexo.kastan.data-source")
    static let searchMode = NSToolbarItem.Identifier("cz.glutexo.kastan.search-mode")
    static let favoriteTimetables = NSToolbarItem.Identifier("cz.glutexo.kastan.favorite-timetables")
    static let shareConnectionBatch = NSToolbarItem.Identifier("cz.glutexo.kastan.share-connection-batch")
    static let printConnectionBatch = NSToolbarItem.Identifier("cz.glutexo.kastan.print-connection-batch")
    static let refreshResults = NSToolbarItem.Identifier("cz.glutexo.kastan.refresh-results")
}

private extension ConnectionBatchAction {
    var toolbarIdentifier: NSToolbarItem.Identifier {
        switch self {
        case .share: .shareConnectionBatch
        case .print, .downloadPDF: .printConnectionBatch
        }
    }
}

/// Gives every main window and native tab a compact title that identifies its active search.
enum MainWindowTitlePresentation {
    static func connections(
        from: String,
        to: String,
        bundle: Bundle = .main
    ) -> String {
        route(from: from, to: to) ?? localized("Connections", bundle: bundle)
    }

    static func departures(
        station: String,
        isArrival: Bool,
        bundle: Bundle = .main
    ) -> String {
        let mode = localized(isArrival ? "Arrivals" : "Departures", bundle: bundle)
        let station = cleaned(station)
        guard !station.isEmpty else { return mode }
        let inlineMode = mode.lowercased(with: AppLocalization.locale(for: bundle))
        return "\(station) · \(inlineMode)"
    }

    static func stationTimetable(
        line: String,
        from: String,
        to: String,
        bundle: Bundle = .main
    ) -> String {
        let line = cleaned(line)
        let mode = localized("Station timetables", bundle: bundle)
        guard let route = route(from: from, to: to) else {
            return line.isEmpty ? mode : "\(line) · \(mode)"
        }
        return line.isEmpty ? route : "\(line): \(route)"
    }

    private static func route(from: String, to: String) -> String? {
        let from = cleaned(from)
        let to = cleaned(to)
        guard !from.isEmpty, !to.isEmpty else { return nil }
        return "\(from) → \(to)"
    }

    private static func cleaned(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func localized(_ key: String, bundle: Bundle) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }
}

/// Keeps restored main windows inside the width supported by every editable search form.
@MainActor
enum MainWindowWidthPresentation {
    static func apply(to window: NSWindow, minimumContentWidth: CGFloat) {
        window.contentMinSize.width = max(window.contentMinSize.width, minimumContentWidth)

        let contentSize = window.contentRect(forFrameRect: window.frame).size
        guard contentSize.width < minimumContentWidth else { return }

        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(NSSize(width: minimumContentWidth, height: contentSize.height))
        window.setFrameTopLeftPoint(topLeft)
    }
}

/// Installs one stable AppKit toolbar instead of relying on SwiftUI's transient toolbar-item identities.
struct MainWindowToolbarInstaller: NSViewRepresentable {
    @Binding var selection: AppSection
    @Binding var dataSourceSelection: TransitDataSourceID
    let sections: [AppSection]
    let dataSourceDescriptors: [TransitDataSourceDescriptor]
    let allowsDataSourceSelection: Bool
    let connectionBatch: ConnectionBatch?
    let pdfAction: PDFExportAction
    let refreshAction: ResultRefreshAction?
    let openFavoriteTimetables: @MainActor () -> Void

    init(
        selection: Binding<AppSection>,
        sections: [AppSection] = AppSection.allCases,
        dataSourceSelection: Binding<TransitDataSourceID> = .constant(.idos),
        dataSourceDescriptors: [TransitDataSourceDescriptor] = [.idos],
        allowsDataSourceSelection: Bool = true,
        connectionBatch: ConnectionBatch? = nil,
        pdfAction: PDFExportAction = .print,
        refreshAction: ResultRefreshAction? = nil,
        openFavoriteTimetables: @escaping @MainActor () -> Void
    ) {
        _selection = selection
        _dataSourceSelection = dataSourceSelection
        self.sections = sections
        self.dataSourceDescriptors = dataSourceDescriptors
        self.allowsDataSourceSelection = allowsDataSourceSelection
        self.connectionBatch = connectionBatch
        self.pdfAction = pdfAction
        self.refreshAction = refreshAction
        self.openFavoriteTimetables = openFavoriteTimetables
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            selection: $selection,
            sections: sections,
            dataSourceSelection: $dataSourceSelection,
            dataSourceDescriptors: dataSourceDescriptors,
            allowsDataSourceSelection: allowsDataSourceSelection,
            connectionBatch: connectionBatch,
            pdfAction: pdfAction,
            refreshAction: refreshAction,
            openFavoriteTimetables: openFavoriteTimetables
        )
    }

    func makeNSView(context: Context) -> AttachmentView {
        let view = AttachmentView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ nsView: AttachmentView, context: Context) {
        nsView.coordinator = context.coordinator
        context.coordinator.update(
            selection: $selection,
            sections: sections,
            dataSourceSelection: $dataSourceSelection,
            dataSourceDescriptors: dataSourceDescriptors,
            allowsDataSourceSelection: allowsDataSourceSelection,
            connectionBatch: connectionBatch,
            pdfAction: pdfAction,
            refreshAction: refreshAction,
            openFavoriteTimetables: openFavoriteTimetables
        )
        context.coordinator.install(on: nsView.window)
    }

    static func dismantleNSView(_ nsView: AttachmentView, coordinator: Coordinator) {
        coordinator.uninstall()
        nsView.coordinator = nil
    }

    @MainActor
    final class AttachmentView: NSView {
        weak var coordinator: Coordinator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            coordinator?.install(on: window)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSToolbarDelegate {
        private var selection: Binding<AppSection>
        private var sections: [AppSection]
        private var dataSourceSelection: Binding<TransitDataSourceID>
        private var dataSourceDescriptors: [TransitDataSourceDescriptor]
        private var allowsDataSourceSelection: Bool
        private var connectionBatch: ConnectionBatch?
        private var pdfAction: PDFExportAction
        private var refreshAction: ResultRefreshAction?
        private var openFavoriteTimetables: () -> Void
        private weak var window: NSWindow?
        private weak var modeControl: NSSegmentedControl?
        private var modeLabelsWidth: CGFloat = 0
        private var modeControlShowsIcons = false
        private weak var dataSourceControl: NSPopUpButton?

        lazy var toolbar: NSToolbar = {
            // AppKit synchronizes items across toolbars with the same identifier.
            let identifier = NSToolbar.Identifier("cz.glutexo.kastan.main-window.\(UUID().uuidString)")
            let toolbar = NSToolbar(identifier: identifier)
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            toolbar.autosavesConfiguration = false
            toolbar.centeredItemIdentifiers = [.searchMode]
            return toolbar
        }()

        init(
            selection: Binding<AppSection>,
            sections: [AppSection] = AppSection.allCases,
            dataSourceSelection: Binding<TransitDataSourceID> = .constant(.idos),
            dataSourceDescriptors: [TransitDataSourceDescriptor] = [.idos],
            allowsDataSourceSelection: Bool = true,
            connectionBatch: ConnectionBatch? = nil,
            pdfAction: PDFExportAction = .print,
            refreshAction: ResultRefreshAction? = nil,
            openFavoriteTimetables: @escaping () -> Void
        ) {
            self.selection = selection
            self.sections = sections
            self.dataSourceSelection = dataSourceSelection
            self.dataSourceDescriptors = dataSourceDescriptors
            self.allowsDataSourceSelection = allowsDataSourceSelection
            self.connectionBatch = connectionBatch
            self.pdfAction = pdfAction
            self.refreshAction = refreshAction
            self.openFavoriteTimetables = openFavoriteTimetables
            super.init()
        }

        func update(
            selection: Binding<AppSection>,
            sections: [AppSection],
            dataSourceSelection: Binding<TransitDataSourceID>,
            dataSourceDescriptors: [TransitDataSourceDescriptor],
            allowsDataSourceSelection: Bool = true,
            connectionBatch: ConnectionBatch? = nil,
            pdfAction: PDFExportAction = .print,
            refreshAction: ResultRefreshAction? = nil,
            openFavoriteTimetables: @escaping () -> Void
        ) {
            let sectionsChanged = self.sections != sections
            let descriptorsChanged = self.dataSourceDescriptors != dataSourceDescriptors
            let availabilityChanged = self.allowsDataSourceSelection != allowsDataSourceSelection
            let pdfActionChanged = self.pdfAction != pdfAction
            self.selection = selection
            self.sections = sections
            self.dataSourceSelection = dataSourceSelection
            self.dataSourceDescriptors = dataSourceDescriptors
            self.allowsDataSourceSelection = allowsDataSourceSelection
            self.connectionBatch = connectionBatch
            self.pdfAction = pdfAction
            self.refreshAction = refreshAction
            self.openFavoriteTimetables = openFavoriteTimetables
            if sectionsChanged {
                refreshModeItem()
            }
            if descriptorsChanged || availabilityChanged {
                refreshDataSourceItem()
            }
            updateModeControlState()
            updateModeMenuState()
            updateDataSourceControlState()
            updateDataSourceMenuState()
            updateConnectionBatchItems(pdfActionChanged: pdfActionChanged)
            updateRefreshItem()
            updateModePresentation()
        }

        func install(on window: NSWindow?) {
            guard let window else { return }
            if self.window === window, window.toolbar === toolbar {
                return
            }

            uninstall()
            self.window = window
            let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
            window.titleVisibility = .hidden
            window.toolbarStyle = .unified
            window.toolbar = toolbar
            MainWindowWidthPresentation.apply(
                to: window,
                minimumContentWidth: KastanApp.minimumMainWindowWidth
            )
            window.setFrameTopLeftPoint(topLeft)
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidResize(_:)),
                name: NSWindow.didResizeNotification,
                object: window
            )
            updateModePresentation()
        }

        func uninstall() {
            if let window {
                NotificationCenter.default.removeObserver(self, name: NSWindow.didResizeNotification, object: window)
                if window.toolbar === toolbar {
                    window.toolbar = nil
                }
            }
            window = nil
            modeControl = nil
            dataSourceControl = nil
        }

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            var identifiers: [NSToolbarItem.Identifier] = []
            if showsDataSourceSelector {
                identifiers.append(.dataSource)
            }
            identifiers += [.flexibleSpace, .searchMode, .flexibleSpace]
            if refreshAction != nil {
                identifiers.append(.refreshResults)
            }
            if connectionBatch != nil {
                identifiers += ConnectionBatchAction.toolbarActions.map(\.toolbarIdentifier)
                identifiers.append(.space)
            }
            identifiers.append(.favoriteTimetables)
            return identifiers
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            var identifiers: [NSToolbarItem.Identifier] = [.flexibleSpace, .searchMode]
            if showsDataSourceSelector {
                identifiers.append(.dataSource)
            }
            identifiers += ConnectionBatchAction.toolbarActions.map(\.toolbarIdentifier)
            identifiers += [.refreshResults, .space, .favoriteTimetables]
            return identifiers
        }

        func toolbar(
            _ toolbar: NSToolbar,
            itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
            willBeInsertedIntoToolbar flag: Bool
        ) -> NSToolbarItem? {
            switch itemIdentifier {
            case .dataSource:
                showsDataSourceSelector ? makeDataSourceToolbarItem(retainView: flag) : nil
            case .searchMode:
                makeModeToolbarItem(retainView: flag)
            case .shareConnectionBatch:
                makeConnectionBatchToolbarItem(.share, selector: #selector(shareConnectionBatch(_:)))
            case .printConnectionBatch:
                makeConnectionBatchToolbarItem(
                    ConnectionBatchAction(pdfAction: pdfAction),
                    selector: #selector(performConnectionBatchPDFAction(_:))
                )
            case .refreshResults:
                makeRefreshItem()
            case .favoriteTimetables:
                makeActionToolbarItem(
                    identifier: itemIdentifier,
                    title: AppLocalization.string("Favorite timetables"),
                    systemImage: "star",
                    action: #selector(showFavoriteTimetables(_:))
                )
            default:
                nil
            }
        }

        private func makeRefreshItem() -> NSToolbarItem {
            let item = makeActionToolbarItem(
                identifier: .refreshResults,
                title: AppLocalization.string(ResultRefreshAction.title),
                systemImage: ResultRefreshAction.systemImage,
                action: #selector(refreshResults(_:))
            )
            item.autovalidates = false
            item.isEnabled = refreshAction?.isEnabled == true
            item.menuFormRepresentation?.isEnabled = item.isEnabled
            return item
        }

        private func updateRefreshItem() {
            guard window != nil else { return }
            if let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == .refreshResults }) {
                if let refreshAction {
                    toolbar.items[index].isEnabled = refreshAction.isEnabled
                    toolbar.items[index].menuFormRepresentation?.isEnabled = refreshAction.isEnabled
                } else {
                    toolbar.removeItem(at: index)
                }
            } else if refreshAction != nil,
                      let index = toolbar.items.firstIndex(where: {
                          [.shareConnectionBatch, .space, .favoriteTimetables].contains($0.itemIdentifier)
                      }) {
                toolbar.insertItem(withItemIdentifier: .refreshResults, at: index)
            }
        }

        private func makeModeToolbarItem(retainView: Bool) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: .searchMode)
            let label = AppLocalization.string("Search mode")
            let modeLabels = sections.map { AppLocalization.string($0.localizationKey) }
            let control = NSSegmentedControl(
                labels: modeLabels,
                trackingMode: .selectOne,
                target: self,
                action: #selector(selectModeSegment(_:))
            )
            control.selectedSegment = sections.firstIndex(of: selection.wrappedValue) ?? 0
            control.setAccessibilityLabel(label)
            let labelsWidth = control.fittingSize.width
            let showsIcons = shouldShowModeIcons(labelsWidth: labelsWidth)
            for (index, section) in sections.enumerated() {
                let title = modeLabels[index]
                control.setToolTip(title, forSegment: index)
                if showsIcons,
                   let image = NSImage(systemSymbolName: section.systemImage, accessibilityDescription: title) {
                    control.setImage(image, forSegment: index)
                    control.setLabel("", forSegment: index)
                }
            }
            control.sizeToFit()

            item.label = label
            item.paletteLabel = label
            item.toolTip = label
            item.view = control
            item.visibilityPriority = .user
            item.menuFormRepresentation = makeModeMenuRepresentation(title: label)

            if retainView {
                modeControl = control
                modeLabelsWidth = labelsWidth
                modeControlShowsIcons = showsIcons
            }
            return item
        }

        /// Presents registered providers only when choosing one can change the active window.
        private func makeDataSourceToolbarItem(retainView: Bool) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: .dataSource)
            let label = AppLocalization.string("Data source")
            let control = NSPopUpButton(frame: .zero, pullsDown: false)
            control.controlSize = .regular
            control.target = self
            control.action = #selector(selectDataSource(_:))
            for descriptor in dataSourceDescriptors {
                control.addItem(withTitle: descriptor.displayName)
                control.lastItem?.representedObject = descriptor.id.rawValue
            }
            control.setAccessibilityLabel(label)
            control.sizeToFit()

            item.label = label
            item.paletteLabel = label
            item.toolTip = label
            item.view = control
            item.visibilityPriority = .user
            item.menuFormRepresentation = makeDataSourceMenuRepresentation(title: label)

            if retainView {
                dataSourceControl = control
            }
            updateDataSourceControlState(in: control)
            return item
        }

        private func makeActionToolbarItem(
            identifier: NSToolbarItem.Identifier,
            title: String,
            systemImage: String,
            action: Selector
        ) -> NSToolbarItem {
            let item = NSToolbarItem(itemIdentifier: identifier)
            let image = NSImage(systemSymbolName: systemImage, accessibilityDescription: title)
            item.label = title
            item.paletteLabel = title
            item.toolTip = title
            item.image = image
            item.target = self
            item.action = action
            item.isBordered = true
            item.visibilityPriority = .standard

            let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
            menuItem.target = self
            menuItem.image = image
            item.menuFormRepresentation = menuItem
            return item
        }

        private func makeConnectionBatchToolbarItem(
            _ action: ConnectionBatchAction,
            selector: Selector
        ) -> NSToolbarItem? {
            guard let connectionBatch else { return nil }
            let item = makeActionToolbarItem(
                identifier: action.toolbarIdentifier,
                title: action.localizedTitle(for: connectionBatch),
                systemImage: action.systemImage,
                action: selector
            )
            item.image = connectionBatchToolbarImage(item.image, for: action)
            item.visibilityPriority = .high
            return item
        }

        /// Centers both PDF symbols in the same space so holding Option does not resize the toolbar group.
        private func connectionBatchToolbarImage(_ image: NSImage?, for action: ConnectionBatchAction) -> NSImage? {
            guard action != .share, let image else { return image }
            // AppKit enlarges system symbols in toolbar buttons, but draws template images at their supplied size.
            let configuration = NSImage.SymbolConfiguration(pointSize: 17, weight: .regular)
            let symbol = image.withSymbolConfiguration(configuration) ?? image
            let size = NSSize(width: 23, height: 20)
            let toolbarImage = NSImage(size: size, flipped: false) { bounds in
                let origin = NSPoint(x: bounds.midX - symbol.size.width / 2, y: bounds.midY - symbol.size.height / 2)
                symbol.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
                return true
            }
            toolbarImage.isTemplate = true
            toolbarImage.accessibilityDescription = image.accessibilityDescription
            return toolbarImage
        }

        /// Keeps the native items stable when the scope changes and removes them when results are unavailable.
        private func updateConnectionBatchItems(pdfActionChanged: Bool) {
            guard window != nil else { return }

            let spacerIndex = toolbar.items.firstIndex { $0.itemIdentifier == .space }
            if connectionBatch != nil, spacerIndex == nil,
               let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == .favoriteTimetables }) {
                toolbar.insertItem(withItemIdentifier: .space, at: index)
            } else if connectionBatch == nil, let spacerIndex {
                toolbar.removeItem(at: spacerIndex)
            }

            for action in ConnectionBatchAction.toolbarActions {
                let index = toolbar.items.firstIndex { $0.itemIdentifier == action.toolbarIdentifier }
                if let connectionBatch {
                    if let index {
                        let item = toolbar.items[index]
                        let presentedAction = action == .print ? ConnectionBatchAction(pdfAction: pdfAction) : action
                        let title = presentedAction.localizedTitle(for: connectionBatch)
                        item.label = title
                        item.paletteLabel = title
                        item.toolTip = title
                        if action == .print, pdfActionChanged {
                            let image = NSImage(systemSymbolName: presentedAction.systemImage, accessibilityDescription: title)
                            item.image = connectionBatchToolbarImage(image, for: presentedAction)
                            item.menuFormRepresentation?.image = image
                        }
                        item.image?.accessibilityDescription = title
                        item.menuFormRepresentation?.image?.accessibilityDescription = title
                        item.menuFormRepresentation?.title = title
                    } else if let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == .space }) {
                        toolbar.insertItem(withItemIdentifier: action.toolbarIdentifier, at: index)
                    }
                } else if let index {
                    toolbar.removeItem(at: index)
                }
            }
        }

        private func makeModeMenuRepresentation(title: String) -> NSMenuItem {
            let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            for (index, section) in sections.enumerated() {
                let item = NSMenuItem(
                    title: AppLocalization.string(section.localizationKey),
                    action: #selector(selectMode(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.tag = index
                item.image = NSImage(
                    systemSymbolName: section.systemImage,
                    accessibilityDescription: AppLocalization.string(section.localizationKey)
                )
                menu.addItem(item)
            }
            root.submenu = menu
            updateModeMenuState(in: menu)
            return root
        }

        private func makeDataSourceMenuRepresentation(title: String) -> NSMenuItem {
            let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            for (index, descriptor) in dataSourceDescriptors.enumerated() {
                let item = NSMenuItem(
                    title: descriptor.displayName,
                    action: #selector(selectDataSourceMenuItem(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.tag = index
                menu.addItem(item)
            }
            root.submenu = menu
            updateDataSourceMenuState(in: menu)
            return root
        }

        private var showsDataSourceSelector: Bool {
            allowsDataSourceSelection && dataSourceDescriptors.count > 1
        }

        /// Reserves room for the window buttons and the toolbar's other controls.
        private func shouldShowModeIcons(labelsWidth: CGFloat) -> Bool {
            guard let window else { return false }
            let windowButtonsWidth: CGFloat = 80
            let toolbarInsets: CGFloat = 24
            let toolbarButtonWidth: CGFloat = 42
            let toolbarGroupSpacing: CGFloat = 16
            let batchGroupWidth = connectionBatch == nil ? 0 : 2 * toolbarButtonWidth + toolbarGroupSpacing
            let refreshWidth = refreshAction == nil ? 0 : toolbarButtonWidth
            let sourcePickerWidth = showsDataSourceSelector ? (dataSourceControl?.fittingSize.width ?? 0) : 0
            let requiredWidth = labelsWidth + windowButtonsWidth + toolbarInsets
                + 2 * toolbarButtonWidth + batchGroupWidth + sourcePickerWidth + refreshWidth
            return window.frame.width < requiredWidth
        }

        private func updateModePresentation() {
            guard modeControl != nil, shouldShowModeIcons(labelsWidth: modeLabelsWidth) != modeControlShowsIcons else {
                return
            }
            refreshModeItem()
        }

        @objc private func windowDidResize(_ notification: Notification) {
            updateModePresentation()
        }

        /// Rebuilds the control when the provider's modes or the available toolbar space changes.
        private func refreshModeItem() {
            guard let item = toolbar.items.first(where: { $0.itemIdentifier == .searchMode }) else {
                return
            }
            let replacement = makeModeToolbarItem(retainView: true)
            item.view = replacement.view
            item.menuFormRepresentation = replacement.menuFormRepresentation
        }

        private func refreshDataSourceItem() {
            guard let item = toolbar.items.first(where: { $0.itemIdentifier == .dataSource }) else {
                return
            }
            let replacement = makeDataSourceToolbarItem(retainView: true)
            item.view = replacement.view
            item.menuFormRepresentation = replacement.menuFormRepresentation
        }

        private func updateModeMenuState() {
            guard let menu = toolbar.items
                .first(where: { $0.itemIdentifier == .searchMode })?
                .menuFormRepresentation?
                .submenu
            else { return }
            updateModeMenuState(in: menu)
        }

        private func updateModeMenuState(in menu: NSMenu) {
            for (index, item) in menu.items.enumerated() {
                item.state = sections.indices.contains(index) && sections[index] == selection.wrappedValue
                    ? .on
                    : .off
            }
        }

        private func updateModeControlState() {
            modeControl?.selectedSegment = sections.firstIndex(of: selection.wrappedValue) ?? 0
        }

        private func updateDataSourceControlState() {
            guard let dataSourceControl else { return }
            updateDataSourceControlState(in: dataSourceControl)
        }

        private func updateDataSourceControlState(in control: NSPopUpButton) {
            let selectedIndex = dataSourceDescriptors.firstIndex {
                $0.id == dataSourceSelection.wrappedValue
            } ?? 0
            control.selectItem(at: selectedIndex)
        }

        private func updateDataSourceMenuState() {
            guard let menu = toolbar.items
                .first(where: { $0.itemIdentifier == .dataSource })?
                .menuFormRepresentation?
                .submenu
            else { return }
            updateDataSourceMenuState(in: menu)
        }

        private func updateDataSourceMenuState(in menu: NSMenu) {
            for (index, item) in menu.items.enumerated() {
                item.state = dataSourceDescriptors.indices.contains(index) &&
                    dataSourceDescriptors[index].id == dataSourceSelection.wrappedValue
                    ? .on
                    : .off
            }
        }

        @objc private func selectMode(_ sender: NSMenuItem) {
            guard sections.indices.contains(sender.tag) else { return }
            selection.wrappedValue = sections[sender.tag]
            updateModeControlState()
            updateModeMenuState()
        }

        @objc private func selectModeSegment(_ sender: NSSegmentedControl) {
            guard sections.indices.contains(sender.selectedSegment) else { return }
            selection.wrappedValue = sections[sender.selectedSegment]
            updateModeMenuState()
        }

        @objc private func selectDataSource(_ sender: NSPopUpButton) {
            guard let rawValue = sender.selectedItem?.representedObject as? String else { return }
            dataSourceSelection.wrappedValue = TransitDataSourceID(rawValue)
            updateDataSourceMenuState()
        }

        @objc private func selectDataSourceMenuItem(_ sender: NSMenuItem) {
            guard dataSourceDescriptors.indices.contains(sender.tag) else { return }
            dataSourceSelection.wrappedValue = dataSourceDescriptors[sender.tag].id
            updateDataSourceControlState()
            updateDataSourceMenuState()
        }

        @objc private func showFavoriteTimetables(_ sender: Any?) {
            openFavoriteTimetables()
        }

        @objc private func refreshResults(_ sender: Any?) {
            ResultRefreshAction.run(refreshAction)
        }

        @objc private func shareConnectionBatch(_ sender: Any?) {
            if let connectionBatch { ConnectionBatchAction.share.perform(connectionBatch) }
        }

        @objc private func performConnectionBatchPDFAction(_ sender: Any?) {
            guard let connectionBatch else { return }
            let action = PDFExportAction.preferred(for: NSEvent.modifierFlags)
            ConnectionBatchAction(pdfAction: action).perform(connectionBatch)
        }
    }
}
