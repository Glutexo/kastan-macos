import AppKit
import Kastan
import SwiftUI

/// Shares the names and behavior of the connection commands across the toolbar and File menu.
enum ConnectionBatchAction: CaseIterable, Hashable {
    case share
    case print
    case downloadPDF

    static let toolbarActions: [Self] = [.share, .print]

    init(pdfAction: PDFExportAction) {
        self = pdfAction == .print ? .print : .downloadPDF
    }

    func localizedTitle(for batch: ConnectionBatch, bundle: Bundle = .main) -> String {
        let keys = switch self {
        case .share:
            (all: "Share All", selection: "Share %lld selected connections")
        case .print:
            (all: "Print All…", selection: "Print %lld selected connections…")
        case .downloadPDF:
            (all: "Download All as PDF…", selection: "Download %lld selected connections as PDF…")
        }
        if batch.isSelection {
            return AppLocalization.plural(keys.selection, count: batch.connections.count, bundle: bundle)
        }
        return bundle.localizedString(forKey: keys.all, value: keys.all, table: nil)
    }

    var systemImage: String {
        switch self {
        case .share: "square.and.arrow.up"
        case .print: PDFExportAction.print.systemImage
        case .downloadPDF: PDFExportAction.download.systemImage
        }
    }

    @MainActor
    func perform(_ batch: ConnectionBatch) {
        switch self {
        case .share:
            let text = CLIPlainTextPresentation().connections(batch, includesLinks: true)
            ResultSharingServicePickerPresenter.shared.show(text: text)
        case .print, .downloadPDF:
            // Open the system dialog after the File or overflow menu has dismissed.
            DispatchQueue.main.async {
                guard NSPrintOperation.current == nil else { return }
                let text = CLIPlainTextPresentation().connections(batch, includesLinks: false)
                let title = AppLocalization.string(batch.titleKey)
                if self == .print {
                    _ = ResultPrinting.operation(for: text, title: title).run()
                } else {
                    Task { @MainActor in
                        do {
                            let data = try ResultPrinting.pdfData(for: text, title: title)
                            try await WorkspacePDFExporter().save(pdfData: data, suggestedFileName: "\(title).pdf")
                        } catch {
                            NSApplication.shared.presentError(error)
                        }
                    }
                }
            }
        }
    }
}

/// Chooses one mutually exclusive result body while a fresh search replaces the previous query.
enum ConnectionResultsPresentation: Equatable {
    case searching
    case empty
    case noResults
    case connections

    static func resolve(
        isSearching: Bool,
        hasCompletedSearch: Bool,
        hasConnections: Bool,
        hasError: Bool
    ) -> Self {
        if isSearching { return .searching }
        if hasConnections || hasError { return .connections }
        if hasCompletedSearch { return .noResults }
        return .empty
    }

    /// Lets Option reveal the checkboxes before the first selection keeps them visible.
    static func showsSelectionCheckboxes(optionIsPressed: Bool, hasSelection: Bool) -> Bool {
        optionIsPressed || hasSelection
    }

    /// Keeps the route summary when the itinerary doesn't already show both of its endpoints.
    static func showsRouteSummary(for connection: TransitConnection) -> Bool {
        connection.legs.first?.fromStation != connection.departureStation ||
            connection.legs.last?.toStation != connection.arrivalStation
    }

    /// Counts changes between services, including routes with a walk before, after, or between rides.
    static func transferSummary(for connection: TransitConnection, bundle: Bundle = .main) -> String? {
        guard !connection.legs.isEmpty else { return nil }
        let rides = connection.legs.count { $0.transportMode != .walk }
        guard rides > 1 else {
            return bundle.localizedString(forKey: "No transfers", value: "no transfers", table: nil)
        }
        return AppLocalization.plural("%lld transfers", count: rides - 1, bundle: bundle)
    }

    /// Mirrors the CLI by marking every displayed connection tied for the shortest parsed duration.
    static func shortestConnectionIDs(in connections: [TransitConnection]) -> Set<String> {
        let comparableConnections = connections.compactMap { connection -> (id: String, minutes: Int)? in
            guard let minutes = durationInMinutes(connection.duration) else { return nil }
            return (connection.id, minutes)
        }
        guard let shortestDuration = comparableConnections.map(\.minutes).min() else { return [] }

        return Set(
            comparableConnections
                .filter { $0.minutes == shortestDuration }
                .map(\.id)
        )
    }

    /// Converts the localized duration units emitted by IDOS into one comparable minute value.
    private static func durationInMinutes(_ duration: String) -> Int? {
        guard let expression = try? NSRegularExpression(pattern: #"(\d+)\s*([[:alpha:]]+)"#) else {
            return nil
        }

        let matches = expression.matches(
            in: duration,
            range: NSRange(duration.startIndex..<duration.endIndex, in: duration)
        )
        var total = 0
        var foundSupportedUnit = false

        for match in matches {
            guard let valueRange = Range(match.range(at: 1), in: duration),
                  let unitRange = Range(match.range(at: 2), in: duration),
                  let value = Int(duration[valueRange])
            else {
                continue
            }

            let unit = duration[unitRange].lowercased()
            if unit == "d" || unit.hasPrefix("day") {
                total += value * 24 * 60
                foundSupportedUnit = true
            } else if unit == "h" || unit.hasPrefix("hour") || unit.hasPrefix("hod") {
                total += value * 60
                foundSupportedUnit = true
            } else if unit == "m" || unit.hasPrefix("min") {
                total += value
                foundSupportedUnit = true
            }
        }

        return foundSupportedUnit ? total : nil
    }
}

/// Identifies a connection badge's stable symbol, passenger wording, and visual category.
enum ConnectionBadgeKind: Hashable {
    case direct
    case shortest

    var systemImage: String {
        switch self {
        case .direct:
            "arrow.right"
        case .shortest:
            "bolt.fill"
        }
    }

    var localizationKey: String {
        switch self {
        case .direct:
            "Direct"
        case .shortest:
            "Shortest"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .direct:
            .green.opacity(0.14)
        case .shortest:
            .yellow.opacity(0.18)
        }
    }

    func label(bundle: Bundle = .main) -> String {
        bundle.localizedString(forKey: localizationKey, value: localizationKey, table: nil)
    }
}

/// Defines the application-wide persisted choice for showing semantic badges on connections.
enum ConnectionBadgePreference {
    static let storageKey = "showsConnectionBadges"
    static let defaultValue = false
}

/// Filters connection-result badges through the global View preference.
enum ConnectionBadgePresentation {
    /// Returns the badges allowed by the global View preference for one displayed connection.
    static func visibleKinds(
        showsBadges: Bool,
        isDirect: Bool,
        isShortest: Bool
    ) -> [ConnectionBadgeKind] {
        guard showsBadges else { return [] }

        var kinds: [ConnectionBadgeKind] = []
        if isDirect {
            kinds.append(.direct)
        }
        if isShortest {
            kinds.append(.shortest)
        }
        return kinds
    }
}

/// Shows a complete single-line badge when it fits and otherwise preserves only its SF Symbol.
struct AdaptiveConnectionBadge: View {
    let kind: ConnectionBadgeKind
    private let bundle: Bundle

    init(kind: ConnectionBadgeKind, bundle: Bundle = .main) {
        self.kind = kind
        self.bundle = bundle
    }

    var body: some View {
        let label = kind.label(bundle: bundle)
        ViewThatFits(in: .horizontal) {
            badge(label: label)
            badge(label: nil)
                .help(label)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
        .layoutPriority(-1)
    }

    private func badge(label: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: kind.systemImage)
                .symbolRenderingMode(.monochrome)
            if let label {
                Text(verbatim: label)
            }
        }
        .font(.caption.bold())
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(kind.backgroundColor, in: Capsule())
    }
}

/// Fits both route fields and their swap action exactly inside the padded search width.
enum ConnectionEndpointLayout {
    static let spacing: CGFloat = 10
    static let swapButtonWidth: CGFloat = 34

    static func fieldWidth(contentWidth: CGFloat) -> CGFloat {
        max((contentWidth - swapButtonWidth - (2 * spacing)) / 2, 0)
    }
}

/// Keeps every condition and fixed action readable while allowing secondary popup values to truncate when needed.
@MainActor
enum JourneyOptionRowLayout {
    /// Separates adjacent popup bezels without returning to the wider spacing reserved for row actions.
    static let fieldSpacing: CGFloat = 4
    /// Keeps destructive and additive row actions visually separate from the editable fields and each other.
    static let actionSpacing: CGFloat = 8
    static let actionIconWidth: CGFloat = 12
    static let actionButtonWidth: CGFloat = 36
    /// Leaves enough room for a meaningful value fragment after native popup chrome.
    static let minimumFlexibleValueWidth: CGFloat = 94
    static let maximumTransfersFieldWidth: CGFloat = 32
    static let viaFieldMinimumWidth: CGFloat = 160
    private static let fixedActionSpacingCount: CGFloat = 3

    static var minimumContentWidth: CGFloat {
        ceil(
            conditionCatalogWidth + fieldSpacing + minimumRequiredValueWidth +
                (2 * actionButtonWidth) +
                (fixedActionSpacingCount * actionSpacing)
        )
    }

    private static var conditionCatalogWidth: CGFloat {
        StableWidthPopUpButton.catalogWidth(
            for: JourneyOptionKind.localizedCatalogTitles
        )
    }

    /// Reserves usable popup chrome while allowing its selected title to yield horizontal space.
    private static var minimumTransportModeValueWidth: CGFloat {
        StableWidthPopUpButton.catalogWidth(
            for: TransitConnectionTransportModeFilterOperation.localizedCatalogTitles
        ) + fieldSpacing + minimumFlexibleValueWidth
    }

    /// Covers a text field or two compact popup values after the stable condition selector.
    private static var minimumRequiredValueWidth: CGFloat {
        let nestedPopupWidth = (2 * minimumFlexibleValueWidth) + fieldSpacing
        return max(
            viaFieldMinimumWidth,
            max(minimumTransportModeValueWidth, nestedPopupWidth)
        )
    }
}

