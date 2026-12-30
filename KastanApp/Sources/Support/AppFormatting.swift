import AppKit
import Foundation
import Kastan
import SwiftUI

/// Converts native date controls into provider-neutral requests and localized search summaries.
enum TransitRequestFormatting {
    /// Bridges Gregorian provider values into the device zone used by the native date controls.
    static func displayDateAndTime(
        serviceDate: TransitDate,
        serviceTime: TransitTime,
        timeZone: TimeZone = .current
    ) -> Date? {
        serviceDate.date(in: gregorianCalendar(timeZone: timeZone), at: serviceTime)
    }

    static func serviceDate(
        from value: Date,
        timeZone: TimeZone = .current
    ) -> TransitDate {
        let calendar = gregorianCalendar(timeZone: timeZone)
        let components = calendar.dateComponents([.year, .month, .day], from: value)
        return TransitDate(
            year: components.year ?? 1,
            month: components.month ?? 1,
            day: components.day ?? 1
        )
    }

    static func serviceTime(
        from value: Date,
        timeZone: TimeZone = .current
    ) -> TransitTime {
        let calendar = gregorianCalendar(timeZone: timeZone)
        let components = calendar.dateComponents([.hour, .minute], from: value)
        return TransitTime(hour: components.hour ?? 0, minute: components.minute ?? 0)
    }

    private static func gregorianCalendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        return calendar
    }

    static func serviceTime(from value: String) -> TransitTime? {
        let components = value.split(separator: ":", omittingEmptySubsequences: false)
        guard components.count == 2,
              let hour = Int(components[0]),
              let minute = Int(components[1]),
              (0...23).contains(hour),
              (0...59).contains(minute)
        else {
            return nil
        }
        return TransitTime(hour: hour, minute: minute)
    }

    static func displayDate(from value: Date, locale: Locale = AppLocalization.locale(for: .main)) -> String {
        AppDatePresentation.formatter(locale: locale, calendar: gregorianCalendar(timeZone: .current)).string(from: value)
    }

    static func displayTime(from value: Date) -> String {
        formatter(format: "H:mm").string(from: value)
    }

    private static func formatter(format: String, locale: Locale = Locale(identifier: "en_US_POSIX")) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = locale
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter
    }
}

/// Formats civil dates for people without changing provider requests, identifiers, or exports.
enum AppDatePresentation {
    static var locale: Locale { AppLocalization.locale(for: .main) }

    private static let providerDatePattern = try! NSRegularExpression(
        pattern: #"(?<![\w/.-])(?:(\d{4})-(\d{2})-(\d{2})|(\d{1,2})\s*\.\s*(\d{1,2}|[IVX]{1,4})\s*\.\s*(\d{4}))(?![\w/-]|\.\d)(?:[ \t]+([\p{L}]+)\.?(?!\p{L}))?"#
    )
    private static let romanMonths = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII"]
    private static let yearlessRomanDatePattern = try! NSRegularExpression(
        pattern: #"(?<![\w/.-])(\d{1,2})\s*\.\s*([IVX]{1,4})\.(?![\w/-]|\s*\d{4}\b)"#
    )
    private static let historyDatePattern = try! NSRegularExpression(
        pattern: #"^(\d{1,2})\s*\.\s*(\d{1,2})\s*\.\s*([\p{L}]+)\.?$"#
    )

    static func date(_ date: TransitDate, locale: Locale) -> String? {
        guard let value = civilDate(date) else { return nil }
        return formatter(locale: locale, calendar: civilCalendar).string(from: value)
    }

    static func formatter(locale: Locale, calendar: Calendar, timeStyle: DateFormatter.Style = .none) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .full
        formatter.timeStyle = timeStyle
        return formatter
    }

    /// Localizes numeric dates inside provider labels while preserving surrounding words and times.
    static func providerLabel(_ value: String, locale: Locale = AppDatePresentation.locale, inProse: Bool = false) -> String {
        let formatter = formatter(locale: locale, calendar: civilCalendar)
        if inProse { formatter.dateStyle = .long }
        let source = value as NSString
        let regexRange = NSRange(location: 0, length: source.length)
        let result = NSMutableString(string: value)
        for match in providerDatePattern.matches(in: value, range: regexRange).reversed() {
            let isISO = match.range(at: 1).location != NSNotFound
            let groups = isISO ? (day: 3, month: 2, year: 1) : (day: 4, month: 5, year: 6)
            guard let day = Int(source.substring(with: match.range(at: groups.day))),
                  let month = monthNumber(source.substring(with: match.range(at: groups.month))),
                  let year = Int(source.substring(with: match.range(at: groups.year))),
                  let date = civilDate(TransitDate(year: year, month: month, day: day))
            else { continue }

            var replacementRange = match.range
            let suffix = match.range(at: 7)
            if suffix.location != NSNotFound,
               weekdayIndex(source.substring(with: suffix), formatter: formatter) != civilCalendar.component(.weekday, from: date) - 1 {
                let dateEnd = NSMaxRange(match.range(at: isISO ? 3 : 6))
                replacementRange.length = dateEnd - replacementRange.location
            }
            let displayDate = formatter.string(from: date)
            let weekday = formatter.weekdaySymbols[civilCalendar.component(.weekday, from: date) - 1]
            let replacement = inProse ? "\(displayDate) (\(weekday))" : displayDate
            result.replaceCharacters(in: replacementRange, with: replacement)
        }
        return formatYearlessRomanDates(result as String, locale: locale)
    }

    /// IDOS delay history omits the year. Use the weekday supplied by IDOS, even across New Year.
    static func historyLabel(_ value: String, locale: Locale = AppDatePresentation.locale) -> String {
        let source = value as NSString
        guard let match = historyDatePattern.firstMatch(in: value, range: NSRange(location: 0, length: source.length)),
              let day = Int(source.substring(with: match.range(at: 1))),
              let month = Int(source.substring(with: match.range(at: 2))),
              let date = civilDate(TransitDate(year: 2000, month: month, day: day))
        else { return providerLabel(value, locale: locale) }

        let formatter = formatter(locale: locale, calendar: civilCalendar)
        let sourceWeekday = source.substring(with: match.range(at: 3))
        let weekday = weekdayIndex(sourceWeekday, formatter: formatter).map { formatter.weekdaySymbols[$0] }
            ?? sourceWeekday
        formatter.setLocalizedDateFormatFromTemplate("MMMMd")
        let separator = locale.language.languageCode?.identifier == "cs" ? " " : ", "
        return weekday + separator + formatter.string(from: date)
    }

    private static func formatYearlessRomanDates(_ value: String, locale: Locale) -> String {
        let source = value as NSString
        let matches = yearlessRomanDatePattern.matches(in: value, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return value }

        let formatter = formatter(locale: locale, calendar: civilCalendar)
        formatter.setLocalizedDateFormatFromTemplate("MMMMd")
        let result = NSMutableString(string: value)
        for match in matches.reversed() {
            guard let day = Int(source.substring(with: match.range(at: 1))),
                  let month = monthNumber(source.substring(with: match.range(at: 2))),
                  let date = civilDate(TransitDate(year: 2000, month: month, day: day))
            else { continue }
            result.replaceCharacters(in: match.range, with: formatter.string(from: date))
        }
        return result as String
    }

    private static func monthNumber(_ value: String) -> Int? {
        Int(value) ?? romanMonths.firstIndex(of: value).map { $0 + 1 }
    }

    /// A timetable label may contain a weekday in the other supported language.
    private static let weekdayIndices: [String: Int] = {
        var indices: [String: Int] = [:]
        for language in ["en", "cs"] {
            let formatter = formatter(locale: Locale(identifier: language), calendar: civilCalendar)
            for symbols in [formatter.weekdaySymbols, formatter.shortWeekdaySymbols] {
                for (index, name) in (symbols ?? []).enumerated() {
                    indices[name.trimmingCharacters(in: .punctuationCharacters).lowercased()] = index
                }
            }
        }
        return indices
    }()

    private static func weekdayIndex(_ value: String, formatter: DateFormatter) -> Int? {
        let normalized = value.trimmingCharacters(in: .punctuationCharacters).lowercased()
        return [formatter.weekdaySymbols, formatter.shortWeekdaySymbols].lazy.compactMap { symbols in
            symbols?.firstIndex { $0.trimmingCharacters(in: .punctuationCharacters).lowercased() == normalized }
        }.first ?? weekdayIndices[normalized]
    }

    private static var civilCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static func civilDate(_ date: TransitDate) -> Date? {
        let calendar = civilCalendar
        guard date.year > 0, let value = date.date(in: calendar), TransitDate(value, calendar: calendar) == date
        else { return nil }
        return value
    }
}

/// Preserves the submitted query as a compact, readable replacement for an expanded search form.
struct SearchSummaryPresentation: Equatable {
    let title: String
    let details: [String]

    var detailText: String {
        details.joined(separator: " · ")
    }

    static func connection(
        from: String,
        to: String,
        timetable: String,
        date: String,
        time: String,
        mode: String,
        via: [String],
        transferLimit: String
    ) -> Self {
        let departure = cleaned(from)
        let arrival = cleaned(to)
        let viaPlaces = via.map(cleaned).filter { !$0.isEmpty }
        var details = [cleaned(timetable), timestamp(mode, date, time)]

        if !viaPlaces.isEmpty {
            details.append(AppLocalization.string("via %@", viaPlaces.joined(separator: " → ")))
        }
        details.append(cleaned(transferLimit))

        return Self(
            title: "\(departure) → \(arrival)",
            details: details.filter { !$0.isEmpty }
        )
    }

