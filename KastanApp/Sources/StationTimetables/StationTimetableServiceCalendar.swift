import AppKit
import Kastan
import SwiftUI

/// Presents one dated or recurring provider condition within the validity of its current timetable.
struct StationTimetableServiceCalendar: Equatable {
    struct Rule: Equatable {
        enum Subject: Equatable {
            case serviceOperation
            case noteApplicability
        }

        enum Recurrence: Equatable {
            case none
            case everyDay
            case workingDays
            case selectedDays(
                weekdays: Set<Int>,
                includesSundaysAndPublicHolidays: Bool
            )
        }

        /// Keeps a dated exclusion either unconditional or limited to IDOS's operating-day notation.
        enum NonRunningCondition: Equatable {
            case dates(ClosedRange<Date>)
            case selectedDays(
                weekdays: Set<Int>,
                includesSundaysAndPublicHolidays: Bool,
                within: ClosedRange<Date>
            )

            var range: ClosedRange<Date> {
                switch self {
                case let .dates(range), let .selectedDays(_, _, within: range):
                    return range
                }
            }
        }

        let subject: Subject
        let recurrence: Recurrence
        let operatingRange: ClosedRange<Date>
        let hasExplicitOperatingRange: Bool
        let additionalRunningRanges: [ClosedRange<Date>]
        let nonRunningConditions: [NonRunningCondition]
        let noteApplicabilityRange: NSRange?

        /// Exposes unconditional exclusions separately for concise calendar diagnostics and tests.
        var nonRunningRanges: [ClosedRange<Date>] {
            nonRunningConditions.compactMap { condition in
                guard case let .dates(range) = condition else { return nil }
                return range
            }
        }
    }

    enum DayStatus: Equatable {
        case runs
        case doesNotRun
        case informationUnavailable
        case outsideTimetableValidity
    }

    let note: String
    /// Calendar used for every civil-day comparison and rendered month in this provider result.
    let calendar: Calendar
    let validityStart: Date
    let validityEnd: Date
    let listedDates: [Date]
    let recognizedDateRanges: [ClosedRange<Date>]
    let rule: Rule
    /// Uses exact provider states only for service operation; note applicability remains tied to its own wording.
    let dateLimits: TransitServiceDateLimits?

    /// Builds a calendar when IDOS supplied a complete validity interval and a dated or recurring condition.
    init?(note: String, allNotes: [String], timeZone: TimeZone = .current) {
        let calendar = Self.serviceCalendar(timeZone: timeZone)
        guard let validity = Self.validity(in: allNotes, calendar: calendar) else { return nil }
        self.init(
            note: note,
            validityStart: validity.start,
            validityEnd: validity.end,
            timeZone: timeZone
        )
    }

    /// Builds a calendar from validity loaded separately from an IDOS connection timetable.
    init?(
        note: String,
        validityStart: Date,
        validityEnd: Date,
        dateLimits: TransitServiceDateLimits? = nil,
        timeZone: TimeZone = .current
    ) {
        let calendar = Self.serviceCalendar(timeZone: dateLimits?.timeZone ?? timeZone)
        let validityStart = calendar.startOfDay(for: validityStart)
        let validityEnd = calendar.startOfDay(for: validityEnd)
        guard validityStart <= validityEnd,
              let parsedRule = Self.parsedRule(
                  in: note,
                  validityStart: validityStart,
                  validityEnd: validityEnd,
                  calendar: calendar
              )
        else { return nil }

        self.note = note
        self.calendar = calendar
        self.validityStart = validityStart
        self.validityEnd = validityEnd
        listedDates = parsedRule.listedDates
        recognizedDateRanges = parsedRule.recognizedDateRanges
        rule = parsedRule.rule
        self.dateLimits = parsedRule.rule.subject == .serviceOperation ? dateLimits : nil
    }

    /// Builds an exact service-operation calendar from structured provider metadata without parsing its prose.
    init?(
        exactServiceOperationNote note: String,
        validityStart: Date? = nil,
        validityEnd: Date? = nil,
        dateLimits: TransitServiceDateLimits,
        timeZone: TimeZone = .current
    ) {
        let calendar = Self.serviceCalendar(timeZone: dateLimits.timeZone ?? timeZone)
        guard let validityStart = validityStart ?? dateLimits.firstDate,
              let validityEnd = validityEnd ?? dateLimits.lastDate
        else { return nil }
        let normalizedStart = calendar.startOfDay(for: validityStart)
        let normalizedEnd = calendar.startOfDay(for: validityEnd)
        guard normalizedStart <= normalizedEnd else { return nil }

        self.note = note
        self.calendar = calendar
        self.validityStart = normalizedStart
        self.validityEnd = normalizedEnd
        listedDates = []
        recognizedDateRanges = []
        rule = Rule(
            subject: .serviceOperation,
            recurrence: .everyDay,
            operatingRange: normalizedStart...normalizedEnd,
            hasExplicitOperatingRange: false,
            additionalRunningRanges: [],
            nonRunningConditions: [],
            noteApplicabilityRange: nil
        )
        self.dateLimits = dateLimits
    }

    /// Distinguishes running, non-running, unavailable, and out-of-validity service dates.
    func status(on date: Date) -> DayStatus {
        let day = calendar.startOfDay(for: date)
        if let dateLimits {
            switch dateLimits.status(on: day) {
            case .some(.runs):
                return .runs
            case .some(.doesNotRun):
                return .doesNotRun
            case .some(.informationUnavailable):
                return .informationUnavailable
            case .none:
                guard day >= validityStart, day <= validityEnd else {
                    return .outsideTimetableValidity
                }
                return .informationUnavailable
            }
        }
        guard day >= validityStart, day <= validityEnd else {
            return .outsideTimetableValidity
        }

        if rule.nonRunningConditions.contains(where: { condition in
            switch condition {
            case let .dates(range):
                return range.contains(day)
            case let .selectedDays(weekdays, includesSundaysAndPublicHolidays, within: range):
                return range.contains(day) && Self.matchesOperatingDay(
                    day,
                    weekdays: weekdays,
                    includesSundaysAndPublicHolidays: includesSundaysAndPublicHolidays,
                    calendar: calendar
                )
            }
        }) {
            return .doesNotRun
        }
        if rule.additionalRunningRanges.contains(where: { $0.contains(day) }) {
            return .runs
        }
        guard rule.operatingRange.contains(day) else {
            return .doesNotRun
        }

        switch rule.recurrence {
        case .none:
            return .doesNotRun
        case .everyDay:
            return .runs
        case .workingDays:
            return Self.isCzechWorkingDay(day, calendar: calendar) ? .runs : .doesNotRun
        case let .selectedDays(weekdays, includesSundaysAndPublicHolidays):
            return Self.matchesOperatingDay(
                day,
                weekdays: weekdays,
                includesSundaysAndPublicHolidays: includesSundaysAndPublicHolidays,
                calendar: calendar
            )
                ? .runs
                : .doesNotRun
        }
    }