/// Combines a compact macOS search workspace with expandable journey results.
struct ConnectionsView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.placeSuggestionVisibility) private var placeSuggestionVisibility
    @ObservedObject var model: ConnectionsViewModel
    let client: any TransitDataSource
    let showsConnectionBadges: Bool
    let showsItemDetails: Bool
    let showsServiceInformationText: Bool
    let showsStopNoteText: Bool
    let openStationTimetable: ((StationTimetableSelection, StationTimetableOpenDestination) -> Void)?
    let openDepartures: ((DepartureSearchSelection, DepartureSearchOpenDestination) -> Void)?
    @State private var isJourneyOptionsExpanded = false
    @State private var hasUsedDirectConnectionsShortcut = false
    @State private var emailSelection: ConnectionSelection?
    @State private var optionIsPressed = SearchShortcutPresentation.isVisible(
        for: NSEvent.modifierFlags
    )

    init(
        model: ConnectionsViewModel,
        client: any TransitDataSource,
        showsConnectionBadges: Bool,
        showsItemDetails: Bool,
        showsServiceInformationText: Bool,
        showsStopNoteText: Bool,
        openStationTimetable: ((StationTimetableSelection, StationTimetableOpenDestination) -> Void)? = nil,
        openDepartures: ((DepartureSearchSelection, DepartureSearchOpenDestination) -> Void)? = nil
    ) {
        self.model = model
        self.client = client
        self.showsConnectionBadges = showsConnectionBadges
        self.showsItemDetails = showsItemDetails
        self.showsServiceInformationText = showsServiceInformationText
        self.showsStopNoteText = showsStopNoteText
        self.openStationTimetable = openStationTimetable
        self.openDepartures = openDepartures
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = DetailLayout(availableWidth: geometry.size.width)

            SearchWorkspace(
                layout: layout,
                searchVerticalPadding: model.isSearchFormCollapsed ? 10 : 18,
                canLoadEarlier: model.canLoadEarlier,
                canLoadLater: model.canLoadLater,
                isLoadingEarlier: model.isLoadingEarlier,
                isLoadingLater: model.isLoadingLater,
                loadEarlier: { await model.loadMore(.earlier) },
                loadLater: { await model.loadMore(.later) }
            ) {
                if model.isSearchFormCollapsed {
                    connectionSearchSummaryBar
                        .transition(.opacity)
                } else {
                    searchPanel(layout: layout)
                        .transition(.opacity)
                }
            } resultsContent: {
                resultsPanel
            }
            .frame(
                width: geometry.size.width,
                height: geometry.size.height,
                alignment: .topLeading
            )
            .animation(.easeInOut(duration: 0.18), value: model.isSearchFormCollapsed)
        }
        .background {
            OptionModifierMonitor(isPressed: $optionIsPressed)
                .frame(width: 0, height: 0)
        }
        .focusedSceneValue(\.searchEditCommandContext, searchEditCommandContext)
        .focusedSceneValue(
            \.connectionStationTimetableCommandContext,
            connectionStationTimetableCommandContext
        )
        .focusedSceneValue(
            \.connectionDepartureCommandContext,
            connectionDepartureCommandContext
        )
        .sheet(item: $emailSelection) { selection in
            ConnectionEmailView(
                connection: selection.connection,
                timetable: selection.timetable,
                client: client
            )
        }
        .resultActionErrorAlert(model.actionError) {
            model.dismissActionError()
        }
        .onAppear {
            model.refreshCurrentDateAndTime()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshCurrentDateAndTime()
        }
        .task {
            await model.loadInitialSelectionIfNeeded(visibility: placeSuggestionVisibility)
        }
        .task(id: model.timetable) {
            await model.loadConnectionSearchOptions()
        }
        .navigationTitle(
            MainWindowTitlePresentation.connections(from: model.from, to: model.to)
        )
    }

    private var resultsPanel: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let errorMessage = model.errorMessage {
                HStack(spacing: 12) {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if model.showsRefreshActionForError {
                        Button {
                            Task { await model.refresh() }
                        } label: {
                            Label("Refresh connections", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(!model.canRefresh)
                        .help("Refresh connections")
                    }
                }
                    .foregroundStyle(.red)
                    .padding(12)
                    .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            results
        }
    }

    private func searchPanel(layout: DetailLayout) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            JourneySearchHeader(
                timetable: $model.timetable,
                date: $model.date,
                time: $model.time,
                isArrival: $model.isArrival,
                modeLabel: "Time means",
                departureLabel: "Departure",
                arrivalLabel: "Arrival",
                allowedTimetables: model.timetables,
                usesCurrentDateAndTime: model.usesCurrentDateAndTime,
                selectCurrentDateAndTime: {
                    model.selectCurrentDateAndTime()
                },
                showsCurrentDateAndTimeShortcut: optionIsPressed,
                usesCompactLayout: layout.usesStackedSearchControls
            )

            endpointControls(contentWidth: layout.contentWidth)

            if let endpointValidationMessage = model.endpointValidationMessage {
                Label(endpointValidationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .transition(.opacity)
            }

            searchControls
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.easeInOut(duration: 0.1), value: model.endpointValidationMessage)
    }

    private func endpointControls(contentWidth: CGFloat) -> some View {
        let fieldWidth = ConnectionEndpointLayout.fieldWidth(contentWidth: contentWidth)

        return HStack(alignment: .placeInputCenter, spacing: ConnectionEndpointLayout.spacing) {
            fromField
                .frame(width: fieldWidth)
            swapButton
                .frame(width: ConnectionEndpointLayout.swapButtonWidth)
            toField
                .frame(width: fieldWidth)
        }
    }

    private var fromField: some View {
        PlaceAutocompleteField(
            title: "From",
            prompt: "Departure place",
            text: $model.from,
            selection: $model.fromSelection,
            timetable: model.timetable,
            scope: .places,
            client: client,
            headerShortcutTitle: "Here",
            showsHeaderShortcut: optionIsPressed && model.canFillCurrentLocation,
            isPerformingHeaderShortcut: model.locatingEndpoint == .from,
            isHeaderShortcutDisabled: !model.canFillCurrentLocation || model.locatingEndpoint != nil
        ) {
            Task { await model.fillCurrentLocation(in: .from) }
        }
    }

    private var toField: some View {
        PlaceAutocompleteField(
            title: "To",
            prompt: "Arrival place",
            text: $model.to,
            selection: $model.toSelection,
            timetable: model.timetable,
            scope: .places,
            client: client,
            headerShortcutTitle: "Here",
            showsHeaderShortcut: optionIsPressed && model.canFillCurrentLocation,
            isPerformingHeaderShortcut: model.locatingEndpoint == .to,
            isHeaderShortcutDisabled: !model.canFillCurrentLocation || model.locatingEndpoint != nil
        ) {
            Task { await model.fillCurrentLocation(in: .to) }
        }
    }

    private var swapButton: some View {
        PlaceInputSwapButton(accessibilityLabel: "Swap departure and arrival") {
            model.swapEndpoints()
        }
    }

    private var searchControls: some View {
        JourneySearchControls(
            isSearching: model.isSearching,
            canSearch: model.canSearch,
            supplement: model.hasConfigurableConnectionOptions
                ? JourneySearchControlsSupplement(
                    leading: journeyOptionsHeader,
                    adjacent: directConnectionsOnlyShortcut,
                    details: journeyOptionsDetails
                )
                : nil
        ) {
            performSearch()
        }
    }

    /// Keeps the common direct-only shortcut synchronized with mutually exclusive transfer conditions.
    private var directConnectionsOnlyToggle: some View {
        Toggle("Direct connections only", isOn: Binding(
            get: { model.onlyDirect },
            set: {
                hasUsedDirectConnectionsShortcut = true
                model.setOnlyDirect($0)
            }
        ))
        .toggleStyle(.checkbox)
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Reveals the direct-only shortcut for context and keeps it after its first explicit use.
    @ViewBuilder
    private var directConnectionsOnlyShortcut: some View {
        if model.supportsOnlyDirect, DirectConnectionsShortcutPresentation.isVisible(
            journeyOptionsAreExpanded: isJourneyOptionsExpanded,
            optionIsPressed: optionIsPressed,
            hasBeenUsed: hasUsedDirectConnectionsShortcut,
            isOnlyConfigurableOption: model.supportedJourneyOptionKinds.isEmpty
        ) {
            directConnectionsOnlyToggle
        }
    }

    private var searchSummary: SearchSummaryPresentation {
        .connection(
            from: model.from,
            to: model.to,
            timetable: model.timetable.appDisplayName,
            date: TransitRequestFormatting.displayDate(from: model.date),
            time: TransitRequestFormatting.displayTime(from: model.time),
            mode: AppLocalization.string(model.isArrival ? "Arrival" : "Departure"),
            via: model.viaPlaceNames,
            transferLimit: model.transferLimitLabel
        )
    }

    /// Keeps every route transition in the summary's context menu without adding a visible control.
    @ViewBuilder
    private var connectionSearchSummaryBar: some View {
        if canOpenStationTimetable ||
            connectionSearchDepartureAction != nil ||
            connectionSearchArrivalAction != nil {
            searchSummaryBar
                .contentShape(Rectangle())
                .contextMenu {
                    DepartureArrivalSearchOpenActions(
                        openDepartures: connectionSearchDepartureAction,
                        openArrivals: connectionSearchArrivalAction
                    )

                    if let selection = connectionSearchStationTimetableSelection,
                       let openStationTimetable {
                        StationTimetableOpenActions { destination in
                            openStationTimetable(selection, destination)
                        }
                    }
                }
        } else {
            searchSummaryBar
        }
    }

    private var searchSummaryBar: some View {
        SearchSummaryBar(
            summary: searchSummary,
            systemImage: "arrow.left.arrow.right",
            edit: editSearch
        )
    }

    /// Offers the transition only when the connection catalog is accepted by Station Timetables.
    private var canOpenStationTimetable: Bool {
        openStationTimetable != nil && connectionSearchStationTimetableSelection != nil
    }

    private var connectionSearchStationTimetableSelection: StationTimetableSelection? {
        StationTimetableSelectionFactory.search(
            timetable: model.timetable,
            from: model.from,
            to: model.to,
            serviceDate: TransitRequestFormatting.serviceDate(from: model.date),
            client: client
        )
    }

    private var connectionSearchDepartureSelection: DepartureSearchSelection? {
        guard openDepartures != nil else { return nil }
        return DepartureSearchSelectionFactory.search(
            timetable: model.timetable,
            station: model.from,
            serviceDate: TransitRequestFormatting.serviceDate(from: model.date),
            serviceTime: TransitRequestFormatting.serviceTime(from: model.time),
            client: client
        )
    }

    private var connectionSearchArrivalSelection: DepartureSearchSelection? {
        guard openDepartures != nil else { return nil }
        return DepartureSearchSelectionFactory.search(
            timetable: model.timetable,
            station: model.to,
            serviceDate: TransitRequestFormatting.serviceDate(from: model.date),
            serviceTime: TransitRequestFormatting.serviceTime(from: model.time),
            isArrival: true,
            client: client
        )
    }

    private var connectionSearchDepartureAction: ((DepartureSearchOpenDestination) -> Void)? {
        guard let selection = connectionSearchDepartureSelection, let openDepartures else { return nil }
        return { destination in openDepartures(selection, destination) }
    }

    private var connectionSearchArrivalAction: ((DepartureSearchOpenDestination) -> Void)? {
        guard let selection = connectionSearchArrivalSelection, let openDepartures else { return nil }
        return { destination in openDepartures(selection, destination) }
    }

    private var connectionStationTimetableCommandContext: ConnectionStationTimetableCommandContext {
        ConnectionStationTimetableCommandContext(
            isAvailable: model.isSearchFormCollapsed && canOpenStationTimetable,
            open: { destination in
                guard let selection = connectionSearchStationTimetableSelection else { return }
                openStationTimetable?(selection, destination)
            }
        )
    }

    private var connectionDepartureCommandContext: ConnectionDepartureCommandContext {
        ConnectionDepartureCommandContext(
            departuresAreAvailable: model.isSearchFormCollapsed && connectionSearchDepartureAction != nil,
            arrivalsAreAvailable: model.isSearchFormCollapsed && connectionSearchArrivalAction != nil,
            openDepartures: { destination in connectionSearchDepartureAction?(destination) },
            openArrivals: { destination in connectionSearchArrivalAction?(destination) }
        )
    }

    private var searchEditCommandContext: SearchEditCommandContext {
        var enabledActions = FillCurrentAction.supportedActions(for: .connections)
        if !model.canFillCurrentLocation || model.locatingEndpoint != nil {
            enabledActions.subtract([.fromPlace, .toPlace])
        }
        return SearchEditCommandContext(
            enabledFillCurrentActions: enabledActions,
            performFillCurrent: fillCurrent,
            swapPlaces: swapPlaces
        )
    }

    /// Reveals the editable form before applying a current value from the application menu.
    private func fillCurrent(_ action: FillCurrentAction) {
        guard FillCurrentAction.supportedActions(for: .connections).contains(action) else { return }
        editSearch()

        switch action {
        case .fromPlace:
            guard model.canFillCurrentLocation, model.locatingEndpoint == nil else { return }
            Task { await model.fillCurrentLocation(in: .from) }
        case .toPlace:
            guard model.canFillCurrentLocation, model.locatingEndpoint == nil else { return }
            Task { await model.fillCurrentLocation(in: .to) }
        case .dateAndTime:
            model.selectCurrentDateAndTime()
        case .date:
            model.selectCurrentDate()
        case .time:
            model.selectCurrentTime()
        }
    }

    /// Reveals the editable form before swapping both connection endpoints from the Edit menu.
    private func swapPlaces() {
        editSearch()
        model.swapEndpoints()
    }

    private func performSearch() {
        guard model.canSearch else { return }
        model.refreshCurrentDateAndTime()
        withAnimation(.easeInOut(duration: 0.18)) {
            model.collapseSearchForm()
        }
        Task { await model.search(visibility: placeSuggestionVisibility) }
    }

    private func editSearch() {
        withAnimation(.easeInOut(duration: 0.18)) {
            model.revealSearchForm()
        }
    }

    /// Keeps the disclosure affordance on the shared action row while its content expands below it.
    @ViewBuilder
    private var journeyOptionsHeader: some View {
        if !model.supportedJourneyOptionKinds.isEmpty {
            JourneyOptionsDisclosureHeader(isExpanded: $isJourneyOptionsExpanded)
        } else if let error = model.connectionSearchOptionsError {
            Button("Retry journey options") {
                Task { await model.loadConnectionSearchOptions() }
            }
            .help(error)
        }
    }

    /// Uses the complete search width below the stable action row.
    @ViewBuilder
    private var journeyOptionsDetails: some View {
        if !model.supportedJourneyOptionKinds.isEmpty, isJourneyOptionsExpanded {
            VStack(alignment: .leading, spacing: 0) {
                Divider()

                ForEach($model.journeyOptions) { $journeyOption in
                    journeyOptionRow(option: $journeyOption)
                        .padding(.vertical, 6)

                    Divider()
                }

                if model.journeyOptions.isEmpty, model.canAddJourneyOption {
                    Button {
                        model.addJourneyOption()
                    } label: {
                        Label("Add journey option", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.vertical, 6)
                }
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func journeyOptionRow(option: Binding<JourneyOptionEntry>) -> some View {
        HStack(spacing: JourneyOptionRowLayout.actionSpacing) {
            HStack(spacing: JourneyOptionRowLayout.fieldSpacing) {
                journeyOptionKindMenu(option: option)

                journeyOptionValue(option: option)
            }

            Spacer(minLength: 0)

            Button {
                model.removeJourneyOption(id: option.wrappedValue.id)
            } label: {
                Label("Remove journey option", systemImage: "minus")
                    .labelStyle(.iconOnly)
                    .frame(width: JourneyOptionRowLayout.actionIconWidth, height: 14)
            }
            .buttonStyle(.bordered)
            .fixedSize()
            .disabled(!model.canRemoveJourneyOption(id: option.wrappedValue.id))
            .help("Remove journey option")

            if model.canAddJourneyOption {
                Button {
                    model.addJourneyOption(after: option.wrappedValue.id)
                } label: {
                    Label("Add journey option", systemImage: "plus")
                        .labelStyle(.iconOnly)
                        .frame(width: JourneyOptionRowLayout.actionIconWidth, height: 14)
                }
                .buttonStyle(.bordered)
                .fixedSize()
                .help("Add journey option")
            }
        }
        .frame(height: 28)
    }

    /// Sizes from every supported condition so changing a row never shifts or truncates its localized title.
    private func journeyOptionKindMenu(option: Binding<JourneyOptionEntry>) -> some View {
        JourneyOptionKindPicker(
            selection: journeyOptionKindBinding(for: option),
            availableKinds: model.availableJourneyOptionKinds(for: option.wrappedValue.id)
        )
        .fixedSize(horizontal: true, vertical: false)
    }

    /// Lets the model restore remembered values whenever a transfer-related condition is selected again.
    private func journeyOptionKindBinding(for option: Binding<JourneyOptionEntry>) -> Binding<JourneyOptionKind> {
        let optionID = option.wrappedValue.id
        return Binding(
            get: {
                model.journeyOptions.first { $0.id == optionID }?.kind ?? .via
            },
            set: { model.setJourneyOptionKind($0, for: optionID) }
        )
    }

    @ViewBuilder
    private func journeyOptionValue(option: Binding<JourneyOptionEntry>) -> some View {
        switch option.wrappedValue.kind {
        case .via:
            PlaceAutocompleteField(
                prompt: "Via place",
                text: option.viaPlace,
                selection: option.viaSelection,
                timetable: model.timetable,
                scope: .places,
                client: client
            )
                .frame(minWidth: JourneyOptionRowLayout.viaFieldMinimumWidth, maxWidth: 520)
                .layoutPriority(1)
        case .transportMode:
            HStack(spacing: JourneyOptionRowLayout.fieldSpacing) {
                filterOperationPicker(
                    selection: transportModeFilterOperationBinding(for: option),
                    label: option.wrappedValue.kind.localizedTitle
                )
                JourneyTransportModePicker(
                    selection: transportModeBinding(for: option),
                    availableModes: model.availableTransportModes(for: option.wrappedValue.id)
                )
                .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
                .layoutPriority(-1)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .transfers:
            HStack(spacing: JourneyOptionRowLayout.fieldSpacing) {
                transferConstraintPicker(
                    selection: transferConstraintBinding(for: option),
                    choices: model.availableTransferConstraints(for: option.wrappedValue.id),
                    label: option.wrappedValue.kind.localizedTitle
                )
                transferConstraintValue(option: option)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .walkingDistances:
            HStack(spacing: JourneyOptionRowLayout.fieldSpacing) {
                walkingConstraintPicker(
                    selection: walkingConstraintBinding(for: option),
                    choices: model.availableWalkingConstraints(for: option.wrappedValue.id),
                    label: option.wrappedValue.kind.localizedTitle
                )
                walkingConstraintValue(option: option)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .onlyConnections:
            connectionRequirementPicker(
                selection: connectionRequirementBinding(for: option),
                choices: model.availableConnectionRequirements(for: option.wrappedValue.id),
                label: option.wrappedValue.kind.localizedTitle
            )
        case .preference:
            journeyPreferencePicker(
                selection: journeyPreferenceBinding(for: option),
                choices: model.availableJourneyPreferences(for: option.wrappedValue.id),
                label: option.wrappedValue.kind.localizedTitle
            )
        case .carriers, .lines:
            let kind = option.wrappedValue.kind
            let id = option.wrappedValue.id
            let operation = Binding(
                get: { option.wrappedValue.nameFilterOperation },
                set: { model.setNameFilterOperation($0, for: id) }
            )
            HStack(spacing: JourneyOptionRowLayout.fieldSpacing) {
                filterOperationPicker(selection: operation, label: kind.localizedTitle)
                TextField(
                    kind == .carriers ? LocalizedStringKey("Carrier name") : "Line number or name",
                    text: option.filterName
                )
                .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth, maxWidth: 520)
                .layoutPriority(1)
            }
        }
    }

    /// Presents the shared operation before the transport mode, carrier, or line.
    private func filterOperationPicker(
        selection: Binding<TransitConnectionFilterOperation>,
        label: String
    ) -> some View {
        Picker(selection: selection) {
            ForEach(TransitConnectionFilterOperation.allCases, id: \.self) { operation in
                Text(verbatim: operation.localizedTitle).tag(operation)
            }
        } label: {
            Text(verbatim: label)
        }
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(Text(verbatim: label))
    }

    /// Routes operation changes through the model while retaining the selected means of transport.
    private func transportModeFilterOperationBinding(
        for option: Binding<JourneyOptionEntry>
    ) -> Binding<TransitConnectionTransportModeFilterOperation> {
        let optionID = option.wrappedValue.id
        return Binding(
            get: {
                model.journeyOptions.first { $0.id == optionID }?.transportModeFilterOperation ??
                    .only
            },
            set: { model.setTransportModeFilterOperation($0, for: optionID) }
        )
    }

    /// Routes grouped transport selections through the model so each mode remains unique across rows.
    private func transportModeBinding(
        for option: Binding<JourneyOptionEntry>
    ) -> Binding<TransitConnectionTransportMode> {
        let optionID = option.wrappedValue.id
        return Binding(
            get: {
                model.journeyOptions.first { $0.id == optionID }?.transportMode ??
                    .highestQualityTrain
            },
            set: { model.setTransportMode($0, for: optionID) }
        )
    }

    /// Keeps all transfer limits under one repeatable condition while retaining each value editor.
    @ViewBuilder
    private func transferConstraintValue(option: Binding<JourneyOptionEntry>) -> some View {
        switch option.wrappedValue.transferConstraint {
        case .maximumTransfers:
            Stepper(
                value: maximumTransfersBinding(for: option),
                in: ConnectionsViewModel.maximumTransferRange
            ) {
                TextField(
                    "Maximum number of transfers",
                    value: maximumTransfersBinding(for: option),
                    format: .number
                )
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .frame(width: JourneyOptionRowLayout.maximumTransfersFieldWidth)
            }
            .fixedSize()
            .accessibilityLabel("Maximum number of transfers")
        case .minimumTransferTime:
            journeyDurationPicker(
                selection: option.minimumTransferTime,
                choices: JourneyDurationChoice.minimumTransferTimes,
                label: option.wrappedValue.transferConstraint.localizedTitle
            )
        case .maximumTransferTime:
            journeyDurationPicker(
                selection: option.maximumTransferTime,
                choices: JourneyDurationChoice.maximumTransferTimes,
                label: option.wrappedValue.transferConstraint.localizedTitle
            )
        }
    }

    /// Presents the supported, currently unused transfer limits after the shared Transfers label.
    private func transferConstraintPicker(
        selection: Binding<JourneyTransferConstraint>,
        choices: [JourneyTransferConstraint],
        label: String
    ) -> some View {
        TruncatingJourneyValuePicker(
            selection: selection,
            choices: choices.map { ($0, $0.localizedTitle) },
            accessibilityLabel: label
        )
        .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
    }

    /// Routes subchoice changes through the model so two rows cannot select the same transfer limit.
    private func transferConstraintBinding(
        for option: Binding<JourneyOptionEntry>
    ) -> Binding<JourneyTransferConstraint> {
        let optionID = option.wrappedValue.id
        return Binding(
            get: {
                model.journeyOptions.first { $0.id == optionID }?.transferConstraint ??
                    .maximumTransfers
            },
            set: { model.setTransferConstraint($0, for: optionID) }
        )
    }

    /// Keeps every walking limit and rule under one repeatable condition with its corresponding value editor.
    @ViewBuilder
    private func walkingConstraintValue(option: Binding<JourneyOptionEntry>) -> some View {
        switch option.wrappedValue.walkingConstraint {
        case .maximumWalkingTime:
            journeyDurationPicker(
                selection: option.maximumWalkingTime,
                choices: JourneyDurationChoice.maximumWalkingTimes,
                label: option.wrappedValue.walkingConstraint.localizedTitle
            )
        case .maximumCityWalkingTime:
            journeyDurationPicker(
                selection: option.maximumCityWalkingTime,
                choices: JourneyDurationChoice.maximumWalkingTimes,
                label: option.wrappedValue.walkingConstraint.localizedTitle
            )
        case .walkToNearbyStops:
            journeyBooleanPicker(
                selection: option.walkToNearbyStops,
                enabledTitle: AppLocalization.string("Also at the beginning/end of journey"),
                disabledTitle: AppLocalization.string("Only during transfers"),
                enabledFirst: true,
                label: option.wrappedValue.walkingConstraint.localizedTitle
            )
        case .sameNameWalkingTransfersOnly:
            journeyBooleanPicker(
                selection: option.sameNameWalkingTransfersOnly,
                enabledTitle: AppLocalization.string("Only stops of the same name"),
                disabledTitle: AppLocalization.string("Between any stops"),
                enabledFirst: false,
                label: option.wrappedValue.walkingConstraint.localizedTitle
            )
        }
    }

    /// Presents every supported, currently unused walking limit or rule after the shared condition label.
    private func walkingConstraintPicker(
        selection: Binding<JourneyWalkingConstraint>,
        choices: [JourneyWalkingConstraint],
        label: String
    ) -> some View {
        TruncatingJourneyValuePicker(
            selection: selection,
            choices: choices.map { ($0, $0.localizedTitle) },
            accessibilityLabel: label
        )
        .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
    }

    /// Routes popup changes through the model so two rows cannot select the same walking subchoice.
    private func walkingConstraintBinding(
        for option: Binding<JourneyOptionEntry>
    ) -> Binding<JourneyWalkingConstraint> {
        let optionID = option.wrappedValue.id
        return Binding(
            get: {
                model.journeyOptions.first { $0.id == optionID }?.walkingConstraint ??
                    .maximumWalkingTime
            },
            set: { model.setWalkingConstraint($0, for: optionID) }
        )
    }

    /// Combines compatible IDOS connection restrictions in one repeatable journey-option kind.
    private func connectionRequirementPicker(
        selection: Binding<JourneyConnectionRequirement>,
        choices: [JourneyConnectionRequirement],
        label: String
    ) -> some View {
        TruncatingJourneyValuePicker(
            selection: selection,
            choices: choices.map { ($0, $0.localizedTitle) },
            accessibilityLabel: label
        )
        .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
        .layoutPriority(-1)
    }

    /// Routes popup changes through the model so two rows cannot select the same requirement.
    private func connectionRequirementBinding(
        for option: Binding<JourneyOptionEntry>
    ) -> Binding<JourneyConnectionRequirement> {
        let optionID = option.wrappedValue.id
        return Binding(
            get: {
                model.journeyOptions.first { $0.id == optionID }?.connectionRequirement ??
                    .wheelchairAccessibleConnectionsOnly
            },
            set: { model.setConnectionRequirement($0, for: optionID) }
        )
    }

    /// Combines compatible IDOS route preferences in one repeatable journey-option kind.
    private func journeyPreferencePicker(
        selection: Binding<JourneyPreference>,
        choices: [JourneyPreference],
        label: String
    ) -> some View {
        TruncatingJourneyValuePicker(
            selection: selection,
            choices: choices.map { ($0, $0.localizedTitle) },
            accessibilityLabel: label
        )
        .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
        .layoutPriority(-1)
    }

    /// Routes popup changes through the model so two rows cannot select the same preference.
    private func journeyPreferenceBinding(
        for option: Binding<JourneyOptionEntry>
    ) -> Binding<JourneyPreference> {
        let optionID = option.wrappedValue.id
        return Binding(
            get: {
                model.journeyOptions.first { $0.id == optionID }?.preference ?? .busyRoutes
            },
            set: { model.setJourneyPreference($0, for: optionID) }
        )
    }

    /// Keeps the app's compact popup values aligned with the discrete durations accepted by IDOS.
    private func journeyDurationPicker(
        selection: Binding<Int>,
        choices: [JourneyDurationChoice],
        label: String
    ) -> some View {
        TruncatingJourneyValuePicker(
            selection: selection,
            choices: choices.map { ($0.minutes, $0.localizedTitle()) },
            accessibilityLabel: label
        )
        .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
        .layoutPriority(-1)
    }

    /// Makes both outcomes of an IDOS Boolean condition explicit in the compact value popup.
    private func journeyBooleanPicker(
        selection: Binding<Bool>,
        enabledTitle: String,
        disabledTitle: String,
        enabledFirst: Bool,
        label: String
    ) -> some View {
        let choices = enabledFirst
            ? [(true, enabledTitle), (false, disabledTitle)]
            : [(false, disabledTitle), (true, enabledTitle)]
        return TruncatingJourneyValuePicker(
            selection: selection,
            choices: choices,
            accessibilityLabel: label
        )
        .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
        .layoutPriority(-1)
    }

    /// Preserves the former stepper's accepted range while presenting the requested number field.
    private func maximumTransfersBinding(for option: Binding<JourneyOptionEntry>) -> Binding<Int> {
        let optionID = option.wrappedValue.id
        return Binding(
            get: {
                model.journeyOptions.first { $0.id == optionID }?.maximumTransfers ?? 0
            },
            set: { model.setMaximumTransfers($0, for: optionID) }
        )
    }

    @ViewBuilder
    private var results: some View {
        switch ConnectionResultsPresentation.resolve(
            isSearching: model.isSearching,
            hasCompletedSearch: model.hasCompletedSearch,
            hasConnections: !model.connections.isEmpty,
            hasError: model.errorMessage != nil
        ) {
        case .searching:
            ProgressView("Searching connections…")
                .frame(maxWidth: .infinity, minHeight: 180)
        case .empty:
            EmptyStateView(
                title: "No connections yet",
                systemImage: "arrow.left.arrow.right",
                description: "Enter a route and start a search."
            )
        case .noResults:
            EmptyStateView(
                title: "No connections found",
                systemImage: "magnifyingglass",
                description: "Try a different time, route, or timetable."
            )
        case .connections:
            let shortestConnectionIDs = ConnectionResultsPresentation.shortestConnectionIDs(
                in: model.connections
            )
            let showsSelectionCheckbox = ConnectionResultsPresentation.showsSelectionCheckboxes(
                optionIsPressed: optionIsPressed,
                hasSelection: !model.selectedConnectionIDs.isEmpty
            )
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(Array(model.connections.enumerated()), id: \.element.appIdentity) { index, connection in
                    let resultTimetable = connection.appTimetable(in: client.timetables)
                    let selection = ConnectionSelection(
                        connection: connection,
                        timetable: resultTimetable
                    )
                    ConnectionCard(
                        number: index + 1,
                        connection: connection,
                        timetable: resultTimetable,
                        client: client,
                        isShortest: shortestConnectionIDs.contains(connection.id),
                        showsConnectionBadges: showsConnectionBadges,
                        showsItemDetails: showsItemDetails,
                        showsServiceInformationText: showsServiceInformationText,
                        showsStopNoteText: showsStopNoteText,
                        isPerformingAction: model.processingEmailConnectionID == connection.appIdentity ||
                            model.processingCalendarConnectionID == connection.appIdentity ||
                            model.processingPDFConnectionID == connection.appIdentity,
                        timeFrameCoordinateSpace: nil,
                        openConnection: {
                            let modifiers = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                            openWindow(
                                id: AppWindow.connectionDetail,
                                value: ConnectionSelection(
                                    connection: selection.connection,
                                    timetable: selection.timetable,
                                    revealsDetailReference: modifiers.contains(.option)
                                )
                            )
                        },
                        openService: { openWindow(id: AppWindow.serviceDetail, value: $0) },
                        performEmailAction: { emailAction in
                            switch emailAction {
                            case .sendViaIDOS:
                                emailSelection = selection
                            case .composeInMail:
                                Task { await model.composeEmailInMail(for: connection) }
                            }
                        },
                        performCalendarAction: { calendarExportAction in
                            Task {
                                await model.performCalendarAction(
                                    calendarExportAction,
                                    for: connection
                                )
                            }
                        },
                        performPDFAction: { pdfExportAction in
                            Task {
                                await model.performPDFAction(
                                    pdfExportAction,
                                    for: connection
                                )
                            }
                        },
                        fallbackServiceDate: TransitRequestFormatting.serviceDate(
                            from: model.date
                        ),
                        openStationTimetable: openStationTimetable,
                        openDepartures: openDepartures,
                        showsSelectionCheckbox: showsSelectionCheckbox,
                        isSelected: Binding(
                            get: { model.selectedConnectionIDs.contains(connection.appIdentity) },
                            set: { model.setConnectionSelected($0, id: connection.appIdentity) }
                        )
                    )
                }
            }
        }
    }
}

/// Expands journey conditions and keeps their Help button visible beside the disclosure.
struct JourneyOptionsDisclosureHeader: View {
    @Binding var isExpanded: Bool

    var body: some View {
        HStack(spacing: 8) {
            DisclosureGroup(isExpanded: $isExpanded) {
                EmptyView()
            } label: {
                Text("Journey options")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation {
                            isExpanded.toggle()
                        }
                    }
            }
            .accessibilityLabel("Journey options")
            AppHelpTopicButton(topic: .advancedSearch)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Bridges the journey-condition selector to the native popup control while retaining a stable catalog width.
struct JourneyOptionKindPicker: NSViewRepresentable {
    @Binding var selection: JourneyOptionKind
    let availableKinds: [JourneyOptionKind]

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> StableWidthPopUpButton {
        let button = StableWidthPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .regular
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectKind(_:))
        button.setAccessibilityLabel(AppLocalization.string("Journey option"))
        return button
    }

    func updateNSView(_ button: StableWidthPopUpButton, context: Context) {
        context.coordinator.selection = $selection
        button.sizingTitles = JourneyOptionKind.localizedCatalogTitles

        let ungroupedKinds = availableKinds.filter { $0.group == nil }
        let sections = JourneyOptionGroup.allCases.compactMap { group -> (
            group: JourneyOptionGroup,
            kinds: [JourneyOptionKind]
        )? in
            let kinds = availableKinds.filter { $0.group == group }
            return kinds.isEmpty ? nil : (group, kinds)
        }

        let representedKinds = button.itemArray.compactMap { item in
            (item.representedObject as? String).flatMap(JourneyOptionKind.init(rawValue:))
        }
        let groupTitles = button.itemArray.compactMap { item -> String? in
            guard !item.isSeparatorItem, item.representedObject == nil else { return nil }
            return item.title
        }
        if representedKinds != availableKinds || groupTitles != sections.map({ $0.group.localizedTitle }) {
            button.removeAllItems()

            for kind in ungroupedKinds {
                let item = NSMenuItem(
                    title: kind.localizedTitle,
                    action: nil,
                    keyEquivalent: ""
                )
                item.representedObject = kind.rawValue
                button.menu?.addItem(item)
            }

            if !ungroupedKinds.isEmpty, !sections.isEmpty {
                button.menu?.addItem(NSMenuItem.separator())
            }

            for (index, section) in sections.enumerated() {
                if index > 0 {
                    button.menu?.addItem(NSMenuItem.separator())
                }

                // Matches timetable-picker groups while keeping the heading distinct and inert on macOS 13.
                let heading: NSMenuItem
                if #available(macOS 14.0, *) {
                    heading = .sectionHeader(title: section.group.localizedTitle)
                } else {
                    heading = NSMenuItem(
                        title: section.group.localizedTitle,
                        action: nil,
                        keyEquivalent: ""
                    )
                    heading.isEnabled = false
                    heading.attributedTitle = NSAttributedString(
                        string: section.group.localizedTitle,
                        attributes: [
                            .font: NSFont.systemFont(
                                ofSize: NSFont.smallSystemFontSize,
                                weight: .semibold
                            ),
                            .foregroundColor: NSColor.secondaryLabelColor,
                        ]
                    )
                }
                button.menu?.addItem(heading)

                for kind in section.kinds {
                    // Add directly to the menu so a selectable Transfers item can coexist with
                    // the identically titled Transfers section heading.
                    let item = NSMenuItem(
                        title: kind.localizedTitle,
                        action: nil,
                        keyEquivalent: ""
                    )
                    item.representedObject = kind.rawValue
                    button.menu?.addItem(item)
                }
            }
        }

        if let item = button.itemArray.first(where: { $0.representedObject as? String == selection.rawValue }) {
            button.select(item)
        }
        button.setAccessibilityValue(selection.localizedTitle)
        button.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView button: StableWidthPopUpButton,
        context: Context
    ) -> CGSize? {
        button.intrinsicContentSize
    }

    /// Passes the selected native menu item back into the SwiftUI row binding.
    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<JourneyOptionKind>

        init(selection: Binding<JourneyOptionKind>) {
            self.selection = selection
        }

        @objc func selectKind(_ sender: NSPopUpButton) {
            guard let rawValue = sender.selectedItem?.representedObject as? String,
                  let kind = JourneyOptionKind(rawValue: rawValue)
            else { return }

            selection.wrappedValue = kind
        }
    }
}

/// Presents a complete value catalog while allowing the selected title to contract at the window minimum.
struct TruncatingJourneyValuePicker<Value: Hashable & Sendable>: NSViewRepresentable {
    struct Choice: Equatable {
        let value: Value
        let title: String
    }

    @Binding private var selection: Value
    private let choices: [Choice]
    private let accessibilityLabel: String

    init(
        selection: Binding<Value>,
        choices: [(Value, String)],
        accessibilityLabel: String
    ) {
        _selection = selection
        self.choices = choices.map { Choice(value: $0.0, title: $0.1) }
        self.accessibilityLabel = accessibilityLabel
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection, choices: choices)
    }

    func makeNSView(context: Context) -> StableWidthPopUpButton {
        let button = StableWidthPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .regular
        button.usesSizingTitlesAsIntrinsicWidth = true
        button.minimumIntrinsicWidth = JourneyOptionRowLayout.minimumFlexibleValueWidth
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.cell?.lineBreakMode = .byTruncatingTail
        button.cell?.truncatesLastVisibleLine = true
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectValue(_:))
        return button
    }

    func updateNSView(_ button: StableWidthPopUpButton, context: Context) {
        context.coordinator.selection = $selection
        context.coordinator.choices = choices

        let titles = choices.map(\.title)
        if button.itemTitles != titles {
            button.removeAllItems()
            button.addItems(withTitles: titles)
        }

        if let selectedIndex = choices.firstIndex(where: { $0.value == selection }) {
            button.selectItem(at: selectedIndex)
        }
        let selectedTitle = choices.first(where: { $0.value == selection })?.title
        button.sizingTitles = selectedTitle.map { [$0] } ?? []
        button.setAccessibilityLabel(accessibilityLabel)
        button.setAccessibilityValue(selectedTitle)
        button.toolTip = selectedTitle
        button.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView button: StableWidthPopUpButton,
        context: Context
    ) -> CGSize? {
        let intrinsicSize = button.intrinsicContentSize
        return CGSize(
            width: min(proposal.width ?? intrinsicSize.width, intrinsicSize.width),
            height: intrinsicSize.height
        )
    }

    /// Maps the selected menu index back to its strongly typed product value.
    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<Value>
        var choices: [Choice]

        init(selection: Binding<Value>, choices: [Choice]) {
            self.selection = selection
            self.choices = choices
        }

        @objc func selectValue(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard choices.indices.contains(index) else { return }
            selection.wrappedValue = choices[index].value
        }
    }
}

/// Bridges the detailed means-of-transport selector to a native popup with inert group headings.
struct JourneyTransportModePicker: NSViewRepresentable {
    @Binding var selection: TransitConnectionTransportMode
    let availableModes: [TransitConnectionTransportMode]

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> StableWidthPopUpButton {
        let button = StableWidthPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .regular
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.cell?.lineBreakMode = .byTruncatingTail
        button.cell?.truncatesLastVisibleLine = true
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectMode(_:))
        button.setAccessibilityLabel(AppLocalization.string("Means of transport"))
        return button
    }

    func updateNSView(_ button: StableWidthPopUpButton, context: Context) {
        context.coordinator.selection = $selection
        button.sizingTitles = TransitConnectionTransportMode.localizedCatalogTitles

        let sections = TransitConnectionTransportModeGroup.allCases.compactMap { group -> (
            group: TransitConnectionTransportModeGroup,
            modes: [TransitConnectionTransportMode]
        )? in
            let modes = availableModes.filter { $0.group == group }
            return modes.isEmpty ? nil : (group, modes)
        }
        let representedModes = button.itemArray.compactMap { item in
            (item.representedObject as? String).flatMap(
                TransitConnectionTransportMode.init(rawValue:)
            )
        }
        let groupTitles = button.itemArray.compactMap { item -> String? in
            guard !item.isSeparatorItem, item.representedObject == nil else { return nil }
            return item.title
        }

        if representedModes != availableModes ||
            groupTitles != sections.map({ $0.group.localizedTitle }) {
            button.removeAllItems()

            for (index, section) in sections.enumerated() {
                if index > 0 {
                    button.menu?.addItem(NSMenuItem.separator())
                }

                let heading: NSMenuItem
                if #available(macOS 14.0, *) {
                    heading = .sectionHeader(title: section.group.localizedTitle)
                } else {
                    heading = NSMenuItem(
                        title: section.group.localizedTitle,
                        action: nil,
                        keyEquivalent: ""
                    )
                    heading.isEnabled = false
                    heading.attributedTitle = NSAttributedString(
                        string: section.group.localizedTitle,
                        attributes: [
                            .font: NSFont.systemFont(
                                ofSize: NSFont.smallSystemFontSize,
                                weight: .semibold
                            ),
                            .foregroundColor: NSColor.secondaryLabelColor,
                        ]
                    )
                }
                button.menu?.addItem(heading)

                for mode in section.modes {
                    let item = NSMenuItem(
                        title: mode.localizedTitle,
                        action: nil,
                        keyEquivalent: ""
                    )
                    item.representedObject = mode.rawValue
                    button.menu?.addItem(item)
                }
            }
        }

        if let item = button.itemArray.first(where: {
            $0.representedObject as? String == selection.rawValue
        }) {
            button.select(item)
        }
        button.setAccessibilityValue(selection.localizedTitle)
        button.toolTip = selection.localizedTitle
        button.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView button: StableWidthPopUpButton,
        context: Context
    ) -> CGSize? {
        let intrinsicSize = button.intrinsicContentSize
        return CGSize(
            width: min(proposal.width ?? intrinsicSize.width, intrinsicSize.width),
            height: intrinsicSize.height
        )
    }

    /// Passes the selected detailed mode back into the SwiftUI journey-option row.
    @MainActor
    final class Coordinator: NSObject {
        var selection: Binding<TransitConnectionTransportMode>

        init(selection: Binding<TransitConnectionTransportMode>) {
            self.selection = selection
        }

        @objc func selectMode(_ sender: NSPopUpButton) {
            guard let rawValue = sender.selectedItem?.representedObject as? String,
                  let mode = TransitConnectionTransportMode(rawValue: rawValue)
            else {
                return
            }
            selection.wrappedValue = mode
        }
    }
}