    static func station(
        name: String,
        timetable: String,
        date: String,
        time: String,
        mode: String
    ) -> Self {
        Self(
            title: cleaned(name),
            details: [cleaned(timetable), timestamp(date, time), cleaned(mode)].filter { !$0.isEmpty }
        )
    }

    private static func timestamp(_ parts: String...) -> String {
        parts.map(cleaned)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func cleaned(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Selects the provider text variant that matches the app's current system language.
enum AppLanguagePreference {
    private static let countryCodeByName: [String: String] = {
        var result = [
            "great britain": "GB", "czech republic": "CZ",
            normalizedCountryName("Velká Británie"): "GB", normalizedCountryName("Česká republika"): "CZ"
        ]
        for locale in [Locale(identifier: "en_US"), Locale(identifier: "cs_CZ")] {
            for region in Locale.Region.isoRegions {
                if let name = locale.localizedString(forRegionCode: region.identifier) {
                    result[normalizedCountryName(name)] = region.identifier
                }
            }
        }
        return result
    }()

    static var transitLanguage: TransitLanguage {
        Bundle.main.preferredLocalizations.first == "cs" ? .czech : .english
    }

    /// Retains the earlier app-internal name used by deterministic compatibility tests.
    static var idosLanguage: TransitLanguage { transitLanguage }

    /// Localizes a Czech or English country name returned in IDOS metadata through its ISO region code.
    static func localizedCountryName(fromProviderName name: String, language: TransitLanguage) -> String? {
        guard let regionCode = countryCodeByName[normalizedCountryName(name)] else {
            return nil
        }
        let locale = switch language {
        case .czech:
            Locale(identifier: "cs_CZ")
        case .english:
            Locale(identifier: "en_US")
        }
        return locale.localizedString(forRegionCode: regionCode)
    }

    /// Localizes known provider result links and preserves URLs from providers without a URL language convention.
    static func localizedResultURL(from value: String) -> URL? {
        localizedResultURL(from: value, language: transitLanguage)
    }

    /// Provides an explicit language variant for deterministic presentation tests.
    static func localizedResultURL(from value: String, language: TransitLanguage) -> URL? {
        guard let url = URL(string: value),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return nil
        }

        guard components.host?.lowercased() == "idos.cz" else {
            return url
        }

        var path = components.percentEncodedPath
        switch language {
        case .czech:
            if path == "/en" {
                path = "/"
            } else if path.hasPrefix("/en/") {
                path.removeFirst(3)
            }
        case .english:
            if path != "/en", !path.hasPrefix("/en/") {
                path = "/en" + (path.hasPrefix("/") ? path : "/\(path)")
            }
        }
        components.percentEncodedPath = path
        return components.url
    }

    /// Retains the earlier app-internal IDOS spelling while callers migrate to provider-neutral result links.
    static func localizedIDOSURL(from value: String) -> URL? {
        localizedResultURL(from: value)
    }

    static func localizedIDOSURL(from value: String, language: TransitLanguage) -> URL? {
        localizedResultURL(from: value, language: language)
    }

    private static func normalizedCountryName(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .lowercased()
    }
}

/// Resolves runtime-generated text through the same bundle localization SwiftUI uses for static labels.
enum AppLocalization {
    static func string(_ key: String, _ arguments: CVarArg..., bundle: Bundle = .main) -> String {
        let format = bundle.localizedString(forKey: key, value: key, table: nil)
        return String(format: format, locale: .current, arguments: arguments)
    }

    /// Resolves number-dependent wording through the locale's Unicode plural rules.
    static func plural(_ key: String, count: Int, bundle: Bundle = .main) -> String {
        let format = bundle.localizedString(forKey: key, value: key, table: nil)
        return String(
            format: format,
            locale: pluralLocale(for: bundle),
            arguments: [Int64(count)]
        )
    }

    /// Resolves the locale represented by a localization resource bundle.
    static func locale(for bundle: Bundle) -> Locale {
        if bundle.bundleURL.pathExtension == "lproj" {
            return Locale(
                identifier: bundle.bundleURL.deletingPathExtension().lastPathComponent
            )
        }

        let localization = bundle.preferredLocalizations.first
            ?? bundle.developmentLocalization
        guard let localization, localization != "Base" else {
            return .current
        }
        return Locale(identifier: localization)
    }

    /// Keeps plural rules aligned with the localization that supplied the product wording,
    /// independently of the Mac's language or the environment running the application tests.
    static func pluralLocale(for bundle: Bundle) -> Locale {
        locale(for: bundle)
    }
}

/// Converts library failures into app-localized, actionable messages without hiding platform detail.
enum AppErrorPresentation {
    /// The IDOS client can return a platform diagnostic as plain text, without a URL error code.
    static func detail(_ value: String, bundle: Bundle = .main) -> String {
        let detail = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let network: [(URLError.Code, String)] = [
            (.timedOut, "The request timed out."),
            (.notConnectedToInternet, "The Internet connection appears to be offline."),
            (.networkConnectionLost, "The network connection was lost."),
            (.cannotConnectToHost, "Could not connect to the server."),
            (.cannotFindHost, "A server with the specified hostname could not be found."),
        ]
        let known = network.first { detail == $0.1 || detail == URLError($0.0).localizedDescription }?.1
        guard let key = known ?? ["The connection was reset.", "Enter an email address."].first(where: { $0 == detail })
        else { return detail }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func message(for error: Error) -> String {
        switch error as? TransitDataSourceError {
        case .unsupported(_, let source):
            return AppLocalization.string("%@ does not support this operation.", source.displayName)
        case .invalidTimetable(let value, _):
            return AppLocalization.string("Invalid timetable: %@.", value)
        case .invalidStationTimetableMunicipality(let value, let source):
            return AppLocalization.string("Invalid municipality for %@: %@.", source.displayName, value)
        case .invalidDataSourceValue(let source):
            return AppLocalization.string("Invalid identifier for %@.", source.displayName)
        case .valueBelongsToDifferentSource(let expected, let actual), .pageBelongsToDifferentSource(let expected, let actual):
            return AppLocalization.string("The data belongs to %@. Selected source: %@.", actual.rawValue, expected.rawValue)
        case .valueBelongsToDifferentTimetable(let expected, let actual, let source):
            return AppLocalization.string(
                "The data belongs to timetable %@ in %@. Selected timetable: %@.", actual, source.rawValue, expected
            )
        case .unsupportedConnectionOption, .unsupportedConnectionTransportMode:
            return AppLocalization.string("A journey option is no longer available for this timetable. Review the journey options and try again.")
        default:
            break
        }
        guard let error = error as? IDOSError else {
            return Self.detail(error.localizedDescription)
        }

        switch error {
        case .invalidResponse:
            return AppLocalization.string("IDOS returned an unexpected response.")
        case .invalidURL:
            return AppLocalization.string("Could not build the IDOS URL.")
        case .invalidJSONP:
            return AppLocalization.string("IDOS returned an unexpected JSONP format.")
        case .invalidTimetable(let value):
            return AppLocalization.string("Invalid timetable: %@.", value)
        case .invalidStationTimetableMunicipality(let value, let timetable):
            let available = TransitStationTimetableMunicipality.available(for: timetable)
                .map(\.name)
                .joined(separator: ", ")
            if available.isEmpty {
                return AppLocalization.string(
                    "Timetable %@ does not offer a municipality choice.",
                    timetable.appDisplayName
                )
            }
            return AppLocalization.string(
                "Invalid municipality: %@. Available for %@: %@.",
                value,
                timetable.appDisplayName,
                available
            )
        case .networkUnavailable(let detail):
            let detail = Self.detail(detail)
            return detail.isEmpty
                ? AppLocalization.string("Network request failed. Check your internet connection.")
                : AppLocalization.string("Network request failed. Check your internet connection. %@", detail)
        case .emailUnavailable:
            return AppLocalization.string("IDOS did not provide email data for this connection.")
        case .emailSendingFailed(let detail):
            let detail = Self.detail(detail)
            return detail.isEmpty
                ? AppLocalization.string("IDOS could not send the connection by email.")
                : AppLocalization.string("IDOS could not send the connection by email. %@", detail)
        case .calendarUnavailable:
            return AppLocalization.string("IDOS did not provide calendar export data for this connection.")
        case .dateLimitsUnavailable:
            return AppLocalization.string("IDOS did not provide operating-day data for this service.")
        case .pdfUnavailable:
            return AppLocalization.string("IDOS did not provide PDF export data for this connection.")
        case .stationTimetableUnavailable:
            return AppLocalization.string(
                "IDOS could not generate a station timetable for this line, direction, and date."
            )
        case .invalidServiceIdentifier(let value):
            return AppLocalization.string("Invalid service ID: %@.", value)
        case .serviceDetailUnavailable(let detail):
            let detail = Self.detail(detail)
            return detail.isEmpty
                ? AppLocalization.string("IDOS could not load this service detail.")
                : AppLocalization.string("IDOS could not load this service detail. %@", detail)
        }
    }
}

/// Retains enough context to explain a failed result action after its menu or toolbar interaction has ended.
struct ResultActionError: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let message: String

    init(title: String, error: Error) {
        self.title = title
        message = AppErrorPresentation.message(for: error)
    }

    init(title: String, message: String) {
        self.title = title
        self.message = message
    }
}

/// Presents asynchronous result-action failures immediately, including actions started from transient menus.
private struct ResultActionErrorAlertModifier: ViewModifier {
    let error: ResultActionError?
    let dismiss: () -> Void

    func body(content: Content) -> some View {
        content.alert(
            item: Binding(
                get: { error },
                set: { value in
                    if value == nil {
                        dismiss()
                    }
                }
            )
        ) { error in
            Alert(
                title: Text(verbatim: error.title),
                message: Text(verbatim: error.message),
                dismissButton: .default(Text("OK"))
            )
        }
    }
}

extension View {
    /// Keeps the outcome visible even when its source menu has already closed or scrolled away.
    func resultActionErrorAlert(
        _ error: ResultActionError?,
        dismiss: @escaping () -> Void
    ) -> some View {
        modifier(ResultActionErrorAlertModifier(error: error, dismiss: dismiss))
    }
}

/// Stores an ordered, persistent subset of the known timetable catalog for quick picker access.
struct TimetableFavorites: Equatable {
    static let storageKey = "favoriteTimetableSlugs"

    private var references: [TimetableFavoriteReference]
    private let catalog: [TransitTimetable]

    /// Retains the historical view used by the IDOS-only UI and its tests.
    var slugs: [String] {
        references.map(\.identifier)
    }

    init(
        slugs: [String] = [],
        catalog: [TransitTimetable] = TransitTimetable.known
    ) {
        self.catalog = catalog
        var uniqueReferences = Set<TimetableFavoriteReference>()
        references = slugs.compactMap { identifier in
            guard let timetable = catalog.first(where: { $0.identifier == identifier }) else {
                return nil
            }
            let reference = TimetableFavoriteReference(timetable)
            return uniqueReferences.insert(reference).inserted ? reference : nil
        }
    }

    init(
        serialized: String,
        catalog: [TransitTimetable] = TransitTimetable.known
    ) {
        self.catalog = catalog
        guard let data = serialized.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(
                  [TimetableFavoriteReference].self,
                  from: data
              )
        else {
            references = []
            return
        }

        var uniqueReferences = Set<TimetableFavoriteReference>()
        references = decoded.filter {
            uniqueReferences.insert($0).inserted
        }
    }

    var serialized: String {
        guard let data = try? JSONEncoder().encode(references),
              let value = String(data: data, encoding: .utf8)
        else {
            return "[]"
        }
        return value
    }

    var timetables: [TransitTimetable] {
        references.compactMap { reference in
            catalog.first { reference == TimetableFavoriteReference($0) }
        }
    }

    func contains(_ timetable: TransitTimetable) -> Bool {
        references.contains(TimetableFavoriteReference(timetable))
    }

    mutating func toggle(_ timetable: TransitTimetable) {
        let reference = TimetableFavoriteReference(timetable)
        if let index = references.firstIndex(of: reference) {
            references.remove(at: index)
        } else if catalog.contains(where: { TimetableFavoriteReference($0) == reference }) {
            references.append(reference)
        }
    }
}

/// Persists provider-owned timetable identity while decoding the original array of IDOS slugs unchanged.
private struct TimetableFavoriteReference: Codable, Equatable, Hashable {
    let dataSourceID: TransitDataSourceID
    let identifier: String

    init(_ timetable: TransitTimetable) {
        dataSourceID = timetable.dataSourceID
        identifier = timetable.identifier
    }

    private enum CodingKeys: String, CodingKey {
        case dataSourceID
        case identifier
    }

    init(from decoder: Decoder) throws {
        if let legacyIdentifier = try? decoder.singleValueContainer().decode(String.self) {
            dataSourceID = .idos
            identifier = legacyIdentifier
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        dataSourceID = try container.decode(TransitDataSourceID.self, forKey: .dataSourceID)
        identifier = try container.decode(String.self, forKey: .identifier)
    }

    func encode(to encoder: Encoder) throws {
        if dataSourceID == .idos {
            var container = encoder.singleValueContainer()
            try container.encode(identifier)
            return
        }

        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(dataSourceID, forKey: .dataSourceID)
        try container.encode(identifier, forKey: .identifier)
    }
}

/// Persists the last timetable chosen for each non-mock data source without retaining provider-owned display text.
@MainActor
final class LastSelectedTimetable: ObservableObject {
    static let storageKey = "lastSelectedTimetableIdentifiersByDataSource"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        removeStoredMockTimetable()
    }

    /// Resolves stored identity against the current provider catalog and removes a stale value.
    func timetable(
        for dataSourceID: TransitDataSourceID,
        in catalog: [TransitTimetable]
    ) -> TransitTimetable? {
        guard dataSourceID != .mock else { return nil }
        var identifiers = storedIdentifiers
        guard let identifier = identifiers[dataSourceID.rawValue] else { return nil }
        if let timetable = catalog.first(where: {
            $0.dataSourceID == dataSourceID && $0.identifier == identifier
        }) {
            return timetable
        }

        identifiers[dataSourceID.rawValue] = nil
        defaults.set(identifiers, forKey: Self.storageKey)
        return nil
    }

    /// Records only stable, non-mock provider identity so renamed timetable labels follow the current catalog.
    func remember(_ timetable: TransitTimetable) {
        guard timetable.dataSourceID != .mock else { return }
        var identifiers = storedIdentifiers
        guard identifiers[timetable.dataSourceID.rawValue] != timetable.identifier else { return }
        identifiers[timetable.dataSourceID.rawValue] = timetable.identifier
        defaults.set(identifiers, forKey: Self.storageKey)
    }

    /// Removes the mock value written by versions that persisted every provider indiscriminately.
    private func removeStoredMockTimetable() {
        var identifiers = storedIdentifiers
        guard identifiers.removeValue(forKey: TransitDataSourceID.mock.rawValue) != nil else { return }
        defaults.set(identifiers, forKey: Self.storageKey)
    }

    private var storedIdentifiers: [String: String] {
        guard let values = defaults.dictionary(forKey: Self.storageKey) else { return [:] }
        return values.compactMapValues { $0 as? String }
    }
}

/// Keeps every macOS search mode aligned on the narrowest useful timetable available to all of them.
enum AppTimetableDefaults {
    static let search = TransitTimetable.known.first { $0.slug == "vlaky" }
        ?? TransitTimetable(slug: "vlaky", displayName: "Trains")

    /// Restores a supported preferred catalog before applying the established train and provider fallbacks.
    static func search(
        in timetables: [TransitTimetable],
        defaultTimetable: TransitTimetable,
        preferredTimetable: TransitTimetable? = nil
    ) -> TransitTimetable {
        if let preferredTimetable,
           let selected = timetables.first(where: {
               $0.appIdentity == preferredTimetable.appIdentity
           }) {
            return selected
        }
        guard defaultTimetable.dataSourceID == .idos else { return defaultTimetable }
        return timetables.first {
            $0.dataSourceID == .idos && $0.identifier == "vlaky"
        } ?? defaultTimetable
    }
}

/// Product-facing sections that keep the long IDOS timetable catalog scannable.
enum AppTimetableGroup: CaseIterable, Identifiable {
    case general
    case integratedSystems
    case cityTransport
    case providerCatalog

    private static let generalSlugs: Set<String> = [
        "vlakyautobusymhdvse",
        "vlaky",
        "autobusy",
        "vlakyautobusy"
    ]
    private static let cityTransportPrefix = "Urban Public Transport "

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .general:
            "Trains, buses, and all"
        case .integratedSystems:
            "Integrated transport systems"
        case .cityTransport:
            "Urban public transport by city"
        case .providerCatalog:
            "Timetables"
        }
    }

