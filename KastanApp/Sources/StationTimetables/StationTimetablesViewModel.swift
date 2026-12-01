import Foundation
import Kastan

/// Preserves a station-timetable form while opening it in another main window or tab.
struct StationTimetableSelection: Codable, Hashable {
    let timetable: TransitTimetable
    let municipality: TransitStationTimetableMunicipality?
    let line: String
    let from: String
    let to: String
    let serviceDate: TransitDate
    let wholeWeek: Bool

    var dataSourceID: TransitDataSourceID { timetable.dataSourceID }

    func hash(into hasher: inout Hasher) {
        hasher.combine(timetable.dataSourceID)
        hasher.combine(timetable.identifier)
        hasher.combine(timetable.displayName)
        hasher.combine(municipality)
        hasher.combine(line)
        hasher.combine(from)
        hasher.combine(to)
        hasher.combine(serviceDate)
        hasher.combine(wholeWeek)
    }
}

/// Builds station-timetable forms from submitted searches and concrete provider results.
enum StationTimetableSelectionFactory {
    static func search(
        timetable: TransitTimetable,
        from: String,
        to: String,
        serviceDate: TransitDate,
        client: any TransitDataSource
    ) -> StationTimetableSelection? {
        make(
            timetable: timetable,
            line: "",
            from: from,
            to: to,
            serviceDate: serviceDate,
            client: client
        )
    }

    /// Places a station-board stop at the start of an incomplete direction and leaves Line focused.
    static func stationBoard(
        timetable: TransitTimetable,
        station: String,
        serviceDate: TransitDate,
        client: any TransitDataSource
    ) -> StationTimetableSelection? {
        let station = station.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !station.isEmpty else { return nil }
        return make(
            timetable: timetable,
            line: "",
            from: station,
            to: "",
            serviceDate: serviceDate,
            client: client
        )
    }

    /// Uses the result's matched stops and departure date instead of the broader submitted search.
    static func connection(
        _ connection: TransitConnection,
        timetable: TransitTimetable,
        fallbackServiceDate: TransitDate?,
        client: any TransitDataSource
    ) -> StationTimetableSelection? {
        make(
            timetable: timetable,
            line: "",
            from: connection.departureStation,
            to: connection.arrivalStation,
            serviceDate: connection.departureDate ?? fallbackServiceDate,
            client: client
        )
    }

    /// Uses the concrete service's line, matched stops, and calendar day to create a complete query.
    static func service(
        _ leg: TransitConnectionLeg,
        in connection: TransitConnection,
        timetable: TransitTimetable,
        fallbackServiceDate: TransitDate?,
        client: any TransitDataSource
    ) -> StationTimetableSelection? {
        make(
            timetable: timetable,
            line: leg.name,
            from: leg.fromStation,
            to: leg.toStation,
            serviceDate: leg.departureDate ?? connection.departureDate ?? fallbackServiceDate,
            client: client
        )
    }

    /// Uses a station-board row's line, matched stop, opposite endpoint, and exact displayed day.
    static func departure(
        _ departure: TransitDeparture,
        station: String,
        timetable: TransitTimetable,
        fallbackServiceDate: TransitDate?,
        client: any TransitDataSource
    ) -> StationTimetableSelection? {
        make(
            timetable: timetable,
            line: departure.lineName,
            from: station,
            to: departure.destination,
            serviceDate: departure.serviceDate ?? fallbackServiceDate,
            client: client
        )
    }

    /// Uses one dated calling point from a complete service route to create a complete line query.
    static func serviceStop(
        timetable: TransitTimetable,
        line: String,
        from: String,
        to: String,
        serviceDate: TransitDate,
        client: any TransitDataSource
    ) -> StationTimetableSelection? {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let from = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !from.isEmpty, !to.isEmpty else { return nil }

        return make(
            timetable: timetable,
            line: line,
            from: from,
            to: to,
            serviceDate: serviceDate,
            client: client
        )
    }