/// Uses the complete localized catalog as a stable, selection-independent sizing reference.
final class StableWidthPopUpButton: NSPopUpButton {
    /// Allows flexible value controls to size from a selected-title catalog while their menus retain every full title.
    var usesSizingTitlesAsIntrinsicWidth = false {
        didSet {
            guard usesSizingTitlesAsIntrinsicWidth != oldValue else { return }
            invalidateIntrinsicContentSize()
        }
    }

    /// Makes a compact popup's readable footprint part of its bezel instead of invisible surrounding space.
    var minimumIntrinsicWidth: CGFloat = 0 {
        didSet {
            guard minimumIntrinsicWidth != oldValue else { return }
            invalidateIntrinsicContentSize()
        }
    }

    var sizingTitles: [String] = [] {
        didSet {
            guard sizingTitles != oldValue else { return }
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        let nativeSize = super.intrinsicContentSize
        guard !sizingTitles.isEmpty else {
            return NSSize(
                width: max(minimumIntrinsicWidth, nativeSize.width),
                height: nativeSize.height
            )
        }

        let sizingWidth = Self.catalogWidth(
            for: sizingTitles,
            controlSize: controlSize,
            bezelStyle: bezelStyle,
            font: font
        )
        let preferredWidth = usesSizingTitlesAsIntrinsicWidth
            ? sizingWidth
            : max(nativeSize.width, sizingWidth)
        return NSSize(
            width: max(minimumIntrinsicWidth, preferredWidth),
            height: nativeSize.height
        )
    }

    /// Measures the same native popup chrome used by both condition and value selectors.
    static func catalogWidth(
        for titles: [String],
        controlSize: NSControl.ControlSize = .regular,
        bezelStyle: NSButton.BezelStyle = .rounded,
        font: NSFont? = nil
    ) -> CGFloat {
        let sizingButton = NSPopUpButton(frame: .zero, pullsDown: false)
        sizingButton.controlSize = controlSize
        sizingButton.bezelStyle = bezelStyle
        sizingButton.font = font
        sizingButton.addItems(withTitles: titles)
        return sizingButton.intrinsicContentSize.width
    }
}

/// Carries a complete connection and its timetable into an independent restorable window.
struct ConnectionSelection: Codable, Hashable, Identifiable {
    let connection: TransitConnection
    let timetable: TransitTimetable
    let revealsDetailReference: Bool