    var timetables: [TransitTimetable] {
        timetables(in: TransitTimetable.known)
    }

    /// Applies the existing product grouping to the active provider's catalog.
    func timetables(in catalog: [TransitTimetable]) -> [TransitTimetable] {
        let matches = catalog.filter(contains)
        guard self == .cityTransport else { return matches }
        return matches.sorted {
            $0.appDisplayName.localizedStandardCompare($1.appDisplayName) == .orderedAscending
        }
    }

    /// Limits station timetables to trains, integrated systems, and individual MHD catalogs supported by IDOS.
    static var stationTimetables: [TransitTimetable] {
        stationTimetables(in: TransitTimetable.known)
    }

    static func stationTimetables(in catalog: [TransitTimetable]) -> [TransitTimetable] {
        let trains = general.timetables(in: catalog).filter { $0.identifier == "vlaky" }
        return trains + integratedSystems.timetables(in: catalog) + cityTransport.timetables(in: catalog) +
            providerCatalog.timetables(in: catalog)
    }

    private func contains(_ timetable: TransitTimetable) -> Bool {
        guard timetable.dataSourceID == .idos else {
            return self == .providerCatalog
        }

        let isGeneral = Self.generalSlugs.contains(timetable.identifier)
        let isCityTransport = timetable.displayName.hasPrefix(Self.cityTransportPrefix)

        switch self {
        case .general:
            return isGeneral
        case .integratedSystems:
            return !isGeneral && !isCityTransport
        case .cityTransport:
            return isCityTransport
        case .providerCatalog:
            return false
        }
    }
}

/// Return chooses an exact timetable ID or shortcut before partial matches in the usual groups.
struct AppTimetableSection: Identifiable {
    let id: AppTimetableGroup?
    let timetables: [TransitTimetable]

    var title: LocalizedStringKey { id?.title ?? "Matching IDs and shortcuts" }

    /// The published IDs also work across interface languages, including IDs like "idsjmk"
    /// that contain spaces in the displayed name. Custom provider IDs remain private.
    fileprivate static let idosCatalogIDs = Set(TransitTimetable.known.map(\.identifier))

    static func shortcutIDs(for query: String) -> [String] {
        let term = IDOSTimetableShortcuts.searchKey(query)
        if idosCatalogIDs.contains(term) { return [term] }
        return IDOSTimetableShortcuts.identifiers(forSearchKey: term)
    }
}