    private static func make(
        timetable requestedTimetable: TransitTimetable,
        line: String,
        from: String,
        to: String,
        serviceDate: TransitDate?,
        client: any TransitDataSource
    ) -> StationTimetableSelection? {
        guard let serviceDate,
              let timetable = AppTimetableGroup.stationTimetables(in: client.timetables).first(where: {
                  $0.appIdentity == requestedTimetable.appIdentity
              })
        else {
            return nil
        }

        return StationTimetableSelection(
            timetable: timetable,
            municipality: client.defaultStationTimetableMunicipality(for: timetable),
            line: line,
            from: from,
            to: to,
            serviceDate: serviceDate,
            wholeWeek: false
        )
    }
}

/// Owns one MHD or integrated-transport station-timetable query and its selected route stop.
@MainActor
final class StationTimetablesViewModel: ObservableObject {
    @Published var line = ""
    @Published var from = ""
    @Published var to = ""
    @Published var timetable: TransitTimetable {
        didSet {
            guard timetable != oldValue else { return }
            rememberTimetable(timetable)
        }
    }
    @Published var municipality: TransitStationTimetableMunicipality?
    @Published var date = Date()
    @Published var wholeWeek = false
    /// Retains the passenger's summary-or-editor choice while the main window displays another search mode.
    @Published private(set) var isSearchFormCollapsed = false
    /// Retains the selected compact result section while the main window displays another search mode.
    @Published var selectedResultSection = StationTimetableResultSection.stops
    @Published private(set) var result: TransitStationTimetable?
    @Published private(set) var isSearching = false
    @Published private(set) var resolvingDeparture: StationTimetableDepartureReference?
    @Published var errorMessage: String?

    let client: any TransitDataSource
    private let rememberTimetable: (TransitTimetable) -> Void
    private var resultSearchDate: TransitDate?
    private var resultUsesWholeWeek = false
    private var resultRequest: TransitStationTimetableRequest?
    private(set) var submittedRequest: TransitStationTimetableRequest?
    private var hasPendingInitialSelection = false
    @Published var requestsLineFocus = false

    private struct DepartureResolution {
        let selection: ServiceSelection
        let search: ResolvedDepartureSearch
        let arrivalSearch: DepartureSearchSelection?
        let connectionSearch: ConnectionSearchSelection?
    }

    init(
        client: any TransitDataSource,
        initialSelection: StationTimetableSelection? = nil,
        preferredTimetable: TransitTimetable? = nil,
        rememberTimetable: @escaping (TransitTimetable) -> Void = { _ in }
    ) {
        self.client = client
        self.rememberTimetable = rememberTimetable
        let availableTimetables = AppTimetableGroup.stationTimetables(in: client.timetables)
        timetable = AppTimetableDefaults.search(
            in: availableTimetables,
            defaultTimetable: client.defaultTimetable,
            preferredTimetable: preferredTimetable
        )
        municipality = client.defaultStationTimetableMunicipality(for: timetable)

        if let initialSelection {
            _ = present(initialSelection)
        }
    }

    /// Replaces the editable form and starts complete transferred queries when the view next appears.
    @discardableResult
    func present(_ selection: StationTimetableSelection) -> Bool {
        guard selection.dataSourceID == client.descriptor.id,
              let selectedTimetable = timetables.first(where: {
                  $0.appIdentity == selection.timetable.appIdentity
              })
        else {
            return false
        }

        let selectedMunicipality = selection.municipality.map { requested in
            client.stationTimetableMunicipalities(for: selectedTimetable).first {
                $0.dataSourceID == requested.dataSourceID &&
                    $0.timetableIdentifier == requested.timetableIdentifier &&
                    $0.identifier == requested.identifier
            } ?? requested
        }

        timetable = selectedTimetable
        municipality = selectedMunicipality
        line = selection.line
        from = selection.from
        to = selection.to
        date = TransitRequestFormatting.displayDateAndTime(
            serviceDate: selection.serviceDate,
            serviceTime: TransitTime(hour: 12, minute: 0)
        ) ?? Date()
        wholeWeek = selection.wholeWeek
        result = nil
        resultSearchDate = nil
        resultUsesWholeWeek = false
        resultRequest = nil
        submittedRequest = nil
        resolvingDeparture = nil
        errorMessage = nil
        hasPendingInitialSelection = canSearch
        isSearchFormCollapsed = hasPendingInitialSelection
        requestsLineFocus = line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return true
    }