    /// Selects the current civil month when it is visible, or the nearest validity boundary otherwise.
    func initialVisibleMonth(on date: Date) -> Date {
        guard let requestedMonth = calendar.date(
            from: calendar.dateComponents([.year, .month], from: date)
        ), let firstMonth = calendar.date(
            from: calendar.dateComponents([.year, .month], from: calendarStart)
        ), let lastMonth = calendar.date(
            from: calendar.dateComponents([.year, .month], from: calendarEnd)
        ) else {
            return calendarStart
        }

        return min(max(requestedMonth, firstMonth), lastMonth)
    }

    /// Exact responses can cover fewer months than the complete timetable validity interval.
    var calendarStart: Date {
        dateLimits?.firstDate ?? validityStart
    }

    var calendarEnd: Date {
        dateLimits?.lastDate ?? validityEnd
    }

    var usesExactOperatingDays: Bool {
        dateLimits != nil
    }

    /// Builds a Gregorian calendar in the provider's explicit civil service-day zone.
    static func serviceCalendar(timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        return calendar
    }

    /// Retains the original call shape for callers that intentionally use the device's civil calendar.
    static var serviceCalendar: Calendar {
        serviceCalendar(timeZone: .current)
    }

    private struct ServiceDateToken {
        let range: NSRange
        let day: Int
        let month: Int
        let year: Int?
    }

    /// Keeps parsed IDOS operating days together with the exact source text that should open a note calendar.
    private struct OperatingDayCondition {
        let weekdays: Set<Int>
        let includesSundaysAndPublicHolidays: Bool
        let sourceRange: NSRange
    }

    /// Retains an interpreted date range's source position so a following weekday clause can scope it.
    private struct InterpretedDateRange {
        let range: ClosedRange<Date>
        let sourceRange: NSRange
    }

    /// Keeps both effective dates and the individual dates or ranges recognized in the IDOS note.
    private struct DateInterpretation {
        let dates: [Date]
        let datedRanges: [InterpretedDateRange]

        var ranges: [ClosedRange<Date>] {
            datedRanges.map(\.range)
        }
    }

    /// Carries the composed operating rule together with the dates represented by the source note.
    private struct ParsedRule {
        let rule: Rule
        let listedDates: [Date]
        let recognizedDateRanges: [ClosedRange<Date>]
    }

    /// Describes a one-sided service range whose other boundary is the timetable validity interval.
    private enum ValidityRelativeRange {
        case fromValidityStart
        case throughValidityEnd
    }

    /// Fixed Czech holidays encoded as month × 100 + day for efficient calendar-cell evaluation.
    private static let fixedCzechHolidayCodes: Set<Int> = [
        101,
        501, 508,
        705, 706,
        928,
        1028,
        1117,
        1224, 1225, 1226,
    ]

    private static func validity(
        in notes: [String],
        calendar: Calendar
    ) -> (start: Date, end: Date)? {
        for note in notes {
            let normalized = note
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "cs_CZ"))
                .lowercased()
            guard normalized.contains("plati od") || normalized.contains("valid from") else {
                continue
            }

