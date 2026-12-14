import AppKit
import Kastan
import SwiftUI
import WebKit

/// Exposes the bundle icon used consistently by macOS and Kaštan's in-app identity.
@MainActor
enum ApplicationArtwork {
    static var icon: NSImage {
        NSApplication.shared.applicationIconImage ?? NSImage()
    }
}

/// Stable identifiers for the app's main and supporting window scenes.
enum AppWindow {
    static let main = "main"
    static let information = "app-information"
    static let favoriteTimetables = "favorite-timetables"
    static let connectionDetail = "connection-detail"
    static let serviceDetail = "service-detail"
}

/// Identifies one independently restorable main window while retaining its provider choice.
///
/// The unique identifier keeps two windows that use the same provider distinct when they are opened through
/// SwiftUI's value-based window API. The provider identifier remains mutable so a regular provider change can be
/// persisted as part of the scene's restoration value. A connection, station-timetable, or departure-board selection,
/// or a temporary resolved-departures transfer seeds a newly opened window and is cleared after adoption.
struct MainWindowSceneValue: Codable, Hashable {
    let id: UUID
    var dataSourceID: TransitDataSourceID
    var initialConnectionSelection: ConnectionSearchSelection?
    var initialStationTimetableSelection: StationTimetableSelection?
    var initialDepartureSelection: DepartureSearchSelection?
    var initialDepartureSearchTransferID: UUID?

    init(
        id: UUID = UUID(),
        dataSourceID: TransitDataSourceID,
        initialConnectionSelection: ConnectionSearchSelection? = nil,
        initialStationTimetableSelection: StationTimetableSelection? = nil,
        initialDepartureSelection: DepartureSearchSelection? = nil,
        initialDepartureSearchTransferID: UUID? = nil
    ) {
        self.id = id
        self.dataSourceID = dataSourceID
        self.initialConnectionSelection = initialConnectionSelection
        self.initialStationTimetableSelection = initialStationTimetableSelection
        self.initialDepartureSelection = initialDepartureSelection
        self.initialDepartureSearchTransferID = initialDepartureSearchTransferID
    }
}

/// Remembers the non-mock provider from the main window that actually closed most recently.
@MainActor
final class LastClosedMainWindowDataSource: ObservableObject {
    static let storageKey = "lastClosedMainWindowDataSourceID"

    @Published private(set) var dataSourceID: TransitDataSourceID?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedDataSourceID = defaults.string(forKey: Self.storageKey)
            .map { TransitDataSourceID($0) }
        if storedDataSourceID == .mock {
            dataSourceID = nil
            defaults.removeObject(forKey: Self.storageKey)
        } else {
            dataSourceID = storedDataSourceID
        }
    }

    /// Keeps a temporary mock window from replacing the provider used for the next fresh launch.
    func remember(_ dataSourceID: TransitDataSourceID) {
        guard dataSourceID != .mock else { return }
        guard self.dataSourceID != dataSourceID else { return }
        self.dataSourceID = dataSourceID
        defaults.set(dataSourceID.rawValue, forKey: Self.storageKey)
    }

    /// Rejects stale persisted identifiers after a provider is removed or renamed.
    func resolvedDataSourceID(in registry: TransitDataSourceRegistry) -> TransitDataSourceID {
        guard let dataSourceID, registry.dataSource(for: dataSourceID) != nil else {
            return registry.defaultDataSourceID
        }
        return dataSourceID
    }
}

/// Describes how the File menu presents provider-specific main-window creation.
struct AppWindowCommandPolicy {
    let regularDataSources: [TransitDataSourceDescriptor]
    let mockDataSource: TransitDataSourceDescriptor?
    let defaultDataSourceID: TransitDataSourceID

    init(registry: TransitDataSourceRegistry) {
        regularDataSources = registry.descriptors
        mockDataSource = registry.explicitDataSourceDescriptors.first { $0.id == .mock }
        defaultDataSourceID = registry.defaultDataSourceID
    }

    var usesProviderSubmenus: Bool {
        regularDataSources.count > 1
    }

    /// Keeps the familiar shortcuts useful without ever choosing an explicit-only provider implicitly.
    func preferredRegularDataSourceID(
        focusedDataSourceID: TransitDataSourceID?,
        lastClosedDataSourceID: TransitDataSourceID?
    ) -> TransitDataSourceID {
        let regularIDs = Set(regularDataSources.map(\.id))
        if let focusedDataSourceID, regularIDs.contains(focusedDataSourceID) {
            return focusedDataSourceID
        }
        if let lastClosedDataSourceID, regularIDs.contains(lastClosedDataSourceID) {
            return lastClosedDataSourceID
        }
        return defaultDataSourceID
    }
}

/// Distinguishes the two native destinations that share provider-selection behavior.
private enum MainWindowCreationKind {
    case window
    case tab

    var title: LocalizedStringKey {
        switch self {
        case .window: "New Window"
        case .tab: "New Tab"
        }
    }

    var mockTitle: LocalizedStringKey {
        switch self {
        case .window: "New Mock Window"
        case .tab: "New Mock Tab"
        }
    }

    var shortcut: KeyEquivalent {
        switch self {
        case .window: "n"
        case .tab: "t"
        }
    }
}

/// Performs native tab and window operations for the active macOS window.
@MainActor
enum AppWindowActions {
    private static var pendingTabSources: [UUID: NSWindow] = [:]

    /// Creates a fresh main search scene and assigns it to the active native tab group before it is shown.
    static func newTab(
        sceneID: UUID,
        sourceWindow: NSWindow? = NSApplication.shared.keyWindow,
        openMainWindow: () -> Void
    ) {
        guard let sourceWindow else {
            openMainWindow()
            return
        }
        let existingWindows = Set(NSApplication.shared.windows.map(ObjectIdentifier.init))
        pendingTabSources[sceneID] = sourceWindow

        openMainWindow()

        attachNewWindow(
            sceneID: sceneID,
            excluding: existingWindows,
            remainingAttempts: 8
        )
    }

    static func closeTab() {
        NSApplication.shared.keyWindow?.performClose(nil)
    }

    static func closeWindow() {
        guard let window = NSApplication.shared.keyWindow else { return }

        for window in windowsToClose(for: window).reversed() {
            window.performClose(nil)
        }
    }

    /// Returns every tab hosted in the same visual window for the Close Window command.
    static func windowsToClose(for window: NSWindow) -> [NSWindow] {
        closeTargets(selected: window, tabGroup: window.tabGroup?.windows)
    }

    /// Keeps a single ungrouped window as the fallback close target.
    static func closeTargets<Element>(selected: Element, tabGroup: [Element]?) -> [Element] {
        tabGroup ?? [selected]
    }

    /// Consumes a requested tab destination while the new scene's window is still off screen.
    @discardableResult
    static func attachPendingTab(
        _ newWindow: NSWindow,
        sceneID: UUID,
        attach: (NSWindow, NSWindow) -> Void = { sourceWindow, newWindow in
            sourceWindow.addTabbedWindow(newWindow, ordered: .above)
        }
    ) -> Bool {
        guard let sourceWindow = pendingTabSources.removeValue(forKey: sceneID),
              sourceWindow !== newWindow
        else {
            return false
        }
        attach(sourceWindow, newWindow)
        return true
    }

