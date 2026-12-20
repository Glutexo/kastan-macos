import AppKit
import Kastan
import SwiftUI

/// Decides whether compact search-field shortcuts should accompany their labels.
enum SearchShortcutPresentation {
    static func isVisible(for modifierFlags: NSEvent.ModifierFlags) -> Bool {
        modifierFlags.contains(.option)
    }
}

/// Keeps the direct-only shortcut available for explicit context or after the user first operates it.
enum DirectConnectionsShortcutPresentation {
    static func isVisible(
        journeyOptionsAreExpanded: Bool,
        optionIsPressed: Bool,
        hasBeenUsed: Bool,
        isOnlyConfigurableOption: Bool = false
    ) -> Bool {
        isOnlyConfigurableOption || journeyOptionsAreExpanded || optionIsPressed || hasBeenUsed
    }
}

/// Adds stable connection-specific controls and full-width details to the shared search layout.
struct JourneySearchControlsSupplement {
    let leading: AnyView
    let adjacent: AnyView
    let details: AnyView

    init<Leading: View, Adjacent: View, Details: View>(
        leading: Leading,
        adjacent: Adjacent,
        details: Details
    ) {
        self.leading = AnyView(leading)
        self.adjacent = AnyView(adjacent)
        self.details = AnyView(details)
    }
}

/// Exposes the laid-out bounds of the two timetable controls in their parent's coordinate space.
enum SearchTimetableControlBounds: PreferenceKey {
    enum Control: String, CaseIterable {
        case picker
        case favorite
    }

    static var defaultValue: [Control: Anchor<CGRect>] { [:] }

    static func reduce(
        value: inout [Control: Anchor<CGRect>],
        nextValue: () -> [Control: Anchor<CGRect>]
    ) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

/// Presents the transport catalog before place-specific input so users choose the search context first.
struct SearchTimetablePicker: View {
    /// Keeps the visible timetable button aligned with the municipality picker.
    static let controlWidth: CGFloat = 229
    /// Preserves the spacing between the timetable button and the favorite star.
    static let pickerWidth: CGFloat = 236
    /// Fit the search prompt and timetable names without reserving space for hidden shortcuts.
    static let catalogWidth: CGFloat = 288
    /// Keeps the favorite action compact while preserving its complete pointer target.
    static let favoriteButtonWidth: CGFloat = 24

    /// Keeps compact click targets adjacent while giving the wide search layout standard separation.
    static func favoriteSpacing(usesCompactLayout: Bool) -> CGFloat {
        usesCompactLayout ? 0 : 8
    }

    /// Reports the complete fixed width occupied by the picker and its favorite action.
    static func contentWidth(usesCompactLayout: Bool) -> CGFloat {
        pickerWidth + favoriteSpacing(usesCompactLayout: usesCompactLayout) + favoriteButtonWidth
    }

    @AppStorage(TimetableFavorites.storageKey) private var serializedTimetableFavorites = "[]"
    @Binding private var timetable: TransitTimetable
    @State private var showsCatalog = false

    private let allowedTimetables: [TransitTimetable]
    private let usesCompactLayout: Bool

    init(
        timetable: Binding<TransitTimetable>,
        allowedTimetables: [TransitTimetable] = TransitTimetable.known,
        usesCompactLayout: Bool
    ) {
        _timetable = timetable
        self.allowedTimetables = allowedTimetables
        self.usesCompactLayout = usesCompactLayout
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Timetable")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: Self.favoriteSpacing(usesCompactLayout: usesCompactLayout)) {
                Button {
                    showsCatalog.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Text(timetable.appDisplayName)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: Self.controlWidth - 24)
                }
                .accessibilityLabel(Text("Timetable"))
                .accessibilityValue(Text(timetable.appDisplayName))
                .popover(isPresented: $showsCatalog, arrowEdge: .bottom) {
                    TimetablePickerCatalog(
                        selection: $timetable,
                        options: AppTimetablePickerOptions(
                            favoriteTimetables: timetableFavorites.timetables,
                            allowedTimetables: allowedTimetables
                        )
                    )
                }
                .frame(width: Self.pickerWidth, alignment: .leading)
                .anchorPreference(key: SearchTimetableControlBounds.self, value: .bounds) {
                    [.picker: $0]
                }