    /// Replaces the submitted station-timetable editor with its compact result summary.
    func collapseSearchForm() {
        isSearchFormCollapsed = true
    }

    /// Restores the submitted station-timetable editor for deliberate query changes.
    func revealSearchForm() {
        isSearchFormCollapsed = false
    }

    /// Starts a complete query carried by a newly opened main window exactly once.
    func loadInitialSelectionIfNeeded() async {
        guard hasPendingInitialSelection else { return }
        hasPendingInitialSelection = false
        await search()
    }

    /// Indicates whether a complete transferred query is still waiting for its one automatic search.
    var startsWithInitialSelection: Bool {
        hasPendingInitialSelection
    }

    /// Requests the missing line field after an incomplete connection-level transfer opens the form.
    var startsWithLineFocus: Bool {
        requestsLineFocus
    }

    /// Municipalities available inside the currently selected Station Timetable catalog.
    var municipalities: [TransitStationTimetableMunicipality] {
        client.stationTimetableMunicipalities(for: timetable)
    }

    var timetables: [TransitTimetable] {
        AppTimetableGroup.stationTimetables(in: client.timetables)
    }

    /// Indicates whether timetable minutes can be matched back to the provider's station board.
    var canFindDepartureResults: Bool {
        client.descriptor.supports(.stationTimetableDepartureResolution) &&
            client.descriptor.supports(.departures)
    }

    /// Indicates whether a matched timetable minute can seed an exact journey search.
    var canFindConnectionResults: Bool {
        canFindDepartureResults && client.descriptor.supports(.connections)
    }

    /// Indicates whether a timetable header can start a station-board search without resolving a specific minute.
    var canFindHeaderDepartureResults: Bool {
        client.descriptor.supports(.departures)
    }

    /// Indicates whether a timetable header can start a journey search without resolving a specific minute.
    var canFindHeaderConnectionResults: Bool {
        client.descriptor.supports(.connections)
    }

    /// Indicates whether a matched timetable minute can continue into a complete service route.
    var canOpenDepartureServices: Bool {
        canFindDepartureResults && client.descriptor.supports(.serviceDetails)
    }

    var canSearch: Bool {
        [line, from, to].allSatisfy {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } && (municipalities.isEmpty || municipality != nil) && !isSearching
    }

    /// Applies both terminal names supplied by the data source with a selected line direction.
    func selectLineSuggestion(_ suggestion: TransitSuggestion) {
        line = suggestion.text
        from = suggestion.from ?? ""
        to = suggestion.to ?? ""
        result = nil
        resultRequest = nil
        errorMessage = nil
    }

    /// Clears line-specific input when switching to another transport catalog.
    func selectTimetable(slug: String) {
        guard let selected = timetables.first(where: { $0.slug == slug }),
              selected != timetable
        else {
            return
        }
        timetable = selected
        municipality = client.defaultStationTimetableMunicipality(for: selected)
        clearRoute()
    }

    /// Selects one local network within a multi-municipality catalog and clears its previous route.
    func selectMunicipality(_ selected: TransitStationTimetableMunicipality) {
        guard municipalities.contains(selected), selected != municipality else { return }
        municipality = selected
        clearRoute()
    }

    private func clearRoute() {
        line = ""
        from = ""
        to = ""
        result = nil
        resultSearchDate = nil
        resultRequest = nil
        submittedRequest = nil
        resolvingDeparture = nil
        errorMessage = nil
    }