    private static func attachNewWindow(
        sceneID: UUID,
        excluding existingWindows: Set<ObjectIdentifier>,
        remainingAttempts: Int
    ) {
        DispatchQueue.main.async {
            guard pendingTabSources[sceneID] != nil else { return }
            let newWindow = NSApplication.shared.keyWindow.flatMap { window in
                existingWindows.contains(ObjectIdentifier(window)) ? nil : window
            } ?? NSApplication.shared.windows.first { window in
                !existingWindows.contains(ObjectIdentifier(window)) && window.canBecomeMain
            }

            if let newWindow {
                if attachPendingTab(newWindow, sceneID: sceneID) {
                    newWindow.makeKeyAndOrderFront(nil)
                }
            } else if remainingAttempts > 1 {
                attachNewWindow(
                    sceneID: sceneID,
                    excluding: existingWindows,
                    remainingAttempts: remainingAttempts - 1
                )
            } else {
                pendingTabSources.removeValue(forKey: sceneID)
            }
        }
    }
}

/// Joins a newly constructed value-based main window to its requested tab group before its first display.
struct MainWindowTabAttachment: NSViewRepresentable {
    let sceneID: UUID

    func makeNSView(context: Context) -> AttachmentView {
        let view = AttachmentView()
        view.sceneID = sceneID
        return view
    }

    func updateNSView(_ nsView: AttachmentView, context: Context) {
        nsView.sceneID = sceneID
        nsView.attachIfPossible()
    }

    @MainActor
    final class AttachmentView: NSView {
        var sceneID: UUID?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attachIfPossible()
        }

        func attachIfPossible() {
            guard let window, let sceneID else { return }
            AppWindowActions.attachPendingTab(window, sceneID: sceneID)
        }
    }
}

/// Identifies where a connection result should prepare its station-timetable form.
enum StationTimetableOpenDestination: CaseIterable, Hashable, Identifiable {
    case currentTab
    case newTab
    case newWindow

    var id: Self { self }

    var localizationKey: String {
        switch self {
        case .currentTab:
            "Open station timetable"
        case .newTab:
            "Open station timetable in new tab"
        case .newWindow:
            "Open station timetable in new window"
        }
    }

    var title: LocalizedStringKey {
        LocalizedStringKey(localizationKey)
    }

    var systemImage: String {
        switch self {
        case .currentTab:
            "calendar"
        case .newTab:
            "rectangle.on.rectangle"
        case .newWindow:
            "macwindow"
        }
    }
}

/// Maps macOS click modifiers to the three destinations supported by transferred searches.
enum MainSearchOpenDestination: Equatable {
    case current
    case newTab
    case newWindow

    static func preferred(for modifierFlags: NSEvent.ModifierFlags) -> Self {
        guard modifierFlags.contains(.command) else { return .current }
        return modifierFlags.contains(.shift) ? .newWindow : .newTab
    }
}

/// Identifies where a prepared departures-or-arrivals board search should open.
enum DepartureSearchOpenDestination: CaseIterable, Hashable, Identifiable {
    case currentWindow
    case newWindow
    case newTab

    var id: Self { self }

    var localizationKey: String {
        localizationKey(for: .departures)
    }

    func localizationKey(for mode: DepartureBoardMode) -> String {
        switch self {
        case .currentWindow:
            mode == .arrivals ? "Find arrivals" : "Find departures"
        case .newWindow:
            mode == .arrivals
                ? "Find arrivals in new window"
                : "Find departures in new window"
        case .newTab:
            mode == .arrivals
                ? "Find arrivals in new tab"
                : "Find departures in new tab"
        }
    }

    var title: LocalizedStringKey {
        LocalizedStringKey(localizationKey)
    }

    func title(for mode: DepartureBoardMode) -> LocalizedStringKey {
        LocalizedStringKey(localizationKey(for: mode))
    }

    var systemImage: String {
        switch self {
        case .currentWindow:
            AppSection.departures.systemImage
        case .newWindow:
            "macwindow"
        case .newTab:
            "rectangle.on.rectangle"
        }
    }
}

/// Distinguishes the two station-board queries available inside the Departures workspace.
enum DepartureBoardMode: Equatable {
    case departures
    case arrivals
}

/// Presents one station-board action whose native Option alternates select a tab or window.
struct DepartureSearchOpenActions: View {
    let mode: DepartureBoardMode
    let open: (DepartureSearchOpenDestination) -> Void

    init(
        mode: DepartureBoardMode = .departures,
        open: @escaping (DepartureSearchOpenDestination) -> Void
    ) {
        self.mode = mode
        self.open = open
    }

    var body: some View {
        OptionAlternateButton(
            placement: .menu,
            primaryAction: DepartureSearchOpenDestination.currentWindow,
            alternateAction: .newTab,
            shiftAlternateAction: .newWindow,
            title: { $0.title(for: mode) },
            perform: open
        ) { destination in
            Label(destination.title(for: mode), systemImage: destination.systemImage)
        }
    }
}

/// Keeps departures and arrivals beside each other while omitting unavailable board queries.
struct DepartureArrivalSearchOpenActions: View {
    let openDepartures: ((DepartureSearchOpenDestination) -> Void)?
    let openArrivals: ((DepartureSearchOpenDestination) -> Void)?

    var body: some View {
        if let openDepartures {
            DepartureSearchOpenActions(open: openDepartures)
        }
        if let openArrivals {
            DepartureSearchOpenActions(mode: .arrivals, open: openArrivals)
        }
    }
}

/// Identifies where a prepared connection search should open.
enum ConnectionSearchOpenDestination: CaseIterable, Hashable, Identifiable {
    case currentWindow
    case newWindow
    case newTab

    var id: Self { self }

    var localizationKey: String {
        switch self {
        case .currentWindow:
            "Find a connection"
        case .newWindow:
            "Find a connection in new window"
        case .newTab:
            "Find a connection in new tab"
        }
    }

    var title: LocalizedStringKey {
        LocalizedStringKey(localizationKey)
    }

    var systemImage: String {
        switch self {
        case .currentWindow:
            AppSection.connections.systemImage
        case .newWindow:
            "macwindow"
        case .newTab:
            "rectangle.on.rectangle"
        }
    }
}

/// Presents one Connections action whose native Option alternates select a tab or window.
struct ConnectionSearchOpenActions: View {
    let open: (ConnectionSearchOpenDestination) -> Void

    var body: some View {
        OptionAlternateButton(
            placement: .menu,
            primaryAction: ConnectionSearchOpenDestination.currentWindow,
            alternateAction: .newTab,
            shiftAlternateAction: .newWindow,
            title: { $0.title },
            perform: open
        ) { destination in
            Label(destination.title, systemImage: destination.systemImage)
        }
    }
}

/// Connects the File menu to the supported connection search in the focused main window.
struct ConnectionStationTimetableCommandContext {
    let isAvailable: Bool
    let open: (StationTimetableOpenDestination) -> Void
}

/// Connects the File menu to both station-board searches in the focused Connections window.
struct ConnectionDepartureCommandContext {
    let departuresAreAvailable: Bool
    let arrivalsAreAvailable: Bool
    let openDepartures: (DepartureSearchOpenDestination) -> Void
    let openArrivals: (DepartureSearchOpenDestination) -> Void
}

struct ConnectionStationTimetableCommandContextKey: FocusedValueKey {
    typealias Value = ConnectionStationTimetableCommandContext
}