    /// Routes restored windows through the immutable owner of the selected result.
    var dataSourceID: TransitDataSourceID {
        connection.dataSourceID
    }

    /// Qualifies the provider-owned result identifier so different sources can safely reuse the same value.
    var id: AppTransitValueIdentity {
        connection.appIdentity
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.connection == rhs.connection && lhs.timetable == rhs.timetable
            && lhs.revealsDetailReference == rhs.revealsDetailReference
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(revealsDetailReference)
    }

    init(connection: TransitConnection, timetable: TransitTimetable, revealsDetailReference: Bool = false) {
        self.connection = connection
        self.timetable = connection.appTimetable(in: [timetable])
        self.revealsDetailReference = revealsDetailReference
    }

    func detailReference(baseURL: URL) -> ConnectionDetailReference? {
        guard revealsDetailReference else { return nil }
        return ConnectionDetailReference(connection: connection, baseURL: baseURL)
    }

    private enum CodingKeys: String, CodingKey {
        case connection
        case timetable
        case revealsDetailReference
    }

    private enum ConnectionCodingKeys: String, CodingKey {
        case timetableIdentifier
    }

    /// Restores the legacy IDOS representation that scoped the connection only through its sibling timetable.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var connection = try container.decode(TransitConnection.self, forKey: .connection)
        let timetable = try container.decode(TransitTimetable.self, forKey: .timetable)
        let encodedConnection = try container.nestedContainer(
            keyedBy: ConnectionCodingKeys.self,
            forKey: .connection
        )