    /// Replaces the station-timetable date with today's value from the main-menu shortcut.
    func selectCurrentDate(now: Date = .now) {
        date = now
    }

    /// Swaps both direction stops without repeating the current station-timetable search.
    func swapDirectionStops() {
        swap(&from, &to)
    }

    func search() async {
        guard !isSearching else { return }
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let from = from.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = to.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !from.isEmpty, !to.isEmpty else {
            errorMessage = AppLocalization.string("Enter a line and both direction stops.")
            return
        }

        isSearching = true
        errorMessage = nil
        result = nil
        resultRequest = nil
        resolvingDeparture = nil
        defer { isSearching = false }

        let request = TransitStationTimetableRequest(
            timetable: timetable,
            municipality: municipality,
            line: line,
            from: from,
            to: to,
            serviceDate: TransitRequestFormatting.serviceDate(from: date),
            wholeWeek: wholeWeek
        )

        submittedRequest = request
        await loadTimetable(request)
    }

    var canRefresh: Bool {
        submittedRequest != nil && !isSearching && resolvingDeparture == nil
    }

    func refresh() async {
        guard let request = submittedRequest, canRefresh else { return }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        await loadTimetable(request)
    }

    private func loadTimetable(_ request: TransitStationTimetableRequest) async {
        do {
            let loadedResult = try await client.findStationTimetable(
                request: request,
                language: AppLanguagePreference.transitLanguage
            )
            guard !Task.isCancelled, submittedRequest == request else { return }
            resultSearchDate = request.serviceDate
            resultUsesWholeWeek = request.wholeWeek
            resultRequest = request
            result = loadedResult
        } catch {
            guard !Task.isCancelled, submittedRequest == request else { return }
            errorMessage = AppErrorPresentation.message(for: error)
        }
    }

    /// Builds either station-board mode from the matching endpoint of the submitted direction.
    func submittedHeaderDepartureSearch(
        now: Date = .now,
        isArrival: Bool = false
    ) -> DepartureSearchSelection? {
        DepartureSearchSelectionFactory.search(
            timetable: timetable,
            station: isArrival ? to : from,
            serviceDate: TransitRequestFormatting.serviceDate(from: date),
            serviceTime: TransitRequestFormatting.serviceTime(from: now),
            isArrival: isArrival,
            client: client
        )
    }

    /// Builds a journey query from the submitted route and current clock time on its selected service day.
    func submittedHeaderConnectionSearch(now: Date = .now) -> ConnectionSearchSelection? {
        ConnectionSearchSelectionFactory.stationTimetable(
            timetable: timetable,
            from: from,
            to: to,
            serviceDate: TransitRequestFormatting.serviceDate(from: date),
            serviceTime: TransitRequestFormatting.serviceTime(from: now),
            client: client
        )
    }

    /// Uses the matching provider-returned endpoint from the visible result header for either board mode.
    func resultHeaderDepartureSearch(
        for visibleResult: TransitStationTimetable,
        now: Date = .now,
        isArrival: Bool = false
    ) -> DepartureSearchSelection? {
        guard result == visibleResult, let resultSearchDate else { return nil }
        return DepartureSearchSelectionFactory.search(
            timetable: visibleResult.timetable,
            station: isArrival ? visibleResult.toStop : visibleResult.fromStop,
            serviceDate: resultSearchDate,
            serviceTime: TransitRequestFormatting.serviceTime(from: now),
            isArrival: isArrival,
            client: client
        )
    }

    /// Uses both provider-returned endpoints from the visible result header for a journey query.
    func resultHeaderConnectionSearch(
        for visibleResult: TransitStationTimetable,
        now: Date = .now
    ) -> ConnectionSearchSelection? {
        guard result == visibleResult, let resultSearchDate else { return nil }
        return ConnectionSearchSelectionFactory.stationTimetable(
            timetable: visibleResult.timetable,
            from: visibleResult.fromStop,
            to: visibleResult.toStop,
            serviceDate: resultSearchDate,
            serviceTime: TransitRequestFormatting.serviceTime(from: now),
            client: client
        )
    }