struct ConnectionDepartureCommandContextKey: FocusedValueKey {
    typealias Value = ConnectionDepartureCommandContext
}

extension FocusedValues {
    var connectionStationTimetableCommandContext: ConnectionStationTimetableCommandContext? {
        get { self[ConnectionStationTimetableCommandContextKey.self] }
        set { self[ConnectionStationTimetableCommandContextKey.self] = newValue }
    }

    var connectionDepartureCommandContext: ConnectionDepartureCommandContext? {
        get { self[ConnectionDepartureCommandContextKey.self] }
        set { self[ConnectionDepartureCommandContextKey.self] = newValue }
    }
}

/// Presents one Station timetable action whose native Option alternates select a tab or window.
struct StationTimetableOpenActions: View {
    let open: (StationTimetableOpenDestination) -> Void

    var body: some View {
        OptionAlternateButton(
            placement: .menu,
            primaryAction: StationTimetableOpenDestination.currentTab,
            alternateAction: .newTab,
            shiftAlternateAction: .newWindow,
            title: { $0.title },
            perform: open
        ) { destination in
            Label(destination.title, systemImage: destination.systemImage)
        }
    }
}

/// Adds the focused connection search's route transitions to the File menu in their contextual order.
struct ConnectionSearchCommands: Commands {
    @FocusedValue(\.connectionDepartureCommandContext) private var departureContext
    @FocusedValue(\.connectionStationTimetableCommandContext) private var stationTimetableContext

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Divider()

            DepartureSearchOpenActions { destination in
                departureContext?.openDepartures(destination)
            }
            .disabled(departureContext?.departuresAreAvailable != true)

            DepartureSearchOpenActions(mode: .arrivals) { destination in
                departureContext?.openArrivals(destination)
            }
            .disabled(departureContext?.arrivalsAreAvailable != true)

            StationTimetableOpenActions { destination in
                stationTimetableContext?.open(destination)
            }
            .disabled(stationTimetableContext?.isAvailable != true)
        }
    }
}

/// Keeps SwiftUI's generic close commands from duplicating Kaštan's explicit tab and window actions.
@MainActor
final class ApplicationMainMenu: NSObject {
    static let shared = ApplicationMainMenu()
    private var cleanupScheduled = false
    private var mockDataSourceDisplayName: String?
    private var contextualPrintItem: (menu: NSMenu, item: NSMenuItem, modifiers: NSEvent.ModifierFlags)?

    func install(mockDataSourceDisplayName: String? = nil) {
        self.mockDataSourceDisplayName = mockDataSourceDisplayName
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(menuDidAddItem(_:)),
            name: NSMenu.didAddItemNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(menuDidBeginTracking(_:)),
            name: NSMenu.didBeginTrackingNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(menuDidEndTracking(_:)),
            name: NSMenu.didEndTrackingNotification,
            object: nil
        )

        scheduleCleanup()
    }

    @objc private func menuDidAddItem(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu,
              Self.menu(menu, belongsTo: NSApplication.shared.mainMenu)
        else { return }

        scheduleCleanup()
    }

    /// Scopes result-menu shortcuts to open menus and refreshes native alternates in the menu bar.
    @objc private func menuDidBeginTracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu else { return }
        if Self.menu(menu, belongsTo: NSApplication.shared.mainMenu) {
            configureMockDataSourceAlternates(in: menu)
            return
        }

        let modifiers = NSEvent.modifierFlags.union(NSApp.currentEvent?.modifierFlags ?? [])
        Self.configureConnectionDetailReference(in: menu, modifierFlags: modifiers)

        let printTitle = PDFExportAction.print.localizedTitle
        guard contextualPrintItem == nil,
              let item = menu.items.first(where: { $0.title == printTitle && $0.keyEquivalent.isEmpty })
        else { return }

        contextualPrintItem = (menu, item, item.keyEquivalentModifierMask)
        item.keyEquivalent = String(PDFExportAction.printShortcut.key.character)
        item.keyEquivalentModifierMask = [.command]
    }

    /// Captures the opening click so the item remains selectable when Option is released.
    static func configureConnectionDetailReference(in menu: NSMenu, modifierFlags: NSEvent.ModifierFlags) {
        let title = AppLocalization.string("Copy detail reference")
        menu.item(withTitle: title)?.isHidden = !modifierFlags.contains(.option)
    }

    @objc private func menuDidEndTracking(_ notification: Notification) {
        guard let menu = notification.object as? NSMenu,
              let tracked = contextualPrintItem, menu === tracked.menu
        else { return }

        tracked.item.keyEquivalent = ""
        tracked.item.keyEquivalentModifierMask = tracked.modifiers
        contextualPrintItem = nil
    }

    private func scheduleCleanup() {
        guard !cleanupScheduled else { return }
        cleanupScheduled = true

        DispatchQueue.main.async { [self] in
            cleanupScheduled = false
            for menu in NSApplication.shared.mainMenu?.items.compactMap(\.submenu) ?? [] {
                let isWindowsMenu = menu === NSApplication.shared.windowsMenu
                removeGenericCloseCommands(from: menu)
                removeRedundantAppInformationCommand(
                    from: menu,
                    isWindowsMenu: isWindowsMenu
                )
                applyFavoriteTimetablesIcon(to: menu, isWindowsMenu: isWindowsMenu)
                configureMockDataSourceAlternates(in: menu)
                removeRedundantSeparators(from: menu)
            }
        }
    }

    /// Uses AppKit's native alternate-item behavior on every supported macOS version.
    ///
    /// SwiftUI exposes modifier-key alternates only on newer systems. The command buttons are deliberately emitted
    /// beside their regular counterparts and this pass marks the mock actions as native Option alternates.
    private func configureMockDataSourceAlternates(in menu: NSMenu) {
        Self.configureMockDataSourceAlternates(
            in: menu,
            mockDataSourceDisplayName: mockDataSourceDisplayName
        )
    }

    static func configureMockDataSourceAlternates(
        in menu: NSMenu,
        mockDataSourceDisplayName: String?
    ) {
        let directTitles = [
            AppLocalization.string("New Mock Window"),
            AppLocalization.string("New Mock Tab"),
        ]

        for item in menu.items {
            if directTitles.contains(item.title) || item.title == mockDataSourceDisplayName {
                makeOptionAlternate(item)
            }

            guard let submenu = item.submenu else { continue }
            configureMockDataSourceAlternates(
                in: submenu,
                mockDataSourceDisplayName: mockDataSourceDisplayName
            )
        }
    }

    static func menu(_ menu: NSMenu, belongsTo rootMenu: NSMenu?) -> Bool {
        guard let rootMenu else { return false }
        var candidate: NSMenu? = menu
        while let current = candidate {
            if current === rootMenu { return true }
            candidate = current.supermenu
        }
        return false
    }

    private static func makeOptionAlternate(_ item: NSMenuItem) {
        item.isAlternate = true
        item.keyEquivalentModifierMask.insert(.option)
    }

    private func removeGenericCloseCommands(from menu: NSMenu) {
        let genericActions = [
            #selector(NSWindow.performClose(_:)),
            Selector(("closeAll:"))
        ]
        let genericItems = menu.items.filter { item in
            guard let action = item.action else { return false }
            return genericActions.contains(action)
        }

        for item in genericItems {
            menu.removeItem(item)
        }
    }

    private func removeRedundantAppInformationCommand(from menu: NSMenu, isWindowsMenu: Bool) {
        let redundantItems = menu.items.filter { item in
            Self.isRedundantAppInformationItem(title: item.title, isWindowsMenu: isWindowsMenu)
        }

        for item in redundantItems {
            menu.removeItem(item)
        }
    }

    static func isRedundantAppInformationItem(title: String, isWindowsMenu: Bool) -> Bool {
        isWindowsMenu && title == AppLocalization.string("About Kaštan")
    }

    /// Marks the favorites-manager command like its toolbar counterpart without decorating window-list entries.
    private func applyFavoriteTimetablesIcon(to menu: NSMenu, isWindowsMenu: Bool) {
        guard isWindowsMenu else { return }

        let title = AppLocalization.string("Favorite timetables")
        guard let command = menu.items.first(where: { $0.title == title }) else { return }
        command.image = NSImage(systemSymbolName: "star", accessibilityDescription: title)
    }

    private func removeRedundantSeparators(from menu: NSMenu) {
        for index in menu.items.indices.reversed() {
            guard menu.items[index].isSeparatorItem else { continue }

            let isLeading = index == 0
            let followsSeparator = index > 0 && menu.items[index - 1].isSeparatorItem
            if isLeading || followsSeparator {
                menu.removeItem(at: index)
            }
        }

        while menu.items.last?.isSeparatorItem == true {
            menu.removeItem(at: menu.items.count - 1)
        }
    }
}