        if connection.dataSourceID == .idos,
           timetable.dataSourceID == .idos,
           !encodedConnection.contains(.timetableIdentifier),
           timetable.identifier != TransitTimetable.defaultTimetable.identifier {
            connection.timetableIdentifier = timetable.identifier
        }

        let revealsDetailReference = try container.decodeIfPresent(Bool.self, forKey: .revealsDetailReference) ?? false
        self.init(connection: connection, timetable: timetable, revealsDetailReference: revealsDetailReference)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(connection, forKey: .connection)
        try container.encode(timetable, forKey: .timetable)
        try container.encode(revealsDetailReference, forKey: .revealsDetailReference)
    }
}

/// Extracts the same timetable-and-token reference accepted by the Kaštan CLI.
struct ConnectionDetailReference {
    let value: String

    init?(connection: TransitConnection, baseURL: URL) {
        guard connection.dataSourceID == .idos, let permalink = connection.shareURL else { return nil }
        self.init(permalink: permalink, baseURL: baseURL)
    }

    init?(permalink: String, baseURL: URL) {
        guard let url = URL(string: permalink, relativeTo: baseURL)?.absoluteURL,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == baseURL.scheme?.lowercased(),
              components.host?.lowercased() == baseURL.host?.lowercased(),
              components.port == baseURL.port, components.user == nil, components.password == nil
        else { return nil }

        var path = components.path.split(separator: "/")
        if path.first == "en" { path.removeFirst() }
        let tokens = components.queryItems?.filter { $0.name == "p" } ?? []
        guard path.count == 3, path[1] == "spojeni", path[2] == "prehled",
              tokens.count == 1, let token = tokens[0].value, !token.isEmpty,
              path[0].unicodeScalars.allSatisfy(Self.slugCharacters.contains),
              token.unicodeScalars.allSatisfy(Self.tokenCharacters.contains)
        else { return nil }

        value = "\(path[0].lowercased()):\(token)"
    }

    @MainActor
    func copy(to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(value, forType: .string)
    }

    private static let slugCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-"
    )
    private static let tokenCharacters = slugCharacters.union(CharacterSet(charactersIn: "._~:+/="))
}

private struct ConnectionDetailReferenceButton: View {
    let reference: ConnectionDetailReference
    @State private var wasCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Detail reference")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button {
                wasCopied = reference.copy()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: reference.value)
                        .font(.system(.caption, design: .monospaced))
                        .multilineTextAlignment(.leading)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: wasCopied ? "checkmark" : "doc.on.doc")
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .help(wasCopied ? Text("Detail reference copied") : Text("Copy detail reference"))
            .accessibilityLabel(wasCopied ? Text("Detail reference copied") : Text("Copy detail reference"))
            .accessibilityValue(Text(verbatim: reference.value))
        }
    }
}

/// Moves a connection's time range into its window title exactly when the content label has scrolled away.
enum ConnectionWindowTitlePresentation {
    static func title(for connection: TransitConnection, timeIsUnderTitle: Bool) -> String {
        let route = "\(connection.departureStation) → \(connection.arrivalStation)"
        guard timeIsUnderTitle else { return route }

        return "\(route) · \(connection.departureTime) → \(connection.arrivalTime)"
    }

    static func timeIsUnderTitle(frame: CGRect?) -> Bool {
        (frame?.maxY ?? 1) <= 0
    }
}

private struct ConnectionTimeFramePreferenceKey: PreferenceKey {
    static let defaultValue: CGRect? = nil

    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = nextValue() ?? value
    }
}

/// Applies the offset of each endpoint's own service without carrying delays across transfers or walks.
struct ConnectionResultTimes: View {
    let connection: TransitConnection

    var departurePunctuality: ResultMetadata.Punctuality? {
        punctuality(for: connection.legs.first, event: \.departureTime, at: connection.departureTime)
    }

    var arrivalPunctuality: ResultMetadata.Punctuality? {
        punctuality(for: connection.legs.last, event: \.arrivalTime, at: connection.arrivalTime)
    }