    /// Builds either station-board mode for one provider-returned stop on the displayed service day.
    func departureSearch(
        forStopAt index: Int,
        now: Date = .now,
        isArrival: Bool = false
    ) -> DepartureSearchSelection? {
        guard let result,
              let resultSearchDate,
              result.stops.indices.contains(index)
        else {
            return nil
        }
        return DepartureSearchSelectionFactory.search(
            timetable: result.timetable,
            station: result.stops[index].name,
            serviceDate: resultSearchDate,
            serviceTime: TransitRequestFormatting.serviceTime(from: now),
            isArrival: isArrival,
            client: client
        )
    }

    /// Builds a journey from one route stop toward the displayed direction's opposite endpoint.
    func connectionSearch(
        forStopAt index: Int,
        now: Date = .now
    ) -> ConnectionSearchSelection? {
        guard let result,
              let resultSearchDate,
              result.stops.indices.contains(index)
        else {
            return nil
        }
        let destination = index == result.stops.index(before: result.stops.endIndex)
            ? result.fromStop
            : result.toStop
        return ConnectionSearchSelectionFactory.stationTimetable(
            timetable: result.timetable,
            from: result.stops[index].name,
            to: destination,
            serviceDate: resultSearchDate,
            serviceTime: TransitRequestFormatting.serviceTime(from: now),
            client: client
        )
    }

    /// Resolves one displayed value to the provider's dated service identifier only when the passenger opens it.
    func serviceSelection(
        for departure: StationTimetableDepartureReference
    ) async -> ServiceSelection? {
        guard canOpenDepartureServices else { return nil }
        return await resolveDeparture(departure)?.selection
    }

    /// Resolves one timetable minute into the complete Departures result that contains that run.
    func departureSearch(
        for departure: StationTimetableDepartureReference
    ) async -> ResolvedDepartureSearch? {
        guard canFindDepartureResults else { return nil }
        return await resolveDeparture(departure)?.search
    }

    /// Resolves a timetable minute before starting an arrivals board at the same stop and instant.
    func arrivalSearch(
        for departure: StationTimetableDepartureReference
    ) async -> DepartureSearchSelection? {
        guard canFindDepartureResults else { return nil }
        return await resolveDeparture(departure)?.arrivalSearch
    }

    /// Resolves one timetable minute into a journey from its matched stop to the displayed route destination.
    func connectionSearch(
        for departure: StationTimetableDepartureReference
    ) async -> ConnectionSearchSelection? {
        guard canFindConnectionResults else { return nil }
        return await resolveDeparture(departure)?.connectionSearch
    }