                Button {
                    toggleTimetableFavorite()
                } label: {
                    Image(systemName: isTimetableFavorite ? "star.fill" : "star")
                        .foregroundStyle(isTimetableFavorite ? Color.accentColor : Color.secondary)
                        .frame(
                            width: Self.favoriteButtonWidth,
                            height: Self.favoriteButtonWidth,
                            alignment: .leading
                        )
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text(favoriteButtonLabel))
                .help(Text(favoriteButtonLabel))
                .contextMenu {
                    ManageFavoriteTimetablesButton()
                }
                .anchorPreference(key: SearchTimetableControlBounds.self, value: .bounds) {
                    [.favorite: $0]
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var timetableFavorites: TimetableFavorites {
        TimetableFavorites(
            serialized: serializedTimetableFavorites,
            catalog: allowedTimetables
        )
    }

    private var isTimetableFavorite: Bool {
        timetableFavorites.contains(timetable)
    }

    private var favoriteButtonLabel: LocalizedStringKey {
        isTimetableFavorite ? "Remove timetable from favorites" : "Add timetable to favorites"
    }

    private func toggleTimetableFavorite() {
        var favorites = timetableFavorites
        favorites.toggle(timetable)
        serializedTimetableFavorites = favorites.serialized
    }
}

/// Opens the shared Favorites pane without toggling the timetable under the pointer.
private struct ManageFavoriteTimetablesButton: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.results
    @Environment(\.self) private var environment

    var body: some View {
        Button {
            settingsTab = .favorites
            if #available(macOS 14.0, *) {
                environment.openSettings()
            } else {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        } label: {
            Label("Manage favorites…", systemImage: "star")
        }
    }
}

/// Filters a temporary catalog without changing the search context until a row is chosen.
private struct TimetablePickerCatalog: View {
    @Binding var selection: TransitTimetable
    let options: AppTimetablePickerOptions
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var highlightedIndex: Int?
    @State private var optionIsPressed = NSEvent.modifierFlags.contains(.option)

    var body: some View {
        let rows = options.rows(matching: query)
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                TimetableSearchField(text: $query) { command in
                    switch command {
                    case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
                        guard !rows.isEmpty else { return true }
                        let down = command == #selector(NSResponder.moveDown(_:))
                        let index = highlightedIndex ?? (down ? -1 : rows.count)
                        let next = min(max(index + (down ? 1 : -1), 0), rows.count - 1)
                        highlightedIndex = next
                        proxy.scrollTo(next)
                    case #selector(NSResponder.insertNewline(_:)):
                        let index = highlightedIndex ?? 0
                        if rows.indices.contains(index) { choose(rows[index].timetable) }
                    case #selector(NSResponder.cancelOperation(_:)):
                        dismiss()
                    default:
                        return false
                    }
                    return true
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                Divider()
                if rows.isEmpty {
                    Text("No matching timetables")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows.indices, id: \.self) { index in
                                let row = rows[index]
                                if let heading = row.heading {
                                    Text(heading)
                                        .font(.caption.bold())
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 10)
                                        .padding(.top, 10)
                                        .padding(.bottom, 4)
                                        .accessibilityAddTraits(.isHeader)
                                }
                                choice(row.timetable, index: index)
                                    .id(index)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 6)
                    }
                    .id(query)
                }
            }
        }
        .frame(width: SearchTimetablePicker.catalogWidth, height: 360)
        .background {
            OptionModifierMonitor(isPressed: $optionIsPressed)
                .frame(width: 0, height: 0)
        }
        .onChange(of: query) { _ in highlightedIndex = nil }
    }

    private func choice(_ timetable: TransitTimetable, index: Int) -> some View {
        let selected = selection.appIdentity == timetable.appIdentity
        let highlighted = highlightedIndex == index
        return Button {
            choose(timetable)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.caption.bold())
                    .opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
                TimetablePickerLabel(timetable: timetable, optionIsPressed: optionIsPressed)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
            .background(highlighted ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { highlightedIndex = index }
            else if highlighted { highlightedIndex = nil }
        }
    }

    private func choose(_ timetable: TransitTimetable) {
        dismiss()
        if selection.appIdentity != timetable.appIdentity { selection = timetable }
    }
}

/// Both catalogs keep the same rows under the pointer when Option reveals the second line.
struct TimetablePickerLabel: View {
    let timetable: TransitTimetable
    let optionIsPressed: Bool

    var shortcutHint: TimetableShortcutHint {
        TimetableShortcutHint(timetable: timetable, optionIsPressed: optionIsPressed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(timetable.appDisplayName)
            shortcutHint
        }
        .frame(minHeight: 32, alignment: .leading)
    }
}

