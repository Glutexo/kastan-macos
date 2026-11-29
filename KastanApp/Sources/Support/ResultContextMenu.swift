import SwiftUI

/// Identifies the passenger result whose contextual actions must stay under the pointer.
enum ResultContextTarget: CaseIterable {
    case connection
    case service
}

/// Defines stable contextual-menu contents independently of the visible ellipsis or right-click gesture.
enum ResultContextAction: Hashable, Identifiable {
    case preview
    case selectConnection
    case openInNewWindow
    case separator
    case detail(ResultDetailAction)

    var id: Self { self }

    /// Services retain a compact preview and expose every detail action once their complete route has loaded.
    static func availableActions(
        for target: ResultContextTarget,
        availability: ResultDetailActionAvailability = .init(
            canSendByEmail: true,
            canAddToCalendar: true,
            canExportPDF: true
        )
    ) -> [Self] {
        let navigation: [Self]
        let details: [ResultDetailAction]

        switch target {
        case .connection:
            navigation = [.selectConnection, .openInNewWindow]
            details = ResultDetailAction.availableActions(
                canSendByEmail: availability.canSendByEmail,
                canAddToCalendar: availability.canAddToCalendar,
                canExportPDF: availability.canExportPDF
            )
        case .service:
            navigation = [.preview]
            details = ResultDetailAction.availableActions(
                canSendByEmail: false,
                canAddToCalendar: availability.canAddToCalendar,
                canExportPDF: availability.canExportPDF
            )
        }

        return navigation + [.separator] + details.map(Self.detail)
    }
}

/// Supplies the result-specific wording and stable symbols shared by every contextual menu.
struct ResultContextActionLabel: View {
    let action: ResultContextAction
    let target: ResultContextTarget
    let emailAction: ConnectionEmailAction
    let calendarExportAction: CalendarExportAction
    let pdfExportAction: PDFExportAction
    let sharingAction: ResultSharingAction
    let isConnectionSelected: Bool

    init(
        action: ResultContextAction,
        target: ResultContextTarget,
        emailAction: ConnectionEmailAction = .sendViaIDOS,
        calendarExportAction: CalendarExportAction = .addToCalendar,
        pdfExportAction: PDFExportAction = .print,
        sharingAction: ResultSharingAction = .link,
        isConnectionSelected: Bool = false
    ) {
        self.action = action
        self.target = target
        self.emailAction = emailAction
        self.calendarExportAction = calendarExportAction
        self.pdfExportAction = pdfExportAction
        self.sharingAction = sharingAction
        self.isConnectionSelected = isConnectionSelected
    }

    @ViewBuilder
    var body: some View {
        switch action {
        case .preview:
            Label("Preview service", systemImage: "eye")
        case .selectConnection:
            if isConnectionSelected {
                Label("Deselect Connection", systemImage: "minus.square")
            } else {
                Label("Select Connection", systemImage: "checkmark.square")
            }
        case .openInNewWindow:
            switch target {
            case .connection:
                Label("Open in new window", systemImage: "macwindow")
            case .service:
                EmptyView()
            }
        case .detail(let action):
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
        case .separator:
            EmptyView()
        }
    }
}

/// Renders the complete connection action set in both its ellipsis and whole-card context menus.
struct ConnectionContextMenuContent: View {
    let availability: ResultDetailActionAvailability
    let permanentLink: URL?
    let shareText: String
    let isPerformingAction: Bool
    let isSelected: Binding<Bool>?
    let openInNewWindow: () -> Void
    let openStationTimetable: ((StationTimetableOpenDestination) -> Void)?
    let openDepartures: ((DepartureSearchOpenDestination) -> Void)?
    let openArrivals: ((DepartureSearchOpenDestination) -> Void)?
    let performEmailAction: (ConnectionEmailAction) -> Void
    let performCalendarAction: (CalendarExportAction) -> Void
    let performPDFAction: (PDFExportAction) -> Void

    var body: some View {
        ForEach(
            ResultContextAction.availableActions(
                for: .connection,
                availability: availability
            )
        ) { action in
            control(action)
        }
    }