            let components = captures(
                pattern: #"(\d{1,2})\s*\.\s*(\d{1,2})\s*\.\s*(\d{4})"#,
                in: note
            )
            guard components.count >= 2,
                  let start = numericDate(components[0], calendar: calendar),
                  let end = numericDate(components[1], calendar: calendar),
                  start <= end
            else {
                continue
            }
            return (calendar.startOfDay(for: start), calendar.startOfDay(for: end))
        }

        return nil
    }

    /// Composes the recurring rule, positive exceptions, and negative exceptions found in one IDOS note.
    private static func parsedRule(
        in note: String,
        validityStart: Date,
        validityEnd: Date,
        calendar: Calendar
    ) -> ParsedRule? {
        let normalized = note
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "cs_CZ"))
            .lowercased()

        let positiveRunPattern = #"\bjede\b|(?<!not )\bruns?\b"#
        let negativeRunPattern = #"\bnejede\b|\bdoes\s+not\s+run\b"#
        let hasPositiveRule = normalized.range(of: positiveRunPattern, options: .regularExpression) != nil
        let hasNegativeRule = normalized.range(of: negativeRunPattern, options: .regularExpression) != nil
        let standaloneDayCondition = operatingDayCondition(in: note)
        guard hasPositiveRule || hasNegativeRule || standaloneDayCondition != nil else { return nil }

        let source = note as NSString
        let negativeMatch = try? NSRegularExpression(
            pattern: #"(?i)\bnejede\b|\bdoes\s+not\s+run\b"#
        ).firstMatch(in: note, range: NSRange(location: 0, length: source.length))
        let positiveNote: String
        let negativeNote: String?
        if let negativeMatch {
            positiveNote = source.substring(to: negativeMatch.range.location)
            negativeNote = source.substring(from: negativeMatch.range.location)
        } else {
            positiveNote = note
            negativeNote = nil
        }

        let positiveNormalized = positiveNote
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "cs_CZ"))
            .lowercased()
        let runsThroughBoundaryPattern = #"\bjede\s+do\b|(?<!not )\bruns?\s+(?:until|to)\b"#
        let runsThroughBoundary = positiveNormalized.range(
            of: runsThroughBoundaryPattern,
            options: .regularExpression
        ) != nil
        let workingDayPattern =
            #"\bjede\s+v\s+(?:x\b|pracovnich\s+dnech\b)|(?<!not )\bruns?\s+(?:on\s+)?(?:working\s+days?|weekdays?|workdays?)\b"#
        let positiveDayCondition = operatingDayCondition(in: positiveNote)
        let recurrence: Rule.Recurrence
        if positiveNormalized.range(of: workingDayPattern, options: .regularExpression) != nil {
            recurrence = .workingDays
        } else if let condition = positiveDayCondition {
            recurrence = .selectedDays(
                weekdays: condition.weekdays,
                includesSundaysAndPublicHolidays: condition.includesSundaysAndPublicHolidays
            )
        } else if runsThroughBoundary || !hasPositiveRule {
            recurrence = .everyDay
        } else {
            recurrence = .none
        }

        let positiveInterpretation = dateInterpretation(
            in: positiveNote,
            validityStart: validityStart,
            validityEnd: validityEnd,
            calendar: calendar
        )
        let nonRunningConditions = negativeNote.map { note in
            makeNonRunningConditions(
                from: dateInterpretation(
                    in: note,
                    validityStart: validityStart,
                    validityEnd: validityEnd,
                    calendar: calendar
                ),
                dayConditions: operatingDayConditions(in: note)
            )
        } ?? []

        let operatingRange: ClosedRange<Date>
        let hasExplicitOperatingRange: Bool
        let additionalRunningRanges: [ClosedRange<Date>]
        if runsThroughBoundary,
           let boundaryToken = serviceDateTokens(in: positiveNote).first,
           let boundaryDate = resolvedDates(
               for: boundaryToken,
               validityStart: validityStart,
               validityEnd: validityEnd,
               calendar: calendar
           ).first
        {
            operatingRange = validityStart...boundaryDate
            hasExplicitOperatingRange = true
            additionalRunningRanges = Array(positiveInterpretation.ranges.dropFirst())
        } else {
            operatingRange = validityStart...validityEnd
            hasExplicitOperatingRange = false
            additionalRunningRanges = positiveInterpretation.ranges
        }

        let hasRecurringCondition: Bool
        switch recurrence {
        case .workingDays, .selectedDays:
            hasRecurringCondition = true
        case .everyDay:
            hasRecurringCondition = hasExplicitOperatingRange
        case .none:
            hasRecurringCondition = false
        }
        guard hasRecurringCondition || !additionalRunningRanges.isEmpty || !nonRunningConditions.isEmpty else {
            return nil
        }

        let rule = Rule(
            subject: hasPositiveRule || hasNegativeRule ? .serviceOperation : .noteApplicability,
            recurrence: recurrence,
            operatingRange: operatingRange,
            hasExplicitOperatingRange: hasExplicitOperatingRange,
            additionalRunningRanges: additionalRunningRanges,
            nonRunningConditions: nonRunningConditions,
            noteApplicabilityRange: hasPositiveRule || hasNegativeRule
                ? nil
                : standaloneDayCondition?.sourceRange
        )
        var recognizedDateRanges = additionalRunningRanges + nonRunningConditions.map(\.range)
        if hasExplicitOperatingRange {
            recognizedDateRanges.insert(operatingRange, at: 0)
        }
        let listedDates = Set(recognizedDateRanges.flatMap {
            dates(from: $0.lowerBound, through: $0.upperBound, calendar: calendar)
        }).sorted()
        return ParsedRule(
            rule: rule,
            listedDates: listedDates,
            recognizedDateRanges: recognizedDateRanges
        )
    }

    /// Reads IDOS's Monday-first weekdays and `+` symbol while preserving their source range.
    private static func operatingDayCondition(in note: String) -> OperatingDayCondition? {
        operatingDayConditions(in: note).first
    }

    /// Finds every operating-day clause without consuming the leading number of a date such as `30.VII.`.
    private static func operatingDayConditions(in note: String) -> [OperatingDayCondition] {
        let weekday = #"[1-7](?!\d|\s*\.)"#
        let numberedElement = weekday + #"(?:\s*[-–—]\s*"# + weekday + #")?"#
        let element = #"(?:"# + numberedElement + #"|\+(?!\s*\d))"#
        let pattern = #"\b(?:v|on)\s+("# + element + #"(?:\s*,\s*"# + element + #")*)"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return []
        }
        let source = note as NSString
        return expression.matches(
            in: note,
            range: NSRange(location: 0, length: source.length)
        ).compactMap { match in
            guard match.numberOfRanges >= 2 else { return nil }
            let values = source.substring(with: match.range(at: 1))
            var weekdays = Set<Int>()
            var includesSundaysAndPublicHolidays = false
            let rangeSeparators = CharacterSet(charactersIn: "-–—")
            for element in values.split(separator: ",") {
                let value = element.trimmingCharacters(in: .whitespaces)
                if value == "+" {
                    includesSundaysAndPublicHolidays = true
                    continue
                }
                let bounds = value.components(separatedBy: rangeSeparators).compactMap { value in
                    Int(value.trimmingCharacters(in: .whitespaces))
                }
                switch bounds.count {
                case 1:
                    weekdays.insert(bounds[0])
                case 2 where bounds[0] <= bounds[1]:
                    weekdays.formUnion(bounds[0]...bounds[1])
                default:
                    continue
                }
            }
            guard !weekdays.isEmpty || includesSundaysAndPublicHolidays else { return nil }
            return OperatingDayCondition(
                weekdays: weekdays,
                includesSundaysAndPublicHolidays: includesSundaysAndPublicHolidays,
                sourceRange: match.range
            )
        }
    }

    /// Applies each operating-day clause to the closest dated range before it while preserving all other exclusions.
    private static func makeNonRunningConditions(
        from interpretation: DateInterpretation,
        dayConditions: [OperatingDayCondition]
    ) -> [Rule.NonRunningCondition] {
        var daysByRangeIndex: [Int: OperatingDayCondition] = [:]
        for condition in dayConditions {
            guard let rangeIndex = interpretation.datedRanges.indices.last(where: {
                NSMaxRange(interpretation.datedRanges[$0].sourceRange) <= condition.sourceRange.location
            }) else { continue }
            daysByRangeIndex[rangeIndex] = condition
        }

        return interpretation.datedRanges.enumerated().map { index, datedRange in
            if let days = daysByRangeIndex[index] {
                return .selectedDays(
                    weekdays: days.weekdays,
                    includesSundaysAndPublicHolidays: days.includesSundaysAndPublicHolidays,
                    within: datedRange.range
                )
            }
            return .dates(datedRange.range)
        }
    }

    /// Converts Foundation's Sunday-first weekday number to the Monday-first notation printed by IDOS.
    private static func idosWeekday(for date: Date, calendar: Calendar) -> Int {
        let foundationWeekday = calendar.component(.weekday, from: date)
        return (foundationWeekday + 5) % 7 + 1
    }

    /// Matches numbered weekdays and IDOS's `+` symbol for Sundays and Czech public holidays.
    private static func matchesOperatingDay(
        _ date: Date,
        weekdays: Set<Int>,
        includesSundaysAndPublicHolidays: Bool,
        calendar: Calendar
    ) -> Bool {
        let weekday = idosWeekday(for: date, calendar: calendar)
        if weekdays.contains(weekday) {
            return true
        }
        guard includesSundaysAndPublicHolidays else { return false }
        return weekday == 7 || isCzechPublicHoliday(date, calendar: calendar)
    }

    /// Treats the Czech `X` timetable symbol as Monday through Friday except Czech public holidays.
    private static func isCzechWorkingDay(_ date: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        guard (2...6).contains(weekday) else {
            return false
        }
        return !isCzechPublicHoliday(date, calendar: calendar)
    }

    /// Recognizes the fixed and movable Czech public holidays represented by IDOS's `+` symbol.
    private static func isCzechPublicHoliday(_ date: Date, calendar: Calendar) -> Bool {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year,
              let month = components.month,
              let day = components.day
        else { return false }
        let fixedHolidayCode = month * 100 + day
        if fixedCzechHolidayCodes.contains(fixedHolidayCode) {
            return true
        }
        guard let easterSunday = easterSunday(in: year, calendar: calendar),
              let goodFriday = calendar.date(byAdding: .day, value: -2, to: easterSunday),
              let easterMonday = calendar.date(byAdding: .day, value: 1, to: easterSunday)
        else { return false }

        let civilDate = calendar.startOfDay(for: date)
        return civilDate == goodFriday || civilDate == easterMonday
    }

    /// Calculates Easter Sunday so Good Friday and Easter Monday are recognized as movable public holidays.
    private static func easterSunday(in year: Int, calendar: Calendar) -> Date? {
        guard year >= 1583 else { return nil }
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let value = h + l - 7 * m + 114

        return calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: value / 31,
            day: value % 31 + 1
        )).map(calendar.startOfDay(for:))
    }

    private static func dateInterpretation(
        in note: String,
        validityStart: Date,
        validityEnd: Date,
        calendar: Calendar
    ) -> DateInterpretation {
        let tokens = serviceDateTokens(in: note)
        guard !tokens.isEmpty else { return DateInterpretation(dates: [], datedRanges: []) }

        var dates = Set<Date>()
        var datedRanges: [InterpretedDateRange] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let tokenDates = resolvedDates(
                for: token,
                validityStart: validityStart,
                validityEnd: validityEnd,
                calendar: calendar
            )

            if index + 1 < tokens.count,
               isRangeConnector(between: token, and: tokens[index + 1], in: note),
               let start = tokenDates.first,
               let end = resolvedDates(
                   for: tokens[index + 1],
                   validityStart: validityStart,
                   validityEnd: validityEnd,
                   calendar: calendar
               ).first,
               start <= end
            {
                dates.formUnion(Self.dates(from: start, through: end, calendar: calendar))
                let endToken = tokens[index + 1]
                datedRanges.append(InterpretedDateRange(
                    range: start...end,
                    sourceRange: NSRange(
                        location: token.range.location,
                        length: NSMaxRange(endToken.range) - token.range.location
                    )
                ))
                index += 2
            } else if let relativeRange = validityRelativeRange(before: token, in: note),
                      let boundaryDate = tokenDates.first
            {
                let range = switch relativeRange {
                case .fromValidityStart:
                    validityStart...boundaryDate
                case .throughValidityEnd:
                    boundaryDate...validityEnd
                }
                dates.formUnion(Self.dates(
                    from: range.lowerBound,
                    through: range.upperBound,
                    calendar: calendar
                ))
                datedRanges.append(InterpretedDateRange(
                    range: range,
                    sourceRange: token.range
                ))
                index += 1
            } else {
                dates.formUnion(tokenDates)
                datedRanges.append(contentsOf: tokenDates.map {
                    InterpretedDateRange(range: $0...$0, sourceRange: token.range)
                })
                index += 1
            }
        }

        return DateInterpretation(dates: dates.sorted(), datedRanges: datedRanges)
    }

    /// Recognizes a boundary word immediately before a date not already paired into a closed range.
    private static func validityRelativeRange(
        before token: ServiceDateToken,
        in note: String
    ) -> ValidityRelativeRange? {
        let prefix = (note as NSString).substring(
            with: NSRange(location: 0, length: token.range.location)
        )
        .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "cs_CZ"))
        .lowercased()

        if prefix.range(of: #"\b(?:do|until|to)\s*$"#, options: .regularExpression) != nil {
            return .fromValidityStart
        }
        if prefix.range(of: #"\b(?:od|from)\s*$"#, options: .regularExpression) != nil {
            return .throughValidityEnd
        }
        return nil
    }

    /// Expands an inclusive civil-date interval for display as individual operating states.
    private static func dates(from start: Date, through end: Date, calendar: Calendar) -> [Date] {
        guard start <= end else { return [] }
        var dates: [Date] = []
        var date = start
        while date <= end {
            dates.append(date)
            guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
            date = next
        }
        return dates
    }

    private static func serviceDateTokens(in note: String) -> [ServiceDateToken] {
        let monthPattern = #"XII|XI|IX|VIII|VII|VI|IV|V|X|III|II|I|\d{1,2}"#
        let pattern = #"(?i)(\d{1,2})\s*\.\s*("# + monthPattern + #")\s*\.?\s*(\d{4})?"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let source = note as NSString

        var tokens = expression.matches(
            in: note,
            range: NSRange(location: 0, length: source.length)
        ).compactMap { match -> ServiceDateToken? in
            guard match.numberOfRanges >= 3,
                  let day = Int(source.substring(with: match.range(at: 1))),
                  let month = monthNumber(source.substring(with: match.range(at: 2))),
                  (1...31).contains(day)
            else {
                return nil
            }

            let yearRange = match.range(at: 3)
            let year = yearRange.location == NSNotFound ? nil : Int(source.substring(with: yearRange))
            return ServiceDateToken(range: match.range, day: day, month: month, year: year)
        }

        let abbreviatedRangePattern =
            #"(?i)(\d{1,2})\s*\.\s*(?:až|do|to|-|–|—)\s*\d{1,2}\s*\.\s*("# +
            monthPattern + #")\s*\.?\s*(\d{4})?"#
        if let abbreviatedExpression = try? NSRegularExpression(pattern: abbreviatedRangePattern) {
            let inferredTokens = abbreviatedExpression.matches(
                in: note,
                range: NSRange(location: 0, length: source.length)
            ).compactMap { match -> ServiceDateToken? in
                guard let day = Int(source.substring(with: match.range(at: 1))),
                      let month = monthNumber(source.substring(with: match.range(at: 2))),
                      (1...31).contains(day)
                else {
                    return nil
                }
                let yearRange = match.range(at: 3)
                let year = yearRange.location == NSNotFound ? nil : Int(source.substring(with: yearRange))
                return ServiceDateToken(range: match.range(at: 1), day: day, month: month, year: year)
            }
            tokens.append(contentsOf: inferredTokens)
        }

        // IDOS can omit a shared month from leading dates, for example `18.,19.IX.`.
        let abbreviatedListPattern =
            #"(?i)(\d{1,2})\s*\.(?=\s*,\s*(?:\d{1,2}\s*\.\s*,\s*)*\d{1,2}\s*\.\s*("# +
            monthPattern + #")\s*\.?\s*(\d{4})?)"#
        if let abbreviatedExpression = try? NSRegularExpression(pattern: abbreviatedListPattern) {
            let inferredTokens = abbreviatedExpression.matches(
                in: note,
                range: NSRange(location: 0, length: source.length)
            ).compactMap { match -> ServiceDateToken? in
                guard let day = Int(source.substring(with: match.range(at: 1))),
                      let month = monthNumber(source.substring(with: match.range(at: 2))),
                      (1...31).contains(day)
                else {
                    return nil
                }
                let yearRange = match.range(at: 3)
                let year = yearRange.location == NSNotFound ? nil : Int(source.substring(with: yearRange))
                return ServiceDateToken(range: match.range(at: 1), day: day, month: month, year: year)
            }
            tokens.append(contentsOf: inferredTokens)
        }

        return tokens.sorted { $0.range.location < $1.range.location }
    }

    private static func resolvedDates(
        for token: ServiceDateToken,
        validityStart: Date,
        validityEnd: Date,
        calendar: Calendar
    ) -> [Date] {
        let firstYear = calendar.component(.year, from: validityStart)
        let lastYear = calendar.component(.year, from: validityEnd)
        let years = token.year.map { [$0] } ?? Array(firstYear...lastYear)

        return years.compactMap { year in
            calendar.date(from: DateComponents(
                timeZone: calendar.timeZone,
                year: year,
                month: token.month,
                day: token.day
            )).map(calendar.startOfDay(for:))
        }.filter { $0 >= validityStart && $0 <= validityEnd }
    }

    private static func isRangeConnector(
        between start: ServiceDateToken,
        and end: ServiceDateToken,
        in note: String
    ) -> Bool {
        let source = note as NSString
        let location = NSMaxRange(start.range)
        let length = end.range.location - location
        guard length >= 0 else { return false }
        let connector = source.substring(with: NSRange(location: location, length: length))
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "cs_CZ"))
            .lowercased()
        let symbolicRangePattern = #"(?<!\d)[-–—](?!\d)"#
        return connector.range(of: symbolicRangePattern, options: .regularExpression) != nil ||
            connector.range(of: #"\b(?:az|do|to)\b"#, options: .regularExpression) != nil
    }

    private static func monthNumber(_ value: String) -> Int? {
        if let numeric = Int(value), (1...12).contains(numeric) {
            return numeric
        }
        return [
            "I": 1, "II": 2, "III": 3, "IV": 4, "V": 5, "VI": 6,
            "VII": 7, "VIII": 8, "IX": 9, "X": 10, "XI": 11, "XII": 12,
        ][value.uppercased()]
    }

    private static func numericDate(_ values: [String], calendar: Calendar) -> Date? {
        guard values.count == 3,
              let day = Int(values[0]),
              let month = Int(values[1]),
              let year = Int(values[2])
        else {
            return nil
        }
        return calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day
        ))
    }

    private static func captures(pattern: String, in value: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let source = value as NSString
        return expression.matches(in: value, range: NSRange(location: 0, length: source.length)).map { match in
            (1..<match.numberOfRanges).compactMap { index in
                let range = match.range(at: index)
                return range.location == NSNotFound ? nil : source.substring(with: range)
            }
        }
    }
}