/// Shows the searchable ID followed by its shortcuts while Option is held in either catalog.
struct TimetableShortcutHint: View {
    let timetable: TransitTimetable
    let optionIsPressed: Bool

    var text: String? {
        guard optionIsPressed, let id = timetable.searchableID else { return nil }
        let shortcuts = IDOSTimetableShortcuts.byIdentifier[id] ?? []
        return ([id] + shortcuts).joined(separator: ", ")
    }

    var body: some View {
        if let text {
            Text(verbatim: text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }
}

/// Keeps the same native live search field above both timetable catalogs.
struct TimetableSearchField: NSViewRepresentable {
    @Binding var text: String
    var handleCommand: ((Selector) -> Bool)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        let prompt = AppLocalization.string("Timetable name, ID, or shortcut")
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.search(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.handleCommand = handleCommand
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var handleCommand: ((Selector) -> Bool)?

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            handleCommand?(command) ?? false
        }

        let text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        @objc func search(_ sender: NSSearchField) {
            text.wrappedValue = sender.stringValue
        }
    }
}

/// Defines the narrowest shared header that keeps Timetable directly beside Date and time.
@MainActor
enum JourneySearchHeaderLayout {
    static let compactSpacing: CGFloat = 8
    static let regularSpacing: CGFloat = 12

    static var minimumContentWidth: CGFloat {
        SearchTimetablePicker.contentWidth(usesCompactLayout: true) +
            compactSpacing + SearchDatePickerLayout.buttonWidth
    }

    static func spacing(usesCompactLayout: Bool) -> CGFloat {
        usesCompactLayout ? compactSpacing : regularSpacing
    }
}

/// Keeps the timetable context and journey instant on one stable row across journey searches.
struct JourneySearchHeader: View {
    @Binding private var timetable: TransitTimetable
    @Binding private var date: Date
    @Binding private var time: Date
    @Binding private var isArrival: Bool

    private let modeLabel: String
    private let departureLabel: String
    private let arrivalLabel: String
    private let allowedTimetables: [TransitTimetable]
    private let usesCurrentDateAndTime: Bool
    private let selectCurrentDateAndTime: () -> Void
    private let showsCurrentDateAndTimeShortcut: Bool
    private let usesCompactLayout: Bool

    init(
        timetable: Binding<TransitTimetable>,
        date: Binding<Date>,
        time: Binding<Date>,
        isArrival: Binding<Bool>,
        modeLabel: String,
        departureLabel: String,
        arrivalLabel: String,
        allowedTimetables: [TransitTimetable] = TransitTimetable.known,
        usesCurrentDateAndTime: Bool,
        selectCurrentDateAndTime: @escaping () -> Void,
        showsCurrentDateAndTimeShortcut: Bool,
        usesCompactLayout: Bool
    ) {
        _timetable = timetable
        _date = date
        _time = time
        _isArrival = isArrival
        self.modeLabel = modeLabel
        self.departureLabel = departureLabel
        self.arrivalLabel = arrivalLabel
        self.allowedTimetables = allowedTimetables
        self.usesCurrentDateAndTime = usesCurrentDateAndTime
        self.selectCurrentDateAndTime = selectCurrentDateAndTime
        self.showsCurrentDateAndTimeShortcut = showsCurrentDateAndTimeShortcut
        self.usesCompactLayout = usesCompactLayout
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            SearchTimetablePicker(
                timetable: $timetable,
                allowedTimetables: allowedTimetables,
                usesCompactLayout: usesCompactLayout
            )

            Spacer(minLength: JourneySearchHeaderLayout.spacing(usesCompactLayout: usesCompactLayout))

            SearchDateField(
                title: "Date and time",
                shortcut: .now,
                showsShortcut: showsCurrentDateAndTimeShortcut,
                selectCurrent: selectCurrentDateAndTime
            ) {
                JourneyDateTimePicker(
                    date: $date,
                    time: $time,
                    isArrival: $isArrival,
                    modeLabel: modeLabel,
                    departureLabel: departureLabel,
                    arrivalLabel: arrivalLabel,
                    usesCurrentDateAndTime: usesCurrentDateAndTime,
                    selectCurrentDateAndTime: selectCurrentDateAndTime
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Keeps each shortcut's title and symbol consistent across the date menu and popover.
@MainActor
struct SearchDateShortcut {
    static let today = SearchDateShortcut(title: "Today", systemImage: "calendar")
    static let now = SearchDateShortcut(title: "Now", systemImage: "clock")

    let title: LocalizedStringKey
    let systemImage: String
}

/// Offers Today for a service day and Now for a date and time on both the heading and the closed picker.
struct SearchDateField<PickerContent: View>: View {
    let title: LocalizedStringKey
    let shortcut: SearchDateShortcut
    let showsShortcut: Bool
    let selectCurrent: () -> Void
    @ViewBuilder let picker: PickerContent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SearchFieldHeader(
                title: title, shortcutTitle: shortcut.title, showsShortcut: showsShortcut, action: selectCurrent
            )
            picker
        }
        .fixedSize(horizontal: true, vertical: false)
        .contentShape(Rectangle())
        .contextMenu {
            Button(action: selectCurrent) {
                Label(shortcut.title, systemImage: shortcut.systemImage)
            }
        }
    }
}

/// Returns the open date editor to the current day or instant without changing the search mode.
struct SearchCurrentDateButton: View {
    let shortcut: SearchDateShortcut
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(shortcut.title, systemImage: shortcut.systemImage)
                .labelStyle(.iconOnly)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help(shortcut.title)
    }
}

/// Gives every search mode the same prominent action size, alignment, and loading presentation.
struct SearchActionButton: View {
    static let contentWidth: CGFloat = 140
    static let trailingVisualOffset: CGFloat = 1