    var hasAdjustedTime: Bool {
        departurePunctuality?.adjustedTime(connection.departureTime) != nil ||
            arrivalPunctuality?.adjustedTime(connection.arrivalTime) != nil
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            ScheduledResultTime(scheduled: connection.departureTime, punctuality: departurePunctuality)
            Text("→")
            ScheduledResultTime(scheduled: connection.arrivalTime, punctuality: arrivalPunctuality)
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func punctuality(
        for leg: TransitConnectionLeg?,
        event: KeyPath<TransitConnectionLeg, String>,
        at scheduled: String
    ) -> ResultMetadata.Punctuality? {
        guard let leg, leg.transportMode != .walk,
              let time = TransitRequestFormatting.serviceTime(from: scheduled),
              TransitRequestFormatting.serviceTime(from: leg[keyPath: event]) == time
        else { return nil }
        return ResultMetadata.punctuality(leg.delay)
    }
}

/// Contains one complete journey and offers its summary as a direct new-window shortcut.
struct ConnectionCard: View {
    @Environment(\.showsLiveDelays) private var showsLiveDelays
    let number: Int?
    let connection: TransitConnection
    let timetable: TransitTimetable
    let client: any TransitDataSource
    let isShortest: Bool
    let showsConnectionBadges: Bool
    let showsItemDetails: Bool
    let showsServiceInformationText: Bool
    let showsStopNoteText: Bool
    let isPerformingAction: Bool
    let timeFrameCoordinateSpace: String?
    let openConnection: (() -> Void)?
    /// Settings presents the same leg content without service buttons or a dimmed disabled state.
    let openService: ((ServiceSelection) -> Void)?
    let performEmailAction: (ConnectionEmailAction) -> Void
    let performCalendarAction: (CalendarExportAction) -> Void
    let performPDFAction: (PDFExportAction) -> Void
    let fallbackServiceDate: TransitDate?
    let openStationTimetable: ((StationTimetableSelection, StationTimetableOpenDestination) -> Void)?
    let openDepartures: ((DepartureSearchSelection, DepartureSearchOpenDestination) -> Void)?
    var showsTimeRange = true
    var detailReference: ConnectionDetailReference? = nil
    var showsSelectionCheckbox = false
    var isSelected: Binding<Bool>? = nil
    @State private var suppressesPrimaryAction = false
    @State private var isPreviewPresented = false

    @ViewBuilder
    var body: some View {
        if openConnection != nil {
            cardContent
                .contentShape(Rectangle())
                .contextMenu {
                    actionMenuContent
                }
        } else {
            cardContent
        }
    }

    private var cardContent: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    summary
                    if openConnection != nil {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            if showsSelectionCheckbox, let number, let isSelected {
                                Toggle(isOn: isSelected) {
                                    Text(AppLocalization.string("Select connection %lld", number))
                                }
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                            }
                            Menu {
                                actionMenuContent
                                if let reference = actionMenuDetailReference {
                                    Button {
                                        _ = reference.copy()
                                    } label: {
                                        Label("Copy detail reference", systemImage: "doc.on.doc")
                                    }
                                }
                            } label: {
                                if isPerformingAction {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "ellipsis.circle")
                                }
                            }
                            .menuStyle(.borderlessButton)
                        }
                    }
                }

                if !connection.legs.isEmpty {
                    Divider()
                    VStack(spacing: 0) {
                        ForEach(Array(connection.legs.enumerated()), id: \.offset) { index, leg in
                            ConnectionLegRow(
                                leg: leg,
                                connection: connection,
                                timetable: timetable,
                                client: client,
                                showsItemDetails: showsItemDetails,
                                showsServiceInformationText: showsServiceInformationText,
                                showsStopNoteText: showsStopNoteText,
                                openService: openService,
                                fallbackServiceDate: fallbackServiceDate,
                                openStationTimetable: openStationTimetable,
                                openDepartures: openDepartures
                            )
                            .alternatingRowBackground(at: index)
                            .id("\(index):\(leg.id ?? "unavailable")")
                            if index < connection.legs.count - 1 {
                                Divider()
                                    .padding(.leading, 30)
                            }
                        }
                    }
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var summary: some View {
        if let openConnection {
            Button {
                guard !suppressesPrimaryAction else {
                    suppressesPrimaryAction = false
                    return
                }
                openConnection()
            } label: {
                summaryContent
                    .contentShape(Rectangle())
                    .forceClickPreview(
                        size: ResultPreviewLayout.connectionSize,
                        suppressesPrimaryAction: $suppressesPrimaryAction,
                        isPresented: $isPreviewPresented
                    ) {
                        ConnectionDetailView(
                            selection: ConnectionSelection(connection: connection, timetable: timetable),
                            client: client,
                            showsConnectionBadges: showsConnectionBadges,
                            showsItemDetails: showsItemDetails,
                            showsServiceInformationText: showsServiceInformationText,
                            showsStopNoteText: showsStopNoteText,
                            presentation: .preview
                        )
                    }
            }
            .buttonStyle(.plain)
        } else {
            summaryContent
        }
    }

    private var summaryContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            summaryHeader

            if let detailReference {
                ConnectionDetailReferenceButton(reference: detailReference)
            }

            if ConnectionResultsPresentation.showsRouteSummary(for: connection) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        StopNamePresentation.text(connection.departureStation)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)
                        Spacer()
                        StopNamePresentation.text(connection.arrivalStation)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        StopNamePresentation.text(connection.departureStation)
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down")
                                .foregroundStyle(.secondary)
                            StopNamePresentation.text(connection.arrivalStation)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var summaryHeader: some View {
        if showsTimeRange && showsLiveDelays && ConnectionResultTimes(connection: connection).hasAdjustedTime {
            ViewThatFits(in: .horizontal) {
                singleLineSummary
                VStack(alignment: .leading, spacing: 4) {
                    summaryHeading
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        summaryMetadata
                    }
                }
            }
        } else {
            singleLineSummary
        }
    }

    private var singleLineSummary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            summaryHeading
            summaryMetadata
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var summaryHeading: some View {
        if number != nil || showsTimeRange {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                if let number {
                    Text(AppLocalization.string("Connection %lld", number))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if showsTimeRange {
                    ConnectionResultTimes(connection: connection)
                        .font(.title2.bold().monospacedDigit())
                        .background {
                            if let timeFrameCoordinateSpace {
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: ConnectionTimeFramePreferenceKey.self,
                                        value: geometry.frame(in: .named(timeFrameCoordinateSpace))
                                    )
                                }
                            }
                        }
                }
            }
            .layoutPriority(2)
        }
    }

    @ViewBuilder
    private var summaryMetadata: some View {
        let details = [IDOSText.duration(connection.duration), ConnectionResultsPresentation.transferSummary(for: connection)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
        if !details.isEmpty {
            Text(details)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
        }
        ForEach(
            ConnectionBadgePresentation.visibleKinds(
                showsBadges: showsConnectionBadges,
                isDirect: connection.legs.count <= 1,
                isShortest: isShortest
            ),
            id: \.self
        ) { kind in
            AdaptiveConnectionBadge(kind: kind)
        }
    }

    private var connectionActionURL: URL? {
        connection.shareURL.flatMap(AppLanguagePreference.localizedResultURL)
    }

    private var connectionShareText: String {
        CLIPlainTextPresentation().connection(connection, timetable: timetable)
    }

    private var actionMenuDetailReference: ConnectionDetailReference? {
        let baseURL = (client as? IDOSDataSource)?.baseURL ?? IDOSDataSource().baseURL
        return ConnectionDetailReference(connection: connection, baseURL: baseURL)
    }

    private var actionMenuContent: some View {
        ConnectionContextMenuContent(
            availability: .connection(client.descriptor),
            permanentLink: connectionActionURL,
            shareText: connectionShareText,
            isPerformingAction: isPerformingAction,
            isSelected: isSelected,
            openStationTimetable: connectionStationTimetableAction,
            openDepartures: connectionDepartureAction,
            openArrivals: connectionArrivalAction,
            performEmailAction: performEmailAction,
            performCalendarAction: performCalendarAction,
            performPDFAction: performPDFAction
        )
    }

    private var connectionStationTimetableAction: ((StationTimetableOpenDestination) -> Void)? {
        guard let selection = StationTimetableSelectionFactory.connection(
            connection,
            timetable: timetable,
            fallbackServiceDate: fallbackServiceDate,
            client: client
        ), let openStationTimetable else {
            return nil
        }

        return { destination in
            openStationTimetable(selection, destination)
        }
    }

    private var connectionDepartureAction: ((DepartureSearchOpenDestination) -> Void)? {
        guard let selection = DepartureSearchSelectionFactory.connection(
            connection,
            timetable: timetable,
            fallbackServiceDate: fallbackServiceDate,
            client: client
        ), let openDepartures else {
            return nil
        }

        return { destination in
            openDepartures(selection, destination)
        }
    }

    private var connectionArrivalAction: ((DepartureSearchOpenDestination) -> Void)? {
        guard let selection = DepartureSearchSelectionFactory.connection(
            connection,
            timetable: timetable,
            fallbackServiceDate: fallbackServiceDate,
            isArrival: true,
            client: client
        ), let openDepartures else {
            return nil
        }

        return { destination in
            openDepartures(selection, destination)
        }
    }
}

/// Recreates action state whenever an existing detail scene is retargeted to another connection.
struct ConnectionDetailWindowContent: View {
    let selection: ConnectionSelection
    let client: any TransitDataSource
    let showsConnectionBadges: Bool
    let showsItemDetails: Bool
    let showsServiceInformationText: Bool
    let showsStopNoteText: Bool

    var body: some View {
        ConnectionDetailView(
            selection: selection,
            client: client,
            showsConnectionBadges: showsConnectionBadges,
            showsItemDetails: showsItemDetails,
            showsServiceInformationText: showsServiceInformationText,
            showsStopNoteText: showsStopNoteText
        )
        .id(selection)
    }
}

/// Uses the same card and disclosure header in connection and service details.
struct DetailDisclosureSection<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        GroupBox {
            DisclosureGroup(isExpanded: $isExpanded) {
                content()
                    .textSelection(.enabled)
                    .padding(.top, 8)
            } label: {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: systemImage)
                        .frame(width: 18)
                }
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation { isExpanded.toggle() }
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Presents the provider's notes for the complete itinerary in a single selectable disclosure.
struct ConnectionInformationSection: View {
    let information: [TransitConnectionInformation]
    @Binding var isExpanded: Bool

    var body: some View {
        DetailDisclosureSection(title: "Connection information", systemImage: "info.circle", isExpanded: $isExpanded) {
            Text(NoteText.linkedContent(information))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineSpacing(ServiceNotesView.informationLineSpacing)
        }
    }
}

/// Shows the provider's published restriction details without requiring a disclosure click.
struct TrafficRestrictionsSection: View {
    fileprivate static let backgroundTint = Color.orange.opacity(0.12)

    let restrictions: [TransitConnectionInformation]
    let showsSymbolsAsText: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if !showsSymbolsAsText {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                }
                Text("Traffic restrictions")
                    .accessibilityAddTraits(.isHeader)
            }
            .font(.headline)

            Text(Self.formattedContent(restrictions))
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(4)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.backgroundTint, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Breaks a trailing list of route links into selectable bullet lines while preserving their destinations.
    static func formattedContent(_ restrictions: [TransitConnectionInformation]) -> AttributedString {
        var result = AttributedString()
        for (index, restriction) in restrictions.enumerated() {
            if index > 0 { result += AttributedString("\n") }
            let note = noteWithRouteDashes(restriction)
            let links = note.runs.filter { $0.link != nil }.map(\.range)
            guard let first = links.first, let last = links.last,
                  links.count == restriction.links.count,
                  zip(links, links.dropFirst()).allSatisfy({ previous, next in
                      note[previous.upperBound..<next.lowerBound].characters.allSatisfy {
                          $0.isWhitespace || $0 == "," || $0 == ";"
                      }
                  })
            else {
                result += note
                continue
            }

            let introduction = String(note[..<first.lowerBound].characters).trimmingCharacters(in: .whitespacesAndNewlines)
            let ending = String(note[last.upperBound...].characters).trimmingCharacters(in: .whitespacesAndNewlines)
            guard introduction.hasSuffix(":"), ending.isEmpty || ending == "." else {
                result += note
                continue
            }

            result += AttributedString(introduction)
            for link in links {
                result += AttributedString("\n • ") + AttributedString(note[link])
            }
            result += AttributedString(ending)
        }
        return result
    }

    /// Applies station-pair typography to provider links, retaining the original prose and link destinations.
    private static func noteWithRouteDashes(_ restriction: TransitConnectionInformation) -> AttributedString {
        let note = NoteText.linkedContent([restriction])
        let routeDestinations = Set(restriction.links.map(\.url))
        return note.runs.reduce(into: AttributedString()) { result, run in
            guard let url = run.link, routeDestinations.contains(url) else {
                result += AttributedString(note[run.range])
                return
            }
            let label = String(note[run.range].characters).replacingOccurrences(of: " - ", with: " – ")
            var linkedLabel = AttributedString(label)
            linkedLabel.mergeAttributes(run.attributes)
            result += linkedLabel
        }
    }
}

