import AppKit
import Foundation
import Kastan
import SwiftUI

/// Searches and presents station timetables supplied by the selected transit data source.
struct StationTimetablesView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: StationTimetablesViewModel
    let client: any TransitDataSource
    let showsItemDetails: Bool
    let showsStopNoteText: Bool
    let showDepartureSearch: (DepartureSearchSelection, DepartureSearchOpenDestination) -> Void
    let showInDepartures: (ResolvedDepartureSearch, DepartureSearchOpenDestination) -> Void
    let showInConnections: (ConnectionSearchSelection, ConnectionSearchOpenDestination) -> Void
    @State private var isNotesExpanded = false
    @State private var isExplanationsExpanded = false

    init(
        model: StationTimetablesViewModel,
        client: any TransitDataSource,
        showsItemDetails: Bool,
        showsStopNoteText: Bool,
        showDepartureSearch: @escaping (
            DepartureSearchSelection,
            DepartureSearchOpenDestination
        ) -> Void = { _, _ in },
        showInDepartures: @escaping (
            ResolvedDepartureSearch,
            DepartureSearchOpenDestination
        ) -> Void = { _, _ in },
        showInConnections: @escaping (
            ConnectionSearchSelection,
            ConnectionSearchOpenDestination
        ) -> Void = { _, _ in }
    ) {
        self.model = model
        self.client = client
        self.showsItemDetails = showsItemDetails
        self.showsStopNoteText = showsStopNoteText
        self.showDepartureSearch = showDepartureSearch
        self.showInDepartures = showInDepartures
        self.showInConnections = showInConnections
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = DetailLayout(availableWidth: geometry.size.width)

            SearchWorkspace(
                layout: layout,
                searchVerticalPadding: model.isSearchFormCollapsed ? 10 : 18
            ) {
                if model.isSearchFormCollapsed {
                    contextualSearchSummaryHeader
                        .transition(.opacity)
                } else {
                    searchPanel(usesCompactLayout: layout.usesStackedSearchControls)
                        .transition(.opacity)
                }
            } resultsContent: {
                resultsPanel(layout: layout)
            }
            .frame(
                width: geometry.size.width,
                height: geometry.size.height,
                alignment: .topLeading
            )
            .animation(.easeInOut(duration: 0.18), value: model.isSearchFormCollapsed)
        }
        .focusedSceneValue(\.searchEditCommandContext, searchEditCommandContext)
        .task {
            await model.loadInitialSelectionIfNeeded()
        }
        .navigationTitle(windowTitle)
    }

    private var windowTitle: String {
        if let result = model.result {
            return MainWindowTitlePresentation.stationTimetable(
                line: result.lineName,
                from: result.fromStop,
                to: result.toStop
            )
        }
        return MainWindowTitlePresentation.stationTimetable(
            line: model.line,
            from: model.from,
            to: model.to
        )
    }

    private func resultsPanel(layout: DetailLayout) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if let errorMessage = model.errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }
            results(availableWidth: layout.contentWidth)
        }
    }

    private func searchPanel(usesCompactLayout: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.municipalities.isEmpty {
                StationTimetableSearchHeader(
                    timetable: timetableBinding,
                    date: $model.date,
                    wholeWeek: $model.wholeWeek,
                    allowedTimetables: model.timetables,
                    usesCompactLayout: usesCompactLayout
                )

                standardRouteFields
            } else {
                municipalityContextFields(usesCompactLayout: usesCompactLayout)
                directionFields
            }

            HStack(alignment: .center, spacing: 12) {
                Spacer(minLength: 0)
                searchButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var standardRouteFields: some View {
        ViewThatFits(in: .horizontal) {
            allRouteFields
            VStack(alignment: .leading, spacing: 12) {
                lineField
                directionFields
            }
        }
    }

    private func municipalityContextFields(usesCompactLayout: Bool) -> some View {
        let horizontalSpacing: CGFloat = usesCompactLayout ? 8 : 12

        return Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 14) {
            GridRow(alignment: .bottom) {
                SearchTimetablePicker(
                    timetable: timetableBinding,
                    allowedTimetables: model.timetables,
                    usesCompactLayout: usesCompactLayout
                )
                Spacer(minLength: horizontalSpacing)
                    .gridCellUnsizedAxes(.vertical)
                StationTimetableDateSearchControl(
                    date: $model.date,
                    wholeWeek: $model.wholeWeek
                )
            }

            GridRow(alignment: .bottom) {
                StationTimetableMunicipalityPicker(
                    municipality: municipalityBinding,
                    municipalities: model.municipalities
                )
                Spacer(minLength: horizontalSpacing)
                    .gridCellUnsizedAxes(.vertical)
                lineField
                    .frame(width: SearchDatePickerLayout.buttonWidth)
                    .gridCellUnsizedAxes(.horizontal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var allRouteFields: some View {
        HStack(alignment: .placeInputCenter, spacing: 12) {
            lineField
            fromField
            swapButton
            toField
        }
    }

    private var directionFields: some View {
        HStack(alignment: .placeInputCenter, spacing: 12) {
            fromField
            swapButton
            toField
        }
    }

    private var lineField: some View {
        PlaceAutocompleteField(
            title: "Line",
            prompt: "Line number or name",
            text: $model.line,
            timetable: model.timetable,
            scope: .stationTimetableLines,
            stationTimetableMunicipality: model.municipality,
            client: client,
            onSelection: model.selectLineSuggestion,
            focusRequest: $model.requestsLineFocus
        )
        .frame(minWidth: 170, maxWidth: .infinity)
    }

    private var fromField: some View {
        PlaceAutocompleteField(
            title: "From",
            prompt: "Direction from",
            text: $model.from,
            timetable: model.timetable,
            scope: .stationTimetableStops,
            stationTimetableLine: model.line,
            stationTimetableMunicipality: model.municipality,
            client: client
        )
        .frame(minWidth: 180, maxWidth: .infinity)
    }

    private var toField: some View {
        PlaceAutocompleteField(
            title: "To",
            prompt: "Direction to",
            text: $model.to,
            timetable: model.timetable,
            scope: .stationTimetableStops,
            stationTimetableLine: model.line,
            stationTimetableMunicipality: model.municipality,
            client: client
        )
        .frame(minWidth: 180, maxWidth: .infinity)
    }

    private var swapButton: some View {
        PlaceInputSwapButton(accessibilityLabel: "Swap direction stops") {
            model.swapDirectionStops()
        }
    }

    private var searchButton: some View {
        SearchActionButton(
            isSearching: model.isSearching,
            canSearch: model.canSearch,
            action: performSearch
        )
    }

    private var searchSummary: SearchSummaryPresentation {
        var details = [
            model.timetable.appDisplayName,
        ]
        if let municipality = model.municipality {
            details.append(municipality.name)
        }
        details.append(TransitRequestFormatting.displayDate(from: model.date))
        if model.wholeWeek {
            details.append(AppLocalization.string("Whole week"))
        }
        return SearchSummaryPresentation(
            title: "\(model.line): \(model.from) → \(model.to)",
            details: details
        )
    }

    private var searchSummaryHeader: some View {
        SearchSummaryBar(
            summary: searchSummary,
            systemImage: "calendar",
            edit: editSearch
        )
    }

    /// Offers both route transitions from the compact header that replaces the submitted form.
    @ViewBuilder
    private var contextualSearchSummaryHeader: some View {
        if model.canFindHeaderDepartureResults || model.canFindHeaderConnectionResults {
            searchSummaryHeader
                .contentShape(Rectangle())
                .contextMenu {
                    submittedHeaderSearchActions
                }
        } else {
            searchSummaryHeader
        }
    }

    @ViewBuilder
    private var submittedHeaderSearchActions: some View {
        StationTimetableSearchOpenActions(
            canOpenConnections: model.canFindHeaderConnectionResults,
            canOpenDepartures: model.canFindHeaderDepartureResults,
            canOpenArrivals: model.canFindHeaderDepartureResults,
            openConnections: { destination in
                guard let selection = model.submittedHeaderConnectionSearch() else { return }
                showInConnections(selection, destination)
            },
            openDepartures: { destination in
                guard let selection = model.submittedHeaderDepartureSearch() else { return }
                showDepartureSearch(selection, destination)
            },
            openArrivals: { destination in
                guard let selection = model.submittedHeaderDepartureSearch(
                    isArrival: true
                ) else { return }
                showDepartureSearch(selection, destination)
            }
        )
    }

    private var timetableBinding: Binding<TransitTimetable> {
        Binding(
            get: { model.timetable },
            set: { timetable in model.selectTimetable(slug: timetable.slug) }
        )
    }

    private var municipalityBinding: Binding<TransitStationTimetableMunicipality?> {
        Binding(
            get: { model.municipality },
            set: { municipality in
                if let municipality {
                    model.selectMunicipality(municipality)
                }
            }
        )
    }

    private var searchEditCommandContext: SearchEditCommandContext {
        SearchEditCommandContext(
            enabledFillCurrentActions: FillCurrentAction.supportedActions(for: .stationTimetables),
            performFillCurrent: fillCurrent,
            swapPlaces: swapPlaces
        )
    }

    /// Reveals the editable form before applying today's date from the application menu.
    private func fillCurrent(_ action: FillCurrentAction) {
        guard FillCurrentAction.supportedActions(for: .stationTimetables).contains(action) else { return }
        editSearch()

        switch action {
        case .date:
            model.selectCurrentDate()
        case .fromPlace, .toPlace, .dateAndTime, .time:
            break
        }
    }

    /// Reveals the editable form before swapping both direction stops from the Edit menu.
    private func swapPlaces() {
        editSearch()
        model.swapDirectionStops()
    }

    private func performSearch() {
        guard model.canSearch else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            model.collapseSearchForm()
        }
        Task { await model.search() }
    }

    private func editSearch() {
        withAnimation(.easeInOut(duration: 0.18)) {
            model.revealSearchForm()
        }
    }

    @ViewBuilder
    private func results(availableWidth: CGFloat) -> some View {
        if model.isSearching, model.result == nil {
            ProgressView("Loading station timetable…")
                .frame(maxWidth: .infinity, minHeight: 180)
        } else if let result = model.result {
            stationTimetable(result, availableWidth: availableWidth)
        } else if model.errorMessage == nil {
            EmptyStateView(
                title: "No station timetable yet",
                systemImage: "calendar",
                description: "Choose an MHD line and direction, then start a search."
            )
        }
    }

    private func stationTimetable(
        _ result: TransitStationTimetable,
        availableWidth: CGFloat
    ) -> some View {
        let layout = StationTimetableResultLayout(availableWidth: availableWidth)

        return VStack(alignment: .leading, spacing: 18) {
            resultHeader(result, showsSectionPicker: layout.usesSectionPicker)

            if layout.usesSectionPicker {
                compactResultSection(result)
            } else {
                HStack(alignment: .top, spacing: StationTimetableResultLayout.columnSpacing) {
                    stops(result)
                        .frame(width: layout.columnWidth, alignment: .topLeading)
                    schedules(result)
                        .frame(width: layout.columnWidth, alignment: .topLeading)
                }
            }

            if !result.notes.isEmpty {
                StationTimetableRemarksDisclosure(
                    title: "Notes",
                    systemImage: "info.circle",
                    values: result.notes,
                    calendarContext: result.notes + result.explanations,
                    serviceTimeZone: client.serviceTimeZone,
                    showsSymbolsAsText: showsStopNoteText,
                    isExpanded: $isNotesExpanded
                )
            }
        }
    }

    @ViewBuilder
    private func compactResultSection(_ result: TransitStationTimetable) -> some View {
        switch model.selectedResultSection {
        case .stops:
            stops(result)
        case .timetable:
            schedules(result)
        }
    }

    private func resultHeader(
        _ result: TransitStationTimetable,
        showsSectionPicker: Bool
    ) -> some View {
        let title: String
        if let transportMode = result.transportMode {
            title = "\(transportMode.emoji) \(result.lineName)"
        } else {
            title = result.lineName
        }
        return VStack(alignment: .leading, spacing: 18) {
            contextualResultTitleBar(result, title: title)

            if showsSectionPicker {
                StationTimetableResultSectionPicker(selection: $model.selectedResultSection)
            }
        }
    }

    /// Offers the same transitions from the line-and-direction header using its provider-returned stops.
    @ViewBuilder
    private func contextualResultTitleBar(
        _ result: TransitStationTimetable,
        title: String
    ) -> some View {
        if model.canFindHeaderDepartureResults || model.canFindHeaderConnectionResults {
            resultTitleBar(result, title: title)
                .contentShape(Rectangle())
                .contextMenu {
                    resultHeaderSearchActions(result)
                }
        } else {
            resultTitleBar(result, title: title)
        }
    }

    private func resultTitleBar(
        _ result: TransitStationTimetable,
        title: String
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            StationTimetableRouteHeading(
                lineTitle: title,
                route: "\(result.fromStop) → \(result.toStop)",
                isLockout: result.isLockout
            )
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                Task { await model.reverseDirection() }
            } label: {
                Label("Reverse direction", systemImage: "arrow.triangle.swap")
            }
            .buttonStyle(.bordered)
            .disabled(model.isSearching)

            if let value = result.shareURL,
               let url = AppLanguagePreference.localizedResultURL(from: value)
            {
                ResultShareButton(
                    link: url,
                    text: nil,
                    placement: .toolbar,
                    offersTextAlternate: false
                ) { _ in
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Share Link")
                .help("Share Link")
            }
        }
    }

    @ViewBuilder
    private func resultHeaderSearchActions(_ result: TransitStationTimetable) -> some View {
        StationTimetableSearchOpenActions(
            canOpenConnections: model.canFindHeaderConnectionResults,
            canOpenDepartures: model.canFindHeaderDepartureResults,
            canOpenArrivals: model.canFindHeaderDepartureResults,
            openConnections: { destination in
                guard let selection = model.resultHeaderConnectionSearch(for: result) else { return }
                showInConnections(selection, destination)
            },
            openDepartures: { destination in
                guard let selection = model.resultHeaderDepartureSearch(for: result) else { return }
                showDepartureSearch(selection, destination)
            },
            openArrivals: { destination in
                guard let selection = model.resultHeaderDepartureSearch(
                    for: result,
                    isArrival: true
                ) else { return }
                showDepartureSearch(selection, destination)
            }
        )
    }

    private func stops(_ result: TransitStationTimetable) -> some View {
        let selectedStopIndex = result.stops.firstIndex(where: \.isSelected)

        return VStack(alignment: .leading, spacing: 8) {
            Label("Stops", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.headline)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(result.stops.enumerated()), id: \.offset) { index, stop in
                    let notePresentation = StopNotePresentation(
                        notes: stop.notes,
                        showsText: showsStopNoteText
                    )
                    let compactMetadata = ResultMetadata.compactStopValues(
                        showsDetails: showsItemDetails,
                        showsSymbolsAsText: showsStopNoteText,
                        ResultMetadata.compactStationTimetable(
                            tariffZone: stop.tariffZone,
                            platform: stop.platform
                        )
                    )
                    let timelinePresentation = StationTimetableStopTimelinePresentation(
                        index: index,
                        stopCount: result.stops.count,
                        selectedStopIndex: selectedStopIndex
                    )
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            openStop(at: index, destination: .current)
                        } label: {
                            HStack(
                                alignment: .top,
                                spacing: StationTimetableStopTimelineLayout.columnSpacing
                            ) {
                                Text(minuteOffsetText(stop.minuteOffset))
                                    .font(.callout.bold().monospacedDigit())
                                    .foregroundStyle(stop.isSelected ? Color.accentColor : Color.secondary)
                                    .frame(
                                        width: StationTimetableStopTimelineLayout.minuteWidth,
                                        alignment: .trailing
                                    )
                                Color.clear
                                    .frame(
                                        width: RouteStopMarker.diameter,
                                        height: RouteStopMarker.diameter
                                    )
                                    .padding(
                                        .top,
                                        StationTimetableStopTimelineLayout.markerTopPadding
                                    )
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                                        StopNamePresentation.text(stop.name)
                                        StopNoteSymbols(values: notePresentation.symbols)
                                        CompactStopMetadata(values: compactMetadata)
                                    }
                                    .fontWeight(stop.isSelected ? .semibold : .regular)
                                    .foregroundStyle(.primary)
                                    if let metadata = ResultMetadata.visible(
                                        showsDetails: showsItemDetails && showsStopNoteText,
                                        stopMetadata(stop)
                                    ) {
                                        Text(metadata)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(
                                .horizontal,
                                StationTimetableStopTimelineLayout.rowHorizontalPadding
                            )
                            .padding(.top, StationTimetableStopTimelineLayout.rowTopPadding)
                            .padding(.bottom, notePresentation.textNotes.isEmpty ? 6 : 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(StationTimetableStopButtonStyle())
                        .disabled(model.isSearching)
                        .overlay {
                            ModifierClickOverlay(requiredModifierFlags: .command) { modifierFlags in
                                openStop(
                                    at: index,
                                    destination: MainSearchOpenDestination.preferred(
                                        for: modifierFlags
                                    )
                                )
                            }
                        }

                        if !notePresentation.textNotes.isEmpty {
                            NoteText(notePresentation.textNotes.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(
                                    .leading,
                                    StationTimetableStopTimelineLayout.textLeadingPadding
                                )
                                .padding(.trailing, 8)
                                .padding(.bottom, 6)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        stop.isSelected ? Color.accentColor.opacity(0.1) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6)
                    )
                    .contextMenu {
                        StationTimetableSearchOpenActions(
                            canOpenConnections: model.canFindHeaderConnectionResults,
                            canOpenDepartures: model.canFindHeaderDepartureResults,
                            canOpenArrivals: model.canFindHeaderDepartureResults,
                            openConnections: { destination in
                                guard let selection = model.connectionSearch(
                                    forStopAt: index
                                ) else { return }
                                showInConnections(selection, destination)
                            },
                            openDepartures: { destination in
                                guard let selection = model.departureSearch(
                                    forStopAt: index
                                ) else { return }
                                showDepartureSearch(selection, destination)
                            },
                            openArrivals: { destination in
                                guard let selection = model.departureSearch(
                                    forStopAt: index,
                                    isArrival: true
                                ) else { return }
                                showDepartureSearch(selection, destination)
                            }
                        )
                    }
                    .alternatingRowBackground(at: index)
                    .overlay {
                        StationTimetableStopTimeline(
                            presentation: timelinePresentation
                        )
                        .allowsHitTesting(false)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Reuses the current timetable or opens its selected stop in the requested main-window destination.
    private func openStop(at index: Int, destination: MainSearchOpenDestination) {
        guard destination != .current else {
            Task { await model.selectStop(at: index) }
            return
        }
        guard let selection = model.newWindowSelection(forStopAt: index) else { return }
        let sceneValue = MainWindowSceneValue(
            dataSourceID: selection.dataSourceID,
            initialStationTimetableSelection: selection
        )
        if destination == .newTab {
            AppWindowActions.newTab(sceneID: sceneValue.id) {
                openWindow(id: AppWindow.main, value: sceneValue)
            }
        } else {
            openWindow(id: AppWindow.main, value: sceneValue)
        }
    }

    private func schedules(_ result: TransitStationTimetable) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let selectedStop = result.selectedStop {
                Label(selectedStop.name, systemImage: "clock")
                    .font(.headline)
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(result.schedules.enumerated()), id: \.offset) { scheduleIndex, schedule in
                        scheduleTable(
                            schedule,
                            scheduleIndex: scheduleIndex,
                            explanations: result.explanations
                        )
                            .frame(minWidth: 260, maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(Array(result.schedules.enumerated()), id: \.offset) { scheduleIndex, schedule in
                            scheduleTable(
                                schedule,
                                scheduleIndex: scheduleIndex,
                                explanations: result.explanations
                            )
                                .frame(width: 260)
                        }
                    }
                }
            }

            if !result.explanations.isEmpty {
                StationTimetableRemarksDisclosure(
                    title: "Explanations",
                    systemImage: "questionmark.circle",
                    values: result.explanations,
                    calendarContext: result.notes + result.explanations,
                    serviceTimeZone: client.serviceTimeZone,
                    showsSymbolsAsText: showsStopNoteText,
                    isExpanded: $isExplanationsExpanded
                )
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scheduleTable(
        _ schedule: TransitStationTimetableSchedule,
        scheduleIndex: Int,
        explanations: [String]
    ) -> some View {
        GroupBox(StationTimetableScheduleLabelPresentation.title(schedule.label)) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(schedule.hours.enumerated()), id: \.offset) { index, hour in
                    HStack(alignment: .top, spacing: 12) {
                        Text(hour.hour)
                            .font(.body.bold().monospacedDigit())
                            .frame(width: 28, alignment: .trailing)
                        if hour.departures.isEmpty {
                            Text("—")
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        } else {
                            StationTimetableDepartureTimes(
                                values: hour.departures,
                                explanations: explanations,
                                hour: hour.hour,
                                resolvingIndex: resolvingDepartureIndex(
                                    scheduleIndex: scheduleIndex,
                                    hourIndex: index
                                ),
                                departuresAreEnabled: model.canFindDepartureResults &&
                                    model.resolvingDeparture == nil,
                                selectDeparture: departureSelectionAction(
                                    scheduleIndex: scheduleIndex,
                                    schedule: schedule,
                                    hourIndex: index
                                ),
                                searchDeparture: departureSearchAction(
                                    scheduleIndex: scheduleIndex,
                                    schedule: schedule,
                                    hourIndex: index
                                ),
                                searchArrival: arrivalSearchAction(
                                    scheduleIndex: scheduleIndex,
                                    schedule: schedule,
                                    hourIndex: index
                                ),
                                searchConnection: connectionSearchAction(
                                    scheduleIndex: scheduleIndex,
                                    schedule: schedule,
                                    hourIndex: index
                                ),
                                previewDeparture: departurePreview(
                                    scheduleIndex: scheduleIndex,
                                    schedule: schedule,
                                    hourIndex: index
                                )
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .alternatingRowBackground(at: index)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Uses the service route when available and otherwise lets a departures-only source open its station board.
    private func departureSelectionAction(
        scheduleIndex: Int,
        schedule: TransitStationTimetableSchedule,
        hourIndex: Int
    ) -> ((Int) -> Void)? {
        guard model.canFindDepartureResults else { return nil }
        return { departureIndex in
            guard let departure = StationTimetableDepartureReference(
                scheduleIndex: scheduleIndex,
                schedule: schedule,
                hourIndex: hourIndex,
                departureIndex: departureIndex
            ) else {
                return
            }
            if model.canOpenDepartureServices {
                openService(departure)
            } else {
                searchInDepartures(departure, at: .currentWindow)
            }
        }
    }

    private func departureSearchAction(
        scheduleIndex: Int,
        schedule: TransitStationTimetableSchedule,
        hourIndex: Int
    ) -> ((Int, DepartureSearchOpenDestination) -> Void)? {
        guard model.canFindDepartureResults else { return nil }
        return { departureIndex, destination in
            guard let departure = StationTimetableDepartureReference(
                scheduleIndex: scheduleIndex,
                schedule: schedule,
                hourIndex: hourIndex,
                departureIndex: departureIndex
            ) else {
                return
            }
            searchInDepartures(departure, at: destination)
        }
    }

    private func arrivalSearchAction(
        scheduleIndex: Int,
        schedule: TransitStationTimetableSchedule,
        hourIndex: Int
    ) -> ((Int, DepartureSearchOpenDestination) -> Void)? {
        guard model.canFindDepartureResults else { return nil }
        return { departureIndex, destination in
            guard let departure = StationTimetableDepartureReference(
                scheduleIndex: scheduleIndex,
                schedule: schedule,
                hourIndex: hourIndex,
                departureIndex: departureIndex
            ) else {
                return
            }
            searchInArrivals(departure, at: destination)
        }
    }

    private func connectionSearchAction(
        scheduleIndex: Int,
        schedule: TransitStationTimetableSchedule,
        hourIndex: Int
    ) -> ((Int, ConnectionSearchOpenDestination) -> Void)? {
        guard model.canFindConnectionResults else { return nil }
        return { departureIndex, destination in
            guard let departure = StationTimetableDepartureReference(
                scheduleIndex: scheduleIndex,
                schedule: schedule,
                hourIndex: hourIndex,
                departureIndex: departureIndex
            ) else {
                return
            }
            searchInConnections(departure, at: destination)
        }
    }

    private func departurePreview(
        scheduleIndex: Int,
        schedule: TransitStationTimetableSchedule,
        hourIndex: Int
    ) -> ((Int) -> StationTimetableDeparturePreviewConfiguration?)? {
        guard model.canOpenDepartureServices else { return nil }
        return { departureIndex in
            guard let departure = StationTimetableDepartureReference(
                scheduleIndex: scheduleIndex,
                schedule: schedule,
                hourIndex: hourIndex,
                departureIndex: departureIndex
            ) else {
                return nil
            }
            return StationTimetableDeparturePreviewConfiguration(
                client: client,
                showsItemDetails: showsItemDetails,
                showsStopNoteText: showsStopNoteText,
                resolveSelection: {
                    await model.serviceSelection(for: departure)
                }
            )
        }
    }

    private func resolvingDepartureIndex(scheduleIndex: Int, hourIndex: Int) -> Int? {
        guard let resolvingDeparture = model.resolvingDeparture,
              resolvingDeparture.scheduleIndex == scheduleIndex,
              resolvingDeparture.hourIndex == hourIndex
        else {
            return nil
        }
        return resolvingDeparture.departureIndex
    }

    /// Opens the existing complete-route window after the selected timetable minute has been resolved.
    private func openService(_ departure: StationTimetableDepartureReference) {
        Task {
            guard let selection = await model.serviceSelection(for: departure) else { return }
            openWindow(id: AppWindow.serviceDetail, value: selection)
        }
    }

    /// Switches search modes only after the data source has identified the concrete dated run.
    private func searchInDepartures(
        _ departure: StationTimetableDepartureReference,
        at destination: DepartureSearchOpenDestination
    ) {
        Task {
            guard let search = await model.departureSearch(for: departure) else { return }
            showInDepartures(search, destination)
        }
    }

    /// Resolves the displayed minute before searching arrivals at the selected timetable stop.
    private func searchInArrivals(
        _ departure: StationTimetableDepartureReference,
        at destination: DepartureSearchOpenDestination
    ) {
        Task {
            guard let selection = await model.arrivalSearch(for: departure) else { return }
            showDepartureSearch(selection, destination)
        }
    }

    /// Starts a journey search only after the source has matched the displayed minute to a concrete run.
    private func searchInConnections(
        _ departure: StationTimetableDepartureReference,
        at destination: ConnectionSearchOpenDestination
    ) {
        Task {
            guard let search = await model.connectionSearch(for: departure) else { return }
            showInConnections(search, destination)
        }
    }

    private func minuteOffsetText(_ value: Int?) -> String {
        guard let value else { return "–" }
        return String(value)
    }

    /// Keeps fare zones and the IDOS platform or stand number together with their route stop.
    private func stopMetadata(_ stop: TransitStationTimetableStop) -> String? {
        let values = [
            stop.tariffZone.map { AppLocalization.string("Zone %@", $0) },
            stop.platform.map { AppLocalization.string("Station timetable platform %@", $0) },
        ].compactMap(\.self)
        return values.isEmpty ? nil : values.joined(separator: " · ")
    }
}

/// Presents searches available from a station-timetable context in the toolbar's mode order.
struct StationTimetableSearchOpenActions: View {
    let canOpenConnections: Bool
    let canOpenDepartures: Bool
    let canOpenArrivals: Bool
    let openConnections: (ConnectionSearchOpenDestination) -> Void
    let openDepartures: (DepartureSearchOpenDestination) -> Void
    let openArrivals: (DepartureSearchOpenDestination) -> Void

    var orderedSections: [AppSection] {
        AppSection.allCases.filter { section in
            switch section {
            case .connections:
                canOpenConnections
            case .departures:
                canOpenDepartures || canOpenArrivals
            case .stationTimetables:
                false
            }
        }
    }

    var body: some View {
        ForEach(orderedSections) { section in
            actions(for: section)
        }
    }

    @ViewBuilder
    private func actions(for section: AppSection) -> some View {
        switch section {
        case .connections:
            ConnectionSearchOpenActions(open: openConnections)
        case .departures:
            DepartureArrivalSearchOpenActions(
                openDepartures: canOpenDepartures ? openDepartures : nil,
                openArrivals: canOpenArrivals ? openArrivals : nil
            )
        case .stationTimetables:
            EmptyView()
        }
    }
}

/// Separates an IDOS minute from its appended marker and associates the marker with the
/// matching timetable explanation shown on hover.
struct StationTimetableDeparturePresentation: Equatable {
    let minute: String
    let marker: String?
    let explanation: String?

    init(value: String, explanations: [String]) {
        let markerStart = value.firstIndex { !$0.isNumber } ?? value.endIndex
        let parsedMinute = String(value[..<markerStart])
        let parsedMarker = String(value[markerStart...])
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !parsedMinute.isEmpty, !parsedMarker.isEmpty else {
            minute = value
            marker = nil
            explanation = nil
            return
        }

        minute = parsedMinute
        marker = parsedMarker
        let matchingExplanations = explanations.filter { value in
            guard let separator = value.firstIndex(of: ":") else { return false }
            let key = value[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
            return !key.isEmpty && parsedMarker.contains(key)
        }
        explanation = matchingExplanations.isEmpty
            ? nil
            : matchingExplanations.joined(separator: "\n")
    }
}

/// Supplies the standard complete-route preview after a timetable minute has been resolved on demand.
struct StationTimetableDeparturePreviewConfiguration {
    let client: any TransitDataSource
    let showsItemDetails: Bool
    let showsStopNoteText: Bool
    let resolveSelection: @MainActor () async -> ServiceSelection?

    /// Offers the service actions supported by the source once this displayed minute has been resolved.
    var contextActions: [ResultDetailAction] {
        let availability = ResultDetailActionAvailability.service(client.descriptor)
        return ResultDetailAction.availableActions(
            canSendByEmail: false,
            canAddToCalendar: availability.canAddToCalendar,
            canExportPDF: availability.canExportPDF
        )
    }
}

/// Presents minute markers as secondary information attached to their departure while keeping
/// each departure together when a busy hour wraps onto another line.
struct StationTimetableDepartureTimes: View {
    let values: [String]
    let explanations: [String]
    let hour: String?
    let resolvingIndex: Int?
    let departuresAreEnabled: Bool
    let selectDeparture: ((Int) -> Void)?
    let searchDeparture: ((Int, DepartureSearchOpenDestination) -> Void)?
    let searchArrival: ((Int, DepartureSearchOpenDestination) -> Void)?
    let searchConnection: ((Int, ConnectionSearchOpenDestination) -> Void)?
    let previewDeparture: ((Int) -> StationTimetableDeparturePreviewConfiguration?)?

    init(
        values: [String],
        explanations: [String],
        hour: String? = nil,
        resolvingIndex: Int? = nil,
        departuresAreEnabled: Bool = true,
        selectDeparture: ((Int) -> Void)? = nil,
        searchDeparture: ((Int, DepartureSearchOpenDestination) -> Void)? = nil,
        searchArrival: ((Int, DepartureSearchOpenDestination) -> Void)? = nil,
        searchConnection: ((Int, ConnectionSearchOpenDestination) -> Void)? = nil,
        previewDeparture: ((Int) -> StationTimetableDeparturePreviewConfiguration?)? = nil
    ) {
        self.values = values
        self.explanations = explanations
        self.hour = hour
        self.resolvingIndex = resolvingIndex
        self.departuresAreEnabled = departuresAreEnabled
        self.selectDeparture = selectDeparture
        self.searchDeparture = searchDeparture
        self.searchArrival = searchArrival
        self.searchConnection = searchConnection
        self.previewDeparture = previewDeparture
    }

    var body: some View {
        StationTimetableDepartureFlowLayout(
            horizontalSpacing: StationTimetableDepartureLayout.columnSpacing,
            verticalSpacing: StationTimetableDepartureLayout.rowSpacing
        ) {
            ForEach(Array(presentations.enumerated()), id: \.offset) { index, presentation in
                StationTimetableDepartureTime(
                    presentation: presentation,
                    displayedTime: hour.map { "\($0):\(presentation.minute)" },
                    isResolving: resolvingIndex == index,
                    isEnabled: departuresAreEnabled,
                    action: selectDeparture.map { selectDeparture in
                        { selectDeparture(index) }
                    },
                    searchInDepartures: searchDeparture.map { searchDeparture in
                        { destination in searchDeparture(index, destination) }
                    },
                    searchInArrivals: searchArrival.map { searchArrival in
                        { destination in searchArrival(index, destination) }
                    },
                    searchInConnections: searchConnection.map { searchConnection in
                        { destination in searchConnection(index, destination) }
                    },
                    preview: previewDeparture?(index)
                )
                    .frame(
                        width: StationTimetableDepartureLayout.columnWidth,
                        alignment: .leading
                    )
            }
        }
    }

    var presentations: [StationTimetableDeparturePresentation] {
        values.map {
            StationTimetableDeparturePresentation(value: $0, explanations: explanations)
        }
    }
}

/// Keeps timetable minutes in stable columns while leaving room for their attached IDOS markers.
enum StationTimetableDepartureLayout {
    static let columnWidth: CGFloat = 40
    static let columnSpacing: CGFloat = 10
    static let rowSpacing: CGFloat = 2
}

/// Keeps the primary minute prominent and exposes the complete IDOS explanation from its smaller
/// marker to pointer and accessibility users.
private struct StationTimetableDepartureTime: View {
    let presentation: StationTimetableDeparturePresentation
    let displayedTime: String?
    let isResolving: Bool
    let isEnabled: Bool
    let action: (() -> Void)?
    let searchInDepartures: ((DepartureSearchOpenDestination) -> Void)?
    let searchInArrivals: ((DepartureSearchOpenDestination) -> Void)?
    let searchInConnections: ((ConnectionSearchOpenDestination) -> Void)?
    let preview: StationTimetableDeparturePreviewConfiguration?
    @State private var previewSelection: ServiceSelection?
    @State private var isPreviewPresented = false
    @State private var suppressesPrimaryAction = false
    @State private var previewResolutionID: UUID?
    @State private var isPerformingContextAction = false
    @State private var contextActionError: ResultActionError?

    @ViewBuilder
    var body: some View {
        Group {
            if (isResolving || isPerformingContextAction), !isPreviewPresented {
                ProgressView()
                    .controlSize(.small)
                    .fixedSize()
                    .accessibilityLabel(Text("Finding service…"))
            } else if let action, let displayedTime {
                departureButton(action: action, displayedTime: displayedTime)
            } else {
                departureLabel
            }
        }
        .resultActionErrorAlert(contextActionError) {
            contextActionError = nil
        }
    }

    @ViewBuilder
    private func departureButton(
        action: @escaping () -> Void,
        displayedTime: String
    ) -> some View {
        let actionLabel = AppLocalization.string("Open service at %@", displayedTime)
        let accessibilityLabel = [actionLabel, presentation.explanation]
            .compactMap(\.self)
            .joined(separator: ". ")
        let button = Button {
            guard !suppressesPrimaryAction else { return }
            action()
        } label: {
            departureLabel
                .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(Text(verbatim: presentation.explanation ?? actionLabel))
        .accessibilityLabel(Text(verbatim: accessibilityLabel))
        .forceClickPreview(
            size: ResultPreviewLayout.serviceSize,
            isEnabled: isEnabled && preview != nil,
            suppressesPrimaryAction: $suppressesPrimaryAction,
            isPresented: $isPreviewPresented
        ) {
            servicePreview
        }
        .onChange(of: isPreviewPresented) { isPresented in
            previewPresentationChanged(isPresented)
        }

        if preview == nil,
           searchInDepartures == nil,
           searchInArrivals == nil,
           searchInConnections == nil
        {
            button
        } else {
            button.contextMenu {
                serviceActionMenu
            }
        }
    }

    @ViewBuilder
    private var serviceActionMenu: some View {
        StationTimetableSearchOpenActions(
            canOpenConnections: searchInConnections != nil,
            canOpenDepartures: searchInDepartures != nil,
            canOpenArrivals: searchInArrivals != nil,
            openConnections: { destination in searchInConnections?(destination) },
            openDepartures: { destination in searchInDepartures?(destination) },
            openArrivals: { destination in searchInArrivals?(destination) }
        )
        .disabled(!isEnabled || isPerformingContextAction)

        if (searchInDepartures != nil || searchInArrivals != nil || searchInConnections != nil),
           preview?.contextActions.isEmpty == false {
            Divider()
        }

        if let preview {
            ForEach(preview.contextActions) { action in
                serviceActionControl(action, preview: preview)
            }
        }
    }

    @ViewBuilder
    private func serviceActionControl(
        _ action: ResultDetailAction,
        preview: StationTimetableDeparturePreviewConfiguration
    ) -> some View {
        switch action {
        case .sendByEmail:
            EmptyView()
        case .addToCalendar:
            CalendarExportButton(placement: .menu) { calendarExportAction in
                performServiceAction(preview: preview) { model in
                    await model.performCalendarAction(calendarExportAction)
                }
            } label: { calendarExportAction in
                ResultContextActionLabel(
                    action: .detail(action),
                    calendarExportAction: calendarExportAction
                )
            }
            .disabled(isPerformingContextAction)
        case .printPDF:
            PDFExportButton(placement: .menu) { pdfExportAction in
                performServiceAction(preview: preview) { model in
                    await model.performPDFAction(pdfExportAction)
                }
            } label: { pdfExportAction in
                ResultContextActionLabel(
                    action: .detail(action),
                    pdfExportAction: pdfExportAction
                )
            }
            .disabled(isPerformingContextAction)
        case .share:
            ResultShareButton(
                placement: .menu,
                offersLink: preview.client.descriptor.supports(.servicePermanentLinks),
                resolvingLink: {
                    await resolvedServiceModel(preview: preview)?.localizedPermanentLink()
                },
                resolvingText: {
                    await resolvedServiceModel(preview: preview)?.localizedShareText()
                }
            ) { sharingAction in
                ResultContextActionLabel(
                    action: .detail(action),
                    sharingAction: sharingAction
                )
            }
            .disabled(isPerformingContextAction)
        }
    }

    /// Resolves the selected timetable minute before continuing its calendar or PDF action.
    private func performServiceAction(
        preview: StationTimetableDeparturePreviewConfiguration,
        action: @escaping @MainActor (ServiceDetailViewModel) async -> Void
    ) {
        guard !isPerformingContextAction else { return }
        isPerformingContextAction = true
        contextActionError = nil

        Task { @MainActor in
            defer { isPerformingContextAction = false }
            guard let model = await resolvedServiceModel(preview: preview) else { return }
            await action(model)
            contextActionError = model.actionError
        }
    }

    /// Builds the standard service-action model only after the provider identifies the dated run.
    private func resolvedServiceModel(
        preview: StationTimetableDeparturePreviewConfiguration
    ) async -> ServiceDetailViewModel? {
        guard let selection = await preview.resolveSelection() else { return nil }
        return ServiceDetailViewModel(
            id: selection.serviceID,
            timetable: selection.timetable,
            client: preview.client
        )
    }

    @ViewBuilder
    private var servicePreview: some View {
        if let previewSelection, let preview {
            ServiceDetailView(
                selection: previewSelection,
                client: preview.client,
                showsItemDetails: preview.showsItemDetails,
                showsStopNoteText: preview.showsStopNoteText,
                presentation: .preview
            )
        } else {
            ProgressView("Finding service…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Starts the ID lookup only for a visible Force Click popover and ignores a result after dismissal.
    private func previewPresentationChanged(_ isPresented: Bool) {
        guard isPresented else {
            previewResolutionID = nil
            previewSelection = nil
            return
        }
        guard previewSelection == nil,
              previewResolutionID == nil,
              let preview
        else {
            return
        }

        let resolutionID = UUID()
        previewResolutionID = resolutionID
        Task { @MainActor in
            let selection = await preview.resolveSelection()
            guard previewResolutionID == resolutionID else { return }
            previewResolutionID = nil
            guard isPreviewPresented else { return }
            guard let selection else {
                isPreviewPresented = false
                return
            }
            previewSelection = selection
        }
    }

    private var departureLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(verbatim: presentation.minute)
                .font(.body.monospacedDigit())
            marker
        }
        .fixedSize()
    }

    @ViewBuilder
    private var marker: some View {
        if let value = presentation.marker {
            if let explanation = presentation.explanation {
                markerLabel(value)
                    .help(Text(verbatim: explanation))
                    .accessibilityLabel(Text(verbatim: explanation))
            } else {
                markerLabel(value)
            }
        }
    }

    private func markerLabel(_ value: String) -> some View {
        Text(verbatim: value)
            .font(.caption)
            .foregroundStyle(.secondary)
            .baselineOffset(2)
    }
}

/// Wraps complete departure tokens without separating a minute from its explanatory marker.
struct StationTimetableDepartureFlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        arrangement(for: subviews, availableWidth: finiteWidth(proposal.width)).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let arrangement = arrangement(for: subviews, availableWidth: finiteWidth(bounds.width))
        for (index, position) in arrangement.positions.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y),
                anchor: .topLeading,
                proposal: .unspecified
            )
        }
    }

    private struct Arrangement {
        let size: CGSize
        let positions: [CGPoint]
    }

    private func arrangement(
        for subviews: Subviews,
        availableWidth: CGFloat
    ) -> Arrangement {
        guard !subviews.isEmpty else {
            return Arrangement(size: .zero, positions: [])
        }

        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var contentWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > availableWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }

            positions.append(CGPoint(x: x, y: y))
            contentWidth = max(contentWidth, x + size.width)
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }

        return Arrangement(
            size: CGSize(width: min(contentWidth, availableWidth), height: y + rowHeight),
            positions: positions
        )
    }

    private func finiteWidth(_ proposedWidth: CGFloat?) -> CGFloat {
        guard let proposedWidth, proposedWidth.isFinite else {
            return .greatestFiniteMagnitude
        }
        return max(proposedWidth, 0)
    }
}

/// Localizes an IDOS schedule date and presents its following weekday as inline prose.
enum StationTimetableScheduleLabelPresentation {
    static func title(
        _ label: String,
        locale: Locale = AppLocalization.locale(for: .main)
    ) -> String {
        let value = AppDatePresentation.providerLabel(label, locale: locale)
        let formatter = DateFormatter()
        formatter.locale = locale

        for weekday in formatter.weekdaySymbols ?? [] {
            guard let range = value.range(
                of: weekday,
                options: [.caseInsensitive, .anchored, .backwards],
                locale: locale
            ) else {
                continue
            }
            if range.lowerBound > value.startIndex {
                let precedingIndex = value.index(before: range.lowerBound)
                guard !value[precedingIndex].isLetter else { continue }
            }
            return String(value[..<range.lowerBound]) + weekday
        }

        return value
    }
}

/// Identifies the route or schedule content selected in a compact station-timetable result.
enum StationTimetableResultSection: Hashable {
    case stops
    case timetable
}

/// Gives both result columns equal space until either would become too narrow to read.
struct StationTimetableResultLayout {
    static let columnSpacing: CGFloat = 18
    static let minimumColumnWidth: CGFloat = 280

    let availableWidth: CGFloat

    var columnWidth: CGFloat {
        max((availableWidth - Self.columnSpacing) / 2, 0)
    }

    var usesSectionPicker: Bool {
        columnWidth < Self.minimumColumnWidth
    }
}

/// Switches between route stops and the selected stop's timetable without stacking compact results.
struct StationTimetableResultSectionPicker: View {
    @Binding var selection: StationTimetableResultSection

    var body: some View {
        Picker("Station timetable content", selection: $selection) {
            Text("Stops").tag(StationTimetableResultSection.stops)
            Text("Timetable").tag(StationTimetableResultSection.timetable)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 280)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Keeps the selected stop's primary and secondary information colors intact while its disabled
/// button state prevents a redundant timetable reload.
struct StationTimetableStopButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Keeps every station-timetable marker and connector on the same stable row coordinates.
enum StationTimetableStopTimelineLayout {
    static let rowHorizontalPadding: CGFloat = 8
    static let rowTopPadding: CGFloat = 6
    static let minuteWidth: CGFloat = 28
    static let columnSpacing: CGFloat = 10
    static let markerTopPadding: CGFloat = 2

    static var markerCenterX: CGFloat {
        rowHorizontalPadding + minuteWidth + columnSpacing + (RouteStopMarker.diameter / 2)
    }

    /// Aligns a stop's expanded note text with the name and optional metadata above it.
    static var textLeadingPadding: CGFloat {
        markerCenterX + (RouteStopMarker.diameter / 2) + columnSpacing
    }

    static var markerCenterY: CGFloat {
        rowTopPadding + markerTopPadding + (RouteStopMarker.diameter / 2)
    }
}

/// Describes the same route highlight used by a complete service, starting at the selected stop.
struct StationTimetableStopTimelinePresentation: Equatable {
    let isFirst: Bool
    let isLast: Bool
    let markerIsHighlighted: Bool
    let markerIsEmphasized: Bool
    let showsMarkerCenter: Bool
    let topConnectorIsHighlighted: Bool
    let bottomConnectorIsHighlighted: Bool

    init(index: Int, stopCount: Int, selectedStopIndex: Int?) {
        isFirst = index == 0
        isLast = index == stopCount - 1
        markerIsHighlighted = selectedStopIndex.map { index >= $0 } ?? false
        markerIsEmphasized = index == selectedStopIndex
        showsMarkerCenter = isFirst || isLast || markerIsEmphasized
        topConnectorIsHighlighted =
            !isFirst && (selectedStopIndex.map { index > $0 } ?? false)
        bottomConnectorIsHighlighted =
            !isLast && (selectedStopIndex.map { index >= $0 } ?? false)
    }
}

/// Draws one full-height route segment without taking interaction away from its stop row.
struct StationTimetableStopTimeline: View {
    let presentation: StationTimetableStopTimelinePresentation

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(presentation.isFirst ? Color.clear : topConnectorColor)
                    .frame(
                        width: 2,
                        height: StationTimetableStopTimelineLayout.markerCenterY
                    )
                    .offset(x: connectorX)

                Rectangle()
                    .fill(presentation.isLast ? Color.clear : bottomConnectorColor)
                    .frame(
                        width: 2,
                        height: max(
                            geometry.size.height -
                                StationTimetableStopTimelineLayout.markerCenterY,
                            0
                        )
                    )
                    .offset(
                        x: connectorX,
                        y: StationTimetableStopTimelineLayout.markerCenterY
                    )

                RouteStopMarker(
                    color: markerColor,
                    isEmphasized: presentation.markerIsEmphasized,
                    showsCenter: presentation.showsMarkerCenter
                )
                .position(
                    x: StationTimetableStopTimelineLayout.markerCenterX,
                    y: StationTimetableStopTimelineLayout.markerCenterY
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var connectorX: CGFloat {
        StationTimetableStopTimelineLayout.markerCenterX - 1
    }

    private var neutralRouteColor: Color {
        .secondary.opacity(0.55)
    }

    private var markerColor: Color {
        presentation.markerIsHighlighted ? .accentColor : neutralRouteColor
    }

    private var topConnectorColor: Color {
        presentation.topConnectorIsHighlighted ? .accentColor : neutralRouteColor
    }

    private var bottomConnectorColor: Color {
        presentation.bottomConnectorIsHighlighted ? .accentColor : neutralRouteColor
    }
}

/// Preserves a shared baseline on one line and centers a wrapped route beside its line name.
struct StationTimetableRouteHeading: View {
    let lineTitle: String
    let route: String
    let isLockout: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            heading(alignment: .firstTextBaseline, keepsRouteOnOneLine: true)
            heading(alignment: .center, keepsRouteOnOneLine: false)
        }
    }

    private func heading(
        alignment: VerticalAlignment,
        keepsRouteOnOneLine: Bool
    ) -> some View {
        HStack(alignment: alignment, spacing: 10) {
            Text(lineTitle)
                .font(.title2.bold())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Text(route)
                .foregroundStyle(.secondary)
                .lineLimit(keepsRouteOnOneLine ? 1 : nil)
                .fixedSize(horizontal: keepsRouteOnOneLine, vertical: true)

            if isLockout {
                Text("Lockout timetable")
                    .font(.caption.bold())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.orange.opacity(0.16), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

/// Keeps either keyed explanations or general notes compact and independently expandable.
struct StationTimetableRemarksDisclosure: View {
    let title: LocalizedStringKey
    let systemImage: String
    let values: [String]
    let calendarContext: [String]
    let serviceTimeZone: TimeZone?
    let showsSymbolsAsText: Bool
    @Binding var isExpanded: Bool

    /// Creates a disclosure whose service calendar follows the source civil time zone when known.
    init(
        title: LocalizedStringKey,
        systemImage: String,
        values: [String],
        calendarContext: [String],
        serviceTimeZone: TimeZone? = nil,
        showsSymbolsAsText: Bool = SymbolTextPreference.defaultValue,
        isExpanded: Binding<Bool>
    ) {
        self.title = title
        self.systemImage = systemImage
        self.values = values
        self.calendarContext = calendarContext
        self.serviceTimeZone = serviceTimeZone
        self.showsSymbolsAsText = showsSymbolsAsText
        _isExpanded = isExpanded
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            ServiceNotesView(
                notes: values,
                serviceTimeZone: serviceTimeZone,
                showsSymbolsAsText: showsSymbolsAsText,
                calendarContext: calendarContext
            )
                .textSelection(.enabled)
                .padding(.top, 8)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation {
                        isExpanded.toggle()
                    }
                }
        }
        .accessibilityLabel(Text(title))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Aligns the station-timetable service date with the shared timetable-first search header.
struct StationTimetableSearchHeader: View {
    @Binding private var timetable: TransitTimetable
    @Binding private var date: Date
    @Binding private var wholeWeek: Bool

    private let allowedTimetables: [TransitTimetable]
    private let usesCompactLayout: Bool

    init(
        timetable: Binding<TransitTimetable>,
        date: Binding<Date>,
        wholeWeek: Binding<Bool>,
        allowedTimetables: [TransitTimetable] = AppTimetableGroup.stationTimetables,
        usesCompactLayout: Bool
    ) {
        _timetable = timetable
        _date = date
        _wholeWeek = wholeWeek
        self.allowedTimetables = allowedTimetables
        self.usesCompactLayout = usesCompactLayout
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            timetablePicker
            Spacer(minLength: JourneySearchHeaderLayout.spacing(usesCompactLayout: usesCompactLayout))
            datePicker
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var timetablePicker: some View {
        SearchTimetablePicker(
            timetable: $timetable,
            allowedTimetables: allowedTimetables,
            usesCompactLayout: usesCompactLayout
        )
    }

    private var datePicker: some View {
        StationTimetableDateSearchControl(date: $date, wholeWeek: $wholeWeek)
    }
}

/// Labels the compact station-timetable date button consistently in every search layout.
struct StationTimetableDateSearchControl: View {
    @Binding var date: Date
    @Binding var wholeWeek: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Date")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(height: SearchFieldHeader.contentHeight, alignment: .leading)

            StationTimetableDatePicker(date: $date, wholeWeek: $wholeWeek)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Keeps a multi-municipality catalog's local network beside the line whose suggestions it scopes.
struct StationTimetableMunicipalityPicker: View {
    @Binding var municipality: TransitStationTimetableMunicipality?
    let municipalities: [TransitStationTimetableMunicipality]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Municipality")
                .font(.caption)
                .foregroundStyle(.secondary)

            StationTimetableMunicipalityPopUpButton(
                municipality: $municipality,
                municipalities: municipalities
            )
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Presents the selected local network with the same native width as the timetable popup above it.
struct StationTimetableMunicipalityPopUpButton: NSViewRepresentable {
    @Binding var municipality: TransitStationTimetableMunicipality?
    let municipalities: [TransitStationTimetableMunicipality]

    func makeCoordinator() -> Coordinator {
        Coordinator(municipality: $municipality, municipalities: municipalities)
    }

    func makeNSView(context: Context) -> FixedWidthPopUpButton {
        let button = FixedWidthPopUpButton(frame: .zero, pullsDown: false)
        button.controlSize = .regular
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectMunicipality(_:))
        button.setAccessibilityLabel(AppLocalization.string("Municipality"))
        return button
    }

    func updateNSView(_ button: FixedWidthPopUpButton, context: Context) {
        context.coordinator.municipality = $municipality
        context.coordinator.municipalities = municipalities

        let representedMunicipalities = button.itemArray.compactMap {
            $0.representedObject as? String
        }
        let municipalityIDs = municipalities.map(Self.representedID)
        if representedMunicipalities != municipalityIDs {
            button.removeAllItems()
            for municipality in municipalities {
                button.addItem(withTitle: municipality.name)
                button.lastItem?.representedObject = Self.representedID(municipality)
            }
        }

        if let municipality,
           let index = municipalities.firstIndex(of: municipality)
        {
            button.selectItem(at: index)
            button.setAccessibilityValue(municipality.name)
        }
    }

    private static func representedID(_ municipality: TransitStationTimetableMunicipality) -> String {
        "\(municipality.dataSourceID.rawValue)\u{1F}\(municipality.identifier)"
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView button: FixedWidthPopUpButton,
        context: Context
    ) -> CGSize? {
        button.intrinsicContentSize
    }

    /// Passes the selected native menu item back into the station-timetable search model.
    @MainActor
    final class Coordinator: NSObject {
        var municipality: Binding<TransitStationTimetableMunicipality?>
        var municipalities: [TransitStationTimetableMunicipality]

        init(
            municipality: Binding<TransitStationTimetableMunicipality?>,
            municipalities: [TransitStationTimetableMunicipality]
        ) {
            self.municipality = municipality
            self.municipalities = municipalities
        }

        @objc func selectMunicipality(_ sender: NSPopUpButton) {
            guard let municipalityID = sender.selectedItem?.representedObject as? String,
                  let selected = municipalities.first(where: {
                      StationTimetableMunicipalityPopUpButton.representedID($0) == municipalityID
                  })
            else { return }

            municipality.wrappedValue = selected
        }
    }

    /// Keeps the rendered AppKit popup at the shared timetable-control width.
    final class FixedWidthPopUpButton: NSPopUpButton {
        override var intrinsicContentSize: NSSize {
            var size = super.intrinsicContentSize
            size.width = SearchTimetablePicker.controlWidth
            return size
        }
    }
}

/// Uses the shared compact date control without exposing a time unsupported by station timetables.
struct StationTimetableDatePicker: View {
    @Binding var date: Date
    @Binding var wholeWeek: Bool

    var body: some View {
        SearchDatePickerButton(
            title: StationTimetableDatePresentation.title(
                date: date,
                wholeWeek: wholeWeek
            ),
            accessibilityLabel: "Date"
        ) {
            StationTimetableDateEditor(
                date: $date,
                wholeWeek: $wholeWeek
            )
        }
    }
}

/// Keeps the selected date and whole-week scope visible after the compact editor closes.
enum StationTimetableDatePresentation {
    static func title(
        date: Date,
        wholeWeek: Bool,
        locale: Locale = AppDatePresentation.locale,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = AppDatePresentation.isCzech(locale) ? .long : .short
        formatter.timeStyle = .none
        let dateTitle = formatter.string(from: date)
        guard wholeWeek else { return dateTitle }
        let wholeWeekTitle = AppLocalization.string("Whole week")
        guard let firstCharacter = wholeWeekTitle.first else { return dateTitle }
        let inlineWholeWeekTitle = String(firstCharacter).lowercased(with: locale) +
            String(wholeWeekTitle.dropFirst())
        return "\(dateTitle) \(inlineWholeWeekTitle)"
    }
}

/// Edits the service date used by either a single-day or whole-week station timetable request.
struct StationTimetableDateEditor: View {
    @Binding var date: Date
    @Binding var wholeWeek: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 12) {
                GridRow {
                    Text("Date")
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.stepperField)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            Toggle("Whole week", isOn: $wholeWeek)
                .fixedSize()
        }
        .padding(16)
        .fixedSize(horizontal: true, vertical: true)
    }
}