    let isSearching: Bool
    let canSearch: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Search", systemImage: "magnifyingglass")
                }
            }
            .frame(width: Self.contentWidth)
            .frame(minHeight: 26)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
        .disabled(!canSearch)
        .offset(x: Self.trailingVisualOffset)
    }
}

/// Keeps search actions and connection-specific options visually identical across journey searches.
struct JourneySearchControls: View {
    private let isSearching: Bool
    private let canSearch: Bool
    private let supplement: JourneySearchControlsSupplement?
    private let search: () -> Void

    init(
        isSearching: Bool,
        canSearch: Bool,
        supplement: JourneySearchControlsSupplement? = nil,
        search: @escaping () -> Void
    ) {
        self.isSearching = isSearching
        self.canSearch = canSearch
        self.supplement = supplement
        self.search = search
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let supplement {
                controlsRow(supplement: supplement)
                supplement.details
            } else {
                searchRow
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Keeps the primary action at the trailing edge after the journey editor moves into the header.
    private var searchRow: some View {
        HStack(alignment: .bottom, spacing: 12) {
            Spacer(minLength: 0)
            searchButton
        }
    }

    /// Shares one visual level between journey options, their shortcut, and the primary action.
    private func controlsRow(supplement: JourneySearchControlsSupplement) -> some View {
        HStack(alignment: .center, spacing: 12) {
            supplement.leading
                .fixedSize(horizontal: true, vertical: false)
            supplement.adjacent
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
            searchButton
        }
    }

    private var searchButton: some View {
        SearchActionButton(
            isSearching: isSearching,
            canSearch: canSearch,
            action: search
        )
    }
}

/// Combines the independently stored IDOS date and time components for one compact, localized label.
enum JourneyDateTimePresentation {
    static func combinedValue(
        date: Date,
        time: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Date {
        var components = calendar.dateComponents([.era, .year, .month, .day], from: date)
        let timeComponents = calendar.dateComponents([.hour, .minute], from: time)
        components.hour = timeComponents.hour
        components.minute = timeComponents.minute
        components.second = 0
        return calendar.date(from: components) ?? date
    }

    static func title(
        date: Date,
        time: Date,
        usesCurrentDateAndTime: Bool,
        locale: Locale = AppDatePresentation.locale,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        guard !usesCurrentDateAndTime else {
            return AppLocalization.string("Now")
        }

        let formatter = AppDatePresentation.formatter(locale: locale, calendar: calendar, timeStyle: .short)
        return formatter.string(from: combinedValue(date: date, time: time, calendar: calendar))
    }

    /// Keeps the selected journey mode visible beside either Now or the chosen localized instant.
    static func closedTitle(
        date: Date,
        time: Date,
        isArrival: Bool,
        departureLabel: String,
        arrivalLabel: String,
        usesCurrentDateAndTime: Bool,
        locale: Locale = AppDatePresentation.locale,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        let mode = AppLocalization.string(isArrival ? arrivalLabel : departureLabel)
        let instant = title(
            date: date,
            time: time,
            usesCurrentDateAndTime: usesCurrentDateAndTime,
            locale: locale,
            calendar: calendar
        )
        let displayedInstant: String
        if usesCurrentDateAndTime, let firstCharacter = instant.first {
            displayedInstant = String(firstCharacter).lowercased(with: locale) +
                String(instant.dropFirst())
        } else {
            displayedInstant = instant
        }
        return "\(mode) \(displayedInstant)"
    }
}

/// Keeps date-based search criteria visually identical until their native editors are opened.
enum SearchDatePickerLayout {
    static let buttonContentWidth: CGFloat = 190
    /// Keeps the complete closed date control and its paired search field at one width.
    static let buttonWidth: CGFloat = buttonContentWidth + 24
}

/// Presents one compact date-selection button and its lazily opened editor.
struct SearchDatePickerButton<Editor: View>: View {
    @State private var isEditorPresented = false

    private let title: String
    private let accessibilityLabel: LocalizedStringKey
    private let prepareToPresent: () -> Void
    private let editor: Editor

    init(
        title: String,
        accessibilityLabel: LocalizedStringKey,
        prepareToPresent: @escaping () -> Void = {},
        @ViewBuilder editor: () -> Editor
    ) {
        self.title = title
        self.accessibilityLabel = accessibilityLabel
        self.prepareToPresent = prepareToPresent
        self.editor = editor()
    }

    var body: some View {
        Button {
            prepareToPresent()
            isEditorPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: SearchDatePickerLayout.buttonContentWidth, alignment: .leading)
        }
        .frame(width: SearchDatePickerLayout.buttonWidth)
        .accessibilityLabel(Text(accessibilityLabel))
        .accessibilityValue(Text(title))
        .popover(isPresented: $isEditorPresented, arrowEdge: .bottom) {
            editor
        }
    }
}

/// Keeps the common journey instant compact until the user opens its date-and-time editor.
struct JourneyDateTimePicker: View {
    @Binding private var date: Date
    @Binding private var time: Date
    @Binding private var isArrival: Bool

    private let modeLabel: String
    private let departureLabel: String
    private let arrivalLabel: String
    private let usesCurrentDateAndTime: Bool
    private let selectCurrentDateAndTime: () -> Void

    init(
        date: Binding<Date>,
        time: Binding<Date>,
        isArrival: Binding<Bool>,
        modeLabel: String,
        departureLabel: String,
        arrivalLabel: String,
        usesCurrentDateAndTime: Bool,
        selectCurrentDateAndTime: @escaping () -> Void
    ) {
        _date = date
        _time = time
        _isArrival = isArrival
        self.modeLabel = modeLabel
        self.departureLabel = departureLabel
        self.arrivalLabel = arrivalLabel
        self.usesCurrentDateAndTime = usesCurrentDateAndTime
        self.selectCurrentDateAndTime = selectCurrentDateAndTime
    }

    var body: some View {
        SearchDatePickerButton(
            title: buttonTitle,
            accessibilityLabel: "Date and time",
            prepareToPresent: {
                if usesCurrentDateAndTime {
                    selectCurrentDateAndTime()
                }
            }
        ) {
            editor
        }
    }

    private var buttonTitle: String {
        JourneyDateTimePresentation.closedTitle(
            date: date,
            time: time,
            isArrival: isArrival,
            departureLabel: departureLabel,
            arrivalLabel: arrivalLabel,
            usesCurrentDateAndTime: usesCurrentDateAndTime
        )
    }

    private var editor: some View {
        JourneyDateTimeEditor(
            date: $date,
            time: $time,
            isArrival: $isArrival,
            modeLabel: modeLabel,
            departureLabel: departureLabel,
            arrivalLabel: arrivalLabel,
            selectCurrentDateAndTime: selectCurrentDateAndTime
        )
    }
}

/// Edits the complete journey instant and whether that instant means departure or arrival.
struct JourneyDateTimeEditor: View {
    @Binding var date: Date
    @Binding var time: Date
    @Binding var isArrival: Bool

    let modeLabel: String
    let departureLabel: String
    let arrivalLabel: String
    let selectCurrentDateAndTime: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let modePicker = Picker(AppLocalization.string(modeLabel), selection: $isArrival) {
                Text(AppLocalization.string(departureLabel)).tag(false)
                Text(AppLocalization.string(arrivalLabel)).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if #available(macOS 26.0, *) {
                modePicker.buttonSizing(.flexible)
            } else {
                modePicker.frame(maxWidth: .infinity)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Date")
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.stepperField)
                        .fixedSize(horizontal: true, vertical: false)
                }

                GridRow {
                    Text("Time")
                    HStack(spacing: 0) {
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .datePickerStyle(.stepperField)
                            .fixedSize(horizontal: true, vertical: false)

                        Spacer(minLength: 6)

                        SearchCurrentDateButton(shortcut: .now, action: selectCurrentDateAndTime)
                    }
                }
            }
        }
        .padding(16)
        .fixedSize(horizontal: true, vertical: true)
    }
}