/// Keeps all notes in one selectable text flow while making dated and weekday-scoped conditions interactive.
struct ServiceNotesView: View {
    let notes: [String]
    /// Exact meanings are present only for structured service details; raw timetable and stop notes stay classified.
    let serviceInformation: [TransitServiceInformation]?
    let timetableValidity: TransitTimetableValidity?
    let serviceDateLimits: TransitServiceDateLimits?
    let serviceTimeZone: TimeZone?
    let showsSymbolsAsText: Bool
    /// Prevents dated service details from falling back to prose when exact provider data is absent.
    let requiresExactServiceOperatingDays: Bool
    /// Retains validity information from sibling remark sections when their visible text is split.
    let calendarContext: [String]
    @State private var presentedServiceCalendar: StationTimetableServiceCalendar?
    @State private var presentedInformationText: String?
    @State private var informationRulePopoverAnchor = UnitPoint.topLeading
    @State private var showsRecognizedConditions = false

    /// Keeps neighboring service-information rows visually distinct in the shared selectable text flow.
    static let informationLineSpacing: CGFloat = 8
    private static let countryCodes = Set(Locale.Region.isoRegions.map(\.identifier))

    init(
        notes: [String],
        serviceInformation: [TransitServiceInformation]? = nil,
        timetableValidity: TransitTimetableValidity? = nil,
        serviceDateLimits: TransitServiceDateLimits? = nil,
        serviceTimeZone: TimeZone? = nil,
        showsSymbolsAsText: Bool = SymbolTextPreference.defaultValue,
        requiresExactServiceOperatingDays: Bool = false,
        calendarContext: [String]? = nil
    ) {
        self.notes = notes
        self.serviceInformation = serviceInformation
        self.timetableValidity = timetableValidity
        self.serviceDateLimits = serviceDateLimits
        self.serviceTimeZone = serviceTimeZone
        self.showsSymbolsAsText = showsSymbolsAsText
        self.requiresExactServiceOperatingDays = requiresExactServiceOperatingDays
        self.calendarContext = calendarContext ?? notes
    }

