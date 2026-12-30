import Foundation

/// Translates recognized IDOS wording only at display time. Timetable rules, links and symbols
/// are always resolved against the original provider data.
enum IDOSText {
    private static let labels: [String: String] = {
        let keys = [
            "wheelchair accessible stop",
            "first-class seating also available",
            "carriage with Wi-Fi",
            "carriage with 230 V power outlets",
            "oversized luggage accepted subject to available space",
            "carriage of registered luggage (until full capacity)",
            "wheelchair-accessible carriage, advance booking required",
            "low-floor wheelchair-accessible carriage or carriage with a lift, advance booking recommended",
            "seat reservations available in designated carriages",
            "refreshments available from a trolley or vending machine",
            "carriage or compartments reserved for passengers with children under 10",
            "compartment for women travelling alone",
            "oversized luggage accepted, reservations required for bicycle and passenger (bicycle only on some trains)",
            "oversized luggage accepted, reservations available for bicycle and passenger (bicycle only on some trains)",
            "train does not wait for connecting services",
            "train operated at the carrier’s commercial risk or under a tender contract",
            "request stop",
            "transfer to the train",
            "transfer to the underground",
            "this stop is partially barrier-free",
            "all connections have low-floor service",
            "runs on X",
            "wheelchair accessible station",
            "wheelchair accessible service",
            "coach suitable for carriage of people on wheelchairs",
            "low-floor service",
            "railway station",
            "Board using the front door",
            "Information from station:",
            "Scheduled departure:",
            "Scheduled arrival:",
            "Actual departure:",
            "Actual arrival:",
            "Current delay:",
            "Alternate bus service",
            "Traffic restrictions",
        ]
        let czech = Bundle.main.url(forResource: "cs", withExtension: "lproj").flatMap(Bundle.init(url:))
        var labels = [
            "transfer to the undeground": "transfer to the underground",
            "transfer to train": "transfer to the train",
            "zastávka na znamení": "request stop",
            "stops on signal": "request stop",
            "replacement bus service": "Alternate bus service",
            "náhradní autobusová doprava": "Alternate bus service",
            "train also consists of 1st class coaches": "first-class seating also available",
            "carriage with a wireless internet connection": "carriage with Wi-Fi",
        ]
        for key in keys {
            labels[key.lowercased()] = key
            if let value = czech?.localizedString(forKey: key, value: nil, table: nil) {
                labels[value.lowercased()] = key
            }
        }
        return labels
    }()

    static func label(_ value: String, bundle: Bundle = .main) -> String {
        guard let key = labels[value.lowercased()] else { return value }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }

    /// Retain the legend symbol, stop names, network names and route limits of a notice.
    static func notice(_ value: String, bundle: Bundle = .main) -> String {
        if let separator = value.range(of: ": "), separator.lowerBound == value.index(after: value.startIndex) {
            return value[..<separator.upperBound] + body(String(value[separator.upperBound...]), bundle: bundle)
        }
        return body(value, bundle: bundle)
    }

    private static func body(_ value: String, bundle: Bundle) -> String {
        let english = AppLocalization.locale(for: bundle).language.languageCode?.identifier == "en"
        let terminal = english ? "jede jen do zastávky " : "runs only to stop "
        if value.hasPrefix(terminal) {
            return AppLocalization.string("runs only to stop %@", String(value.dropFirst(terminal.count)), bundle: bundle)
        }
        let validity = english ? "platí od " : "valid from "
        if value.hasPrefix(validity) {
            let dates = String(value.dropFirst(validity.count)).components(separatedBy: english ? " do " : " to ")
            if dates.allSatisfy({ $0.wholeMatch(of: #/\d{1,2}\.\d{1,2}\.\d{4}/#) != nil }) {
                if dates.count == 1 { return AppLocalization.string("valid from %@", dates[0], bundle: bundle) }
                if dates.count == 2 { return AppLocalization.string("valid from %@ to %@", dates[0], dates[1], bundle: bundle) }
            }
        }
        let line = english ? "linka " : "line "
        if value.hasPrefix(line), value.dropFirst(line.count).wholeMatch(of: #/[A-Za-z]*[0-9]+[A-Za-z]*(?: [(\[].*)?/#) != nil {
            return AppLocalization.string("line %@", String(value.dropFirst(line.count)), bundle: bundle)
        }
        let border = english ? "pohraniční přechodový bod " : "border crossing point "
        if value.hasPrefix(border) {
            return AppLocalization.string("border crossing point %@", String(value.dropFirst(border.count)), bundle: bundle)
        }
        let tickets = english ? "platí také jízdní doklady " : "also accepts tickets for "
        if value.hasPrefix(tickets) {
            let details = value.dropFirst(tickets.count)
            let end = details.firstIndex(of: "(") ?? details.endIndex
            let networks = details[..<end].replacingOccurrences(of: english ? " a " : " and ", with: english ? " and " : " a ")
            return AppLocalization.string("also accepts tickets for %@", networks + details[end...], bundle: bundle)
        }
        return label(value, bundle: bundle)
    }

    static func duration(_ value: String, bundle: Bundle = .main) -> String {
        guard AppLocalization.locale(for: bundle).language.languageCode?.identifier == "en" else { return value }
        return value.replacingOccurrences(of: #"(?<=\d)\s*hod(?:ina|iny|in)?\b\.?"#, with: " h", options: .regularExpression)
    }
}