/// Presents the provider's basic fares for a connection or an individual service segment.
struct ConnectionFareSection: View {
    let fares: [TransitConnectionFare]
    @Binding var isExpanded: Bool
    var showsSymbolsAsText = SymbolTextPreference.defaultValue

    var body: some View {
        DetailDisclosureSection(title: "Fare", systemImage: "ticket", isExpanded: $isExpanded) {
            fareTable
        }
    }

    private var fareTable: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(Array(fares.enumerated()), id: \.offset) { index, fare in
                if index > 0 {
                    Divider()
                        .gridCellUnsizedAxes(.horizontal)
                        .padding(.vertical, 4)
                }
                GridRow(alignment: .firstTextBaseline) {
                    Text("Section")
                        .fontWeight(.semibold)
                    Text(verbatim: fare.section.replacingOccurrences(of: " > ", with: " → "))
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(fare.tariffs.enumerated()), id: \.offset) { _, tariff in
                    GridRow(alignment: .firstTextBaseline) {
                        Text("Tariff")
                            .fontWeight(.semibold)
                        Text(verbatim: FareTariffPresentation.text(tariff, showsSymbolsAsText: showsSymbolsAsText))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Shows one complete connection in its own window with result actions in the native toolbar.
struct ConnectionDetailView: View {
    /// Keeps the adaptive journey card usable at the narrowest supported detail-window size.
    nonisolated static let minimumWindowWidth: CGFloat = 400
    /// Opens complete connections directly in their compact supported layout.
    static let defaultWindowWidth = minimumWindowWidth

    private static let scrollCoordinateSpace = "connection-detail-scroll"

    @Environment(\.openWindow) private var openWindow
    @Environment(\.showsLiveDelays) private var showsLiveDelays
    @StateObject private var actionsModel: ConnectionsViewModel
    @State private var displayedConnection: TransitConnection
    @State private var timeIsUnderTitle = false
    @State private var isEmailPresented = false
    @State private var detail = TransitConnectionDetail()
    @State private var detailLoadError: String?
    @State private var isLoadingDetail = false
    @State private var isRefreshing = false
    @State private var isInformationExpanded = false
    @State private var isFareExpanded = false
    private let selection: ConnectionSelection
    private let presentation: ResultDetailPresentation
    private let client: any TransitDataSource
    private let showsConnectionBadges: Bool
    private let showsItemDetails: Bool
    private let showsServiceInformationText: Bool
    private let showsStopNoteText: Bool

    init(
        selection: ConnectionSelection,
        client: any TransitDataSource,
        showsConnectionBadges: Bool,
        showsItemDetails: Bool,
        showsServiceInformationText: Bool,
        showsStopNoteText: Bool,
        presentation: ResultDetailPresentation = .window
    ) {
        self.selection = selection
        _displayedConnection = State(initialValue: selection.connection)
        self.presentation = presentation
        self.client = client
        self.showsConnectionBadges = showsConnectionBadges
        self.showsItemDetails = showsItemDetails
        self.showsServiceInformationText = showsServiceInformationText
        self.showsStopNoteText = showsStopNoteText
        let actionsModel = ConnectionsViewModel(client: client)
        actionsModel.timetable = selection.timetable
        _actionsModel = StateObject(wrappedValue: actionsModel)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let errorMessage = actionsModel.errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                ConnectionCard(
                    number: nil,
                    connection: displayedConnection,
                    timetable: selection.timetable,
                    client: client,
                    isShortest: false,
                    showsConnectionBadges: showsConnectionBadges,
                    showsItemDetails: showsItemDetails,
                    showsServiceInformationText: showsServiceInformationText,
                    showsStopNoteText: showsStopNoteText,
                    isPerformingAction: isPerformingAction,
                    timeFrameCoordinateSpace: Self.scrollCoordinateSpace,
                    openConnection: nil,
                    openService: { openWindow(id: AppWindow.serviceDetail, value: $0) },
                    performEmailAction: performEmailAction,
                    performCalendarAction: { calendarExportAction in
                        Task {
                            await actionsModel.performCalendarAction(
                                calendarExportAction,
                                for: selection.connection
                            )
                        }
                    },
                    performPDFAction: { pdfExportAction in
                        Task {
                            await actionsModel.performPDFAction(
                                pdfExportAction,
                                for: selection.connection
                            )
                        }
                    },
                    fallbackServiceDate: nil,
                    openStationTimetable: nil,
                    openDepartures: nil,
                    showsTimeRange: !showsPinnedTimeRange,
                    detailReference: detailReference
                )

                if !detail.trafficRestrictions.isEmpty {
                    TrafficRestrictionsSection(
                        restrictions: detail.trafficRestrictions,
                        showsSymbolsAsText: showsServiceInformationText
                    )
                }

                if !detail.information.isEmpty {
                    ConnectionInformationSection(
                        information: detail.information,
                        isExpanded: $isInformationExpanded
                    )
                }

                if !detail.fares.isEmpty {
                    ConnectionFareSection(
                        fares: detail.fares,
                        isExpanded: $isFareExpanded,
                        showsSymbolsAsText: showsServiceInformationText
                    )
                }

                if let detailLoadError {
                    Button("Retry loading connection details") { ResultRefreshAction.run(refreshAction) }
                        .disabled(!refreshAction.isEnabled)
                        .help(detailLoadError)
                }
            }
            .padding(24)
            .pullToRefreshResult(refreshAction)
        }
        .coordinateSpace(name: Self.scrollCoordinateSpace)
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsPinnedTimeRange {
                ConnectionResultTimes(connection: displayedConnection)
                    .font(.title2.bold().monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
        }
        .onPreferenceChange(ConnectionTimeFramePreferenceKey.self) { frame in
            let newValue = ConnectionWindowTitlePresentation.timeIsUnderTitle(frame: frame)
            if timeIsUnderTitle != newValue {
                timeIsUnderTitle = newValue
            }
        }
        .onAppear {
            timeIsUnderTitle = false
        }
        .task {
            await loadDetails()
        }
        .frame(
            minWidth: Self.minimumWindowWidth,
            minHeight: 420
        )
        .navigationTitle(windowTitle)
        .toolbar {
            if presentation == .window {
                ToolbarItem(placement: .primaryAction) {
                    ResultRefreshButton(action: refreshAction)
                        .labelStyle(.iconOnly)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    ForEach(
                        ResultDetailAction.availableActions(
                            canSendByEmail: actionAvailability.canSendByEmail,
                            canAddToCalendar: actionAvailability.canAddToCalendar,
                            canExportPDF: actionAvailability.canExportPDF
                        )
                    ) { action in
                        connectionActionControl(action, url: connectionActionURL)
                    }
                }
            }
        }
        .focusedSceneValue(\.resultDetailCommandContext, resultDetailCommandContext)
        .focusedSceneValue(\.resultRefresh, refreshAction)
        .overlay(alignment: .bottomTrailing) {
            if isRefreshing {
                ProgressView().controlSize(.small).padding()
            }
        }
        .safeAreaInset(edge: .top, alignment: .trailing, spacing: 0) {
            if presentation == .preview, actionAvailability.canExportPDF {
                connectionActionControl(.printPDF, url: nil)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.top, 8)
                    .padding(.trailing, 24)
            }
        }
        .background {
            if presentation == .preview, actionAvailability.canExportPDF {
                PreviewPrintShortcut {
                    resultDetailCommandContext.performPDFAction(.print)
                }
                .frame(width: 0, height: 0)
            }
        }
        .sheet(isPresented: $isEmailPresented) {
            ConnectionEmailView(
                connection: selection.connection,
                timetable: selection.timetable,
                client: client
            )
        }
        .resultActionErrorAlert(actionsModel.actionError) {
            actionsModel.dismissActionError()
        }
    }

    private func loadDetails() async {
        guard !isLoadingDetail, let provider = client as? any TransitConnectionFareProviding else { return }
        isLoadingDetail = true
        defer { isLoadingDetail = false }
        detailLoadError = nil
        let language = AppLanguagePreference.transitLanguage
        do {
            let loaded: TransitConnectionDetail
            if let provider = provider as? any TransitConnectionDetailProviding {
                loaded = try await provider.connectionDetail(
                    for: selection.connection,
                    timetable: selection.timetable,
                    language: language
                )
            } else {
                loaded = TransitConnectionDetail(fares: try await provider.connectionFares(
                    for: selection.connection,
                    timetable: selection.timetable,
                    language: language
                ))
            }
            guard !Task.isCancelled else { return }
            detail = loaded
        } catch {
            guard !Task.isCancelled else { return }
            detailLoadError = AppErrorPresentation.message(for: error)
        }
    }

    private var refreshAction: ResultRefreshAction {
        ResultRefreshAction(isEnabled: !isLoadingDetail && !isRefreshing && client is any TransitConnectionFareProviding) {
            Task { await refresh() }
        }
    }

    private func refresh() async {
        guard refreshAction.isEnabled else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        async let delays: Void = refreshLiveDelays()
        await loadDetails()
        await delays
    }

    private func refreshLiveDelays() async {
        guard showsLiveDelays else { return }
        var connection = displayedConnection
        await withTaskGroup(of: (Int, String?).self) { group in
            for (index, leg) in connection.legs.enumerated() {
                guard let service = ServiceSelection(leg: leg, timetable: selection.timetable),
                      let position = IDOSServicePositionRequest(selection: service, client: client)
                else { continue }
                group.addTask { (index, await position.refreshDelay()) }
            }
            for await (index, delay) in group {
                if let delay { connection.legs[index].delay = delay }
            }
        }
        guard !Task.isCancelled else { return }
        displayedConnection = connection
    }

    private var showsPinnedTimeRange: Bool {
        showsLiveDelays && ConnectionResultTimes(connection: displayedConnection).hasAdjustedTime
    }

    private var detailReference: ConnectionDetailReference? {
        guard presentation == .window else { return nil }
        let baseURL = (client as? IDOSDataSource)?.baseURL ?? IDOSDataSource().baseURL
        return selection.detailReference(baseURL: baseURL)
    }

    private var windowTitle: String {
        ConnectionWindowTitlePresentation.title(
            for: displayedConnection,
            timeIsUnderTitle: timeIsUnderTitle && !showsPinnedTimeRange
        )
    }

    private var connectionActionURL: URL? {
        selection.connection.shareURL.flatMap(AppLanguagePreference.localizedResultURL)
    }

    private var connectionShareText: String {
        CLIPlainTextPresentation().connection(
            displayedConnection,
            timetable: selection.timetable
        )
    }

    private var actionAvailability: ResultDetailActionAvailability {
        .connection(client.descriptor)
    }

    private var isPerformingAction: Bool {
        actionsModel.processingEmailConnectionID == selection.connection.appIdentity ||
            actionsModel.processingCalendarConnectionID == selection.connection.appIdentity ||
            actionsModel.processingPDFConnectionID == selection.connection.appIdentity
    }

    private func performEmailAction(_ action: ConnectionEmailAction) {
        switch action {
        case .sendViaIDOS:
            isEmailPresented = true
        case .composeInMail:
            Task { await actionsModel.composeEmailInMail(for: selection.connection) }
        }
    }

    private var resultDetailCommandContext: ResultDetailCommandContext {
        ResultDetailCommandContext(
            hasLoadedResult: true,
            isPerformingAction: isPerformingAction,
            permanentLink: connectionActionURL,
            shareText: connectionShareText,
            availability: actionAvailability,
            performEmailAction: performEmailAction,
            performCalendarAction: { calendarExportAction in
                Task {
                    await actionsModel.performCalendarAction(
                        calendarExportAction,
                        for: selection.connection
                    )
                }
            },
            performPDFAction: { pdfExportAction in
                Task {
                    await actionsModel.performPDFAction(
                        pdfExportAction,
                        for: selection.connection
                    )
                }
            }
        )
    }

    /// Renders each connection action as an independent native toolbar control.
    @ViewBuilder
    private func connectionActionControl(
        _ action: ResultDetailAction,
        url: URL?
    ) -> some View {
        switch action {
        case .sendByEmail:
            ConnectionEmailButton(
                placement: .toolbar,
                canComposeInMail: actionAvailability.canComposeConnectionEmailInMail,
                perform: performEmailAction
            ) { emailAction in
                emailActionLabel(
                    action,
                    emailAction: emailAction,
                    isPerforming: actionsModel.processingEmailConnectionID == selection.connection.appIdentity
                )
            }
            .disabled(isPerformingAction)
        case .addToCalendar:
            CalendarExportButton(placement: .toolbar) { calendarExportAction in
                Task {
                    await actionsModel.performCalendarAction(
                        calendarExportAction,
                        for: selection.connection
                    )
                }
            } label: { calendarExportAction in
                exportActionLabel(
                    action,
                    calendarExportAction: calendarExportAction,
                    isPerforming: actionsModel.processingCalendarConnectionID == selection.connection.appIdentity
                )
            }
            .disabled(isPerformingAction)
        case .printPDF:
            PDFExportButton(placement: .toolbar) { pdfExportAction in
                Task {
                    await actionsModel.performPDFAction(
                        pdfExportAction,
                        for: selection.connection
                    )
                }
            } label: { pdfExportAction in
                exportActionLabel(
                    action,
                    pdfExportAction: pdfExportAction,
                    isPerforming: actionsModel.processingPDFConnectionID == selection.connection.appIdentity
                )
            }
            .disabled(isPerformingAction)
        case .share:
            ResultShareButton(
                link: url,
                text: connectionShareText,
                placement: .toolbar
            ) { sharingAction in
                connectionActionLabel(action, sharingAction: sharingAction)
            }
            .disabled(isPerformingAction)
        }
    }

    @ViewBuilder
    private func emailActionLabel(
        _ action: ResultDetailAction,
        emailAction: ConnectionEmailAction,
        isPerforming: Bool
    ) -> some View {
        if isPerforming {
            ProgressView()
                .controlSize(.small)
        } else {
            connectionActionLabel(action, emailAction: emailAction)
        }
    }

    @ViewBuilder
    private func exportActionLabel(
        _ action: ResultDetailAction,
        calendarExportAction: CalendarExportAction = .addToCalendar,
        pdfExportAction: PDFExportAction = .print,
        isPerforming: Bool
    ) -> some View {
        if isPerforming {
            ProgressView()
                .controlSize(.small)
        } else {
            connectionActionLabel(
                action,
                calendarExportAction: calendarExportAction,
                pdfExportAction: pdfExportAction
            )
        }
    }

    private func connectionActionLabel(
        _ action: ResultDetailAction,
        emailAction: ConnectionEmailAction = .sendViaIDOS,
        calendarExportAction: CalendarExportAction = .addToCalendar,
        pdfExportAction: PDFExportAction = .print,
        sharingAction: ResultSharingAction = .link
    ) -> some View {
        Label(
            action.title(
                emailAction: emailAction,
                calendarExportAction: calendarExportAction,
                pdfExportAction: pdfExportAction,
                sharingAction: sharingAction
            ),
            systemImage: action.systemImage(
                emailAction: emailAction,
                calendarExportAction: calendarExportAction,
                pdfExportAction: pdfExportAction,
                sharingAction: sharingAction
            )
        )
            .labelStyle(.iconOnly)
    }
}

private struct ConnectionLegRow: View {
    let leg: TransitConnectionLeg
    let connection: TransitConnection
    let timetable: TransitTimetable
    let client: any TransitDataSource
    let showsItemDetails: Bool
    let showsServiceInformationText: Bool
    let showsStopNoteText: Bool
    let openService: ((ServiceSelection) -> Void)?
    let fallbackServiceDate: TransitDate?
    let openStationTimetable: ((StationTimetableSelection, StationTimetableOpenDestination) -> Void)?
    let openDepartures: ((DepartureSearchSelection, DepartureSearchOpenDestination) -> Void)?
    @StateObject private var contextMenuModel: ServiceDetailViewModel
    @State private var suppressesPrimaryAction = false
    @State private var isPreviewPresented = false
    @State private var isRestrictionPreviewPresented = false

    init(
        leg: TransitConnectionLeg,
        connection: TransitConnection,
        timetable: TransitTimetable,
        client: any TransitDataSource,
        showsItemDetails: Bool,
        showsServiceInformationText: Bool,
        showsStopNoteText: Bool,
        openService: ((ServiceSelection) -> Void)?,
        fallbackServiceDate: TransitDate?,
        openStationTimetable: ((StationTimetableSelection, StationTimetableOpenDestination) -> Void)?,
        openDepartures: ((DepartureSearchSelection, DepartureSearchOpenDestination) -> Void)?
    ) {
        self.leg = leg
        self.connection = connection
        self.timetable = timetable
        self.client = client
        self.showsItemDetails = showsItemDetails
        self.showsServiceInformationText = showsServiceInformationText
        self.showsStopNoteText = showsStopNoteText
        self.openService = openService
        self.fallbackServiceDate = fallbackServiceDate
        self.openStationTimetable = openStationTimetable
        self.openDepartures = openDepartures
        _contextMenuModel = StateObject(
            wrappedValue: ServiceDetailViewModel(
                id: leg.id ?? "",
                timetable: timetable,
                client: client,
                loadsRouteMetadata: false
            )
        )
    }

    var body: some View {
        Group {
            if openService == nil {
                rowContent(selection: nil)
            } else if let selection {
                rowButton(selection: selection)
                    .contextMenu {
                        ServiceContextMenuContent(
                            model: contextMenuModel,
                            showPreview: { isPreviewPresented = true },
                            openStationTimetable: stationTimetableAction,
                            openDepartures: departureAction,
                            openArrivals: arrivalAction
                        )
                    }
            } else {
                rowButton(selection: nil)
                    .disabled(true)
            }
        }
        .resultActionErrorAlert(contextMenuModel.actionError) {
            contextMenuModel.dismissActionError()
        }
        .task(id: showsItemDetails) {
            await contextMenuModel.loadResultName(leg.name, mode: leg.transportMode, showsItemDetails: showsItemDetails)
        }
    }

    private var selection: ServiceSelection? {
        guard client.descriptor.supports(.serviceDetails) else { return nil }
        return ServiceSelection(leg: leg, timetable: timetable, delayHistoryURL: connection.shareURL)
    }

    private var stationTimetableAction: ((StationTimetableOpenDestination) -> Void)? {
        guard let selection = StationTimetableSelectionFactory.service(
            leg,
            in: connection,
            timetable: timetable,
            fallbackServiceDate: fallbackServiceDate,
            client: client
        ), let openStationTimetable else {
            return nil
        }

        return { destination in
            openStationTimetable(selection, destination)
        }
    }

    private var departureAction: ((DepartureSearchOpenDestination) -> Void)? {
        guard let selection = DepartureSearchSelectionFactory.service(
            leg,
            in: connection,
            timetable: timetable,
            fallbackServiceDate: fallbackServiceDate,
            client: client
        ), let openDepartures else {
            return nil
        }

        return { destination in
            openDepartures(selection, destination)
        }
    }

    private var arrivalAction: ((DepartureSearchOpenDestination) -> Void)? {
        guard let selection = DepartureSearchSelectionFactory.service(
            leg,
            in: connection,
            timetable: timetable,
            fallbackServiceDate: fallbackServiceDate,
            isArrival: true,
            client: client
        ), let openDepartures else {
            return nil
        }

        return { destination in
            openDepartures(selection, destination)
        }
    }

    private func rowButton(selection: ServiceSelection?) -> some View {
        Button {
            if let selection {
                openSelectedService(selection)
            }
        } label: {
            rowContent(selection: selection)
                .forceClickPreview(
                    size: ResultPreviewLayout.serviceSize,
                    isEnabled: selection != nil,
                    suppressesPrimaryAction: $suppressesPrimaryAction,
                    isPresented: $isPreviewPresented
                ) {
                    if let selection {
                        servicePreview(for: selection)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func rowContent(selection: ServiceSelection?) -> some View {
        let punctuality = ResultMetadata.punctuality(leg.delay)
        let serviceName = contextMenuModel.resultName(leg.name, mode: leg.transportMode, showsItemDetails: showsItemDetails)
        let position: IDOSServicePositionRequest? = punctuality.flatMap { value in
            guard value.status != .other, let selection else { return nil }
            return IDOSServicePositionRequest(selection: selection, client: client)
        }
        let replacementNotices = leg.serviceInformation.filter { $0.category == .replacementBus }
        let trafficRestrictions = leg.serviceInformation.filter { $0.category == .trafficRestriction }
        let otherServiceInformation = leg.serviceInformation.filter {
            $0.category != .replacementBus && $0.category != .trafficRestriction
        }

        return Group {
            HStack(alignment: .top, spacing: 10) {
                VStack(spacing: 3) {
                    if let color = Color(idosHTMLColor: leg.color) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(color)
                            .frame(width: 5, height: 38)
                    } else {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(.secondary.opacity(0.4))
                            .frame(width: 5, height: 38)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text([leg.transportMode?.emoji, serviceName].compactMap { $0 }.joined(separator: " "))
                                .font(.headline)
                            if !showsItemDetails {
                                CompactLiveDelay(
                                    punctuality: punctuality,
                                    position: position,
                                    suppressesPrimaryAction: $suppressesPrimaryAction
                                )
                            }
                            DelayHistoryIndicator(
                                punctuality: punctuality,
                                showsSymbolsAsText: showsServiceInformationText,
                                position: position,
                                suppressesPrimaryAction: $suppressesPrimaryAction
                            )
                        }
                        if !showsServiceInformationText {
                            ServiceInformationSummary(
                                values: otherServiceInformation,
                                showsText: false
                            )
                        }
                        if let platform = ResultMetadata.compactConnectionPlatform(leg) {
                            AdaptiveConnectionPlatform(value: platform)
                        }
                        Spacer()
                        if contextMenuModel.isPerformingExport {
                            ProgressView()
                                .controlSize(.small)
                        } else if selection != nil {
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if showsServiceInformationText {
                        ServiceInformationSummary(
                            values: otherServiceInformation,
                            showsText: true
                        )
                    }
                    if showsItemDetails {
                        DelayBadge(
                            punctuality: punctuality,
                            showsSymbolsAsText: showsServiceInformationText,
                            position: position,
                            suppressesPrimaryAction: $suppressesPrimaryAction
                        )
                    }
                    Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 3) {
                        GridRow(alignment: .firstTextBaseline) {
                            ScheduledResultTime(scheduled: leg.departureTime, punctuality: punctuality)
                                .font(.body.bold().monospacedDigit())
                                .frame(minWidth: 48, alignment: .leading)
                            StopNamePresentation.text(leg.fromStation)
                        }
                        if !replacementNotices.isEmpty {
                            GridRow {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                                ReplacementBusNotice(notices: replacementNotices, showsText: showsServiceInformationText)
                            }
                        }
                        if !trafficRestrictions.isEmpty {
                            GridRow {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                                trafficRestrictionNotices(trafficRestrictions, selection: selection)
                            }
                        }
                        GridRow(alignment: .firstTextBaseline) {
                            ScheduledResultTime(scheduled: leg.arrivalTime, punctuality: punctuality)
                                .font(.body.bold().monospacedDigit())
                                .frame(minWidth: 48, alignment: .leading)
                            StopNamePresentation.text(leg.toStation)
                        }
                    }
                    if let metadata = ResultMetadata.connectionLeg(
                        leg,
                        punctuality: punctuality,
                        showsDetails: showsItemDetails
                    ) {
                        Text(metadata)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 8)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func trafficRestrictionNotices(
        _ restrictions: [TransitServiceInformation],
        selection: ServiceSelection?
    ) -> some View {
        let notices = VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(restrictions.enumerated()), id: \.offset) { _, restriction in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !showsServiceInformationText {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: IDOSText.notice(restriction.text))
                }
                .font(.callout.weight(.medium))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(TrafficRestrictionsSection.backgroundTint, in: RoundedRectangle(cornerRadius: 4))
            }
        }

        if let selection {
            let destination = selection.openingAtTrafficRestrictions()
            Button {
                openSelectedService(destination)
            } label: {
                notices.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .forceClickPreview(
                size: ResultPreviewLayout.serviceSize,
                suppressesPrimaryAction: $suppressesPrimaryAction,
                isPresented: $isRestrictionPreviewPresented
            ) {
                servicePreview(for: destination)
            }
        } else {
            notices
        }
    }

    private func openSelectedService(_ selection: ServiceSelection) {
        guard !suppressesPrimaryAction else { return }
        openService?(selection)
    }

    private func servicePreview(for selection: ServiceSelection) -> ServiceDetailView {
        ServiceDetailView(
            selection: selection,
            client: client,
            showsItemDetails: showsItemDetails,
            showsStopNoteText: showsStopNoteText,
            presentation: .preview
        )
    }
}