    var body: some View {
        let content = renderedNotes
        Group {
            if let nativeContent = Self.nativeContent(content) {
                ServiceNotesTextView(content: nativeContent)
            } else {
                Text(content.text)
                    .lineSpacing(Self.informationLineSpacing)
            }
        }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.openURL, OpenURLAction { url in
                openServiceNoteLink(url)
            })
            .overlay {
                OptionClickPopoverAnchorOverlay { anchor in
                    informationRulePopoverAnchor = anchor
                }
            }
            .popover(isPresented: calendarIsPresented, arrowEdge: .trailing) {
                if let presentedServiceCalendar {
                    StationTimetableServiceCalendarView(
                        serviceCalendar: presentedServiceCalendar,
                        showsRecognizedConditions: showsRecognizedConditions
                    )
                }
            }
            .popover(
                isPresented: informationIsPresented,
                attachmentAnchor: .point(informationRulePopoverAnchor),
                arrowEdge: .leading
            ) {
                if let presentedInformationText {
                    RuleExplanationPopover(text: presentedInformationText)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
    }

    var linkedContent: AttributedString { renderedNotes.text }

    /// Keeps the selectable text and its paragraph indents separate so copying preserves IDOS wording.
    var renderedNotes: (text: AttributedString, indented: IndexSet) {
        let calendars = notes.indices.map { serviceCalendar(for: notes[$0], at: $0) }
        let rows = notes.indices.map { information(for: notes[$0], at: $0, serviceCalendar: calendars[$0]) }
        var content = AttributedString()
        var indented = IndexSet()
        for group in TransitServiceInformation.groups(in: rows) {
            indented.insert(integersIn: group.dropFirst().indices)
            for index in group.indices {
                let note = IDOSText.notice(notes[index])
                var row = AttributedString(rows[index].symbol)
                row.link = ServiceInformationRuleLink.destination(for: index)
                row += AttributedString(" ")
                if let calendar = calendars[index] {
                    row += ServiceCalendarLink.content(for: calendar, destination: Self.calendarDestination(for: index))
                } else if !showsSymbolsAsText, rows[index].category == .borderCrossing,
                          let flagNote = Self.borderFlagContent(note) {
                    row += flagNote
                } else {
                    row += NoteText.linkedContent(AppDatePresentation.providerLabel(note, inProse: true))
                }
                if index > 0 { content += AttributedString("\n") }
                content += row
            }
        }
        return (content, indented)
    }

    private static func borderFlagContent(_ note: String) -> AttributedString? {
        guard let match = note.firstMatch(of: #/\[([A-Z]{2}(?:\s*/\s*[A-Z]{2})+)\]/#) else { return nil }
        let codes = match.1.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        guard codes.allSatisfy(countryCodes.contains) else { return nil }

        let regionalIndicatorOffset: UInt32 = 0x1F1E6 - 0x41
        var flags = AttributedString()
        for code in codes {
            if !flags.characters.isEmpty {
                flags += AttributedString("\u{00A0}")
            }
            let emoji = String(String.UnicodeScalarView(code.unicodeScalars.compactMap {
                UnicodeScalar($0.value + regionalIndicatorOffset)
            }))
            var flag = AttributedString(emoji)
            flag.appKit.toolTip = code
            flags += flag
        }
        var content = NoteText.linkedContent(note)
        guard let range = Range(match.range, in: content) else { return nil }
        content.replaceSubrange(range, with: flags)
        return content
    }

    /// Bridges flag tooltips and paragraph indents to AppKit in one selectable text flow.
    static func nativeContent(_ content: (text: AttributedString, indented: IndexSet)) -> NSAttributedString? {
        guard !content.indented.isEmpty || content.text.runs.contains(where: { $0.appKit.toolTip != nil }) else {
            return nil
        }
        let text = NSMutableAttributedString(attributedString: NSAttributedString(content.text))
        let range = NSRange(location: 0, length: text.length)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = Self.informationLineSpacing
        text.addAttributes([
            .font: NSFont.preferredFont(forTextStyle: .body),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraphStyle,
        ], range: range)
        text.enumerateAttribute(.link, in: range) { value, linkRange, _ in
            guard let url = value as? URL else { return }
            if let index = ServiceInformationRuleLink.noteIndex(from: url) {
                guard content.indented.contains(index) else { return }
                // Indent the whole paragraph, including lines that wrap in a narrow window.
                let style = NSMutableParagraphStyle()
                style.lineSpacing = Self.informationLineSpacing
                style.firstLineHeadIndent = 20
                style.headIndent = 20
                let paragraph = (text.string as NSString).paragraphRange(for: linkRange)
                text.addAttribute(.paragraphStyle, value: style, range: paragraph)
                return
            }
            text.addAttributes([
                .foregroundColor: NSColor.linkColor,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .cursor: NSCursor.pointingHand,
            ], range: linkRange)
        }
        text.enumerateAttribute(.toolTip, in: range) { value, flagRange, _ in
            guard let code = value as? String else { return }
            text.addAttribute(ServiceNotesNativeTextView.flagCountryCode, value: code, range: flagRange)
        }
        text.removeAttribute(.toolTip, range: range)
        return text
    }

    /// Prefers an exact provider meaning while preserving historical fallback classification for raw notes.
    private func information(
        for note: String,
        at index: Int,
        serviceCalendar: StationTimetableServiceCalendar?
    ) -> TransitServiceInformation {
        if let serviceInformation, serviceInformation.indices.contains(index) {
            return serviceInformation[index]
        }
        return TransitServiceInformation(
            text: note,
            fallbackCategory: serviceCalendar == nil ? .general : .operatingCalendar
        )
    }

    private func serviceCalendar(for note: String, at index: Int) -> StationTimetableServiceCalendar? {
        let timeZone = serviceDateLimits?.timeZone ?? timetableValidity?.timeZone ?? serviceTimeZone ?? .current
        let serviceCalendar: StationTimetableServiceCalendar?
        if serviceInformation?.indices.contains(index) == true,
           serviceInformation?[index].category == .operatingCalendar,
           let serviceDateLimits {
            serviceCalendar = StationTimetableServiceCalendar(
                exactServiceOperationNote: note,
                validityStart: timetableValidity?.validFrom,
                validityEnd: timetableValidity?.validThrough,
                dateLimits: serviceDateLimits,
                timeZone: timeZone
            )
        } else if let timetableValidity {
            serviceCalendar = StationTimetableServiceCalendar(
                note: note,
                validityStart: timetableValidity.validFrom,
                validityEnd: timetableValidity.validThrough,
                dateLimits: serviceDateLimits,
                timeZone: timeZone
            )
        } else {
            serviceCalendar = StationTimetableServiceCalendar(
                note: note,
                allNotes: calendarContext,
                timeZone: timeZone
            )
        }

        guard let serviceCalendar else { return nil }
        if requiresExactServiceOperatingDays,
           serviceCalendar.rule.subject == .serviceOperation,
           !serviceCalendar.usesExactOperatingDays
        {
            return nil
        }
        return serviceCalendar
    }

    static func calendarDestination(for noteIndex: Int) -> URL {
        URL(string: "kastan-note-calendar://note/\(noteIndex)")!
    }

    private func openServiceNoteLink(_ url: URL) -> OpenURLAction.Result {
        guard ServiceInformationRuleLink.matches(url) else {
            return openCalendarLink(url)
        }
        guard let noteIndex = ServiceInformationRuleLink.noteIndex(from: url),
              notes.indices.contains(noteIndex)
        else { return .handled }
        guard ServiceInformationRuleLink.shouldOpen(for: NSEvent.modifierFlags) else {
            return .handled
        }

        let note = notes[noteIndex]
        presentedInformationText = ServiceInformationRulePresentation(information: information(
            for: note,
            at: noteIndex,
            serviceCalendar: serviceCalendar(for: note, at: noteIndex)
        )).explanation()
        return .handled
    }

    private func openCalendarLink(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == "kastan-note-calendar",
              url.host == "note",
              let noteIndex = Int(url.lastPathComponent),
              notes.indices.contains(noteIndex),
              let serviceCalendar = serviceCalendar(for: notes[noteIndex], at: noteIndex)
        else { return .systemAction }

        showsRecognizedConditions = ServiceCalendarOpeningOptions.showsRecognizedConditions(
            for: NSEvent.modifierFlags
        )
        presentedServiceCalendar = serviceCalendar
        return .handled
    }

    private var calendarIsPresented: Binding<Bool> {
        Binding(
            get: { presentedServiceCalendar != nil },
            set: { isPresented in
                if !isPresented {
                    presentedServiceCalendar = nil
                }
            }
        )
    }

    private var informationIsPresented: Binding<Bool> {
        Binding(
            get: { presentedInformationText != nil },
            set: { isPresented in
                if !isPresented {
                    presentedInformationText = nil
                }
            }
        )
    }
}

/// Uses AppKit for notes with flag tooltips or indentation so selection can span the entire text.
private struct ServiceNotesTextView: NSViewRepresentable {
    @Environment(\.openURL) private var openURL
    let content: NSAttributedString

    func makeNSView(context: Context) -> ServiceNotesNativeTextView {
        let view = ServiceNotesNativeTextView(usingTextLayoutManager: false)
        view.drawsBackground = false
        view.isEditable = false
        view.isSelectable = true
        view.displaysLinkToolTips = false
        view.linkTextAttributes = [:]
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: ServiceNotesNativeTextView, context: Context) {
        context.coordinator.openURL = openURL
        if let storage = view.textStorage, !storage.isEqual(to: content) {
            storage.setAttributedString(content)
            view.needsLayout = true
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ServiceNotesNativeTextView, context: Context) -> CGSize? {
        let width = max(1, proposal.width ?? ceil(content.size().width))
        guard width.isFinite else { return nil }
        let bounds = content.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(width: width, height: ceil(bounds.height))
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(openURL: openURL)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var openURL: OpenURLAction

        init(openURL: OpenURLAction) {
            self.openURL = openURL
        }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = link as? URL else { return false }
            openURL(url)
            return true
        }
    }
}

/// Registers each flag's laid-out glyph rectangle as a native tooltip target.
final class ServiceNotesNativeTextView: NSTextView, NSViewToolTipOwner {
    struct FlagRegion: Equatable {
        let rect: NSRect
        let code: String
    }

    static let flagCountryCode = NSAttributedString.Key("Kaštan flag country code")
    private(set) var flagToolTips: [(tag: NSView.ToolTipTag, region: FlagRegion)] = []

    override func layout() {
        super.layout()
        guard let storage = textStorage, let manager = layoutManager, let container = textContainer else { return }
        manager.ensureLayout(for: container)

        var regions: [FlagRegion] = []
        storage.enumerateAttribute(
            Self.flagCountryCode,
            in: NSRange(location: 0, length: storage.length)
        ) { value, range, _ in
            guard let code = value as? String else { return }
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let rect = manager.boundingRect(forGlyphRange: glyphs, in: container)
                .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                .intersection(bounds)
            if !rect.isEmpty {
                regions.append(FlagRegion(rect: rect, code: code))
            }
        }

        guard regions != flagToolTips.map(\.region) else { return }
        for tooltip in flagToolTips {
            removeToolTip(tooltip.tag)
        }
        flagToolTips = regions.map { region in
            (addToolTip(region.rect, owner: self, userData: nil), region)
        }
    }

    func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData: UnsafeMutableRawPointer?
    ) -> String {
        flagToolTips.first { $0.tag == tag }?.region.code ?? ""
    }
}

/// Routes only an intentional Option-click on a service-note emoji to its classifier details.
enum ServiceInformationRuleLink {
    private static let scheme = "kastan-service-information-rule"