    @ViewBuilder
    private func control(_ action: ResultContextAction) -> some View {
        switch action {
        case .preview:
            EmptyView()
        case .selectConnection:
            if let isSelected {
                Button {
                    isSelected.wrappedValue.toggle()
                } label: {
                    ResultContextActionLabel(
                        action: action,
                        target: .connection,
                        isConnectionSelected: isSelected.wrappedValue
                    )
                }
            }
        case .openInNewWindow:
            Button(action: openInNewWindow) {
                ResultContextActionLabel(action: action, target: .connection)
            }
        case .separator:
            Divider()
            DepartureArrivalSearchOpenActions(
                openDepartures: openDepartures,
                openArrivals: openArrivals
            )
            if let openStationTimetable {
                StationTimetableOpenActions(open: openStationTimetable)
            }
            if openStationTimetable != nil || openDepartures != nil || openArrivals != nil {
                Divider()
            }
        case .detail(.sendByEmail):
            ConnectionEmailButton(
                placement: .menu,
                canComposeInMail: availability.canComposeConnectionEmailInMail,
                perform: performEmailAction
            ) { emailAction in
                ResultContextActionLabel(
                    action: action,
                    target: .connection,
                    emailAction: emailAction
                )
            }
            .disabled(isPerformingAction)
        case .detail(.addToCalendar):
            CalendarExportButton(
                placement: .menu,
                perform: performCalendarAction
            ) { calendarExportAction in
                ResultContextActionLabel(
                    action: action,
                    target: .connection,
                    calendarExportAction: calendarExportAction
                )
            }
            .disabled(isPerformingAction)
        case .detail(.printPDF):
            PDFExportButton(
                placement: .menu,
                perform: performPDFAction
            ) { pdfExportAction in
                ResultContextActionLabel(
                    action: action,
                    target: .connection,
                    pdfExportAction: pdfExportAction
                )
            }
            .disabled(isPerformingAction)
        case .detail(.share):
            ResultShareButton(
                link: permanentLink,
                text: shareText,
                placement: .menu
            ) { sharingAction in
                ResultContextActionLabel(
                    action: action,
                    target: .connection,
                    sharingAction: sharingAction
                )
            }
            .disabled(isPerformingAction)
        }
    }
}

/// Keeps a service row's complete action set from falling through to its enclosing connection menu.
struct ServiceContextMenuContent: View {
    @ObservedObject var model: ServiceDetailViewModel
    let showPreview: () -> Void
    let openStationTimetable: ((StationTimetableOpenDestination) -> Void)?
    let openDepartures: ((DepartureSearchOpenDestination) -> Void)?
    let openArrivals: ((DepartureSearchOpenDestination) -> Void)?

    init(
        model: ServiceDetailViewModel,
        showPreview: @escaping () -> Void,
        openStationTimetable: ((StationTimetableOpenDestination) -> Void)? = nil,
        openDepartures: ((DepartureSearchOpenDestination) -> Void)? = nil,
        openArrivals: ((DepartureSearchOpenDestination) -> Void)? = nil
    ) {
        self.model = model
        self.showPreview = showPreview
        self.openStationTimetable = openStationTimetable
        self.openDepartures = openDepartures
        self.openArrivals = openArrivals
    }

    var body: some View {
        ForEach(
            ResultContextAction.availableActions(
                for: .service,
                availability: .service(model.dataSourceDescriptor)
            )
        ) { action in
            control(action)
        }
    }

    /// Keeps first-open actions selectable; the chosen action performs the shared lazy detail load itself.
    var detailActionsAreDisabled: Bool {
        model.isPerformingExport
    }

    @ViewBuilder
    private func control(_ action: ResultContextAction) -> some View {
        switch action {
        case .preview:
            Button(action: showPreview) {
                ResultContextActionLabel(action: action, target: .service)
            }
        case .selectConnection, .openInNewWindow:
            EmptyView()
        case .separator:
            Divider()
            DepartureArrivalSearchOpenActions(
                openDepartures: openDepartures,
                openArrivals: openArrivals
            )
            if let openStationTimetable {
                StationTimetableOpenActions(open: openStationTimetable)
            }
            if openStationTimetable != nil || openDepartures != nil || openArrivals != nil {
                Divider()
            }
        case .detail(.sendByEmail):
            EmptyView()
        case .detail(.addToCalendar):
            CalendarExportButton(placement: .menu) { calendarExportAction in
                Task { await model.performCalendarAction(calendarExportAction) }
            } label: { calendarExportAction in
                ResultContextActionLabel(
                    action: action,
                    target: .service,
                    calendarExportAction: calendarExportAction
                )
            }
            .disabled(detailActionsAreDisabled)
        case .detail(.printPDF):
            PDFExportButton(placement: .menu) { pdfExportAction in
                Task { await model.performPDFAction(pdfExportAction) }
            } label: { pdfExportAction in
                ResultContextActionLabel(
                    action: action,
                    target: .service,
                    pdfExportAction: pdfExportAction
                )
            }
            .disabled(detailActionsAreDisabled)
        case .detail(.share):
            ResultShareButton(
                placement: .menu,
                offersLink: model.dataSourceDescriptor.supports(.servicePermanentLinks),
                resolvingLink: model.localizedPermanentLink,
                resolvingText: model.localizedShareText
            ) { sharingAction in
                ResultContextActionLabel(
                    action: action,
                    target: .service,
                    sharingAction: sharingAction
                )
            }
            .disabled(detailActionsAreDisabled)
        }
    }
}