/// Gives the primary WindowGroup a complete, unambiguous set of File menu commands.
struct AppWindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.activeDataSourceDescriptor) private var activeDataSourceDescriptor
    @ObservedObject private var lastClosedDataSource: LastClosedMainWindowDataSource
    private let policy: AppWindowCommandPolicy

    init(
        dataSources: TransitDataSourceRegistry,
        lastClosedDataSource: LastClosedMainWindowDataSource
    ) {
        policy = AppWindowCommandPolicy(registry: dataSources)
        _lastClosedDataSource = ObservedObject(wrappedValue: lastClosedDataSource)
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            creationCommand(.window)
            creationCommand(.tab)

            Divider()

            Button("Close Tab") {
                AppWindowActions.closeTab()
            }
            .keyboardShortcut("w")

            Button("Close Window") {
                AppWindowActions.closeWindow()
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])
        }
    }

    @ViewBuilder
    private func creationCommand(_ kind: MainWindowCreationKind) -> some View {
        if policy.usesProviderSubmenus {
            Menu(kind.title) {
                providerChoices(for: kind)
            }
        } else if let dataSource = policy.regularDataSources.first {
            creationButton(kind, dataSource: dataSource, title: kind.title)
                .keyboardShortcut(kind.shortcut)

            if let mockDataSource = policy.mockDataSource {
                creationButton(kind, dataSource: mockDataSource, title: kind.mockTitle)
                    .keyboardShortcut(kind.shortcut, modifiers: [.command, .option])
            }
        }
    }

    @ViewBuilder
    private func providerChoices(for kind: MainWindowCreationKind) -> some View {
        let preferredID = policy.preferredRegularDataSourceID(
            focusedDataSourceID: activeDataSourceDescriptor?.id,
            lastClosedDataSourceID: lastClosedDataSource.dataSourceID
        )

        ForEach(policy.regularDataSources, id: \.id) { dataSource in
            if dataSource.id == preferredID {
                creationButton(
                    kind,
                    dataSource: dataSource,
                    title: LocalizedStringKey(dataSource.displayName)
                )
                .keyboardShortcut(kind.shortcut)

                if let mockDataSource = policy.mockDataSource {
                    creationButton(
                        kind,
                        dataSource: mockDataSource,
                        title: LocalizedStringKey(mockDataSource.displayName)
                    )
                    .keyboardShortcut(kind.shortcut, modifiers: [.command, .option])
                }
            } else {
                creationButton(
                    kind,
                    dataSource: dataSource,
                    title: LocalizedStringKey(dataSource.displayName)
                )
            }
        }
    }

    private func creationButton(
        _ kind: MainWindowCreationKind,
        dataSource: TransitDataSourceDescriptor,
        title: LocalizedStringKey
    ) -> some View {
        Button(title) {
            let sceneValue = MainWindowSceneValue(dataSourceID: dataSource.id)
            switch kind {
            case .window:
                openWindow(id: AppWindow.main, value: sceneValue)
            case .tab:
                AppWindowActions.newTab(sceneID: sceneValue.id) {
                    openWindow(id: AppWindow.main, value: sceneValue)
                }
            }
        }
    }
}

/// Routes the standard About command to Kaštan's product and data-source information window.
struct AppInformationCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Kaštan") {
                openWindow(id: AppWindow.information)
            }
        }
    }
}

/// Opens Kaštan Help and maintains the external links in the standard Help menu.
struct AppHelpCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button("Kaštan Help") {
                AppHelpTopic.introduction.open()
            }
            Divider()
            ForEach(AppInformationLinks.localized.destinations) { destination in
                Button {
                    NSWorkspace.shared.open(destination.url)
                } label: {
                    Label(
                        LocalizedStringKey(destination.titleKey),
                        systemImage: destination.systemImage
                    )
                }
            }
        }
    }
}

/// Identifies the bundled pages opened by the Help menu and contextual controls.
enum AppHelpTopic: String, CaseIterable {
    case introduction = "index"
    case advancedSearch = "advanced-search"
    case position = "service-position"
    case sms = "train-position-sms"
    case delayDataSource = "delay-data-source"

    var title: LocalizedStringKey {
        switch self {
        case .introduction: "Kaštan Help"
        case .advancedSearch: "Advanced search options"
        case .position: "About the service position"
        case .sms: "Train position by SMS"
        case .delayDataSource: "Source of delay data"
        }
    }

    var systemImage: String {
        switch self {
        case .introduction, .advancedSearch, .position, .delayDataSource: "questionmark.circle"
        case .sms: "iphone"
        }
    }

    /// Resolves the bundled page in the app's language.
    func pageURL(in app: Bundle = .main, language: TransitLanguage = AppLanguagePreference.transitLanguage) -> URL? {
        guard let folder = app.object(forInfoDictionaryKey: "CFBundleHelpBookFolder") as? String,
              let resources = app.resourceURL,
              let book = Bundle(url: resources.appendingPathComponent(folder))
        else { return nil }
        return book.url(forResource: rawValue, withExtension: "html", subdirectory: nil, localization: language.rawValue)
    }

    @MainActor
    func open() {
        guard let page = pageURL() else { return }
        AppHelpWindowController.shared.open(page)
    }
}

/// Displays the bundled Help book in one local window, including its sidebar and article links.
@MainActor
final class AppHelpWindowController: NSWindowController, WKNavigationDelegate {
    static let shared = AppHelpWindowController()

    let webView: WKWebView
    private var resources: URL?

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        webView = WKWebView(frame: .zero, configuration: configuration)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppLocalization.string("Kaštan Help")
        window.contentMinSize = NSSize(width: 350, height: 360)
        window.isRestorable = false
        window.contentView = webView
        window.center()
        super.init(window: window)
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    required init?(coder: NSCoder) {
        fatalError("AppHelpWindowController requires programmatic initialization")
    }