    static func destination(for noteIndex: Int) -> URL {
        URL(string: "\(scheme)://note/\(noteIndex)")!
    }

    static func matches(_ url: URL) -> Bool {
        url.scheme == scheme && url.host == "note"
    }

    static func noteIndex(from url: URL) -> Int? {
        guard matches(url) else { return nil }
        return Int(url.lastPathComponent)
    }

    static func shouldOpen(for modifierFlags: NSEvent.ModifierFlags) -> Bool {
        modifierFlags.contains(.option)
    }
}

/// Enables the calendar's interpretation details only for an intentional Option-click.
enum ServiceCalendarOpeningOptions {
    static func showsRecognizedConditions(for modifierFlags: NSEvent.ModifierFlags) -> Bool {
        modifierFlags.contains(.option)
    }
}

/// Links a complete operating rule or only the applicability clause inside the shared selectable text.
enum ServiceCalendarLink {
    static func content(
        for serviceCalendar: StationTimetableServiceCalendar,
        destination: URL
    ) -> AttributedString {
        guard serviceCalendar.rule.subject == .noteApplicability else {
            var result = AttributedString(AppDatePresentation.providerLabel(IDOSText.notice(serviceCalendar.note), inProse: true))
            result.link = destination
            return result
        }
        return noteApplicabilityContent(for: serviceCalendar, destination: destination)
    }

