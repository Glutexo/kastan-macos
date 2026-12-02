import AppKit
import Foundation
import Kastan
import SwiftUI

/// Requests the IDOS station-board position report for the exact run behind a delay indicator.
struct IDOSServicePositionRequest: Equatable, Sendable {
    let request: URLRequest
    let history: IDOSDelayHistoryRequest?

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
        history = IDOSDelayHistoryRequest(
            permalink: selection.delayHistoryURL,
            baseURL: source.baseURL,
            timetableURL: timetableURL,
            language: language,
            timetableIndex: Int(run.index),
            trainID: Int(run.train),
            date: "\(run.year)-\(run.month)-\(run.day)",
            time: String(run.time)
        )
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

/// Recovers the departure and arrival keys for the exact leg from its public IDOS permalink.
struct IDOSDelayHistoryRequest: Equatable, Sendable {
    let permalink: URL
    private let endpoint: URL
    private let timetableIndex: Int
    private let trainID: Int
    private let date: String
    private let time: TransitTime

    init?(
        permalink: String?,
        baseURL: URL,
        timetableURL: URL,
        language: TransitLanguage,
        timetableIndex: Int?,
        trainID: Int?,
        date: String,
        time: String
    ) {
        guard let permalink, let url = AppLanguagePreference.localizedResultURL(from: permalink, language: language),
              url.scheme == baseURL.scheme, url.host?.lowercased() == baseURL.host?.lowercased(),
              url.port == baseURL.port,
              let result = URLComponents(url: url, resolvingAgainstBaseURL: false),
              result.path.hasSuffix("/spojeni/prehled/"),
              result.queryItems?.contains(where: { $0.name == "p" && $0.value?.isEmpty == false }) == true,
              let timetableIndex, let trainID, let parsedTime = TransitRequestFormatting.serviceTime(from: time),
              var endpoint = URLComponents(
                  url: timetableURL.appendingPathComponent("Ajax/TrainPosition"),
                  resolvingAgainstBaseURL: false
              ) else { return nil }
        endpoint.queryItems = [URLQueryItem(name: "callback", value: "idosCallback")]
        guard let reportURL = endpoint.url else { return nil }
        self.permalink = url
        self.endpoint = reportURL
        self.timetableIndex = timetableIndex
        self.trainID = trainID
        self.date = date
        self.time = parsedTime
    }

    func load() async throws -> ServicePositionReport.History? {
        let (page, response) = try await URLSession.shared.data(for: URLRequest(url: permalink, timeoutInterval: 20))
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              response.url?.host?.lowercased() == permalink.host?.lowercased(),
              let html = String(data: page, encoding: .utf8) else { throw URLError(.badServerResponse) }
        let request = try reportRequest(from: html)
        let (data, reportResponse) = try await URLSession.shared.data(for: request)
        guard let reportResponse = reportResponse as? HTTPURLResponse,
              (200..<300).contains(reportResponse.statusCode) else { throw URLError(.badServerResponse) }
        return try ServicePositionReport(data: data).history
    }