    func open(_ page: URL) {
        let resources = page.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL
        self.resources = resources
        webView.loadFileURL(page, allowingReadAccessTo: resources)
        showWindow(nil)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        if url.isFileURL, let resources,
           url.standardizedFileURL.pathComponents.starts(with: resources.pathComponents) {
            return .allow
        }
        if navigationAction.navigationType == .linkActivated,
           let scheme = url.scheme, ["https", "http"].contains(scheme) {
            NSWorkspace.shared.open(url)
        }
        return .cancel
    }
}

/// Opens a specific Help article from the control it describes.
struct AppHelpTopicButton: View {
    let topic: AppHelpTopic

    var body: some View {
        Button {
            topic.open()
        } label: {
            Label(topic.title, systemImage: topic.systemImage)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help(Text(topic.title))
    }
}

/// Defines the current-value shortcuts grouped inside the Edit menu.
enum FillCurrentAction: CaseIterable, Hashable, Identifiable {
    case fromPlace
    case toPlace
    case dateAndTime
    case date
    case time

    static let placeActions: [Self] = [.fromPlace, .toPlace]
    static let temporalActions: [Self] = [.dateAndTime, .date, .time]

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .fromPlace:
            "From Place"
        case .toPlace:
            "To Place"
        case .dateAndTime:
            "Date and time"
        case .date:
            "Date"
        case .time:
            "Time"
        }
    }

    var systemImage: String {
        switch self {
        case .fromPlace, .toPlace:
            "location"
        case .dateAndTime:
            "calendar.badge.clock"
        case .date:
            "calendar"
        case .time:
            "clock"
        }
    }

    /// Keeps unsupported values visible but disabled as the active search mode changes.
    static func supportedActions(for section: AppSection) -> Set<Self> {
        switch section {
        case .connections:
            Set(allCases)
        case .departures:
            Set(temporalActions)
        case .stationTimetables:
            [.date]
        }
    }
}

/// Connects Edit-menu search commands to the editable form in the focused main window.
struct SearchEditCommandContext {
    let enabledFillCurrentActions: Set<FillCurrentAction>
    let performFillCurrent: (FillCurrentAction) -> Void
    let swapPlaces: (() -> Void)?

    func isFillCurrentEnabled(_ action: FillCurrentAction) -> Bool {
        enabledFillCurrentActions.contains(action)
    }
}

struct SearchEditCommandContextKey: FocusedValueKey {
    typealias Value = SearchEditCommandContext
}

extension FocusedValues {
    var searchEditCommandContext: SearchEditCommandContext? {
        get { self[SearchEditCommandContextKey.self] }
        set { self[SearchEditCommandContextKey.self] = newValue }
    }
}

/// Keeps current-value and route-swap actions together in the standard Edit menu.
struct SearchEditCommands: Commands {
    @FocusedValue(\.searchEditCommandContext) private var context

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Divider()

            Menu("Fill Current") {
                ForEach(FillCurrentAction.placeActions) { action in
                    fillCurrentButton(action)
                }

                Divider()

                ForEach(FillCurrentAction.temporalActions) { action in
                    fillCurrentButton(action)
                }
            }

            Button {
                context?.swapPlaces?()
            } label: {
                Label("Swap From and To", systemImage: "arrow.left.arrow.right")
            }
            .disabled(context?.swapPlaces == nil)

            Divider()
        }
    }

    private func fillCurrentButton(_ action: FillCurrentAction) -> some View {
        Button {
            context?.performFillCurrent(action)
        } label: {
            Label(action.title, systemImage: action.systemImage)
        }
        .disabled(context?.isFillCurrentEnabled(action) != true)
    }
}

/// Defines the result-detail actions shared by the active window's toolbar and the File menu.
enum ResultDetailAction: CaseIterable, Hashable, Identifiable {
    case sendByEmail
    case addToCalendar
    case printPDF
    case share

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .sendByEmail:
            ConnectionEmailAction.sendViaIDOS.title
        case .addToCalendar:
            "Add to Calendar"
        case .printPDF:
            PDFExportAction.print.title
        case .share:
            ResultSharingAction.link.title
        }
    }

    var systemImage: String {
        switch self {
        case .sendByEmail:
            ConnectionEmailAction.sendViaIDOS.systemImage
        case .addToCalendar:
            "calendar.badge.plus"
        case .printPDF:
            PDFExportAction.print.systemImage
        case .share:
            ResultSharingAction.link.systemImage
        }
    }

    /// Replaces result-action presentations when their Option alternates are active.
    func title(
        emailAction: ConnectionEmailAction = .sendViaIDOS,
        calendarExportAction: CalendarExportAction = .addToCalendar,
        pdfExportAction: PDFExportAction = .print,
        sharingAction: ResultSharingAction = .link
    ) -> LocalizedStringKey {
        switch self {
        case .sendByEmail:
            emailAction.title
        case .addToCalendar:
            calendarExportAction.title
        case .printPDF:
            pdfExportAction.title
        case .share:
            sharingAction.title
        }
    }

    func systemImage(
        emailAction: ConnectionEmailAction = .sendViaIDOS,
        calendarExportAction: CalendarExportAction = .addToCalendar,
        pdfExportAction: PDFExportAction = .print,
        sharingAction: ResultSharingAction = .link
    ) -> String {
        switch self {
        case .sendByEmail:
            emailAction.systemImage
        case .addToCalendar:
            calendarExportAction.systemImage
        case .printPDF:
            pdfExportAction.systemImage
        case .share:
            sharingAction.systemImage
        }
    }

    /// Keeps email connection-specific while every loaded result retains portable text sharing.
    static func availableActions(
        canSendByEmail: Bool,
        canAddToCalendar: Bool = true,
        canExportPDF: Bool = true
    ) -> [Self] {
        allCases.filter { action in
            switch action {
            case .sendByEmail:
                canSendByEmail
            case .addToCalendar:
                canAddToCalendar
            case .printPDF:
                canExportPDF
            case .share:
                true
            }
        }
    }
}

/// Maps a provider's advertised export contract to result controls that can safely be presented.
struct ResultDetailActionAvailability: Equatable {
    let canSendByEmail: Bool
    let canAddToCalendar: Bool
    let canExportPDF: Bool

    /// Mail composition needs an email draft and at least one attachment format advertised by the provider.
    var canComposeConnectionEmailInMail: Bool {
        canSendByEmail && (canAddToCalendar || canExportPDF)
    }

    static func connection(_ descriptor: TransitDataSourceDescriptor) -> Self {
        Self(
            canSendByEmail: descriptor.supports(.connectionEmail),
            canAddToCalendar: descriptor.supports(.connectionCalendarExport),
            canExportPDF: descriptor.supports(.connectionPDFExport)
        )
    }

    static func service(_ descriptor: TransitDataSourceDescriptor) -> Self {
        Self(
            canSendByEmail: false,
            canAddToCalendar: descriptor.supports(.serviceCalendarExport),
            canExportPDF: descriptor.supports(.servicePDFExport)
        )
    }
}

/// Connects commands in the macOS main menu to the currently focused connection or service detail.
struct ResultDetailCommandContext {
    let hasLoadedResult: Bool
    let isPerformingAction: Bool
    let permanentLink: URL?
    let shareText: String?
    let availability: ResultDetailActionAvailability
    let performEmailAction: ((ConnectionEmailAction) -> Void)?
    let performCalendarAction: (CalendarExportAction) -> Void
    let performPDFAction: (PDFExportAction) -> Void