    /// Preserves the prose styling and links only the exact numbered-weekday clause recognized by the parser.
    static func noteApplicabilityContent(
        for serviceCalendar: StationTimetableServiceCalendar,
        destination: URL
    ) -> AttributedString {
        let note = serviceCalendar.note
        guard let sourceRange = serviceCalendar.rule.noteApplicabilityRange,
              let conditionRange = Range(sourceRange, in: note)
        else { return AttributedString(AppDatePresentation.providerLabel(note, inProse: true)) }

        var result = AttributedString(AppDatePresentation.providerLabel(String(note[..<conditionRange.lowerBound]), inProse: true))
        var linkedCondition = AttributedString(note[conditionRange])
        linkedCondition.link = destination
        result += linkedCondition
        result += AttributedString(AppDatePresentation.providerLabel(String(note[conditionRange.upperBound...]), inProse: true))
        return result
    }
}

/// Shows every month in the supplied calendar interval and distinguishes all available service-day states.
private struct StationTimetableServiceCalendarView: View {
    let serviceCalendar: StationTimetableServiceCalendar
    let showsRecognizedConditions: Bool

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(calendarTitle)
                .font(.headline)
            Text(verbatim: IDOSText.notice(serviceCalendar.note))
                .font(.subheadline)
            Text(validityDescription)
                .font(.caption)
                .foregroundStyle(.secondary)