/// Search consecutive word beginnings in the same order as in the timetable name.
/// Keep the Czech and English names available regardless of the interface language.
private struct TimetableWordPrefixes {
    private static let czech = Bundle.main.url(forResource: "cs", withExtension: "lproj").flatMap(Bundle.init(url:))
    private let terms: [Substring]

    init(searchKey: String) {
        terms = Self.words(in: searchKey)
    }

    private static func words(in text: String) -> [Substring] {
        text.split { $0.isWhitespace || "+/-.".contains($0) }
    }

    func matches(_ timetable: TransitTimetable, displayedName: String) -> Bool {
        guard !terms.isEmpty else { return false }
        if timetable.dataSourceID == .idos, timetable.displayName.hasPrefix("Urban Public Transport ") {
            // The picker already searches substrings of the bare city name.
            guard terms.count > 1 else { return false }
            let prefixLength = terms.starts(with: ["urban", "public", "transport"]) ? 3 : (terms.first == "mhd" ? 1 : 0)
            let cityTerms = terms.dropFirst(prefixLength)
            return !cityTerms.isEmpty && matches(displayedName, prefixes: cityTerms)
        }
        if matches(displayedName, prefixes: terms[...]) { return true }
        guard timetable.searchableID != nil else { return false }
        let english = timetable.displayName
        if english != displayedName, matches(english, prefixes: terms[...]) { return true }
        guard let czech = Self.czech?.localizedString(forKey: english, value: nil, table: nil),
              czech != displayedName, czech != english else { return false }
        return matches(czech, prefixes: terms[...])
    }

    private func matches(_ name: String, prefixes: ArraySlice<Substring>) -> Bool {
        let words = Self.words(in: IDOSTimetableShortcuts.searchKey(name))
        func startsWithPrefixes(_ words: [Substring]) -> Bool {
            words.starts(with: prefixes) { word, prefix in word.hasPrefix(prefix) }
        }
        return startsWithPrefixes(words) || startsWithPrefixes(words.filter { !["nad", "na", "n", "a"].contains($0) })
    }
}

extension Array where Element == TransitTimetable {
    /// Keep matching names and ID prefixes visible as the user types a longer timetable ID.
    /// Search only the supplied catalog so filtered modes cannot offer unsupported timetables.
    func timetableSections(matching query: String) -> [AppTimetableSection] {
        let identifiers = AppTimetableSection.shortcutIDs(for: query)
        let shortcuts = identifiers.isEmpty ? [] : filter {
            $0.dataSourceID == .idos && identifiers.contains($0.identifier)
        }
        let matches = matchingTimetableNameOrID(query, hasExactMatch: !shortcuts.isEmpty)
            .filter { !shortcuts.contains($0) }
        var sections: [AppTimetableSection] = []
        if !shortcuts.isEmpty {
            sections.append(AppTimetableSection(id: nil, timetables: shortcuts))
        }
        for group in AppTimetableGroup.allCases {
            let entries = group.timetables(in: matches)
            if !entries.isEmpty {
                sections.append(AppTimetableSection(id: group, timetables: entries))
            }
        }
        return sections
    }

    /// Only published IDOS IDs are searchable. With an exact match, avoid incidental matches
    /// inside other IDs (for example, "vm" in "spindleruvmlyn").
    func matchingTimetableNameOrID(_ query: String, hasExactMatch: Bool = false) -> [TransitTimetable] {
        let term = IDOSTimetableShortcuts.searchKey(query)
        guard !term.isEmpty else { return self }
        let prefixes = TimetableWordPrefixes(searchKey: term)
        return filter { timetable in
            let name = timetable.appDisplayName
            if name.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                || prefixes.matches(timetable, displayedName: name) {
                return true
            }
            guard let id = timetable.searchableID else { return false }
            return hasExactMatch ? id.hasPrefix(term) : id.contains(term)
        }
    }
}

/// Keeps each search mode's supported catalog and favorite shortcuts in keyboard navigation order.
struct AppTimetablePickerOptions {
    struct Row {
        let heading: LocalizedStringKey?
        let timetable: TransitTimetable
    }

    let favoriteTimetables: [TransitTimetable]
    let allowedTimetables: [TransitTimetable]

    init(
        favoriteTimetables: [TransitTimetable] = [],
        allowedTimetables: [TransitTimetable] = TransitTimetable.known
    ) {
        self.favoriteTimetables = favoriteTimetables
        self.allowedTimetables = allowedTimetables
    }

    /// Retains the source-compatible IDOS-slug initializer for existing app tests and callers.
    init(
        favoriteSlugs: [String],
        allowedTimetables: [TransitTimetable] = TransitTimetable.known
    ) {
        self.init(
            favoriteTimetables: TimetableFavorites(
                slugs: favoriteSlugs,
                catalog: allowedTimetables
            ).timetables,
            allowedTimetables: allowedTimetables
        )
    }

    /// Favorites repeat above the full catalog, but each filtered match appears only once.
    func rows(matching query: String) -> [Row] {
        var rows: [Row] = []
        func append(_ timetables: [TransitTimetable], heading: LocalizedStringKey) {
            for (index, timetable) in timetables.enumerated() {
                rows.append(Row(heading: index == 0 ? heading : nil, timetable: timetable))
            }
        }

        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            append(favoriteTimetables.filter { allowedTimetables.contains($0) }, heading: "Favorites")
        }
        for section in allowedTimetables.timetableSections(matching: query) {
            append(section.timetables, heading: section.title)
        }
        return rows
    }
}

/// A collision-free key for one provider-owned timetable, regardless of characters used in either identifier.
struct AppTimetableIdentity: Hashable {
    let dataSourceID: TransitDataSourceID
    let timetableIdentifier: String
}

/// A collision-free key for one opaque provider value scoped to its owning timetable.
struct AppTransitValueIdentity: Hashable {
    let dataSourceID: TransitDataSourceID
    let timetableIdentifier: String
    let valueIdentifier: String
}

extension TransitTimetable {
    /// The catalog only shows IDs that users can type to find a published IDOS timetable.
    var searchableID: String? {
        guard dataSourceID == .idos, AppTimetableSection.idosCatalogIDs.contains(identifier) else { return nil }
        return identifier
    }

    /// Keeps SwiftUI identity stable even when two providers reuse the same timetable identifier.
    var appIdentity: AppTimetableIdentity {
        AppTimetableIdentity(dataSourceID: dataSourceID, timetableIdentifier: identifier)
    }

    /// Localizes catalog labels while preserving city and integrated-system proper names.
    var appDisplayName: String {
        guard dataSourceID == .idos else { return displayName }
        switch slug {
        case "vlakyautobusymhdvse":
            return AppLocalization.string("All timetables")
        case "vlakyautobusymhd":
            return AppLocalization.string("Trains + Buses + Urban Public Transport")
        case "vlaky":
            return AppLocalization.string("Trains")
        case "autobusy":
            return AppLocalization.string("Buses")
        case "vlakyautobusy":
            return AppLocalization.string("Trains + Buses")
        case "pid":
            return AppLocalization.string("Prague + PID")
        default:
            let prefix = "Urban Public Transport "
            if displayName.hasPrefix(prefix) {
                return String(displayName.dropFirst(prefix.count))
            }
            return displayName
        }
    }
}

extension TransitConnection {
    /// Resolves the immutable timetable that owns this result instead of consulting mutable search controls.
    func appTimetable(in catalog: [TransitTimetable]) -> TransitTimetable {
        TransitTimetable.appOwned(
            dataSourceID: dataSourceID,
            identifier: timetableIdentifier,
            in: catalog
        )
    }

    /// Keeps list and action state distinct when providers reuse opaque result identifiers.
    var appIdentity: AppTransitValueIdentity {
        AppTransitValueIdentity(
            dataSourceID: dataSourceID,
            timetableIdentifier: timetableIdentifier,
            valueIdentifier: id
        )
    }
}

extension TransitDeparture {
    /// Resolves the immutable timetable that owns this row instead of consulting mutable search controls.
    func appTimetable(in catalog: [TransitTimetable]) -> TransitTimetable {
        TransitTimetable.appOwned(
            dataSourceID: dataSourceID,
            identifier: timetableIdentifier,
            in: catalog
        )
    }

    /// Keeps station-board identity stable across providers and timetable catalogs.
    var appIdentity: AppTransitValueIdentity {
        AppTransitValueIdentity(
            dataSourceID: dataSourceID,
            timetableIdentifier: timetableIdentifier,
            valueIdentifier: id
        )
    }
}

private extension TransitTimetable {
    static func appOwned(
        dataSourceID: TransitDataSourceID,
        identifier: String,
        in catalog: [TransitTimetable]
    ) -> TransitTimetable {
        catalog.first {
            $0.dataSourceID == dataSourceID && $0.identifier == identifier
        } ?? TransitTimetable(
            dataSourceID: dataSourceID,
            identifier: identifier,
            displayName: identifier
        )
    }
}

/// Defines the application-wide persisted choice for showing optional item metadata.
enum ResultItemDetailsPreference {
    static let storageKey = "showsItemDetails"
    static let defaultValue = false
}

/// Keeps current status and delay history visible by default and lets the View menu hide them app-wide.
enum LiveDelayPreference {
    static let storageKey = "showsLiveDelays"
    static let defaultValue = true
}

private struct ShowsLiveDelaysEnvironmentKey: EnvironmentKey {
    static let defaultValue = LiveDelayPreference.defaultValue
}

extension EnvironmentValues {
    var showsLiveDelays: Bool {
        get { self[ShowsLiveDelaysEnvironmentKey.self] }
        set { self[ShowsLiveDelaysEnvironmentKey.self] = newValue }
    }
}