    func reportRequest(from html: String) throws -> URLRequest {
        guard let payload = html.firstMatch(of: #/new\s+Conn\.ConnResult\(\s*params,\s*null,\s*(\{[\s\S]+?\})\s*\)\s*;/#)?.1
        else { throw URLError(.cannotParseResponse) }
        let model = try JSONDecoder().decode(ConnectionPage.self, from: Data(payload.utf8))
        for connection in model.connData {
            guard let index = connection.trains.firstIndex(where: { run in
                run.ttIndex == timetableIndex && run.train == trainID &&
                    run.dateFromValue?.hasPrefix(date + "T") == true &&
                    run.timeFrom.flatMap(TransitRequestFormatting.serviceTime(from:)) == time
            }) else { continue }
            let run = connection.trains[index]
            guard let dateFrom = run.dateFrom, let dateFromValue = run.dateFromValue, let timeFrom = run.timeFrom,
                  let fromKey = run.fromKey, let toKey = run.toKey, let timeTo = run.timeTo else { continue }
            let fields: [(String, String)] = [
                ("ttIndex", String(timetableIndex)), ("train", String(trainID)),
                ("dateFrom", dateFrom), ("dateFromValue", dateFromValue),
                ("timeFrom", timeFrom), ("timeTo", timeTo),
                ("fromKey", String(fromKey)), ("toKey", String(toKey)),
                ("delayQuery", run.delayQuery ?? ""),
                ("connId", String(connection.connId)), ("trainIndex", String(index)),
                ("absCombId", model.absCombId ?? ""),
            ]
            var form = URLComponents()
            form.queryItems = fields.map { URLQueryItem(name: "trainDetail[\($0.0)]", value: $0.1) } + [
                URLQueryItem(name: "handle", value: String(model.handle)),
                URLQueryItem(name: "combID", value: model.searchItem.sCombId),
                URLQueryItem(name: "format", value: "json"),
            ]
            var request = URLRequest(url: endpoint, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            request.setValue(permalink.absoluteString, forHTTPHeaderField: "Referer")
            request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
            return request
        }
        throw URLError(.cannotParseResponse)
    }

    private struct ConnectionPage: Decodable {
        struct Leg: Decodable {
            let ttIndex: Int?
            let train: Int?
            let dateFrom: String?
            let dateFromValue: String?
            let timeFrom: String?
            let timeTo: String?
            let fromKey: Int?
            let toKey: Int?
            let delayQuery: String?
        }

        struct Connection: Decodable {
            let connId: Int
            let trains: [Leg]
        }

        struct SearchItem: Decodable {
            let sCombId: String
        }

        let handle: Int
        let absCombId: String?
        let connData: [Connection]
        let searchItem: SearchItem
    }
}

/// Keeps the provider's localized station, event times, and delay as selectable plain text.
struct ServicePositionReport: Equatable {
    struct Field: Equatable {
        let label: String
        let value: String
    }

    struct History: Equatable {
        struct Day: Equatable {
            let date: String
            let departureDelay: Int?
            let arrivalDelay: Int?
        }

        let departureStop: String
        let arrivalStop: String
        let days: [Day]

        init?(html: String) {
            guard let table = html.firstMatch(of: #/<table\b[^>]*\bclass="history_position__table"[^>]*>([\s\S]*?)<\/table>/#)?.1
            else { return nil }
            let rows = table.matches(of: #/<tr\b[^>]*>([\s\S]*?)<\/tr>/#).map { row in
                row.1.matches(of: #/<t[dh]\b[^>]*>([\s\S]*?)<\/t[dh]>/#).map { ServicePositionReport.plainText($0.1) }
            }
            guard let headings = rows.first, headings.count >= 3 else { return nil }
            departureStop = headings[1]
            arrivalStop = headings[2]
            days = rows.dropFirst().compactMap { cells in
                guard cells.count >= 3, !cells[0].isEmpty else { return nil }
                let departure = ServicePositionReport.minutes(from: cells[1])
                let arrival = ServicePositionReport.minutes(from: cells[2])
                guard departure != nil || arrival != nil else { return nil }
                return Day(date: cells[0], departureDelay: departure, arrivalDelay: arrival)
            }
            guard !days.isEmpty else { return nil }
        }
    }

    let route: String?
    let fields: [Field]
    let history: History?

    var currentDelayMinutes: Int? {
        let value = fields.first { field in
            let label = field.label.trimmingCharacters(in: CharacterSet(charactersIn: ": ")).lowercased()
            return label == "aktuální zpoždění" || label == "current delay"
        }?.value
        return value.flatMap(Self.minutes(from:))
    }

    private static func minutes(from value: String) -> Int? {
        value.wholeMatch(of: #/([−+-]?\d+)\s*(?:min\.?|minute[s]?)/#).flatMap {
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
        history = History(html: html)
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

/// Makes punctuality interactive when IDOS can load the exact position or connection history.
struct ServicePositionLink<Content: View>: View {
    let position: IDOSServicePositionRequest?
    var suppressesPrimaryAction: Binding<Bool>?
    var showsHistory = false
    @ViewBuilder let content: () -> Content
    @State private var showsPosition = false

    var body: some View {
        if let position, !showsHistory || position.history != nil {
            Button {
                guard suppressesPrimaryAction?.wrappedValue != true else { return }
                showsPosition = true
            } label: {
                content()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(LocalizedStringKey(showsHistory ? "Show delay history" : "Show service position")))
            .popover(isPresented: $showsPosition, arrowEdge: .bottom) {
                if showsHistory, let history = position.history {
                    ServiceDelayHistoryPopover(request: history)
                } else {
                    ServicePositionPopover(position: position)
                        .id(position.request)
                }
            }
        } else {
            content()
        }
    }
}

private struct ServiceDelayHistoryPopover: View {
    private enum LoadState {
        case loading, loaded(ServicePositionReport.History?), failed
    }

    @Environment(\.colorScheme) private var colorScheme
    let request: IDOSDelayHistoryRequest
    @State private var state: LoadState = .loading
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Delay history")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                let topic = ServicePositionHelpTopic.delayDataSource
                Button {
                    topic.open()
                } label: {
                    Label(topic.title, systemImage: topic.systemImage)
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(Text(topic.title))
            }
            switch state {
            case .loaded(let history?):
                historyTable(history)
            case .loaded(nil):
                Text("IDOS has no delay history for this segment.")
                    .foregroundStyle(.secondary)
            case .failed:
                Text("Could not load the delay history.")
                Button("Retry") { attempt += 1 }
            case .loading:
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: 350, alignment: .leading)
        .padding(16)
        .task(id: attempt) {
            state = .loading
            do {
                state = .loaded(try await request.load())
            } catch {
                if !Task.isCancelled { state = .failed }
            }
        }
    }

    private func historyTable(_ history: ServicePositionReport.History) -> some View {
        ScrollView {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                GridRow(alignment: .top) {
                    Text("Date").font(.subheadline.weight(.semibold))
                    heading(history.departureStop, detail: "Departure delay")
                    heading(history.arrivalStop, detail: "Arrival delay")
                }
                Divider()
                ForEach(history.days, id: \.date) { day in
                    GridRow(alignment: .firstTextBaseline) {
                        Text(verbatim: day.date)
                        delay(day.departureDelay)
                        delay(day.arrivalDelay)
                    }
                }
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: min(CGFloat(history.days.count) * 26 + 70, 390))
    }

    private func heading(_ stop: String, detail: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: stop).font(.subheadline.weight(.semibold))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func delay(_ minutes: Int?) -> some View {
        let color = minutes.map {
            ResultMetadata.Punctuality(text: "", status: .offset(minutes: $0)).tint(for: colorScheme)
        } ?? .secondary
        return Text(verbatim: minutes.map { "\($0) min" } ?? "—")
            .monospacedDigit()
            .foregroundStyle(color)
    }
}

/// Identifies Help Viewer articles linked from position and delay reports.
enum ServicePositionHelpTopic: String {
    case position = "service-position"
    case sms = "train-position-sms"
    case delayDataSource = "delay-data-source"

    var title: LocalizedStringKey {
        switch self {
        case .position: "About the service position"
        case .sms: "Train position by SMS"
        case .delayDataSource: "Source of delay data"
        }
    }

    var systemImage: String {
        switch self {
        case .position, .delayDataSource: "questionmark.circle"
        case .sms: "iphone"
        }
    }

    @MainActor
    func open() {
        let book = Bundle.main.object(forInfoDictionaryKey: "CFBundleHelpBookName") as? String
        NSHelpManager.shared.openHelpAnchor(rawValue, inBook: book)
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
                    perform: { $0.open() }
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
