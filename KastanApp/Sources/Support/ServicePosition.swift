import AppKit
import Foundation
import Kastan
import SwiftUI

/// Requests the IDOS station-board position report for the exact run behind a delay indicator.
struct IDOSServicePositionRequest: Equatable, Sendable {
    let request: URLRequest

    init?(
        selection: ServiceSelection,
        client: any TransitDataSource,
        language: TransitLanguage = AppLanguagePreference.transitLanguage
    ) {
        guard let source = client as? IDOSDataSource, selection.dataSourceID == .idos,
              let run = selection.serviceID.wholeMatch(
                  of: #/(?:(?<timetable>[a-zA-Z0-9-]+):)?(?<index>\d+)-(?<train>\d+)-(?<day>\d{2})\.(?<month>\d{2})\.(?<year>\d{4}) (?<time>\d{2}:\d{2}):\d{2}/#
              ),
              let day = Int(run.day), let month = Int(run.month)
        else { return nil }
        let timetable = run.timetable.map(String.init) ?? selection.timetable.identifier
        guard timetable.wholeMatch(of: #/[a-zA-Z0-9-]+/#) != nil else { return nil }

        let localizedBase = language == .english ? source.baseURL.appendingPathComponent("en") : source.baseURL
        let timetableURL = localizedBase.appendingPathComponent(timetable)
        let endpoint = timetableURL.appendingPathComponent("Ajax/DepTrainPosition")
        guard var url = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else { return nil }
        url.queryItems = [URLQueryItem(name: "callback", value: "idosCallback")]
        guard let requestURL = url.url else { return nil }

        let fields = [
            ("ttIndex", String(run.index)),
            ("train", String(run.train)),
            ("dateFrom", "\(day).\(month)."),
            ("dateFromValue", "\(run.year)-\(run.month)-\(run.day)T00:00:00"),
            ("timeFrom", String(run.time)),
            ("isDep", "true"),
        ]
        var form = URLComponents()
        form.queryItems = fields.map { URLQueryItem(name: "trainDetail[\($0.0)]", value: $0.1) }

        var request = URLRequest(url: requestURL, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        request.setValue(timetableURL.appendingPathComponent("odjezdy/").absoluteString, forHTTPHeaderField: "Referer")
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        self.request = request
    }

    func load() async throws -> ServicePositionReport {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try ServicePositionReport(data: data)
    }

    /// Provides a fresh live-status value for the exact run, when IDOS has a position report.
    func refreshDelay() async -> String? {
        guard let minutes = try? await load().currentDelayMinutes else { return nil }
        return "Current delay of \(minutes) minutes"
    }
}

/// Keeps the provider's localized station, event times, and delay as selectable plain text.
struct ServicePositionReport: Equatable {
    struct Field: Equatable {
        let label: String
        let value: String
    }

    let route: String?
    let fields: [Field]

    var currentDelayMinutes: Int? {
        fields.first { field in
            let label = field.label.trimmingCharacters(in: CharacterSet(charactersIn: ": ")).lowercased()
            return label == "aktuální zpoždění" || label == "current delay"
        }?.value.wholeMatch(of: #/([−+-]?\d+)\s*(?:min\.?|minute[s]?)/#).flatMap {
            Int($0.1.replacingOccurrences(of: "−", with: "-"))
        }
    }

    static func heading(route: String?, bundle: Bundle = .main) -> String {
        let title = bundle.localizedString(forKey: "Service position", value: "Service position", table: nil)
        guard let route, !route.isEmpty else { return title }
        return "\(title) · \(route)"
    }

    private struct Response: Decodable {
        let content: String?
        let hasError: Bool?
    }

    init(data: Data) throws {
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let response: Response
        if let match = text.wholeMatch(of: #/idosCallback\((?<payload>[\s\S]+)\)\s*;?/#) {
            response = try JSONDecoder().decode(Response.self, from: Data(match.payload.utf8))
        } else {
            response = try JSONDecoder().decode(Response.self, from: data)
        }
        guard response.hasError != true, let html = response.content else {
            throw URLError(.cannotParseResponse)
        }
        route = html.firstMatch(of: #/<p\b[^>]*\bclass="owner"[^>]*>([\s\S]*?)<\/p>/#)
            .map { Self.plainText($0.1).replacingOccurrences(of: ">>", with: "→") }
        let table = html.firstMatch(of: #/<table\b[^>]*\bclass="delay__table"[^>]*>([\s\S]*?)<\/table>/#)?.1
        fields = table?.matches(of: #/<tr\b[^>]*>([\s\S]*?)<\/tr>/#).compactMap { row in
            let cells = row.1.matches(of: #/<td\b[^>]*>([\s\S]*?)<\/td>/#)
            guard cells.count >= 2 else { return nil }
            let label = Self.plainText(cells[0].1)
            let value = Self.plainText(cells[1].1)
            guard !label.isEmpty, !value.isEmpty else { return nil }
            return Field(label: label, value: value)
        } ?? []
    }

    private static func plainText(_ html: Substring) -> String {
        let text = html.replacing(#/<[^>]*>/#, with: "")
        let names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        var result = ""
        var start = text.startIndex
        for entity in text.matches(of: #/&(#x[0-9A-Fa-f]+|#[0-9]+|[a-z]+);/#) {
            result += text[start..<entity.range.lowerBound]
            let name = entity.1
            if let value = names[String(name)] {
                result += value
            } else if name.hasPrefix("#") {
                let hex = name.hasPrefix("#x")
                if let value = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
                   let scalar = UnicodeScalar(value) {
                    result.unicodeScalars.append(scalar)
                }
            }
            start = entity.range.upperBound
        }
        result += text[start...]
        return result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Makes a live delay interactive only when the data source can resolve that specific service.
struct ServicePositionLink<Content: View>: View {
    let position: IDOSServicePositionRequest?
    var suppressesPrimaryAction: Binding<Bool>?
    @ViewBuilder let content: () -> Content
    @State private var showsPosition = false

    var body: some View {
        if let position {
            Button {
                guard suppressesPrimaryAction?.wrappedValue != true else { return }
                showsPosition = true
            } label: {
                content()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Show service position"))
            .popover(isPresented: $showsPosition, arrowEdge: .bottom) {
                ServicePositionPopover(position: position)
                    .id(position.request)
            }
        } else {
            content()
        }
    }
}

/// Identifies the two Help Viewer articles available from the position report.
enum ServicePositionHelpTopic: String {
    case position = "service-position"
    case sms = "train-position-sms"

    var title: LocalizedStringKey {
        switch self {
        case .position: "About the service position"
        case .sms: "Train position by SMS"
        }
    }

    var systemImage: String {
        switch self {
        case .position: "questionmark.circle"
        case .sms: "iphone"
        }
    }
}

private struct ServicePositionPopover: View {
    let position: IDOSServicePositionRequest
    @State private var report: ServicePositionReport?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: ServicePositionReport.heading(route: report?.route))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                OptionAlternateButton(
                    placement: .popover,
                    primaryAction: ServicePositionHelpTopic.position,
                    alternateAction: .sms,
                    title: { $0.title },
                    perform: { topic in
                        let book = Bundle.main.object(forInfoDictionaryKey: "CFBundleHelpBookName") as? String
                        NSHelpManager.shared.openHelpAnchor(topic.rawValue, inBook: book)
                    }
                ) { topic in
                    Image(systemName: topic.systemImage)
                }
                .buttonStyle(.borderless)
            }
            if let report {
                if report.fields.isEmpty {
                    Text("IDOS has no current position for this service.")
                        .foregroundStyle(.secondary)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        ForEach(Array(report.fields.enumerated()), id: \.offset) { _, field in
                            GridRow(alignment: .firstTextBaseline) {
                                Text(verbatim: field.label)
                                    .foregroundStyle(.secondary)
                                Text(verbatim: AppDatePresentation.providerLabel(field.value))
                            }
                        }
                    }
                    .textSelection(.enabled)
                }
            } else if failed {
                Text("Could not load the service position.")
                Button("Retry") { attempt += 1 }
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(width: 350, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .task(id: attempt) {
            failed = false
            do {
                report = try await position.load()
            } catch {
                if !Task.isCancelled {
                    failed = true
                }
            }
        }
    }
}