    init(
        hasLoadedResult: Bool,
        isPerformingAction: Bool,
        permanentLink: URL?,
        shareText: String?,
        availability: ResultDetailActionAvailability = .init(
            canSendByEmail: true,
            canAddToCalendar: true,
            canExportPDF: true
        ),
        performEmailAction: ((ConnectionEmailAction) -> Void)? = nil,
        performCalendarAction: @escaping (CalendarExportAction) -> Void,
        performPDFAction: @escaping (PDFExportAction) -> Void
    ) {
        self.hasLoadedResult = hasLoadedResult
        self.isPerformingAction = isPerformingAction
        self.permanentLink = permanentLink
        self.shareText = shareText
        self.availability = availability
        self.performEmailAction = performEmailAction
        self.performCalendarAction = performCalendarAction
        self.performPDFAction = performPDFAction
    }

    func isEnabled(_ action: ResultDetailAction) -> Bool {
        guard !isPerformingAction else { return false }

        switch action {
        case .sendByEmail:
            return availability.canSendByEmail && hasLoadedResult && performEmailAction != nil
        case .addToCalendar:
            return availability.canAddToCalendar && hasLoadedResult
        case .printPDF:
            return availability.canExportPDF && hasLoadedResult
        case .share:
            return hasLoadedResult && (permanentLink != nil || shareText?.isEmpty == false)
        }
    }
}

struct ResultDetailCommandContextKey: FocusedValueKey {
    typealias Value = ResultDetailCommandContext
}

struct ConnectionBatchCommandContextKey: FocusedValueKey {
    typealias Value = ConnectionBatch
}

/// Shares the focused result's reload action across the menu and toolbar.
struct ResultRefreshAction: FocusedValueKey {
    typealias Value = Self

    static let title = "Refresh results"
    static let systemImage = "arrow.clockwise"

    let isEnabled: Bool
    let perform: @MainActor () -> Void

    @MainActor
    static func run(_ action: Self?) {
        guard let action, action.isEnabled else { return }
        action.perform()
    }
}

struct ResultRefreshButton: View {
    let action: ResultRefreshAction?

    var body: some View {
        Button {
            ResultRefreshAction.run(action)
        } label: {
            Label(LocalizedStringKey(ResultRefreshAction.title), systemImage: ResultRefreshAction.systemImage)
        }
        .disabled(action?.isEnabled != true)
    }
}

extension FocusedValues {
    var resultRefresh: ResultRefreshAction? {
        get { self[ResultRefreshAction.self] }
        set { self[ResultRefreshAction.self] = newValue }
    }

    var resultDetailCommandContext: ResultDetailCommandContext? {
        get { self[ResultDetailCommandContextKey.self] }
        set { self[ResultDetailCommandContextKey.self] = newValue }
    }

    var connectionBatch: ConnectionBatch? {
        get { self[ConnectionBatchCommandContextKey.self] }
        set { self[ConnectionBatchCommandContextKey.self] = newValue }
    }
}

/// Mirrors sharing and the print/download pair in File for the focused connection results.
struct ConnectionBatchCommands: Commands {
    @FocusedValue(\.connectionBatch) private var batch

    var body: some Commands {
        CommandGroup(after: .importExport) {
            if let batch {
                Divider()
                Button {
                    ConnectionBatchAction.share.perform(batch)
                } label: {
                    label(for: .share, batch: batch)
                }
                OptionAlternateButton(
                    placement: .menu,
                    primaryAction: ConnectionBatchAction.print,
                    alternateAction: ConnectionBatchAction.downloadPDF,
                    primaryShortcut: PDFExportAction.printShortcut,
                    title: { LocalizedStringKey($0.localizedTitle(for: batch)) }
                ) { action in
                    action.perform(batch)
                } label: { action in
                    label(for: action, batch: batch)
                }
            }
        }
    }

    private func label(for action: ConnectionBatchAction, batch: ConnectionBatch) -> some View {
        Label(action.localizedTitle(for: batch), systemImage: action.systemImage)
    }
}

/// Mirrors every result-detail toolbar action in the application's single File menu command group.
struct ResultDetailCommands: Commands {
    @FocusedValue(\.resultDetailCommandContext) private var context
    @FocusedValue(\.connectionBatch) private var batch

    var body: some Commands {
        CommandGroup(after: .importExport) {
            if context?.availability.canSendByEmail != false {
                ConnectionEmailButton(
                    placement: .menu,
                    canComposeInMail: context?.availability.canComposeConnectionEmailInMail != false
                ) { emailAction in
                    context?.performEmailAction?(emailAction)
                } label: { emailAction in
                    actionLabel(.sendByEmail, emailAction: emailAction)
                }
                .disabled(context?.isEnabled(.sendByEmail) != true)
            }
            if context?.availability.canAddToCalendar != false {
                CalendarExportButton(placement: .menu) { calendarExportAction in
                    context?.performCalendarAction(calendarExportAction)
                } label: { calendarExportAction in
                    actionLabel(.addToCalendar, calendarExportAction: calendarExportAction)
                }
                .disabled(context?.isEnabled(.addToCalendar) != true)
            }
            if context?.availability.canExportPDF != false {
                PDFExportButton(
                    placement: .menu,
                    printShortcut: batch == nil ? PDFExportAction.printShortcut : nil
                ) { pdfExportAction in
                    context?.performPDFAction(pdfExportAction)
                } label: { pdfExportAction in
                    actionLabel(.printPDF, pdfExportAction: pdfExportAction)
                }
                .disabled(context?.isEnabled(.printPDF) != true)
            }

            ResultShareButton(
                link: context?.permanentLink,
                text: context?.shareText,
                placement: .menu
            ) { sharingAction in
                actionLabel(.share, sharingAction: sharingAction)
            }
            .disabled(context?.isEnabled(.share) != true)
        }
    }

    private func actionLabel(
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
    }
}

/// Presents the same persistent result options in the View menu and the Results settings pane.
struct AppearanceToggles: View {
    @Binding var showsConnectionBadges: Bool
    @Binding var showsItemDetails: Bool
    @Binding var showsLiveDelays: Bool
    @Binding var showsAlternatingRowBackgrounds: Bool
    @Binding var showsSymbolsAsText: Bool

    var body: some View {
        Toggle(isOn: $showsConnectionBadges) {
            Label("Show connection badges", systemImage: "tag")
        }
        Toggle(isOn: $showsItemDetails) {
            Label("Show item details", systemImage: "info.circle")
        }
        Toggle(isOn: $showsLiveDelays) {
            Label("Show delay information", systemImage: "clock")
        }
        Toggle(isOn: $showsAlternatingRowBackgrounds) {
            Label(
                "Show alternating row backgrounds",
                systemImage: AlternatingRowBackgroundPresentation.menuSystemImage
            )
        }
        Toggle(isOn: $showsSymbolsAsText) {
            Label("Replace symbols with text", systemImage: "textformat")
        }
    }
}

/// Shares optional place types between Settings and the View menu. Stops are always suggested.
struct PlaceSuggestionToggles: View {
    @Binding var showsAddresses: Bool
    @Binding var showsBoroughs: Bool
    @Binding var showsMunicipalities: Bool

    var body: some View {
        toggle("Addresses", kind: .address, isOn: $showsAddresses)
        toggle("Boroughs", kind: .borough, isOn: $showsBoroughs)
        toggle("Municipalities", kind: .municipality, isOn: $showsMunicipalities)
    }