            if showsRecognizedConditions {
                recognizedConditionsView
            }

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        ForEach(monthStarts, id: \.self) { month in
                            monthView(month)
                                .id(month)
                        }
                    }
                }
                .frame(maxHeight: 460)
                .onAppear {
                    proxy.scrollTo(serviceCalendar.initialVisibleMonth(on: Date()), anchor: .top)
                }
            }

            Divider()
            legend
        }
        .padding(18)
        .frame(width: 440)
    }

    private var recognizedConditionsView: some View {
        let title: LocalizedStringKey = serviceCalendar.usesExactOperatingDays
            ? "Data source"
            : "Recognized conditions"
        return GroupBox {
            VStack(alignment: .leading, spacing: 7) {
                if serviceCalendar.usesExactOperatingDays {
                    Label("Exact operating days supplied by the data source", systemImage: "checkmark.seal")
                } else {
                    Label(recognizedRuleDescription, systemImage: "checkmark.circle")
                    if serviceCalendar.rule.hasExplicitOperatingRange {
                        Label(
                            recognizedRangeDescription(serviceCalendar.rule.operatingRange),
                            systemImage: "calendar"
                        )
                    }
                    ForEach(
                        Array(serviceCalendar.rule.additionalRunningRanges.enumerated()),
                        id: \.offset
                    ) { _, range in
                        let description = recognizedRangeDescription(range)
                        if serviceCalendar.rule.recurrence == .none {
                            Label(description, systemImage: "calendar")
                        } else {
                            Label(
                                AppLocalization.string("Additionally runs %@", description),
                                systemImage: "plus.circle"
                            )
                        }
                    }
                    ForEach(
                        Array(serviceCalendar.rule.nonRunningConditions.enumerated()),
                        id: \.offset
                    ) { _, condition in
                        switch condition {
                        case let .dates(range):
                            Label(
                                AppLocalization.string("Does not run %@", recognizedRangeDescription(range)),
                                systemImage: "minus.circle"
                            )
                        case let .selectedDays(weekdays, includesSundaysAndPublicHolidays, within: range):
                            Label(
                                AppLocalization.string(
                                    "Does not run on days %@ within %@",
                                    operatingDayDescription(
                                        weekdays: weekdays,
                                        includesSundaysAndPublicHolidays: includesSundaysAndPublicHolidays
                                    ),
                                    recognizedRangeDescription(range)
                                ),
                                systemImage: "minus.circle"
                            )
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Text(title)
        }
        .font(.caption)
        .textSelection(.enabled)
    }

    private var recognizedRuleDescription: String {
        if serviceCalendar.rule.subject == .noteApplicability,
           case let .selectedDays(weekdays, includesSundaysAndPublicHolidays) = serviceCalendar.rule.recurrence
        {
            let values = operatingDayDescription(
                weekdays: weekdays,
                includesSundaysAndPublicHolidays: includesSundaysAndPublicHolidays
            )
            return AppLocalization.string(
                "Applies on days %@ throughout timetable validity",
                values
            )
        }

        switch serviceCalendar.rule.recurrence {
        case .none:
            return AppLocalization.string("Runs only on the listed dates")
        case .everyDay where serviceCalendar.rule.hasExplicitOperatingRange:
            return AppLocalization.string("Runs every day within the listed date range")
        case .everyDay:
            return AppLocalization.string("Runs throughout timetable validity except the listed dates")
        case .workingDays:
            return AppLocalization.string("Runs on working days except the listed dates")
        case let .selectedDays(weekdays, includesSundaysAndPublicHolidays):
            let values = operatingDayDescription(
                weekdays: weekdays,
                includesSundaysAndPublicHolidays: includesSundaysAndPublicHolidays
            )
            return AppLocalization.string("Runs on days %@ within the listed date range", values)
        }
    }

    /// Preserves IDOS's concise day notation in the optional interpretation details.
    private func operatingDayDescription(
        weekdays: Set<Int>,
        includesSundaysAndPublicHolidays: Bool
    ) -> String {
        var values = weekdays.sorted().map(String.init)
        if includesSundaysAndPublicHolidays {
            values.append("+")
        }
        return values.joined(separator: ", ")
    }

    private var calendarTitle: String {
        AppLocalization.string(
            serviceCalendar.rule.subject == .noteApplicability
                ? "Note calendar"
                : "Service calendar"
        )
    }

    private func recognizedRangeDescription(_ range: ClosedRange<Date>) -> String {
        let start = dateFormatter.string(from: range.lowerBound)
        guard range.lowerBound != range.upperBound else { return start }
        return "\(start) – \(dateFormatter.string(from: range.upperBound))"
    }

    private var legend: some View {
        HStack(spacing: 14) {
            if serviceCalendar.rule.subject == .noteApplicability {
                legendItem("Applies", color: .green)
                legendItem("Does not apply", color: .red)
            } else {
                legendItem("Runs", color: .green)
                legendItem("Does not run", color: .red)
            }
            legendItem(
                serviceCalendar.usesExactOperatingDays
                    ? "Information unavailable"
                    : "Outside timetable validity",
                color: .secondary
            )
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func legendItem(_ label: LocalizedStringKey, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color.opacity(0.8))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(label)
        }
    }

    private func monthView(_ month: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(monthFormatter.string(from: month))
                .font(.subheadline.bold())

            LazyVGrid(columns: columns, spacing: 5) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(.caption2.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
                ForEach(Array(monthCells(for: month).enumerated()), id: \.offset) { _, date in
                    if let date {
                        dayView(date)
                    } else {
                        Color.clear.frame(height: 28)
                    }
                }
            }
        }
    }

    private func dayView(_ date: Date) -> some View {
        let status = serviceCalendar.status(on: date)
        return Text(String(calendar.component(.day, from: date)))
            .font(.caption.monospacedDigit())
            .frame(maxWidth: .infinity, minHeight: 28)
            .foregroundStyle(foregroundColor(for: status))
            .background(backgroundColor(for: status), in: Circle())
            .accessibilityLabel(
                Text(dateFormatter.string(from: date)) + Text(", ") + Text(statusLabel(status))
            )
    }

    private func foregroundColor(for status: StationTimetableServiceCalendar.DayStatus) -> Color {
        switch status {
        case .runs:
            return .green
        case .doesNotRun:
            return .red
        case .informationUnavailable, .outsideTimetableValidity:
            return .secondary
        }
    }

    private func backgroundColor(for status: StationTimetableServiceCalendar.DayStatus) -> Color {
        switch status {
        case .runs:
            return .green.opacity(0.16)
        case .doesNotRun:
            return .red.opacity(0.13)
        case .informationUnavailable:
            return .secondary.opacity(0.1)
        case .outsideTimetableValidity:
            return .clear
        }
    }

    private func statusLabel(_ status: StationTimetableServiceCalendar.DayStatus) -> LocalizedStringKey {
        switch status {
        case .runs:
            return serviceCalendar.rule.subject == .noteApplicability ? "Applies" : "Runs"
        case .doesNotRun:
            return serviceCalendar.rule.subject == .noteApplicability ? "Does not apply" : "Does not run"
        case .informationUnavailable:
            return "Information unavailable"
        case .outsideTimetableValidity:
            return "Outside timetable validity"
        }
    }

    private var validityDescription: String {
        AppLocalization.string(
            "Timetable valid %@ – %@",
            dateFormatter.string(from: serviceCalendar.validityStart),
            dateFormatter.string(from: serviceCalendar.validityEnd)
        )
    }

    private var monthStarts: [Date] {
        guard let firstMonth = calendar.date(
            from: calendar.dateComponents([.year, .month], from: serviceCalendar.calendarStart)
        ), let lastMonth = calendar.date(
            from: calendar.dateComponents([.year, .month], from: serviceCalendar.calendarEnd)
        ) else {
            return []
        }

        var result: [Date] = []
        var month = firstMonth
        while month <= lastMonth {
            result.append(month)
            guard let next = calendar.date(byAdding: .month, value: 1, to: month) else { break }
            month = next
        }
        return result
    }

    private func monthCells(for month: Date) -> [Date?] {
        guard let dayRange = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let weekday = calendar.component(.weekday, from: month)
        let leadingCount = (weekday - calendar.firstWeekday + 7) % 7
        let leading: [Date?] = Array(repeating: nil, count: leadingCount)
        let days = dayRange.compactMap { day -> Date? in
            calendar.date(bySetting: .day, value: day, of: month)
        }.map(Optional.some)
        return leading + days
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.standaloneWeekdaySymbols
        let start = calendar.firstWeekday - 1
        return Array(symbols[start...]) + Array(symbols[..<start])
    }

    private var calendar: Calendar {
        var calendar = serviceCalendar.calendar
        calendar.locale = presentationLocale
        calendar.firstWeekday = 2
        return calendar
    }

    private var presentationLocale: Locale {
        AppLanguagePreference.transitLanguage == .czech
            ? Locale(identifier: "cs_CZ")
            : Locale(identifier: "en_GB")
    }

    private var dateFormatter: DateFormatter {
        AppDatePresentation.formatter(locale: presentationLocale, calendar: calendar)
    }

    private var monthFormatter: DateFormatter {
        let formatter = formatter(dateStyle: .none)
        formatter.setLocalizedDateFormatFromTemplate("LLLL yyyy")
        return formatter
    }

    private func formatter(dateStyle: DateFormatter.Style) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = presentationLocale
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = dateStyle
        return formatter
    }
}