/// Defines the application-wide persisted choice for visually separating adjacent data rows.
enum AlternatingRowBackgroundPreference {
    static let storageKey = "showsAlternatingRowBackgrounds"
    static let defaultValue = true
}

/// Decides which data rows receive the subtle alternate tint shared across result views.
enum AlternatingRowBackgroundPresentation {
    /// Mirrors the horizontal rows affected by the presentation setting in the View menu.
    static let menuSystemImage = "rectangle.split.1x2"

    static func isTinted(rowAt index: Int, isEnabled: Bool) -> Bool {
        isEnabled && !index.isMultiple(of: 2)
    }
}

private struct ShowsAlternatingRowBackgroundsEnvironmentKey: EnvironmentKey {
    static let defaultValue = AlternatingRowBackgroundPreference.defaultValue
}

extension EnvironmentValues {
    /// Propagates the global row-background preference through every result window and preview.
    var showsAlternatingRowBackgrounds: Bool {
        get { self[ShowsAlternatingRowBackgroundsEnvironmentKey.self] }
        set { self[ShowsAlternatingRowBackgroundsEnvironmentKey.self] = newValue }
    }
}

/// Applies one adaptive system-color band without obscuring selection or route highlighting.
private struct AlternatingRowBackgroundModifier: ViewModifier {
    @Environment(\.showsAlternatingRowBackgrounds) private var isEnabled
    let index: Int

    func body(content: Content) -> some View {
        content.background(
            AlternatingRowBackgroundPresentation.isTinted(rowAt: index, isEnabled: isEnabled)
                ? Color.secondary.opacity(0.08)
                : Color.clear
        )
    }
}

extension View {
    /// Gives a data row its position-aware background while respecting the global View setting.
    func alternatingRowBackground(at index: Int) -> some View {
        modifier(AlternatingRowBackgroundModifier(index: index))
    }
}