    /// Matches the place icons in autocomplete without repeating their names in VoiceOver.
    private func toggle(_ title: LocalizedStringKey, kind: PlaceSuggestionKind, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label {
                Text(title)
            } icon: {
                Text(kind.emoji)
                    .font(.title3)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Places the preview heading just above the recessed example, below the editable options.
private struct SettingsPane<Options: View, Preview: View>: View {
    let previewTitle: LocalizedStringKey
    let optionsHeight: CGFloat
    @ViewBuilder let options: Options
    @ViewBuilder let preview: Preview

    var body: some View {
        VStack(spacing: 0) {
            Form { options }
                .formStyle(.grouped)
                .toggleStyle(.switch)
                .frame(height: optionsHeight)

            VStack(alignment: .leading, spacing: 8) {
                Text(previewTitle)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                VStack(alignment: .leading, spacing: 10) { preview }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background {
                        let panel = RoundedRectangle(cornerRadius: 10, style: .continuous)
                        panel.fill(Color(nsColor: .windowBackgroundColor)
                            .shadow(.inner(color: .black.opacity(0.18), radius: 3, y: 2)))
                        panel.strokeBorder(.separator)
                    }
            }
            .padding(.horizontal, 20)
            Spacer(minLength: 0)
        }
    }
}

/// Shows a read-only journey below the Results switches without running a search.
struct ConnectionSettingsPreview: View {
    /// The preview panel already supplies the card's background and insets.
    private struct InlineCardStyle: GroupBoxStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.content
        }
    }

    let showsConnectionBadges: Bool
    let showsItemDetails: Bool
    let showsSymbolsAsText: Bool

    /// Two legs demonstrate row shading. The delay and accessibility notice remain independent of each other.
    static let connection = TransitConnection(
        dataSourceID: .mock,
        timetableIdentifier: MockTransitDataSource.timetable.identifier,
        id: "appearance",
        departureTime: "16:15",
        departureStation: "Praha hl. n.",
        arrivalTime: "16:35",
        arrivalStation: "Anděl",
        duration: "20 min",
        legs: [
            TransitConnectionLeg(
                name: "S7", color: "#2673C5", transportMode: .train,
                departureTime: "16:15", fromStation: "Praha hl. n.",
                arrivalTime: "16:23", toStation: "Praha-Smíchov",
                carrier: "České dráhy", delay: "Current delay of 3 minutes",
                serviceInformation: [
                    TransitServiceInformation(text: AppLocalization.string("Wheelchair accessible"), category: .wheelchair)
                ]
            ),
            TransitConnectionLeg(
                name: "Metro B", color: "#E3AC15", transportMode: .metro,
                departureTime: "16:33", fromStation: "Smíchovské nádraží",
                arrivalTime: "16:35", toStation: "Anděl",
                carrier: "Dopravní podnik hl. m. Prahy"
            ),
        ]
    )

    var body: some View {
        ConnectionCard(
            number: nil,
            connection: Self.connection,
            timetable: MockTransitDataSource.timetable,
            client: MockTransitDataSource(),
            isShortest: true,
            showsConnectionBadges: showsConnectionBadges,
            showsItemDetails: showsItemDetails,
            showsServiceInformationText: showsSymbolsAsText,
            showsStopNoteText: showsSymbolsAsText,
            isPerformingAction: false,
            timeFrameCoordinateSpace: nil,
            openConnection: nil,
            openService: nil,
            performEmailAction: { _ in },
            performCalendarAction: { _ in },
            performPDFAction: { _ in },
            fallbackServiceDate: nil,
            openStationTimetable: nil,
            openDepartures: nil
        )
        .groupBoxStyle(InlineCardStyle())
        .allowsHitTesting(false)
    }
}

/// Demonstrates the place filters below their switches. Stations remain visible with every filter off.
struct PlaceSuggestionsPreview: View {
    let visibility: PlaceSuggestionVisibility

    static let places = [
        TransitSuggestion(text: "Praha hl. n.", description: "station"),
        TransitSuggestion(text: "Praha, Vinohradská 12", description: "address"),
        TransitSuggestion(text: "Praha, Vinohrady", description: "borough"),
        TransitSuggestion(text: "Praha", description: "municipality"),
    ]