    private func resolveDeparture(
        _ departure: StationTimetableDepartureReference
    ) async -> DepartureResolution? {
        guard canFindDepartureResults,
              resolvingDeparture == nil,
              let result,
              let selectedStop = result.selectedStop,
              let resultSearchDate,
              departure.isPresent(in: result)
        else {
            return nil
        }

        let sourceResult = result

        resolvingDeparture = departure
        errorMessage = nil
        defer {
            if resolvingDeparture == departure {
                resolvingDeparture = nil
            }
        }

        do {
            let resolution = try await client.resolveStationTimetableDeparture(
                request: TransitStationTimetableDepartureResolutionRequest(
                    stationTimetable: sourceResult,
                    scheduleIndex: departure.scheduleIndex,
                    hourIndex: departure.hourIndex,
                    departureIndex: departure.departureIndex,
                    serviceDate: resultSearchDate,
                    wholeWeek: resultUsesWholeWeek
                ),
                language: AppLanguagePreference.transitLanguage
            )
            guard result == sourceResult else { return nil }
            guard let resolution else {
                errorMessage = AppLocalization.string(
                    "%@ could not identify this station-timetable departure.",
                    client.descriptor.displayName
                )
                return nil
            }
            let dateAndTime = TransitRequestFormatting.displayDateAndTime(
                serviceDate: resolution.serviceDate,
                serviceTime: resolution.serviceTime
            ) ?? date
            let timetable = resolution.departure.appTimetable(in: client.timetables)
            return DepartureResolution(
                selection: ServiceSelection(
                    id: resolution.departure.id,
                    timetable: timetable,
                    highlight: ServiceRouteHighlight(
                        fromStop: selectedStop.name,
                        toStop: sourceResult.toStop
                    ),
                    delay: resolution.departure.delay
                ),
                search: ResolvedDepartureSearch(
                    request: resolution.request,
                    page: resolution.page,
                    dateAndTime: dateAndTime
                ),
                arrivalSearch: DepartureSearchSelectionFactory.search(
                    timetable: timetable,
                    station: resolution.departure.stationName ?? selectedStop.name,
                    serviceDate: resolution.serviceDate,
                    serviceTime: resolution.serviceTime,
                    isArrival: true,
                    client: client
                ),
                connectionSearch: ConnectionSearchSelectionFactory.stationTimetable(
                    timetable: timetable,
                    from: selectedStop.name,
                    to: sourceResult.toStop,
                    serviceDate: resolution.serviceDate,
                    serviceTime: resolution.serviceTime,
                    client: client
                )
            )
        } catch {
            if result == sourceResult {
                errorMessage = AppErrorPresentation.message(for: error)
            }
        }
        return nil
    }

    func selectStop(at index: Int) async {
        guard let result,
              result.stops.indices.contains(index),
              !result.stops[index].isSelected,
              !isSearching
        else {
            return
        }

        if index == result.stops.index(before: result.stops.endIndex) {
            await reverseDirection()
        } else {
            from = result.stops[index].name
            await search()
        }
    }

    /// Builds the independent query represented by activating one stop in the currently displayed route.
    func newWindowSelection(forStopAt index: Int) -> StationTimetableSelection? {
        guard let result,
              let resultRequest,
              let resultSearchDate,
              result.stops.indices.contains(index)
        else {
            return nil
        }

        let stop = result.stops[index]
        var from = resultRequest.from
        var to = resultRequest.to
        if !stop.isSelected {
            if index == result.stops.index(before: result.stops.endIndex) {
                swap(&from, &to)
            } else {
                from = stop.name
            }
        }

        return StationTimetableSelection(
            timetable: resultRequest.timetable,
            municipality: resultRequest.municipality,
            line: resultRequest.line,
            from: from,
            to: to,
            serviceDate: resultSearchDate,
            wholeWeek: resultRequest.wholeWeek
        )
    }

    func reverseDirection() async {
        guard !isSearching else { return }
        swapDirectionStops()
        await search()
    }
}

/// Identifies one visible minute without pretending that the station timetable already contains a service ID.
struct StationTimetableDepartureReference: Hashable {
    let scheduleIndex: Int
    let hourIndex: Int
    let departureIndex: Int
    let value: String

    init?(
        scheduleIndex: Int,
        schedule: TransitStationTimetableSchedule,
        hourIndex: Int,
        departureIndex: Int
    ) {
        guard schedule.hours.indices.contains(hourIndex),
              schedule.hours[hourIndex].departures.indices.contains(departureIndex)
        else {
            return nil
        }

        self.scheduleIndex = scheduleIndex
        self.hourIndex = hourIndex
        self.departureIndex = departureIndex
        value = schedule.hours[hourIndex].departures[departureIndex]
    }

    /// Rejects stale clicks after another station-timetable result has replaced the displayed table.
    func isPresent(in timetable: TransitStationTimetable) -> Bool {
        guard timetable.schedules.indices.contains(scheduleIndex),
              let current = Self(
                  scheduleIndex: scheduleIndex,
                  schedule: timetable.schedules[scheduleIndex],
                  hourIndex: hourIndex,
                  departureIndex: departureIndex
              )
        else {
            return false
        }
        return current == self
    }

}