/// Marks ticket and payment phrases in the provider's fare text without replacing their wording.
enum FareTariffPresentation {
    private static let symbols: [(pattern: NSRegularExpression, emoji: String)] = [
        (#"\b(?:papírov\p{L}+\s+(?:jízdenk\p{L}*|jízdenek|doklad\p{L}*)|paper\s+tickets?)\b"#, "🎫"),
        (#"\b(?:hotovost(?:i|í)?|hotovostn\p{L}+\s+platb\p{L}+|cash(?:\s+payments?)?)\b"#, "💵"),
        (#"\b(?:(?:platební|bankovní|kreditní|debetní)\s+kart\p{L}+|platb\p{L}*\s+kartou|"#
            + #"(?:payment|credit|debit|bank|contactless)\s+cards?|payments?\s+by\s+card)\b"#, "💳"),
        (#"\b(?:(?:dopravní|čipov\p{L}+)\s+kart\p{L}+|ODISk\p{L}+|(?:transit|smart|travel)\s+cards?)\b"#, "🪪"),
        (#"\b(?:(?:elektronick\p{L}+|mobiln\p{L}+)\s+(?:jízdenk\p{L}*|jízdenek|aplikac\p{L}+)|e[-‑]jízdenk\p{L}*|"#
            + #"(?:electronic|mobile|online)\s+tickets?|mobile\s+apps?|e[-‑]tickets?)\b"#, "📱"),
        (#"\bSMS(?:[\s-]+(?:jízdenk\p{L}*|jízdenek|tickets?))?\b"#, "💬"),
    ].compactMap { pattern, emoji in
        (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])).map { ($0, emoji) }
    }

    static func text(_ tariff: String, showsSymbolsAsText: Bool) -> String {
        // Only spaced separators are dashes. Keep hyphens in names, ticket types and zone numbers.
        let text = tariff.replacingOccurrences(of: #"(?<=\h)-(?=\h)"#, with: "–", options: .regularExpression)
        guard !showsSymbolsAsText else { return text }

        return symbols.reduce(text) { text, rule in
            rule.pattern.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: "\(rule.emoji)\u{00A0}$0"
            )
        }
    }
}

/// Defines the application-wide choice for text in compact service, stop, and fare presentations.
enum SymbolTextPreference {
    static let storageKey = "showsSymbolsAsText"
    static let defaultValue = false

    /// Retains an enabled text presentation when upgrading from either former independent setting.
    static let legacyStorageKeys = [
        "showsServiceInformationText",
        "showsStopNoteText",
    ]

    static func migrateLegacyValues(in defaults: UserDefaults = .standard) {
        guard defaults.object(forKey: storageKey) == nil else {
            return
        }

        let storedLegacyKeys = legacyStorageKeys.filter {
            defaults.object(forKey: $0) != nil
        }
        guard !storedLegacyKeys.isEmpty else {
            return
        }

        defaults.set(
            storedLegacyKeys.contains { defaults.bool(forKey: $0) },
            forKey: storageKey
        )
    }
}

/// Preserves the order and complete meaning of the facilities and restrictions printed by IDOS.
struct ServiceInformationPresentation: Equatable {
    let values: [TransitServiceInformation]

    var symbols: String {
        values.map(\.symbol).joined(separator: " ")
    }

    var text: String {
        values.map { IDOSText.notice($0.text) }.joined(separator: " · ")
    }

    var accessibilityLabel: String {
        values.map { IDOSText.notice($0.text) }.joined(separator: ". ")
    }

    var helpText: String {
        values.map { IDOSText.notice($0.text) }.joined(separator: "\n")
    }

    func content(showsText: Bool) -> String {
        showsText ? text : symbols
    }
}

/// Describes the concrete classifier predicates that selected one service-information meaning.
struct ServiceInformationRulePresentation: Equatable {
    let information: TransitServiceInformation

    /// Returns only the exact phrase, pattern, or structural rule without repeating the IDOS wording.
    func explanation(bundle: Bundle = .main) -> String {
        if information.classificationRule == .fallback {
            return bundle.localizedString(
                forKey: "No specific service-information rule matched; the supplied fallback was used.",
                value: nil,
                table: nil
            )
        }

        let format = bundle.localizedString(
            forKey: "Matched rule: %@.",
            value: nil,
            table: nil
        )
        return String(
            format: format,
            locale: AppLocalization.pluralLocale(for: bundle),
            arguments: [ruleDescription(information.classificationRule, bundle: bundle)]
        )
    }

    private func ruleDescription(
        _ rule: TransitServiceInformation.ClassificationRule,
        bundle: Bundle
    ) -> String {
        switch rule {
        case let .contains(phrase):
            return localizedRuleClause(
                "contains “%@”",
                value: phrase,
                bundle: bundle
            )
        case let .startsWith(prefix):
            return localizedRuleClause(
                "starts with “%@”",
                value: prefix,
                bundle: bundle
            )
        case let .endsWith(suffix):
            return localizedRuleClause(
                "ends with “%@”",
                value: suffix,
                bundle: bundle
            )
        case let .matchesNormalizedPattern(pattern):
            return localizedRuleClause(
                "matches the regular expression “%@”",
                value: pattern,
                bundle: bundle
            )
        case let .matchesOriginalPattern(pattern):
            return localizedRuleClause(
                "matches the original-text regular expression “%@”",
                value: pattern,
                bundle: bundle
            )
        case .carrierContactStructure:
            return bundle.localizedString(
                forKey: "has the carrier-contact structure “name; address[; phone]”",
                value: nil,
                table: nil
            )
        case let .all(rules):
            let descriptions = rules.map { ruleDescription($0, bundle: bundle) }
            let formatter = ListFormatter()
            formatter.locale = AppLocalization.locale(for: bundle)
            return formatter.string(from: descriptions) ?? descriptions.joined(separator: " + ")
        case .fallback:
            return bundle.localizedString(
                forKey: "uses the supplied fallback because no specific rule matched",
                value: nil,
                table: nil
            )
        }
    }

    private func localizedRuleClause(
        _ key: String,
        value: String,
        bundle: Bundle
    ) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String(
            format: format,
            locale: AppLocalization.pluralLocale(for: bundle),
            arguments: [value]
        )
    }
}

/// Shows compact semantic emoji by default and the unabridged IDOS wording on request.
struct ServiceInformationSummary: View {
    let values: [TransitServiceInformation]
    let showsText: Bool

    var body: some View {
        let presentation = ServiceInformationPresentation(values: values)

        if !values.isEmpty, showsText {
            Text(verbatim: presentation.content(showsText: showsText))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text(verbatim: presentation.accessibilityLabel))
                .help(presentation.helpText)
        } else if !values.isEmpty {
            HStack(spacing: 4) {
                ForEach(Array(values.enumerated()), id: \.offset) { _, information in
                    InspectableSemanticSymbol(
                        symbol: information.symbol,
                        helpText: IDOSText.notice(information.text),
                        ruleExplanation: ServiceInformationRulePresentation(
                            information: information
                        ).explanation()
                    )
                }
            }
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Keeps an affected leg or route's replacement bus notice visible alongside its stop information.
struct ReplacementBusNotice: View {
    let notices: [TransitServiceInformation]
    let showsText: Bool

    var body: some View {
        HStack(spacing: 6) {
            ServiceInformationSummary(values: notices, showsText: showsText)
            if !showsText {
                Text("Alternate bus service")
                    .font(.callout.weight(.medium))
            }
        }
        .help(ServiceInformationPresentation(values: notices).helpText)
    }
}

/// Keeps common stop properties next to the stop name while retaining any note that cannot be
/// represented unambiguously by a passenger-facing symbol.
struct StopNotePresentation: Equatable {
    struct Symbol: Equatable {
        let emoji: String
        let note: String
        let matchedRule: String

        /// Returns only the exact rule requested by Option-clicking the note's emoji.
        func ruleExplanation(bundle: Bundle = .main) -> String {
            let format = bundle.localizedString(
                forKey: "Matched rule: contains “%@”.",
                value: nil,
                table: nil
            )
            return String(
                format: format,
                locale: AppLocalization.pluralLocale(for: bundle),
                arguments: [matchedRule]
            )
        }
    }

    private struct EmojiRule {
        let emoji: String
        let phrases: [String]
    }

    /// Rule order preserves the established preference when one note matches multiple meanings.
    private static let emojiRules = [
        EmojiRule(
            emoji: "🚌",
            phrases: ["nahradni autobusova doprava", "replacement bus service", "alternate bus service"]
        ),
        EmojiRule(emoji: "♿", phrases: ["wheelchair accessible", "bezbarier"]),
        EmojiRule(
            emoji: "🚉",
            phrases: [
                "rail station",
                "railway station",
                "zeleznicni stanice",
                "zeleznicni dopravu",
            ]
        ),
        EmojiRule(emoji: "🚇", phrases: ["undeground", "underground", "metro"]),
        EmojiRule(
            emoji: "🚧",
            phrases: ["traffic restriction", "vyluk", "omezeni provozu"]
        ),
        EmojiRule(emoji: "🔔", phrases: ["stops on signal", "request stop", "na znameni"]),
    ]

    let symbols: [Symbol]
    let textNotes: [String]

    init(notes: [String], showsText: Bool) {
        guard !showsText else {
            symbols = []
            textNotes = notes
            return
        }

        var symbols: [Symbol] = []
        var textNotes: [String] = []
        for note in notes {
            if let symbol = Self.symbol(for: note) {
                symbols.append(symbol)
            } else {
                textNotes.append(note)
            }
        }
        self.symbols = symbols
        self.textNotes = textNotes
    }

    private static func symbol(for note: String) -> Symbol? {
        let normalized = note
            .folding(
                options: [.diacriticInsensitive, .caseInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            .lowercased()

        for rule in emojiRules {
            if let matchedRule = rule.phrases.first(where: normalized.contains) {
                return Symbol(emoji: rule.emoji, note: note, matchedRule: matchedRule)
            }
        }
        return nil
    }
}

/// Exposes the localized IDOS wording to VoiceOver and on hover without taking the compact symbol
/// away from the stop title.
struct StopNoteSymbols: View {
    let values: [StopNotePresentation.Symbol]

    var body: some View {
        ForEach(Array(values.enumerated()), id: \.offset) { _, value in
            StopNoteSymbol(value: value)
        }
    }
}

/// Keeps ordinary hover help compact and opens the matching rule only after an explicit Option-click.
struct StopNoteSymbol: View {
    let value: StopNotePresentation.Symbol

    var body: some View {
        InspectableSemanticSymbol(
            symbol: value.emoji,
            helpText: IDOSText.notice(value.note),
            ruleExplanation: value.ruleExplanation()
        )
    }
}

/// Gives every compact semantic symbol the same hover help, Option-click popover, and VoiceOver action.
struct InspectableSemanticSymbol: View {
    let symbol: String
    let helpText: String
    let ruleExplanation: String
    @State private var showsRuleExplanation = false

    var body: some View {
        Text(verbatim: symbol)
            .accessibilityLabel(Text(verbatim: helpText))
            .accessibilityAction(named: Text("Show matched rule")) {
                showsRuleExplanation = true
            }
            .help(Text(verbatim: helpText))
            .overlay {
                OptionClickOverlay {
                    showsRuleExplanation = true
                }
            }
            .popover(isPresented: $showsRuleExplanation, arrowEdge: .bottom) {
                RuleExplanationPopover(text: ruleExplanation)
            }
    }
}

/// Keeps diagnostic matching details readable and selectable without taking over the result window.
struct RuleExplanationPopover: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.callout)
            .frame(width: 320, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(12)
    }
}

/// Adds a modifier-sensitive click target without turning the emoji into a nested button.
struct OptionClickOverlay: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> ModifierClickCaptureView {
        ModifierClickCaptureView { _ in action() }
    }

    func updateNSView(_ nsView: ModifierClickCaptureView, context: Context) {
        nsView.action = { _ in action() }
    }
}

/// Captures one modifier-click and retains the complete modifier set for destination routing.
struct ModifierClickOverlay: NSViewRepresentable {
    let requiredModifierFlags: NSEvent.ModifierFlags
    let action: (NSEvent.ModifierFlags) -> Void

    func makeNSView(context: Context) -> ModifierClickCaptureView {
        ModifierClickCaptureView(
            requiredModifierFlags: requiredModifierFlags,
            modifierAction: action
        )
    }

    func updateNSView(_ nsView: ModifierClickCaptureView, context: Context) {
        nsView.modifierAction = action
    }
}

/// Records the pointer position for a linked symbol without consuming the click that opens its URL.
struct OptionClickPopoverAnchorOverlay: NSViewRepresentable {
    let updateAnchor: (UnitPoint) -> Void

    func makeNSView(context: Context) -> ModifierClickCaptureView {
        ModifierClickCaptureView(consumesEvent: false, action: updateAnchor)
    }

    func updateNSView(_ nsView: ModifierClickCaptureView, context: Context) {
        nsView.action = updateAnchor
    }
}

/// Locates one configured modifier-click without entering SwiftUI's hit-testing and either consumes its
/// independent action or preserves a linked-text action for the original handler.
final class ModifierClickCaptureView: NSView {
    var action: (UnitPoint) -> Void
    var modifierAction: ((NSEvent.ModifierFlags) -> Void)?
    let requiredModifierFlags: NSEvent.ModifierFlags
    let consumesEvent: Bool
    /// AppKit creates and consumes this opaque token exclusively on the main thread.
    nonisolated(unsafe) private var eventMonitor: Any?

    init(
        requiredModifierFlags: NSEvent.ModifierFlags = .option,
        consumesEvent: Bool = true,
        action: @escaping (UnitPoint) -> Void
    ) {
        self.requiredModifierFlags = requiredModifierFlags
        self.consumesEvent = consumesEvent
        self.action = action
        modifierAction = nil
        super.init(frame: .zero)
    }

    init(
        requiredModifierFlags: NSEvent.ModifierFlags,
        consumesEvent: Bool = true,
        modifierAction: @escaping (NSEvent.ModifierFlags) -> Void
    ) {
        self.requiredModifierFlags = requiredModifierFlags
        self.consumesEvent = consumesEvent
        action = { _ in }
        self.modifierAction = modifierAction
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    deinit {
        if let eventMonitor {
            MainActor.assumeIsolated {
                NSEvent.removeMonitor(eventMonitor)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeEventMonitor()
        guard window != nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self else { return event }
            return process(event)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override var isFlipped: Bool {
        true
    }

    static func handles(
        _ event: NSEvent,
        requiredModifierFlags: NSEvent.ModifierFlags = .option
    ) -> Bool {
        event.type == .leftMouseDown && event.modifierFlags.contains(requiredModifierFlags)
    }

    func captures(_ event: NSEvent) -> Bool {
        anchor(for: event) != nil
    }

    /// Mirrors the local event monitor so its anchoring and event-preservation decisions stay testable.
    func process(_ event: NSEvent) -> NSEvent? {
        guard let anchor = anchor(for: event) else { return event }
        if let modifierAction {
            modifierAction(event.modifierFlags)
        } else {
            action(anchor)
        }
        return consumesEvent ? nil : event
    }

    private func anchor(for event: NSEvent) -> UnitPoint? {
        guard Self.handles(event, requiredModifierFlags: requiredModifierFlags),
              event.window === window
        else {
            return nil
        }
        let location = convert(event.locationInWindow, from: nil)
        guard bounds.contains(location), bounds.width > 0, bounds.height > 0 else { return nil }
        return UnitPoint(
            x: (location.x - bounds.minX) / bounds.width,
            y: (location.y - bounds.minY) / bounds.height
        )
    }

    private func removeEventMonitor() {
        guard let eventMonitor else { return }
        NSEvent.removeMonitor(eventMonitor)
        self.eventMonitor = nil
    }
}

/// Retains the established test and call-site name for the default Option-click configuration.
typealias OptionClickCaptureView = ModifierClickCaptureView

/// Keeps optional stop facts visually subordinate while their hover and VoiceOver wording stays explicit.
struct CompactStopMetadata: View {
    let values: [ResultMetadata.CompactItem]

    var body: some View {
        ForEach(Array(values.enumerated()), id: \.offset) { _, value in
            Text(verbatim: value.text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
                .help(Text(verbatim: value.helpText))
                .accessibilityLabel(Text(verbatim: value.helpText))
        }
    }
}

/// Prefers a complete localized connection platform while retaining IDOS's shorthand for scarce row space.
struct AdaptiveConnectionPlatform: View {
    let value: ResultMetadata.CompactItem

    var body: some View {
        ViewThatFits(in: .horizontal) {
            label(value.helpText)
            label(value.text)
        }
        .help(Text(verbatim: value.helpText))
        .accessibilityLabel(Text(verbatim: value.helpText))
        .layoutPriority(-1)
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }
}

/// Styles confirmed alternate names in the combined stop names supplied by IDOS.
enum StopNamePresentation {
    private static let bilingualNames = Set([
        "Bocanovice (Boconowice)",
        "Bystřice (Bystrzyca)",
        "Český Těšín (Czeski Cieszyn)",
        "Chotěbuz (Kocobędz)",
        "Hrádek (Gródek)",
        "Mosty u Jablunkova (Mosty koło Jabłonkowa)",
        "Mosty u Jablunkova zastávka (Mosty koło Jabłonkowa przystanek)",
        "Návsí (Nawsie)",
        "Ropice (Ropica)",
        "Ropice zastávka (Ropica przystanek)",
        "Ropice-Zálesí (Ropica-Zalesie)",
        "Třinec (Trzyniec)",
        "Třinec centrum (Trzyniec centrum)",
        "Třinec-Konská (Trzyniec-Końska)",
        "Vendryně (Wędrynia)",
    ].map(normalized))

    static func text(_ name: String) -> Text {
        Text(attributedName(name))
    }

    static func attributedName(_ name: String) -> AttributedString {
        var result = AttributedString(name)
        guard name.hasSuffix(")"),
              bilingualNames.contains(normalized(name)),
              let suffixStart = name.lastIndex(of: "("),
              let range = result.range(of: String(name[suffixStart...]), options: .backwards)
        else { return result }

        result[range].swiftUI.font = .callout
        result[range].swiftUI.foregroundColor = .secondary
        return result
    }

    private static func normalized(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
    }
}

/// Keeps the signed delay beside the service name when the full badge is hidden.
struct CompactLiveDelay: View {
    @Environment(\.showsLiveDelays) private var showsLiveDelays
    @Environment(\.colorScheme) private var colorScheme
    let punctuality: ResultMetadata.Punctuality?
    var position: IDOSServicePositionRequest?
    var suppressesPrimaryAction: Binding<Bool>?

    var body: some View {
        if showsLiveDelays, let punctuality, let text = punctuality.compactDelay {
            ServicePositionLink(position: position, suppressesPrimaryAction: suppressesPrimaryAction) {
                Text(verbatim: text)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(punctuality.tint(for: colorScheme))
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel(Text(verbatim: punctuality.text))
            }
            .help(Text(verbatim: punctuality.text))
        }
    }
}

/// Shows the full punctuality wording in a tinted badge, including history when requested by a detail header.
struct DelayBadge: View {
    @Environment(\.showsLiveDelays) private var showsLiveDelays
    @Environment(\.colorScheme) private var colorScheme
    let punctuality: ResultMetadata.Punctuality?
    let showsSymbolsAsText: Bool
    var includesHistory = false
    var position: IDOSServicePositionRequest?
    var suppressesPrimaryAction: Binding<Bool>?

    var body: some View {
        if showsLiveDelays, let punctuality, punctuality.isCurrentOrForecast || (includesHistory && punctuality.isHistorical) {
            let color = punctuality.tint(for: colorScheme)
            ServicePositionLink(
                position: position,
                suppressesPrimaryAction: suppressesPrimaryAction,
                showsHistory: punctuality.isHistorical
            ) {
                HStack(spacing: 4) {
                    if !showsSymbolsAsText {
                        Image(systemName: punctuality.isHistorical ? "clock.arrow.circlepath" : "clock")
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: punctuality.text)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }
}

/// Shows observed punctuality as a compact history symbol beside the service name.
struct DelayHistoryIndicator: View {
    @Environment(\.showsLiveDelays) private var showsLiveDelays
    @Environment(\.colorScheme) private var colorScheme
    let punctuality: ResultMetadata.Punctuality?
    let showsSymbolsAsText: Bool
    var position: IDOSServicePositionRequest?
    var suppressesPrimaryAction: Binding<Bool>?

    var body: some View {
        if showsLiveDelays, let punctuality, punctuality.isHistorical {
            ServicePositionLink(position: position, suppressesPrimaryAction: suppressesPrimaryAction, showsHistory: true) {
                Group {
                    if showsSymbolsAsText {
                        Text(verbatim: punctuality.text)
                            .font(.caption)
                    } else {
                        Image(systemName: "clock.arrow.circlepath")
                            .accessibilityLabel(Text(verbatim: punctuality.text))
                    }
                }
                .foregroundStyle(punctuality.tint(for: colorScheme))
                .fixedSize(horizontal: true, vertical: false)
            }
            .help(Text(verbatim: punctuality.text))
        }
    }
}

/// Keeps the scheduled time beside a compact estimate based on the service's reported offset.
struct ScheduledResultTime: View {
    @Environment(\.showsLiveDelays) private var showsLiveDelays
    @Environment(\.colorScheme) private var colorScheme
    let scheduled: String
    let punctuality: ResultMetadata.Punctuality?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: scheduled)
            if showsLiveDelays, let punctuality, let adjusted = punctuality.adjustedTime(scheduled) {
                let description = AppLocalization.string("Estimated time %@", adjusted)
                Text(verbatim: adjusted)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(punctuality.tint(for: colorScheme))
                    .help(description)
                    .accessibilityLabel(description)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Keeps result metadata compact while distinguishing current status from other punctuality messages.
enum ResultMetadata {
    /// Keeps the source value short on the route while retaining its complete localized meaning.
    struct CompactItem: Equatable {
        let text: String
        let helpText: String
    }

    struct Punctuality: Equatable {
        enum Status: Equatable {
            case offset(minutes: Int)
            case onTime
            case forecast
            case historical(isDelayed: Bool)
            case other
        }

        let text: String
        let status: Status

        var itemDetail: String? { status == .other ? text : nil }
        var isHistorical: Bool {
            if case .historical = status { return true }
            return false
        }
        var isCurrentOrForecast: Bool { status != .other && !isHistorical }

        var compactDelay: String? {
            guard case .offset(let minutes) = status else { return nil }
            let sign = minutes < 0 ? "−" : "+"
            return "\(sign)\(minutes.magnitude) m"
        }

        func adjustedTime(_ scheduled: String) -> String? {
            guard case .offset(let minutes) = status, minutes != 0,
                  let time = TransitRequestFormatting.serviceTime(from: scheduled)
            else { return nil }
            let minutesPerDay = 24 * 60
            let shifted = time.hour * 60 + time.minute + minutes % minutesPerDay
            let wrapped = (shifted + minutesPerDay) % minutesPerDay
            return String(format: "%02d:%02d", wrapped / 60, wrapped % 60)
        }

        func tint(for colorScheme: ColorScheme) -> Color {
            switch status {
            case .offset(let minutes) where minutes > 30:
                return colorScheme == .dark ? .red : Color(red: 0.65, green: 0.12, blue: 0.14)
            case .offset(let minutes) where minutes > 15:
                return colorScheme == .dark ? .orange : Color(red: 0.52, green: 0.27, blue: 0.02)
            case .offset(let minutes) where minutes > 5:
                fallthrough
            case .historical(isDelayed: true):
                return colorScheme == .dark ? .yellow : Color(red: 0.43, green: 0.33, blue: 0)
            case .offset, .onTime, .historical(isDelayed: false):
                return colorScheme == .dark ? .green : Color(red: 0.12, green: 0.38, blue: 0.20)
            case .forecast, .other:
                return .secondary
            }
        }
    }

    private static let currentDelayExpressions = [
        #"^Current\s+delay\s+of\s+([+−-]?)([0-9]+)\s+(?:minutes?|min)$"#,
        #"^Aktuální\s+zpoždění\s+([+−-]?)([0-9]+)\s+min(?:ut[ay]?)?$"#,
    ].compactMap {
        try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
    }

    static func joined(_ values: String?...) -> String? {
        joined(values)
    }

    /// Returns joined metadata only when the user has enabled item details for the application.
    static func visible(showsDetails: Bool, _ values: String?...) -> String? {
        guard showsDetails else { return nil }
        return joined(values)
    }

    /// Shows compact stop facts only while item details are enabled and symbols remain compact.
    static func compactStopValues(
        showsDetails: Bool,
        showsSymbolsAsText: Bool,
        _ values: [CompactItem]
    ) -> [CompactItem] {
        guard showsDetails, !showsSymbolsAsText else { return [] }
        return values
    }

    private static func joined(_ values: [String?]) -> String? {
        let content = values
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        return content.isEmpty ? nil : content
    }

    static func station(
        tariffZone: String?,
        platform: String?,
        track: String? = nil,
        platformTrack: String? = nil
    ) -> String? {
        let position: String?
        if let platformTrack {
            position = platformTrackDescription(platformTrack)
        } else if let platform, let track {
            position = platformAndTrackDescription(platform: platform, track: track)
        } else {
            position = joined(
                platform.map { AppLocalization.string("Platform %@", $0) },
                track.map { AppLocalization.string("Track %@", $0) }
            )
        }
        return joined(
            tariffZone.map { AppLocalization.string("Zone %@", $0) },
            position
        )
    }

    /// Places fare zones and a complete-route platform or track beside the stop title in symbol mode.
    static func compactStation(
        tariffZone: String?,
        platform: String?,
        track: String? = nil,
        platformTrack: String? = nil,
        bundle: Bundle = .main
    ) -> [CompactItem] {
        [
            compactZone(tariffZone, bundle: bundle),
            compactPosition(
                platform: platform,
                track: track,
                platformTrack: platformTrack,
                platformLocalizationKey: "Platform %@",
                bundle: bundle
            ),
        ].compactMap(\.self)
    }

    /// Uses the timetable's neutral platform-or-stand wording for its compact stop position.
    static func compactStationTimetable(
        tariffZone: String?,
        platform: String?,
        bundle: Bundle = .main
    ) -> [CompactItem] {
        [
            compactZone(tariffZone, bundle: bundle),
            cleaned(platform).map {
                CompactItem(
                    text: $0,
                    helpText: localized(
                        "Station timetable platform %@",
                        $0,
                        bundle: bundle
                    )
                )
            },
        ].compactMap(\.self)
    }

    /// Keeps the departure platform beside a connection service while its localized meaning remains available.
    static func compactConnectionPlatform(
        _ leg: TransitConnectionLeg,
        bundle: Bundle = .main
    ) -> CompactItem? {
        guard let platform = cleaned(leg.fromPlatform) else { return nil }
        if leg.transportMode == .train,
           let components = platformTrackComponents(platform)
        {
            return CompactItem(
                text: "\(components.platform)/\(components.track)",
                helpText: platformAndTrackDescription(
                    platform: components.platform,
                    track: components.track,
                    separator: ", ",
                    bundle: bundle
                )
            )
        }
        return CompactItem(
            text: platform,
            helpText: localized("Platform %@", platform, bundle: bundle)
        )
    }

    /// Matches IDOS connection results by keeping optional carrier and punctuality details together.
    static func connectionLeg(
        _ leg: TransitConnectionLeg,
        punctuality: Punctuality?,
        showsDetails: Bool
    ) -> String? {
        visible(
            showsDetails: showsDetails,
            leg.carrier,
            punctuality?.itemDetail
        )
    }

    /// Expands IDOS's compact railway `platform/track` value into an unambiguous localized phrase.
    static func platformTrackDescription(
        _ value: String,
        bundle: Bundle = .main
    ) -> String {
        guard let components = platformTrackComponents(value) else {
            return localized("platform/track %@", value, bundle: bundle)
        }
        return platformAndTrackDescription(
            platform: components.platform,
            track: components.track,
            bundle: bundle
        )
    }

    private static func platformAndTrackDescription(
        platform: String,
        track: String,
        separator: String = " ",
        bundle: Bundle = .main
    ) -> String {
        return [
            localized("Platform %@", platform, bundle: bundle),
            localized("track %@", track, bundle: bundle),
        ].joined(separator: separator)
    }

    private static func compactZone(
        _ value: String?,
        bundle: Bundle
    ) -> CompactItem? {
        guard let value = cleaned(value) else { return nil }
        let zones = value
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !zones.isEmpty else { return nil }

        let text = zones.joined(separator: ",")
        if zones.count == 1 {
            return CompactItem(
                text: text,
                helpText: localized("Zone %@", zones[0], bundle: bundle)
            )
        }

        let formatter = ListFormatter()
        formatter.locale = AppLocalization.locale(for: bundle)
        let list = formatter.string(from: zones) ?? zones.joined(separator: ", ")
        return CompactItem(
            text: text,
            helpText: localized("Zones %@", list, bundle: bundle)
        )
    }

    private static func compactPosition(
        platform: String?,
        track: String?,
        platformTrack: String?,
        platformLocalizationKey: String,
        bundle: Bundle
    ) -> CompactItem? {
        if let platformTrack = cleaned(platformTrack) {
            guard let components = platformTrackComponents(platformTrack) else {
                return CompactItem(
                    text: platformTrack,
                    helpText: localized("platform/track %@", platformTrack, bundle: bundle)
                )
            }
            return CompactItem(
                text: "\(components.platform)/\(components.track)",
                helpText: platformAndTrackDescription(
                    platform: components.platform,
                    track: components.track,
                    separator: ", ",
                    bundle: bundle
                )
            )
        }

        let platform = cleaned(platform)
        let track = cleaned(track)
        if let platform, let track {
            return CompactItem(
                text: "\(platform)/\(track)",
                helpText: platformAndTrackDescription(
                    platform: platform,
                    track: track,
                    separator: ", ",
                    bundle: bundle
                )
            )
        }
        if let platform {
            return CompactItem(
                text: platform,
                helpText: localized(platformLocalizationKey, platform, bundle: bundle)
            )
        }
        if let track {
            return CompactItem(
                text: track,
                helpText: localized("Track %@", track, bundle: bundle)
            )
        }
        return nil
    }

    private static func cleaned(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty
        else { return nil }
        return value
    }

    private static func localized(
        _ key: String,
        _ value: String,
        bundle: Bundle
    ) -> String {
        let format = bundle.localizedString(forKey: key, value: key, table: nil)
        return String(
            format: format,
            locale: AppLocalization.locale(for: bundle),
            arguments: [value]
        )
    }

    private static func platformTrackComponents(
        _ value: String
    ) -> (platform: String, track: String)? {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }

        let platform = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let track = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !platform.isEmpty, !track.isEmpty else { return nil }
        return (platform, track)
    }

    /// Localizes known Czech or English IDOS punctuality states and live minute counts while
    /// preserving other messages.
    static func punctuality(_ value: String?, bundle: Bundle = .main) -> Punctuality? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }

        if let minutes = currentDelayMinutes(from: value) {
            let key = minutes < 0 ? "Currently %lld minutes early" : "Current delay of %lld minutes"
            return Punctuality(
                text: AppLocalization.plural(key, count: abs(minutes), bundle: bundle),
                status: minutes == 0 ? .onTime : .offset(minutes: minutes)
            )
        }

        let knownStates: [(key: String, czech: String, status: Punctuality.Status)] = [
            ("Currently no delay", "Aktuálně bez zpoždění", .onTime),
            ("Delay is not expected", "Zpoždění se neočekává", .forecast),
            ("Delay is not expected", "Nepředpokládá se zpoždění", .forecast),
            ("Departure tends to be on time", "Odjezd bývá včas", .historical(isDelayed: false)),
            ("Arrival tends to be on time", "Příjezd bývá včas", .historical(isDelayed: false)),
            ("Departure tends to be delayed", "Odjezd bývá zpožděn", .historical(isDelayed: true)),
            ("Arrival tends to be delayed", "Příjezd bývá zpožděn", .historical(isDelayed: true)),
        ]
        if let state = knownStates.first(where: { state in
            [state.key, state.czech].contains {
                value.compare($0, options: .caseInsensitive) == .orderedSame
            }
        }) {
            return Punctuality(
                text: bundle.localizedString(forKey: state.key, value: state.key, table: nil),
                status: state.status
            )
        }
        return Punctuality(text: value, status: .other)
    }

    /// Reads the equivalent English and Czech live-delay sentences emitted by IDOS.
    private static func currentDelayMinutes(from value: String) -> Int? {
        let fullRange = NSRange(value.startIndex..<value.endIndex, in: value)

        for expression in currentDelayExpressions {
            guard let match = expression.firstMatch(in: value, range: fullRange),
               match.range == fullRange,
               let signRange = Range(match.range(at: 1), in: value),
               let numberRange = Range(match.range(at: 2), in: value),
               let minutes = Int(value[numberRange])
            else {
                continue
            }
            let sign = value[signRange]
            return sign == "−" || sign == "-" ? -minutes : minutes
        }
        return nil
    }
}

/// Preserves note text while turning system-recognized web addresses and telephone numbers into links.
struct NoteText: View {
    let value: String

    init(_ value: String) {
        self.value = value
    }

    var body: some View {
        Text(Self.linkedContent(AppDatePresentation.providerLabel(IDOSText.notice(value), inProse: true)))
    }

    /// Keeps detected telephone numbers live while applying the provider's explicit links in source order.
    static func linkedContent(_ information: [TransitConnectionInformation]) -> AttributedString {
        var result = AttributedString()
        for (index, item) in information.enumerated() {
            if index > 0 { result += AttributedString("\n") }
            let displayedText = AppDatePresentation.providerLabel(IDOSText.notice(item.text), inProse: true)
            var row = linkedContent(displayedText)
            var searchStart = displayedText.startIndex
            for link in item.links {
                guard let range = displayedText.range(of: AppDatePresentation.providerLabel(IDOSText.notice(link.label), inProse: true), range: searchStart..<displayedText.endIndex),
                      let attributedRange = Range(range, in: row)
                else { continue }
                row[attributedRange].link = link.url
                searchStart = range.upperBound
            }
            result += row
        }
        return result
    }

    /// Builds testable attributed content without interpreting timetable dates as phone numbers.
    static func linkedContent(_ value: String) -> AttributedString {
        guard let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.link.rawValue
                | NSTextCheckingResult.CheckingType.phoneNumber.rawValue
        ) else {
            return AttributedString(value)
        }

        let matches = detector.matches(
            in: value,
            range: NSRange(value.startIndex..., in: value)
        )
        guard !matches.isEmpty else { return AttributedString(value) }

        var result = AttributedString()
        var currentIndex = value.startIndex
        for match in matches {
            let destination = match.url ?? match.phoneNumber.flatMap(telephoneURL)
            guard let destination,
                  let range = Range(match.range, in: value),
                  range.lowerBound >= currentIndex
            else {
                continue
            }

            let matchedText = value[range]
            // The detector excludes the final period in the Slovak abbreviation for a state border.
            guard matchedText.lowercased() != "št.hr" else { continue }

            result += AttributedString(value[currentIndex..<range.lowerBound])
            var linkedText = AttributedString(matchedText)
            linkedText.link = destination
            result += linkedText
            currentIndex = range.upperBound
        }
        result += AttributedString(value[currentIndex...])
        return result
    }

    private static func telephoneURL(for phoneNumber: String) -> URL? {
        let normalized = phoneNumber.enumerated().compactMap { index, character -> Character? in
            if character.isNumber || (character == "+" && index == 0) {
                return character
            }
            return nil
        }
        guard !normalized.isEmpty else { return nil }
        return URL(string: "tel:\(String(normalized))")
    }
}

extension Color {
    /// Preserves an IDOS line color when it uses the HTML `#RRGGBB` representation.
    init?(idosHTMLColor value: String?) {
        guard let value else {
            return nil
        }
        let hex = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard hex.hasPrefix("#"), hex.count == 7,
              let rgb = UInt64(hex.dropFirst(), radix: 16)
        else {
            return nil
        }

        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