    var body: some View {
        ForEach(Self.places.filter(visibility.includes), id: \.text) { place in
            let presentation = PlaceSuggestionPresentation(suggestion: place)
            LabeledContent {
                Text(presentation.kind.localizedName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } label: {
                Label {
                    Text(place.text)
                } icon: {
                    Text(presentation.emoji)
                        .font(.title3)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Keeps search navigation and application-wide result presentation in the standard View menu.
struct AppSectionCommands: Commands {
    @FocusedValue(\.appSectionSelection) private var selection: Binding<AppSection>?
    @FocusedValue(\.availableAppSections) private var availableSections: Set<AppSection>?
    @FocusedValue(\.activeDataSourceDescriptor) private var activeDataSourceDescriptor
    @FocusedValue(\.resultRefresh) private var resultRefresh
    let appearanceToggles: AppearanceToggles
    let placeSuggestionToggles: PlaceSuggestionToggles

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            ResultRefreshButton(action: resultRefresh)
                .keyboardShortcut("r")

            Divider()

            sectionToggle(.connections)
            sectionToggle(.departures)
            sectionToggle(.stationTimetables)

            Divider()

            appearanceToggles

            Divider()

            if activeDataSourceDescriptor?.supports(.placeSuggestions) != false {
                Menu {
                    placeSuggestionToggles
                        .labelStyle(.titleOnly)
                } label: {
                    Label("Place suggestions", systemImage: "text.magnifyingglass")
                }

                Divider()
            }
        }
    }

    private func sectionToggle(_ section: AppSection) -> some View {
        Toggle(isOn: binding(for: section)) {
            Label(section.title, systemImage: section.systemImage)
        }
        .disabled(selection == nil || availableSections?.contains(section) != true)
    }

    private func binding(for section: AppSection) -> Binding<Bool> {
        Binding(
            get: { selection?.wrappedValue == section },
            set: { isSelected in
                if isSelected {
                    selection?.wrappedValue = section
                }
            }
        )
    }
}

/// Launches the native Kaštan experience while sharing all IDOS behavior with the CLI and MCP server.
@main
struct KastanApp: App {
    /// Keeps the shared timetable and date columns directly adjacent while retaining usable journey options.
    static let minimumMainWindowWidth = max(
        DetailLayout.minimumAvailableWidth(
            fittingContentWidth: JourneySearchHeaderLayout.minimumContentWidth
        ),
        DetailLayout.minimumAvailableWidth(
            fittingContentWidth: JourneyOptionRowLayout.minimumContentWidth
        )
    )
    /// Opens new main windows directly at the narrowest width supported by the active localization.
    static let defaultMainWindowWidth = minimumMainWindowWidth

    @AppStorage(ConnectionBadgePreference.storageKey)
    private var showsConnectionBadges = ConnectionBadgePreference.defaultValue
    @AppStorage(ResultItemDetailsPreference.storageKey)
    private var showsItemDetails = ResultItemDetailsPreference.defaultValue
    @AppStorage(LiveDelayPreference.storageKey)
    private var showsLiveDelays = LiveDelayPreference.defaultValue
    @AppStorage(AlternatingRowBackgroundPreference.storageKey)
    private var showsAlternatingRowBackgrounds = AlternatingRowBackgroundPreference.defaultValue
    @AppStorage(SymbolTextPreference.storageKey)
    private var showsSymbolsAsText = SymbolTextPreference.defaultValue
    @AppStorage(PlaceSuggestionVisibilityPreference.addressesStorageKey)
    private var showsAddressSuggestions = PlaceSuggestionVisibilityPreference.defaultValue
    @AppStorage(PlaceSuggestionVisibilityPreference.boroughsStorageKey)
    private var showsBoroughSuggestions = PlaceSuggestionVisibilityPreference.defaultValue
    @AppStorage(PlaceSuggestionVisibilityPreference.municipalitiesStorageKey)
    private var showsMunicipalitySuggestions = PlaceSuggestionVisibilityPreference.defaultValue
    /// Registers concrete providers once and routes restorable results back to the source that issued them.
    private let dataSources = TransitDataSourceRegistry.builtIn
    @StateObject private var lastClosedDataSource = LastClosedMainWindowDataSource()
    @StateObject private var lastSelectedTimetable = LastSelectedTimetable()

    init() {
        SymbolTextPreference.migrateLegacyValues()
        ApplicationMainMenu.shared.install(
            mockDataSourceDisplayName: dataSources.explicitDataSourceDescriptors
                .first { $0.id == .mock }?
                .displayName
        )
    }

    private var appearanceToggles: AppearanceToggles {
        AppearanceToggles(
            showsConnectionBadges: $showsConnectionBadges,
            showsItemDetails: $showsItemDetails,
            showsLiveDelays: $showsLiveDelays,
            showsAlternatingRowBackgrounds: $showsAlternatingRowBackgrounds,
            showsSymbolsAsText: $showsSymbolsAsText
        )
    }

    private var placeSuggestionToggles: PlaceSuggestionToggles {
        PlaceSuggestionToggles(
            showsAddresses: $showsAddressSuggestions,
            showsBoroughs: $showsBoroughSuggestions,
            showsMunicipalities: $showsMunicipalitySuggestions
        )
    }

    private var placeVisibility: PlaceSuggestionVisibility {
        PlaceSuggestionVisibility(
            showsAddresses: showsAddressSuggestions,
            showsBoroughs: showsBoroughSuggestions,
            showsMunicipalities: showsMunicipalitySuggestions
        )
    }

    var body: some Scene {
        WindowGroup(id: AppWindow.main, for: MainWindowSceneValue.self) { sceneValue in
            ContentView(
                sceneValue: sceneValue,
                dataSources: dataSources,
                lastClosedDataSource: lastClosedDataSource,
                lastSelectedTimetable: lastSelectedTimetable,
                showsConnectionBadges: showsConnectionBadges,
                showsItemDetails: showsItemDetails,
                showsServiceInformationText: showsSymbolsAsText,
                showsStopNoteText: showsSymbolsAsText
            )
                .environment(\.showsAlternatingRowBackgrounds, showsAlternatingRowBackgrounds)
                .environment(\.showsLiveDelays, showsLiveDelays)
                .environment(\.placeSuggestionVisibility, placeVisibility)
                .frame(minWidth: Self.minimumMainWindowWidth, minHeight: 520)
        } defaultValue: {
            MainWindowSceneValue(
                dataSourceID: lastClosedDataSource.resolvedDataSourceID(in: dataSources)
            )
        }
        .defaultSize(width: Self.defaultMainWindowWidth, height: 720)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            AppWindowCommands(
                dataSources: dataSources,
                lastClosedDataSource: lastClosedDataSource
            )
            ConnectionSearchCommands()
            ResultDetailCommands()
            ConnectionBatchCommands()
            AppSectionCommands(
                appearanceToggles: appearanceToggles,
                placeSuggestionToggles: placeSuggestionToggles
            )
            SearchEditCommands()
            AppInformationCommands()
            AppHelpCommands()
        }

        Settings {
            TabView {
                SettingsPane(previewTitle: "Sample connection", optionsHeight: 230) {
                    appearanceToggles
                } preview: {
                    ConnectionSettingsPreview(
                        showsConnectionBadges: showsConnectionBadges,
                        showsItemDetails: showsItemDetails,
                        showsSymbolsAsText: showsSymbolsAsText
                    )
                    .environment(\.showsAlternatingRowBackgrounds, showsAlternatingRowBackgrounds)
                    .environment(\.showsLiveDelays, showsLiveDelays)
                }
                .frame(height: 585)
                .tabItem {
                    Label("Results", systemImage: "list.bullet.rectangle")
                }

                SettingsPane(previewTitle: "Sample suggestions", optionsHeight: 162) {
                    placeSuggestionToggles
                } preview: {
                    PlaceSuggestionsPreview(visibility: placeVisibility)
                }
                .frame(height: 360)
                .tabItem {
                    Label("Suggestions", systemImage: "text.magnifyingglass")
                }
            }
            .frame(width: 460)
            .fixedSize(horizontal: false, vertical: true)
        }

        Window("Favorite timetables", id: AppWindow.favoriteTimetables) {
            NavigationStack {
                FavoriteTimetablesView(
                    timetables: dataSources.descriptors.flatMap { descriptor in
                        dataSources.dataSource(for: descriptor.id)?.timetables ?? []
                    },
                    dataSourceDescriptors: dataSources.descriptors
                )
            }
            .frame(minWidth: FavoriteTimetablesView.minimumWindowWidth, minHeight: 520)
        }
        .defaultSize(width: FavoriteTimetablesView.defaultWindowWidth, height: 620)
        .defaultPosition(.center)

        Window("About Kaštan", id: AppWindow.information) {
            AppInformationView()
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        WindowGroup("Service route", id: AppWindow.serviceDetail, for: ServiceSelection.self) { selection in
            if let selection = selection.wrappedValue,
               let dataSource = dataSources.dataSource(for: selection.timetable.dataSourceID) {
                ServiceDetailWindowContent(
                    selection: selection,
                    client: dataSource,
                    showsItemDetails: showsItemDetails,
                    showsStopNoteText: showsSymbolsAsText
                )
                .environment(\.showsAlternatingRowBackgrounds, showsAlternatingRowBackgrounds)
                .environment(\.showsLiveDelays, showsLiveDelays)
            }
        }
        .commandsRemoved()
        .defaultSize(width: ServiceDetailView.defaultWindowWidth, height: 640)

        WindowGroup("Connection detail", id: AppWindow.connectionDetail, for: ConnectionSelection.self) { selection in
            if let selection = selection.wrappedValue,
               let dataSource = dataSources.dataSource(for: selection.dataSourceID) {
                ConnectionDetailWindowContent(
                    selection: selection,
                    client: dataSource,
                    showsConnectionBadges: showsConnectionBadges,
                    showsItemDetails: showsItemDetails,
                    showsServiceInformationText: showsSymbolsAsText,
                    showsStopNoteText: showsSymbolsAsText
                )
                .environment(\.showsAlternatingRowBackgrounds, showsAlternatingRowBackgrounds)
                .environment(\.showsLiveDelays, showsLiveDelays)
            }
        }
        .commandsRemoved()
        .defaultSize(width: ConnectionDetailView.defaultWindowWidth, height: 640)
    }
}