/// Reveals a compact field shortcut without changing the search row's measured layout.
struct SearchFieldHeader: View {
    /// Reserves one shared caption row so every search header starts at the same visual inset.
    static let contentHeight: CGFloat = 16

    let title: LocalizedStringKey
    let shortcutTitle: LocalizedStringKey
    let showsShortcut: Bool
    let isPerformingShortcut: Bool
    let isShortcutDisabled: Bool
    let action: () -> Void

    init(
        title: LocalizedStringKey,
        shortcutTitle: LocalizedStringKey,
        showsShortcut: Bool,
        isPerformingShortcut: Bool = false,
        isShortcutDisabled: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.shortcutTitle = shortcutTitle
        self.showsShortcut = showsShortcut
        self.isPerformingShortcut = isPerformingShortcut
        self.isShortcutDisabled = isShortcutDisabled
        self.action = action
    }

    var body: some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(height: Self.contentHeight, alignment: .leading)
            .overlay(alignment: .leading) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(title)
                        .font(.caption)
                        .fixedSize(horizontal: true, vertical: false)
                        .hidden()

                    if showsShortcut {
                        Button(action: action) {
                            Text(shortcutTitle)
                                .opacity(isPerformingShortcut ? 0 : 1)
                                .overlay {
                                    if isPerformingShortcut {
                                        ProgressView()
                                            .controlSize(.mini)
                                    }
                                }
                        }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .fixedSize()
                            .disabled(isShortcutDisabled)
                            .transition(.opacity)
                    }
                }
                .frame(height: Self.contentHeight, alignment: .leading)
                .animation(.easeInOut(duration: 0.1), value: showsShortcut)
            }
    }
}

/// Mirrors the live Option state into SwiftUI for controls with modifier-dependent presentations.
struct OptionModifierMonitor: View {
    @Binding var isPressed: Bool

    var body: some View {
        ModifierStateMonitor(value: $isPressed) { modifierFlags in
            modifierFlags.contains(.option)
        }
    }
}

/// Mirrors any presentation value derived from the live macOS modifier flags into SwiftUI.
struct ModifierStateMonitor<Value: Equatable>: NSViewRepresentable {
    @Binding var value: Value
    let resolve: (NSEvent.ModifierFlags) -> Value

    func makeCoordinator() -> Coordinator {
        Coordinator(value: $value, resolve: resolve)
    }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.startMonitoring()
        return NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.value = $value
        context.coordinator.resolve = resolve
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.stopMonitoring()
    }

    final class Coordinator: NSObject {
        var value: Binding<Value>
        var resolve: (NSEvent.ModifierFlags) -> Value
        private var eventMonitor: Any?

        init(
            value: Binding<Value>,
            resolve: @escaping (NSEvent.ModifierFlags) -> Value
        ) {
            self.value = value
            self.resolve = resolve
        }

        func startMonitoring() {
            guard eventMonitor == nil else { return }

            eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) {
                [weak self] event in
                self?.update(event.modifierFlags)
                return event
            }

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(applicationDidBecomeActive),
                name: NSApplication.didBecomeActiveNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(applicationDidResignActive),
                name: NSApplication.didResignActiveNotification,
                object: nil
            )
        }

        func stopMonitoring() {
            if let eventMonitor {
                NSEvent.removeMonitor(eventMonitor)
                self.eventMonitor = nil
            }
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func applicationDidBecomeActive() {
            update(NSEvent.modifierFlags)
        }

        @objc private func applicationDidResignActive() {
            update([])
        }

        private func update(_ modifierFlags: NSEvent.ModifierFlags) {
            let newValue = resolve(modifierFlags)
            guard value.wrappedValue != newValue else { return }
            value.wrappedValue = newValue
        }
    }
}

/// Replaces an executed search form with one low native row until the user chooses to edit it.
struct SearchSummaryBar: View {
    let summary: SearchSummaryPresentation
    let systemImage: String
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title)
                    .font(.headline)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(summary.detailText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            Button(action: edit) {
                Label("Edit search", systemImage: "pencil")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
            .help("Edit search")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(.quaternary)
        }
    }
}
