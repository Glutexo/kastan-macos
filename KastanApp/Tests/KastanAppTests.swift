import AppKit
import Foundation
import Kastan
@testable import KastanApp
import PDFKit
import SwiftUI
import WebKit
import XCTest

private final class FlippedScrollDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class ElasticTestClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        proposedBounds
    }
}

@MainActor
final class KastanAppTests: XCTestCase {
    func testSystemSurfacesUseBundleIcon() throws {
        let bundleIcon = try XCTUnwrap(NSApplication.shared.applicationIconImage)

        XCTAssertIdentical(ApplicationArtwork.icon, bundleIcon)
        XCTAssertNil(
            NSApplication.shared.dockTile.contentView,
            "The Dock and app switcher must not override the bundle icon used by Finder"
        )
    }

    func testProductMenuActionsAppearOnlyOnce() throws {
        let mainMenu = try XCTUnwrap(NSApplication.shared.mainMenu)
        let menuItems = mainMenu.items.compactMap(\.submenu).flatMap(\.items)
        XCTAssertFalse(menuItems.contains { $0.title == AppLocalization.string("Favorites") })
        let actionKeys = [
            "Send by Email",
            "Compose in Mail",
            "Add to Calendar",
            "Download ICS File",
            "Print…",
            "Download PDF File",
            "Share Link",
            "Share Text",
            "Find departures",
            "Find departures in new window",
            "Find departures in new tab",
            "Find arrivals",
            "Find arrivals in new window",
            "Find arrivals in new tab",
            "Open station timetable",
            "Open station timetable in new tab",
            "Open station timetable in new window",
        ]

        for key in actionKeys {
            let title = AppLocalization.string(key)
            XCTAssertEqual(
                menuItems.filter { $0.title == title }.count,
                1,
                "Expected exactly one \(title) command in the application menu"
            )
        }

        let optionAlternateKeys = [
            "Compose in Mail",
            "Download ICS File",
            "Download PDF File",
            "Share Text",
            "Find departures in new tab",
            "Find arrivals in new tab",
            "Open station timetable in new tab",
        ]
        for key in optionAlternateKeys {
            let alternateItem = try XCTUnwrap(
                menuItems.first { $0.title == AppLocalization.string(key) }
            )
            XCTAssertTrue(alternateItem.isAlternate)
            XCTAssertTrue(alternateItem.keyEquivalentModifierMask.contains(.option))
            XCTAssertFalse(alternateItem.keyEquivalentModifierMask.contains(.shift))
        }

        for key in [
            "Find departures in new window",
            "Find arrivals in new window",
            "Open station timetable in new window",
        ] {
            let alternateItem = try XCTUnwrap(
                menuItems.first { $0.title == AppLocalization.string(key) }
            )
            XCTAssertTrue(alternateItem.isAlternate)
            XCTAssertTrue(alternateItem.keyEquivalentModifierMask.contains(.option))
            XCTAssertTrue(alternateItem.keyEquivalentModifierMask.contains(.shift))
        }

        XCTAssertFalse(
            menuItems.contains { $0.title == AppLocalization.string("Open Link") },
            "Opening a result link belongs inside the sharing picker instead of the application menu"
        )
    }

    func testSettingsPreviewsDemonstrateEveryOptionWithoutLiveData() throws {
        let connection = ConnectionSettingsPreview.connection
        XCTAssertEqual(connection.dataSourceID, .mock)
        XCTAssertEqual(connection.legs.count, 2)
        XCTAssertTrue(ConnectionResultsPresentation.shortestConnectionIDs(in: [connection]).contains(connection.id))
        XCTAssertTrue(ConnectionResultTimes(connection: connection).hasAdjustedTime)
        XCTAssertTrue(connection.legs.allSatisfy { $0.carrier != nil && $0.id == nil })
        let information = try XCTUnwrap(connection.legs.first?.serviceInformation.first)
        XCTAssertEqual(information.category, .wheelchair)
        XCTAssertFalse(information.text.isEmpty)

        let places = PlaceSuggestionsPreview.places
        XCTAssertEqual(
            places.map { PlaceSuggestionKind(description: $0.description) },
            [.station, .bus, .accessibleEntrance, .address, .borough, .municipality]
        )
        let stationsOnly = PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station])
        XCTAssertEqual(places.filter(stationsOnly.includes), Array(places.prefix(1)))

        let preview = NSHostingView(rootView: ConnectionSettingsPreview(
            showsConnectionBadges: true,
            showsItemDetails: true,
            showsSymbolsAsText: true
        )
        .environment(\.showsLiveDelays, true)
        .frame(width: 400))
        XCTAssertLessThanOrEqual(preview.fittingSize.height, 300)
    }

    func testSettingsPanesStayInSyncWithViewMenu() async throws {
        func waitUntil(_ condition: () -> Bool) async throws {
            for _ in 0..<150 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        let appMenu = try XCTUnwrap(NSApplication.shared.mainMenu?.items.first?.submenu)
        let settings = appMenu.items.filter {
            $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == [.command]
        }
        XCTAssertEqual(settings.count, 1)
        let command = try XCTUnwrap(settings.first)
        XCTAssertTrue(command.isEnabled)

        let previousTab = UserDefaults.standard.string(forKey: SettingsTab.storageKey)
        defer { UserDefaults.standard.set(previousTab, forKey: SettingsTab.storageKey) }
        let previousWindows = Set(NSApp.windows.filter(\.isVisible))
        appMenu.performActionForItem(at: appMenu.index(of: command))
        func settingsWindow() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && !previousWindows.contains($0) && $0.canBecomeKey }
        }
        try await waitUntil { settingsWindow() != nil }
        let window = try XCTUnwrap(settingsWindow())
        defer { window.performClose(nil) }
        let toolbar = try XCTUnwrap(window.toolbar)
        func selectPane(_ pane: String) throws {
            let title = AppLocalization.string(pane)
            let item = try XCTUnwrap(toolbar.items.first { $0.label == title }, title)
            if item.itemIdentifier != toolbar.selectedItemIdentifier {
                let action = try XCTUnwrap(item.action)
                XCTAssertTrue(NSApp.sendAction(action, to: item.target, from: item))
            }
        }
        func switches(in pane: String, count: Int) async throws -> [NSSwitch] {
            try selectPane(pane)
            func visibleSwitches() -> [NSSwitch] {
                guard let content = window.contentView else { return [] }
                content.layoutSubtreeIfNeeded()
                return content.allDescendantViews.compactMap { $0 as? NSSwitch }
                    .filter { !$0.isHiddenOrHasHiddenAncestor }
                    .sorted { $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY }
            }
            try await waitUntil { visibleSwitches().count == count }
            let controls = visibleSwitches()
            XCTAssertEqual(controls.count, count, pane)
            return controls
        }
        let results = [
            ("Show connection badges", ConnectionBadgePreference.storageKey),
            ("Show item details", ResultItemDetailsPreference.storageKey),
            ("Show delay information", LiveDelayPreference.storageKey),
            ("Show alternating row backgrounds", AlternatingRowBackgroundPreference.storageKey),
            ("Replace symbols with text", SymbolTextPreference.storageKey),
        ]
        // SwiftUI refreshes each menu's checkmarks when AppKit requests its contents.
        let submenuTitle = AppLocalization.string("Place suggestions")
        func viewItem(_ title: String, inSuggestions: Bool) -> NSMenuItem? {
            guard let viewMenu = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: {
                $0.item(withTitle: submenuTitle) != nil
            }) else { return nil }
            viewMenu.delegate?.menuNeedsUpdate?(viewMenu)
            guard inSuggestions else { return viewMenu.item(withTitle: title) }
            guard let submenu = viewMenu.item(withTitle: submenuTitle)?.submenu else { return nil }
            submenu.delegate?.menuNeedsUpdate?(submenu)
            return submenu.item(withTitle: title)
        }

        // Check each pane in display order without retaining test preferences.
        func check(_ control: NSSwitch, option: (String, String), inSuggestions: Bool) async throws {
            let (label, key) = option
            XCTAssertTrue(control.isEnabled)
            XCTAssertTrue(control.visibleRect.contains(control.bounds))
            let title = AppLocalization.string(label)
            let initial = control.state
            let saved = UserDefaults.standard.object(forKey: key)
            defer { UserDefaults.standard.set(saved, forKey: key) }
            func menuItem() -> NSMenuItem? {
                viewItem(title, inSuggestions: inSuggestions)
            }

            control.state = initial == .on ? .off : .on
            control.sendAction(control.action, to: control.target)
            try await waitUntil { menuItem()?.state == control.state }
            XCTAssertNotEqual(control.state, initial, label)
            XCTAssertEqual(UserDefaults.standard.bool(forKey: key), control.state == .on, label)
            let item = try XCTUnwrap(menuItem(), label)
            let menu = try XCTUnwrap(item.menu)
            XCTAssertEqual(item.state, control.state, label)
            menu.performActionForItem(at: menu.index(of: item))
            try await waitUntil { control.state == initial && menuItem()?.state == initial }
            XCTAssertEqual(control.state, initial, label)
            XCTAssertEqual(menuItem()?.state, initial, label)
        }

        // The star can redirect an already open Settings window from another pane.
        _ = try await switches(in: "Results", count: results.count)
        let savedFavorites = UserDefaults.standard.string(forKey: TimetableFavorites.storageKey)
        UserDefaults.standard.set(SettingsTab.favorites.rawValue, forKey: SettingsTab.storageKey)
        func timetableRowCount() -> Int {
            window.contentView?.layoutSubtreeIfNeeded()
            return window.contentView?.allDescendantViews.compactMap { $0 as? NSTableView }
                .first { !$0.isHiddenOrHasHiddenAncestor }?.numberOfRows ?? 0
        }
        try await waitUntil { timetableRowCount() > 0 }
        let favoritesTab = try XCTUnwrap(toolbar.items.first { $0.label == AppLocalization.string("Favorites") })
        XCTAssertEqual(toolbar.selectedItemIdentifier, favoritesTab.itemIdentifier)
        XCTAssertEqual(UserDefaults.standard.string(forKey: TimetableFavorites.storageKey), savedFavorites)
        let allRows = timetableRowCount()
        XCTAssertGreaterThan(allRows, 0)
        let search = try XCTUnwrap(window.contentView?.allDescendantViews.compactMap { $0 as? NSSearchField }
            .first { !$0.isHiddenOrHasHiddenAncestor })
        XCTAssertTrue(search.visibleRect.contains(search.bounds))
        XCTAssertTrue(window.makeFirstResponder(search))
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        editor.insertText("odis", replacementRange: editor.selectedRange())
        try await waitUntil {
            let rows = timetableRowCount()
            return rows > 0 && rows < allRows
        }
        XCTAssertGreaterThan(timetableRowCount(), 0)
        XCTAssertLessThan(timetableRowCount(), allRows)
        editor.insertText("xyz", replacementRange: editor.selectedRange())
        try await waitUntil { timetableRowCount() == 0 }
        XCTAssertEqual(timetableRowCount(), 0)
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        try await waitUntil { timetableRowCount() == allRows }
        XCTAssertEqual(timetableRowCount(), allRows)

        let controls = try await switches(in: "Results", count: results.count)
        for (control, option) in zip(controls, results) {
            try await check(control, option: option, inSuggestions: false)
        }

        let modeKey = PlaceSuggestionVisibilityPreference.modeStorageKey
        let maskKey = PlaceSuggestionVisibilityPreference.selectedTypesStorageKey
        let previousMode = UserDefaults.standard.object(forKey: modeKey)
        let previousMask = UserDefaults.standard.object(forKey: maskKey)
        defer {
            UserDefaults.standard.set(previousMode, forKey: modeKey)
            UserDefaults.standard.set(previousMask, forKey: maskKey)
        }
        UserDefaults.standard.set(PlaceSuggestionFilterMode.only.rawValue, forKey: modeKey)
        UserDefaults.standard.set(0, forKey: maskKey)
        let placeControls = try await switches(in: "Suggestions", count: IDOSPlaceType.allCases.count)
        let labels = ["Addresses", "Boroughs", "Municipalities", "Railway stations", "Stops", "Accessible entrances"]
        for (control, type) in zip(placeControls, IDOSPlaceType.allCases) {
            let title = AppLocalization.string(labels[type.rawValue])
            try await waitUntil { control.isEnabled && control.state == .off }
            XCTAssertTrue(control.isEnabled, title)
            XCTAssertTrue(control.visibleRect.contains(control.bounds), title)
            control.state = .on
            control.sendAction(control.action, to: control.target)
            try await waitUntil { viewItem(title, inSuggestions: true)?.state == .on }
            let item = try XCTUnwrap(viewItem(title, inSuggestions: true), title)
            XCTAssertEqual(UserDefaults.standard.integer(forKey: maskKey), type.bit, title)
            XCTAssertEqual(item.state, .on, title)
            let menu = try XCTUnwrap(item.menu)
            menu.performActionForItem(at: menu.index(of: item))
            try await waitUntil { control.state == .off && viewItem(title, inSuggestions: true)?.state == .off }
            XCTAssertEqual(UserDefaults.standard.integer(forKey: maskKey), 0, title)
            XCTAssertEqual(control.state, .off, title)
        }
    }

    func testViewMenuOffersPersistentResultPresentationSettings() throws {
        let badgeTitle = AppLocalization.string("Show connection badges")
        let detailsTitle = AppLocalization.string("Show item details")
        let liveDelaysTitle = AppLocalization.string("Show delay information")
        let alternatingRowsTitle = AppLocalization.string("Show alternating row backgrounds")
        let symbolTextTitle = AppLocalization.string("Replace symbols with text")
        let menus = try XCTUnwrap(NSApplication.shared.mainMenu).items
            .compactMap(\.submenu)
            .filter { menu in
                menu.items.contains { $0.title == badgeTitle } &&
                    menu.items.contains { $0.title == detailsTitle } &&
                    menu.items.contains { $0.title == liveDelaysTitle } &&
                    menu.items.contains { $0.title == alternatingRowsTitle } &&
                    menu.items.contains { $0.title == symbolTextTitle }
            }

        XCTAssertEqual(menus.count, 1)
        let badgeItem = try XCTUnwrap(menus[0].items.first { $0.title == badgeTitle })
        let detailsItem = try XCTUnwrap(menus[0].items.first { $0.title == detailsTitle })
        let liveDelaysItem = try XCTUnwrap(menus[0].items.first { $0.title == liveDelaysTitle })
        let alternatingRowsItem = try XCTUnwrap(
            menus[0].items.first { $0.title == alternatingRowsTitle }
        )
        let symbolTextItem = try XCTUnwrap(
            menus[0].items.first { $0.title == symbolTextTitle }
        )
        let storedBadgeValue = UserDefaults.standard.object(
            forKey: ConnectionBadgePreference.storageKey
        ) as? Bool
        let storedDetailsValue = UserDefaults.standard.object(
            forKey: ResultItemDetailsPreference.storageKey
        ) as? Bool
        let storedLiveDelaysValue = UserDefaults.standard.object(
            forKey: LiveDelayPreference.storageKey
        ) as? Bool
        let storedAlternatingRowsValue = UserDefaults.standard.object(
            forKey: AlternatingRowBackgroundPreference.storageKey
        ) as? Bool
        let storedSymbolTextValue = UserDefaults.standard.object(
            forKey: SymbolTextPreference.storageKey
        ) as? Bool
        let badgesAreShown = storedBadgeValue ?? ConnectionBadgePreference.defaultValue
        let detailsAreShown = storedDetailsValue ?? ResultItemDetailsPreference.defaultValue
        let liveDelaysAreShown = storedLiveDelaysValue ?? LiveDelayPreference.defaultValue
        let alternatingRowsAreShown = storedAlternatingRowsValue ??
            AlternatingRowBackgroundPreference.defaultValue
        let symbolsAreShownAsText = storedSymbolTextValue ?? SymbolTextPreference.defaultValue
        XCTAssertEqual(badgeItem.state, badgesAreShown ? .on : .off)
        XCTAssertEqual(detailsItem.state, detailsAreShown ? .on : .off)
        XCTAssertEqual(liveDelaysItem.state, liveDelaysAreShown ? .on : .off)
        XCTAssertEqual(alternatingRowsItem.state, alternatingRowsAreShown ? .on : .off)
        XCTAssertEqual(symbolTextItem.state, symbolsAreShownAsText ? .on : .off)
        XCTAssertNotNil(badgeItem.image)
        XCTAssertNotNil(detailsItem.image)
        XCTAssertNotNil(liveDelaysItem.image)
        XCTAssertNotNil(alternatingRowsItem.image)
        XCTAssertNotNil(symbolTextItem.image)
        XCTAssertFalse(ConnectionBadgePreference.defaultValue)
        XCTAssertFalse(ResultItemDetailsPreference.defaultValue)
        XCTAssertTrue(LiveDelayPreference.defaultValue)
        XCTAssertTrue(AlternatingRowBackgroundPreference.defaultValue)
        XCTAssertFalse(SymbolTextPreference.defaultValue)

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        XCTAssertEqual(
            [
                "Show alternating row backgrounds",
                "Show connection badges",
                "Show delay information",
                "Show item details",
                "Replace symbols with text",
            ].map {
                czech.localizedString(forKey: $0, value: nil, table: nil)
            },
            [
                "Střídat barvy pozadí řádků",
                "Zobrazit štítky spojení",
                "Zobrazit údaje o zpoždění",
                "Zobrazit podrobnosti položek",
                "Nahradit symboly textem",
            ]
        )
        XCTAssertEqual(
            [
                "Show alternating row backgrounds",
                "Show connection badges",
                "Show delay information",
                "Show item details",
                "Replace symbols with text",
            ].map {
                english.localizedString(forKey: $0, value: nil, table: nil)
            },
            [
                "Show alternating row backgrounds",
                "Show connection badges",
                "Show delay information",
                "Show item details",
                "Replace symbols with text",
            ]
        )
    }

    func testViewMenuOffersPersistentPlaceSuggestionSettings() throws {
        let submenuTitle = AppLocalization.string("Place suggestions")
        let optionKeys = ["Addresses", "Boroughs", "Municipalities", "Railway stations", "Stops", "Accessible entrances"]
        let menuItems = try XCTUnwrap(NSApplication.shared.mainMenu).items
            .compactMap(\.submenu)
            .flatMap(\.items)
        let submenuItem = try XCTUnwrap(menuItems.first { $0.title == submenuTitle })
        let submenu = try XCTUnwrap(submenuItem.submenu)
        XCTAssertNotNil(submenuItem.image)
        for key in optionKeys {
            XCTAssertNotNil(submenu.item(withTitle: AppLocalization.string(key)), key)
        }

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let keys = ["Suggestions", "Place suggestions", "All types", "Only selected types", "Exclude selected types"]
            + optionKeys
        XCTAssertEqual(
            keys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            ["Našeptávání", "Našeptávání míst", "Všechny typy", "Pouze vybrané typy",
             "Vyloučit vybrané typy", "Adresy", "Čtvrti", "Obce", "Železniční stanice", "Zastávky", "Bezbariérové vstupy"]
        )
        XCTAssertEqual(keys.map { english.localizedString(forKey: $0, value: nil, table: nil) }, keys)
    }

    func testPlaceTypeFilterMigratesLegacyExclusionsOnlyOnce() throws {
        let suiteName = "KastanAppTests.PlaceTypeFilter.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let modeKey = PlaceSuggestionVisibilityPreference.modeStorageKey
        let maskKey = PlaceSuggestionVisibilityPreference.selectedTypesStorageKey
        defaults.register(defaults: [modeKey: PlaceSuggestionFilterMode.all.rawValue, maskKey: 0])
        defaults.set(false, forKey: "showsMunicipalitySuggestions")
        defaults.set(false, forKey: "showsAddressSuggestions")
        defaults.set(true, forKey: "showsBoroughSuggestions")

        // The registration domain supplies a value even though the new preference is not saved.
        XCTAssertEqual(defaults.string(forKey: modeKey), PlaceSuggestionFilterMode.all.rawValue)
        XCTAssertNil(defaults.persistentDomain(forName: suiteName)?[modeKey])
        PlaceSuggestionVisibilityPreference.migrateLegacyValues(defaults: defaults, domainName: suiteName)
        let mode = AppStorage(wrappedValue: PlaceSuggestionFilterMode.all, modeKey, store: defaults)
        let mask = AppStorage(wrappedValue: 0, maskKey, store: defaults)
        XCTAssertEqual(mode.wrappedValue, .exclude)
        XCTAssertEqual(mask.wrappedValue, IDOSPlaceType.municipality.bit | IDOSPlaceType.address.bit)

        // Even explicitly choosing the default mode must take precedence over the old exclusions.
        defaults.set(PlaceSuggestionFilterMode.all.rawValue, forKey: modeKey)
        defaults.set(0, forKey: maskKey)
        PlaceSuggestionVisibilityPreference.migrateLegacyValues(defaults: defaults, domainName: suiteName)
        XCTAssertEqual(defaults.string(forKey: modeKey), PlaceSuggestionFilterMode.all.rawValue)
        XCTAssertEqual(defaults.integer(forKey: maskKey), 0)

        defaults.set(PlaceSuggestionFilterMode.only.rawValue, forKey: modeKey)
        defaults.set(IDOSPlaceType.station.bit, forKey: maskKey)
        PlaceSuggestionVisibilityPreference.migrateLegacyValues(defaults: defaults, domainName: suiteName)
        XCTAssertEqual(defaults.string(forKey: modeKey), PlaceSuggestionFilterMode.only.rawValue)
        XCTAssertEqual(defaults.integer(forKey: maskKey), IDOSPlaceType.station.bit)
    }

    func testPlaceTypeFilterMigrationDefaultsToAllTypesWithoutLegacyExclusions() throws {
        let suiteName = "KastanAppTests.PlaceTypeFilter.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let modeKey = PlaceSuggestionVisibilityPreference.modeStorageKey
        let maskKey = PlaceSuggestionVisibilityPreference.selectedTypesStorageKey
        defaults.register(defaults: [modeKey: PlaceSuggestionFilterMode.all.rawValue, maskKey: 0])
        PlaceSuggestionVisibilityPreference.migrateLegacyValues(defaults: defaults, domainName: suiteName)
        XCTAssertEqual(defaults.persistentDomain(forName: suiteName)?[modeKey] as? String,
                       PlaceSuggestionFilterMode.all.rawValue)
        XCTAssertEqual(defaults.integer(forKey: maskKey), 0)
    }

    func testSymbolTextPreferenceMigratesEitherLegacyChoiceWithoutOverwritingTheNewValue() throws {
        let suiteName = "KastanAppTests.SymbolTextPreference.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let legacyKeys = SymbolTextPreference.legacyStorageKeys

        for (serviceText, stopText, expected) in [
            (false, false, false),
            (true, false, true),
            (false, true, true),
            (true, true, true),
        ] {
            defaults.removeObject(forKey: SymbolTextPreference.storageKey)
            defaults.set(serviceText, forKey: legacyKeys[0])
            defaults.set(stopText, forKey: legacyKeys[1])

            SymbolTextPreference.migrateLegacyValues(in: defaults)

            XCTAssertEqual(defaults.bool(forKey: SymbolTextPreference.storageKey), expected)
        }

        defaults.set(false, forKey: SymbolTextPreference.storageKey)
        defaults.set(true, forKey: legacyKeys[0])
        defaults.set(true, forKey: legacyKeys[1])

        SymbolTextPreference.migrateLegacyValues(in: defaults)

        XCTAssertFalse(defaults.bool(forKey: SymbolTextPreference.storageKey))
    }

    func testAlternatingRowBackgroundsCanBeDisabledWithoutChangingRowOrder() {
        XCTAssertEqual(
            AlternatingRowBackgroundPresentation.menuSystemImage,
            "rectangle.split.1x2"
        )
        XCTAssertNotNil(
            NSImage(
                systemSymbolName: AlternatingRowBackgroundPresentation.menuSystemImage,
                accessibilityDescription: nil
            )
        )
        XCTAssertEqual(
            (0..<4).map {
                AlternatingRowBackgroundPresentation.isTinted(rowAt: $0, isEnabled: true)
            },
            [false, true, false, true]
        )
        XCTAssertFalse(
            (0..<4).contains {
                AlternatingRowBackgroundPresentation.isTinted(rowAt: $0, isEnabled: false)
            }
        )
    }

    func testEditMenuSeparatesFillCurrentFromRouteSwapping() throws {
        let mainMenu = try XCTUnwrap(NSApplication.shared.mainMenu)
        let fillCurrentTitle = AppLocalization.string("Fill Current")
        let swapTitle = AppLocalization.string("Swap From and To")
        XCTAssertFalse(mainMenu.items.contains { $0.title == fillCurrentTitle })

        let editMenu = try XCTUnwrap(
            mainMenu.items.compactMap(\.submenu).first { menu in
                menu.items.contains { $0.title == fillCurrentTitle }
            }
        )
        XCTAssertTrue(
            editMenu.items.contains { $0.action == Selector(("paste:")) },
            "Search commands must live in the standard Edit menu"
        )
        let fillCurrentItem = try XCTUnwrap(
            editMenu.items.first { $0.title == fillCurrentTitle }
        )
        let fillCurrentMenu = try XCTUnwrap(fillCurrentItem.submenu)
        let requestedTitles = [
            "From Place",
            "To Place",
            "|",
            "Date and time",
            "Date",
            "Time",
        ].map { key in
            key == "|" ? key : AppLocalization.string(key)
        }

        XCTAssertEqual(
            fillCurrentMenu.items.map { item in item.isSeparatorItem ? "|" : item.title },
            requestedTitles
        )
        XCTAssertFalse(fillCurrentMenu.items.contains { $0.title == swapTitle })

        let fillCurrentIndex = try XCTUnwrap(editMenu.items.firstIndex { $0 === fillCurrentItem })
        XCTAssertGreaterThanOrEqual(fillCurrentIndex, 2)
        XCTAssertTrue(editMenu.items[fillCurrentIndex - 1].isSeparatorItem)
        XCTAssertEqual(editMenu.items[fillCurrentIndex - 2].action, Selector(("selectAll:")))

        let swapIndex = try XCTUnwrap(editMenu.items.firstIndex { $0.title == swapTitle })
        XCTAssertEqual(swapIndex, fillCurrentIndex + 1)
        XCTAssertNil(editMenu.items[swapIndex].submenu)

        XCTAssertEqual(FillCurrentAction.placeActions, [.fromPlace, .toPlace])
        XCTAssertEqual(FillCurrentAction.temporalActions, [.dateAndTime, .date, .time])
        XCTAssertEqual(
            FillCurrentAction.supportedActions(for: .connections),
            Set(FillCurrentAction.allCases)
        )
        XCTAssertEqual(
            FillCurrentAction.supportedActions(for: .departures),
            Set(FillCurrentAction.temporalActions)
        )
        XCTAssertEqual(FillCurrentAction.supportedActions(for: .stationTimetables), [.date])

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        XCTAssertEqual(
            ["Fill Current", "From Place", "To Place", "Swap From and To"].map {
                czech.localizedString(forKey: $0, value: nil, table: nil)
            },
            ["Vyplnit aktuální", "Místo odkud", "Místo kam", "Prohodit odkud a kam"]
        )
    }

    func testResultDetailMenuActionsStayInOneGroup() throws {
        let expectedTitles = [
            "Send by Email",
            "Compose in Mail",
            "Add to Calendar",
            "Download ICS File",
            "Print…",
            "Download PDF File",
            "Share Link",
            "Share Text",
        ].map { AppLocalization.string($0) }
        let fileMenu = try XCTUnwrap(
            NSApplication.shared.mainMenu?.items
                .compactMap(\.submenu)
                .first { menu in menu.items.contains { $0.title == expectedTitles[0] } }
        )
        let firstActionIndex = try XCTUnwrap(
            fileMenu.items.firstIndex { $0.title == expectedTitles[0] }
        )

        XCTAssertEqual(
            Array(fileMenu.items.dropFirst(firstActionIndex).prefix(expectedTitles.count).map(\.title)),
            expectedTitles
        )
    }

    func testFileMenuReservesCommandPForPrintingWithoutAConnectionBatch() throws {
        let mainMenu = try XCTUnwrap(NSApplication.shared.mainMenu)
        let shortcutModifiers: NSEvent.ModifierFlags = [.command, .option, .shift, .control]
        let printItems = mainMenu.items.compactMap(\.submenu).flatMap(\.items).filter {
            $0.keyEquivalent == "p" && $0.keyEquivalentModifierMask.intersection(shortcutModifiers) == .command
        }

        XCTAssertEqual(printItems.map(\.title), [AppLocalization.string("Print…")])
        XCTAssertFalse(try XCTUnwrap(printItems.first).isAlternate)
    }

    func testContextualPrintShortcutOnlyAppliesWhileItsMenuIsOpen() {
        let menu = NSMenu()
        let print = NSMenuItem(title: PDFExportAction.print.localizedTitle, action: nil, keyEquivalent: "")
        let download = NSMenuItem(title: PDFExportAction.download.localizedTitle, action: nil, keyEquivalent: "")
        print.keyEquivalentModifierMask = [.shift]
        download.isAlternate = true
        menu.addItem(print)
        menu.addItem(download)

        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        XCTAssertEqual(print.keyEquivalent, "p")
        XCTAssertEqual(print.keyEquivalentModifierMask, [.command])
        XCTAssertTrue(download.keyEquivalent.isEmpty)

        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        XCTAssertTrue(print.keyEquivalent.isEmpty)
        XCTAssertEqual(print.keyEquivalentModifierMask, [.shift])
        XCTAssertTrue(download.isAlternate)
    }

    func testCloseWindowTargetsEveryTabInTheSelectedWindow() {
        XCTAssertEqual(
            AppWindowActions.closeTargets(selected: "selected", tabGroup: ["first", "selected"]),
            ["first", "selected"]
        )
        XCTAssertEqual(
            AppWindowActions.closeTargets(selected: "selected", tabGroup: nil),
            ["selected"]
        )
    }

    func testNewTabOpensAWindowWhenThereIsNoActiveWindowToAttachTo() {
        var openCount = 0

        AppWindowActions.newTab(sceneID: UUID(), sourceWindow: nil) {
            openCount += 1
        }

        XCTAssertEqual(openCount, 1)
    }

    func testNewTabRequestsItsGroupBeforeTheCandidateWindowIsShown() {
        let sourceWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let candidateWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        let sceneID = UUID()
        var openCount = 0
        var attachedSourceID: ObjectIdentifier?
        var attachedCandidateID: ObjectIdentifier?

        AppWindowActions.newTab(sceneID: sceneID, sourceWindow: sourceWindow) {
            openCount += 1
        }

        XCTAssertEqual(openCount, 1)
        XCTAssertFalse(candidateWindow.isVisible)
        XCTAssertTrue(AppWindowActions.attachPendingTab(
            candidateWindow,
            sceneID: sceneID
        ) { sourceWindow, candidateWindow in
            XCTAssertFalse(candidateWindow.isVisible)
            attachedSourceID = ObjectIdentifier(sourceWindow)
            attachedCandidateID = ObjectIdentifier(candidateWindow)
        })
        XCTAssertEqual(attachedSourceID, ObjectIdentifier(sourceWindow))
        XCTAssertEqual(attachedCandidateID, ObjectIdentifier(candidateWindow))
        XCTAssertFalse(candidateWindow.isVisible)
        XCTAssertFalse(AppWindowActions.attachPendingTab(candidateWindow, sceneID: sceneID))
    }

    func testMainWindowTitlesIdentifyTheirSearchesInBothLanguages() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))

        XCTAssertEqual(
            MainWindowTitlePresentation.connections(from: "  Frýdek-Místek ", to: " Frenštát ", bundle: czech),
            "Frýdek-Místek → Frenštát"
        )
        XCTAssertEqual(
            MainWindowTitlePresentation.connections(from: "", to: "", bundle: czech),
            "Spojení"
        )
        XCTAssertEqual(
            MainWindowTitlePresentation.departures(station: " Brno hl.n. ", isArrival: false, bundle: czech),
            "Brno hl.n. · odjezdy"
        )
        XCTAssertEqual(
            MainWindowTitlePresentation.departures(station: " Brno hl.n. ", isArrival: true, bundle: czech),
            "Brno hl.n. · příjezdy"
        )
        XCTAssertEqual(
            MainWindowTitlePresentation.departures(station: "", isArrival: true, bundle: english),
            "Arrivals"
        )
        XCTAssertEqual(
            MainWindowTitlePresentation.stationTimetable(
                line: " M1 ",
                from: " Mockov ",
                to: " Testov ",
                bundle: czech
            ),
            "M1: Mockov → Testov"
        )
        XCTAssertEqual(
            MainWindowTitlePresentation.stationTimetable(
                line: "",
                from: "Mockov",
                to: "Testov",
                bundle: english
            ),
            "Mockov → Testov"
        )
        XCTAssertEqual(
            MainWindowTitlePresentation.stationTimetable(
                line: "",
                from: "",
                to: "",
                bundle: czech
            ),
            "Zastávkové JŘ"
        )
    }

    func testFileMenuOffersDirectCreationCommandsAndOptionOnlyMockAlternatesWithOneRegularSource() async throws {
        // SwiftUI assembles commands from every declared scene after the app finishes launching.
        try await Task.sleep(for: .milliseconds(250))

        let newWindowTitle = AppLocalization.string("New Window")
        let newTabTitle = AppLocalization.string("New Tab")
        let newMockWindowTitle = AppLocalization.string("New Mock Window")
        let newMockTabTitle = AppLocalization.string("New Mock Tab")
        let fileMenu = try XCTUnwrap(
            NSApplication.shared.mainMenu?.items
                .compactMap(\.submenu)
                .first { menu in menu.items.contains { $0.title == newTabTitle } }
        )
        let newWindowItems = fileMenu.items.filter { $0.title == newWindowTitle }
        let newWindowItem = try XCTUnwrap(newWindowItems.first)

        XCTAssertEqual(newWindowItems.count, 1)
        XCTAssertNil(
            newWindowItem.submenu,
            "New Window must be a direct command rather than a submenu of internal scenes"
        )
        XCTAssertEqual(newWindowItem.keyEquivalent, "n")
        XCTAssertTrue(newWindowItem.keyEquivalentModifierMask.contains(.command))
        XCTAssertFalse(newWindowItem.keyEquivalentModifierMask.contains(.option))
        XCTAssertFalse(newWindowItem.keyEquivalentModifierMask.contains(.shift))
        XCTAssertFalse(newWindowItem.keyEquivalentModifierMask.contains(.control))

        let newTabItem = try XCTUnwrap(fileMenu.items.first { $0.title == newTabTitle })
        XCTAssertNil(newTabItem.submenu)
        XCTAssertEqual(newTabItem.keyEquivalent, "t")
        XCTAssertTrue(newTabItem.keyEquivalentModifierMask.contains(.command))
        XCTAssertFalse(newTabItem.keyEquivalentModifierMask.contains(.option))

        for (title, shortcut) in [(newMockWindowTitle, "n"), (newMockTabTitle, "t")] {
            let alternate = try XCTUnwrap(fileMenu.items.first { $0.title == title })
            XCTAssertTrue(alternate.isAlternate)
            XCTAssertEqual(alternate.keyEquivalent, shortcut)
            XCTAssertTrue(alternate.keyEquivalentModifierMask.contains(.command))
            XCTAssertTrue(alternate.keyEquivalentModifierMask.contains(.option))
        }

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        XCTAssertEqual(
            czech.localizedString(forKey: "New Window", value: nil, table: nil),
            "Nové okno"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "New Window", value: nil, table: nil),
            "New Window"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "New Mock Window", value: nil, table: nil),
            "Nové mockové okno"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "New Mock Tab", value: nil, table: nil),
            "New Mock Tab"
        )
    }

    func testFileMenuCondensesSearchDestinationsIntoOptionAlternates() async throws {
        try await Task.sleep(for: .milliseconds(250))

        let departureActionKeys = DepartureSearchOpenDestination.allCases.map(\.localizationKey)
        let arrivalActionKeys = DepartureSearchOpenDestination.allCases.map {
            $0.localizationKey(for: .arrivals)
        }
        let stationTimetableActionKeys = StationTimetableOpenDestination.allCases.map(\.localizationKey)
        let actionKeys = departureActionKeys + arrivalActionKeys + stationTimetableActionKeys
        let actionTitles = actionKeys.map { AppLocalization.string($0) }
        let fileMenu = try XCTUnwrap(
            NSApplication.shared.mainMenu?.items
                .compactMap(\.submenu)
                .first { menu in menu.items.contains { $0.title == actionTitles[0] } }
        )

        for title in actionTitles {
            let items = fileMenu.items.filter { $0.title == title }
            XCTAssertEqual(items.count, 1)
            XCTAssertNil(items.first?.submenu)
        }

        let relevantTitles = Set(actionTitles)
        let primaryTitles = [
            AppLocalization.string("Find departures"),
            AppLocalization.string("Find arrivals"),
            AppLocalization.string("Open station timetable"),
        ]
        XCTAssertEqual(
            fileMenu.items.filter {
                relevantTitles.contains($0.title) && !$0.isAlternate
            }.map(\.title),
            primaryTitles
        )

        let departureIndex = try XCTUnwrap(
            fileMenu.items.firstIndex { $0.title == primaryTitles[0] }
        )
        let stationTimetableIndex = try XCTUnwrap(
            fileMenu.items.firstIndex { $0.title == primaryTitles[2] }
        )
        XCTAssertFalse(
            fileMenu.items[(departureIndex + 1)..<stationTimetableIndex]
                .contains(where: \.isSeparatorItem)
        )

        let tabTitles = [
            AppLocalization.string("Find departures in new tab"),
            AppLocalization.string("Find arrivals in new tab"),
            AppLocalization.string("Open station timetable in new tab"),
        ]
        let windowTitles = [
            AppLocalization.string("Find departures in new window"),
            AppLocalization.string("Find arrivals in new window"),
            AppLocalization.string("Open station timetable in new window"),
        ]
        for title in tabTitles {
            let item = try XCTUnwrap(fileMenu.items.first { $0.title == title })
            XCTAssertTrue(item.isAlternate)
            XCTAssertTrue(item.keyEquivalentModifierMask.contains(.option))
            XCTAssertFalse(item.keyEquivalentModifierMask.contains(.shift))
        }
        for title in windowTitles {
            let item = try XCTUnwrap(fileMenu.items.first { $0.title == title })
            XCTAssertTrue(item.isAlternate)
            XCTAssertTrue(item.keyEquivalentModifierMask.contains(.option))
            XCTAssertTrue(item.keyEquivalentModifierMask.contains(.shift))
        }

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        XCTAssertEqual(
            actionKeys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            [
                "Vyhledat odjezdy",
                "Vyhledat odjezdy v novém okně",
                "Vyhledat odjezdy v novém panelu",
                "Vyhledat příjezdy",
                "Vyhledat příjezdy v novém okně",
                "Vyhledat příjezdy v novém panelu",
                "Otevřít zastávkový JŘ",
                "Otevřít zastávkový JŘ v novém panelu",
                "Otevřít zastávkový JŘ v novém okně",
            ]
        )
    }

    func testNestedProviderMenusKeepMockChoicesAsOptionAlternates() {
        let mainMenu = NSMenu(title: "Main")
        let fileMenu = NSMenu(title: "File")
        let fileItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let newWindowMenu = NSMenu(title: "New Window")
        let newWindowItem = NSMenuItem(title: "New Window", action: nil, keyEquivalent: "")
        newWindowItem.submenu = newWindowMenu
        fileMenu.addItem(newWindowItem)

        let regular = NSMenuItem(title: "IDOS", action: nil, keyEquivalent: "n")
        regular.keyEquivalentModifierMask = [.command]
        let mock = NSMenuItem(title: "Kaštan Mock", action: nil, keyEquivalent: "n")
        mock.keyEquivalentModifierMask = [.command]
        newWindowMenu.addItem(regular)
        newWindowMenu.addItem(mock)

        XCTAssertTrue(ApplicationMainMenu.menu(newWindowMenu, belongsTo: mainMenu))
        ApplicationMainMenu.configureMockDataSourceAlternates(
            in: fileMenu,
            mockDataSourceDisplayName: "Kaštan Mock"
        )

        XCTAssertFalse(regular.isAlternate)
        XCTAssertTrue(mock.isAlternate)
        XCTAssertTrue(mock.keyEquivalentModifierMask.contains(.command))
        XCTAssertTrue(mock.keyEquivalentModifierMask.contains(.option))
    }

    func testAppInformationCommandIsRemovedOnlyFromTheWindowMenu() {
        let title = AppLocalization.string("About Kaštan")

        XCTAssertTrue(
            ApplicationMainMenu.isRedundantAppInformationItem(title: title, isWindowsMenu: true)
        )
        XCTAssertFalse(
            ApplicationMainMenu.isRedundantAppInformationItem(title: title, isWindowsMenu: false)
        )
        XCTAssertFalse(
            ApplicationMainMenu.isRedundantAppInformationItem(title: "Other window", isWindowsMenu: true)
        )
    }

    func testAppInformationLinksUseLocalizedOfficialIDOSPages() {
        let czech = AppInformationLinks(languageCode: "cs")
        let english = AppInformationLinks(languageCode: "en")

        XCTAssertEqual(czech.idosWebsite.absoluteString, "https://idos.cz/")
        XCTAssertEqual(czech.idosTerms.absoluteString, "https://idos.cz/smluvni-podminky/")
        XCTAssertEqual(english.idosWebsite.absoluteString, "https://idos.cz/en/")
        XCTAssertEqual(english.idosTerms.absoluteString, "https://idos.cz/en/smluvni-podminky/")
        XCTAssertEqual(english.projectWebsite.absoluteString, "https://github.com/Glutexo/kastan-macos")
        XCTAssertEqual(
            czech.destinations.map(\.id),
            [.idosWebsite, .idosTerms, .projectWebsite]
        )
        XCTAssertEqual(
            czech.destinations.map(\.url),
            [czech.idosWebsite, czech.idosTerms, czech.projectWebsite]
        )
    }

    func testAppleHelpBookIncludesTheIndexedTopicsInEachLanguage() throws {
        let bundle = Bundle.main
        let folder = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleHelpBookFolder") as? String)
        let name = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleHelpBookName") as? String)
        let resources = try XCTUnwrap(bundle.resourceURL)
        let book = try XCTUnwrap(Bundle(url: resources.appendingPathComponent(folder)))
        XCTAssertEqual(book.bundleIdentifier, name)

        let page = try XCTUnwrap(book.infoDictionary?["HPDBookAccessPath"] as? String)
        let index = try XCTUnwrap(book.infoDictionary?["HPDBookIndexPath"] as? String)
        let spotlightIndex = try XCTUnwrap(book.infoDictionary?["HPDBookCSIndexPath"] as? String)
        let bookResources = try XCTUnwrap(book.resourceURL)
        let version = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let build = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        XCTAssertNotNil(NSImage(contentsOf: bookResources.appendingPathComponent("help-tip-lightbulb.png")))
        let advancedSearchPage = "\(AppHelpTopic.advancedSearch.rawValue).html"
        let pages = [page, advancedSearchPage, "service-position.html", "train-position-sms.html", "delay-data-source.html"]
        for language in ["cs", "en"] {
            let localized = bookResources.appendingPathComponent("\(language).lproj")
            let helpLanguage: TransitLanguage = language == "cs" ? .czech : .english
            XCTAssertEqual(
                Set(AppHelpTopic.allCases.compactMap { $0.pageURL(in: bundle, language: helpLanguage)?.path }),
                Set(pages.map { localized.appendingPathComponent($0).path })
            )
            for filename in pages {
                let html = try String(contentsOf: localized.appendingPathComponent(filename), encoding: .utf8)
                let withoutLinks = html.replacingOccurrences(of: #"<a\b[^>]*>[\s\S]*?</a>"#, with: "", options: .regularExpression)
                XCTAssertNil(withoutLinks.range(of: #"\bIDOS"#, options: .regularExpression))
                if filename == page {
                    for destination in AppInformationLinks(languageCode: language).destinations {
                        XCTAssertTrue(html.contains("href=\"\(destination.url.absoluteString)\""))
                    }
                    XCTAssertTrue(html.contains("\(version) (\(build))</p>"))
                    XCTAssertTrue(html.contains("⌥"))
                    XCTAssertTrue(html.contains(language == "cs" ? "Nastavení → Oblíbené" : "Settings → Favorites"))
                    XCTAssertTrue(html.contains("<kbd>žr</kbd>"))
                    XCTAssertTrue(html.contains("<kbd>vla aut</kbd>"))
                    XCTAssertTrue(html.contains("<kbd>ž n s</kbd>"))
                }
                let sidebarRange = try XCTUnwrap(html.range(of: #"<aside class="help-sidebar">[\s\S]+?</aside>"#, options: .regularExpression))
                let sidebar = html[sidebarRange]
                for destination in pages {
                    let link = "href=\"\(destination)\""
                    XCTAssertTrue(sidebar.contains(link))
                    XCTAssertEqual(sidebar.contains("\(link) aria-current=\"page\""), filename == destination)
                }
            }

            let advancedSearch = try String(contentsOf: localized.appendingPathComponent(advancedSearchPage), encoding: .utf8)
            XCTAssertTrue(advancedSearch.contains("name=\"\(AppHelpTopic.advancedSearch.rawValue)\""))
            XCTAssertEqual(AppHelpTopic.advancedSearch.systemImage, "questionmark.circle")
            let position = try String(contentsOf: localized.appendingPathComponent("service-position.html"), encoding: .utf8)
            XCTAssertTrue(position.contains("name=\"\(AppHelpTopic.position.rawValue)\""))
            XCTAssertTrue(position.contains(#"<p><a href="train-position-sms.html">"#))
            XCTAssertTrue(position.contains(#"<p><a href="delay-data-source.html">"#))
            let delaySource = try String(contentsOf: localized.appendingPathComponent("delay-data-source.html"), encoding: .utf8)
            XCTAssertTrue(delaySource.contains("name=\"\(AppHelpTopic.delayDataSource.rawValue)\""))
            XCTAssertEqual(AppHelpTopic.delayDataSource.systemImage, "questionmark.circle")
            XCTAssertTrue(delaySource.contains(#"href="https://helpdesk.amsbus.cz/idos/faqs/ostatni?custom=401&amp;lang=cs""#))
            XCTAssertTrue(delaySource.contains(#"<p><a href="service-position.html">"#))
            let sms = try String(contentsOf: localized.appendingPathComponent("train-position-sms.html"), encoding: .utf8)
            XCTAssertTrue(sms.contains("name=\"\(AppHelpTopic.sms.rawValue)\""))
            XCTAssertTrue(sms.contains(#"<p><a href="service-position.html">"#))
            XCTAssertTrue(sms.contains("ZPO 143"))
            for indexFile in [index, spotlightIndex] {
                let searchIndex = try Data(contentsOf: localized.appendingPathComponent(indexFile))
                XCTAssertFalse(searchIndex.isEmpty)
            }
        }
    }

    func testHelpMenuShowsTheLocalizedHelpItemAndExternalLinks() throws {
        let destinations = AppInformationLinks.localized.destinations.map { AppLocalization.string($0.titleKey) }
        let helpMenu = try XCTUnwrap(
            NSApplication.shared.mainMenu?.items.compactMap(\.submenu).first { menu in
                menu.items.contains { $0.title == destinations.first }
            }
        )
        let items = helpMenu.items
        XCTAssertEqual(items.filter { $0.title == AppLocalization.string("Kaštan Help") }.count, 1)
        XCTAssertEqual(items.filter { destinations.contains($0.title) }.map(\.title), destinations)
    }

    func testContextualHelpOpensItsBundledChapterInTheAppWindow() async throws {
        let topic = AppHelpTopic.advancedSearch
        let page = try XCTUnwrap(topic.pageURL())
        let controller = AppHelpWindowController.shared
        defer { controller.close() }

        func waitForHeading(_ title: String) async throws {
            for _ in 0..<200 {
                if controller.webView.title == title, !controller.webView.isLoading { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let heading = try await controller.webView.evaluateJavaScript("document.querySelector('main h1')?.textContent")
            XCTAssertEqual(heading as? String, title)
        }

        topic.open()
        try await waitForHeading(AppLocalization.string("Advanced search options"))
        XCTAssertTrue(try XCTUnwrap(controller.window).isVisible)
        XCTAssertEqual(controller.webView.url, page)
        let example = try await controller.webView.evaluateJavaScript("document.querySelector('.help-example')?.textContent")
        XCTAssertTrue((example as? String)?.contains("Olomouc hl.n.") == true)

        AppHelpTopic.position.open()
        try await waitForHeading(AppLocalization.string("About the service position"))
        let delayExamples = try await controller.webView.evaluateJavaScript(
            "Array.from(document.querySelectorAll('.help-example kbd'), value => value.textContent)"
        )
        let delay = try XCTUnwrap(ResultMetadata.punctuality("Current delay of 6 minutes"))
        XCTAssertEqual(delayExamples as? [String], [try XCTUnwrap(delay.compactDelay), delay.text])

        AppHelpTopic.introduction.open()
        try await waitForHeading(AppLocalization.string("Kaštan Help"))
        let tipIconWidth = try await controller.webView.evaluateJavaScript("document.querySelector('.help-tip-icon')?.naturalWidth")
        XCTAssertGreaterThan(tipIconWidth as? Int ?? 0, 0)
    }

    func testPermanentIDOSLinksFollowTheAppLanguage() {
        let englishURL = "https://idos.cz/en/vlaky/spojeni/prehled/?p=abc%20123#connection"
        let czechURL = "https://idos.cz/vlaky/spojeni/prehled/?p=abc%20123#connection"

        XCTAssertEqual(
            AppLanguagePreference.localizedIDOSURL(from: englishURL, language: .czech)?.absoluteString,
            czechURL
        )
        XCTAssertEqual(
            AppLanguagePreference.localizedIDOSURL(from: czechURL, language: .english)?.absoluteString,
            englishURL
        )
        XCTAssertEqual(
            AppLanguagePreference.localizedIDOSURL(from: englishURL, language: .english)?.absoluteString,
            englishURL
        )
    }

    func testCzechRunsOnlyNoteIsScopedToCurrentTimetableValidity() throws {
        let note = "jede 19.VII."
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: note,
            allNotes: ["platí od 1.7.2026 do 26.7.2026", note]
        ))

        XCTAssertEqual(serviceCalendar.rule.recurrence, .none)
        XCTAssertEqual(serviceCalendar.validityStart, serviceDate(2026, 7, 1))
        XCTAssertEqual(serviceCalendar.validityEnd, serviceDate(2026, 7, 26))
        XCTAssertEqual(serviceCalendar.listedDates, [serviceDate(2026, 7, 19)])
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 18)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 19)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 6, 30)), .outsideTimetableValidity)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 27)), .outsideTimetableValidity)
    }

    func testEnglishDoesNotRunRangeExpandsOnlyInsideCurrentTimetable() throws {
        let note = "A: does not run 19.VII.–21.VII."
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: note,
            allNotes: ["valid from 1.7.2026 to 31.7.2026", note]
        ))

        XCTAssertEqual(serviceCalendar.rule.recurrence, .everyDay)
        XCTAssertEqual(
            serviceCalendar.listedDates,
            [serviceDate(2026, 7, 19), serviceDate(2026, 7, 20), serviceDate(2026, 7, 21)]
        )
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 18)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 20)), .doesNotRun)
    }

    func testAbbreviatedDoesNotRunRangeInServiceInformationUsesTimetableValidity() throws {
        let note = "nejede od 17. do 20.VIII."
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: note,
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(serviceCalendar.rule.recurrence, .everyDay)
        XCTAssertEqual(
            serviceCalendar.listedDates,
            (17...20).map { serviceDate(2026, 8, $0) }
        )
        XCTAssertEqual(
            serviceCalendar.recognizedDateRanges,
            [serviceDate(2026, 8, 17)...serviceDate(2026, 8, 20)]
        )
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 16)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 17)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 20)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 21)), .runs)
    }

    func testDoesNotRunRangesCanEachBeRestrictedToNumberedWeekdays() throws {
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "nejede od 22. do 29.VII. v 2,3,30.VII.,od 10. do 17.VIII. v 1,6,7,18.,19.,28.VIII.,10.IX.",
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: serviceDate(2027, 1, 14)
        ))

        XCTAssertEqual(serviceCalendar.rule.nonRunningConditions, [
            .selectedDays(
                weekdays: Set([2, 3]),
                includesSundaysAndPublicHolidays: false,
                within: serviceDate(2026, 7, 22)...serviceDate(2026, 7, 29)
            ),
            .dates(serviceDate(2026, 7, 30)...serviceDate(2026, 7, 30)),
            .selectedDays(
                weekdays: Set([1, 6, 7]),
                includesSundaysAndPublicHolidays: false,
                within: serviceDate(2026, 8, 10)...serviceDate(2026, 8, 17)
            ),
            .dates(serviceDate(2026, 8, 18)...serviceDate(2026, 8, 18)),
            .dates(serviceDate(2026, 8, 19)...serviceDate(2026, 8, 19)),
            .dates(serviceDate(2026, 8, 28)...serviceDate(2026, 8, 28)),
            .dates(serviceDate(2026, 9, 10)...serviceDate(2026, 9, 10)),
        ])
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 22)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 23)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 28)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 29)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 30)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 31)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 10)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 11)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 15)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 16)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 17)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 18)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 19)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 28)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 10)), .doesNotRun)
    }

    func testAbbreviatedDateListInheritsTheFollowingMonth() throws {
        let note = "nejede 23.VII.,18.,19.IX.,26.XI.,10.XII."
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: note,
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(serviceCalendar.rule.recurrence, .everyDay)
        XCTAssertEqual(serviceCalendar.listedDates, [
            serviceDate(2026, 7, 23),
            serviceDate(2026, 9, 18),
            serviceDate(2026, 9, 19),
            serviceDate(2026, 11, 26),
            serviceDate(2026, 12, 10),
        ])
        XCTAssertEqual(serviceCalendar.recognizedDateRanges, [
            serviceDate(2026, 7, 23)...serviceDate(2026, 7, 23),
            serviceDate(2026, 9, 18)...serviceDate(2026, 9, 18),
            serviceDate(2026, 9, 19)...serviceDate(2026, 9, 19),
            serviceDate(2026, 11, 26)...serviceDate(2026, 11, 26),
            serviceDate(2026, 12, 10)...serviceDate(2026, 12, 10),
        ])
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 17)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 18)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 19)), .doesNotRun)
    }

    func testWorkingDayRuleCombinesWithDatedExceptionAndCzechHolidays() throws {
        let note = "jede v X.,nejede od 18. do 23.VIII."
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: note,
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(serviceCalendar.rule.recurrence, .workingDays)
        XCTAssertEqual(
            serviceCalendar.listedDates,
            (18...23).map { serviceDate(2026, 8, $0) }
        )
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 17)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 18)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 21)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 22)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 23)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 24)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 29)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 4, 3)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 4, 6)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 4, 7)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 28)), .doesNotRun)
    }

    func testSaturdaySundayAndPublicHolidayRuleCombinesWithNonRunningRange() throws {
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "jede v 6,+,nejede od 10.VIII. do 4.IX.",
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(
            serviceCalendar.rule.recurrence,
            .selectedDays(weekdays: Set([6]), includesSundaysAndPublicHolidays: true)
        )
        XCTAssertEqual(
            serviceCalendar.rule.nonRunningRanges,
            [serviceDate(2026, 8, 10)...serviceDate(2026, 9, 4)]
        )
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 8)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 9)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 15)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 16)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 5)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 6)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 7)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 28)), .runs)
    }

    func testSingleDateRangesExpandToTheNamedTimetableBoundary() throws {
        let validityStart = serviceDate(2025, 12, 14)
        let validityEnd = serviceDate(2026, 12, 12)
        let runsUntil = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "jede do 3.XII.",
            validityStart: validityStart,
            validityEnd: validityEnd
        ))
        let doesNotRunFrom = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "does not run from 3.XII.",
            validityStart: validityStart,
            validityEnd: validityEnd
        ))

        XCTAssertEqual(runsUntil.listedDates.first, validityStart)
        XCTAssertEqual(runsUntil.listedDates.last, serviceDate(2026, 12, 3))
        XCTAssertEqual(
            runsUntil.recognizedDateRanges,
            [validityStart...serviceDate(2026, 12, 3)]
        )
        XCTAssertEqual(runsUntil.status(on: serviceDate(2026, 12, 2)), .runs)
        XCTAssertEqual(runsUntil.status(on: serviceDate(2026, 12, 3)), .runs)
        XCTAssertEqual(runsUntil.status(on: serviceDate(2026, 12, 4)), .doesNotRun)

        XCTAssertEqual(doesNotRunFrom.listedDates.first, serviceDate(2026, 12, 3))
        XCTAssertEqual(doesNotRunFrom.listedDates.last, validityEnd)
        XCTAssertEqual(
            doesNotRunFrom.recognizedDateRanges,
            [serviceDate(2026, 12, 3)...validityEnd]
        )
        XCTAssertEqual(doesNotRunFrom.status(on: serviceDate(2026, 12, 2)), .runs)
        XCTAssertEqual(doesNotRunFrom.status(on: serviceDate(2026, 12, 3)), .doesNotRun)
        XCTAssertEqual(doesNotRunFrom.status(on: serviceDate(2026, 12, 4)), .doesNotRun)
    }

    func testOneSidedRangeExpandsAlongsideIndividualDateExceptions() throws {
        let validityEnd = serviceDate(2026, 12, 12)
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "nejede 1.,9.,18.VIII. a od 2.X.",
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: validityEnd
        ))

        XCTAssertEqual(serviceCalendar.rule.nonRunningRanges, [
            serviceDate(2026, 8, 1)...serviceDate(2026, 8, 1),
            serviceDate(2026, 8, 9)...serviceDate(2026, 8, 9),
            serviceDate(2026, 8, 18)...serviceDate(2026, 8, 18),
            serviceDate(2026, 10, 2)...validityEnd,
        ])
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 1)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 2)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 10, 1)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 10, 2)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: validityEnd), .doesNotRun)
    }

    func testRunsUntilRangeIsRestrictedToNumberedWeekendDays() throws {
        let validityStart = serviceDate(2025, 12, 14)
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "jede do 29.VIII. v 6,7",
            validityStart: validityStart,
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(
            serviceCalendar.rule.recurrence,
            .selectedDays(weekdays: Set([6, 7]), includesSundaysAndPublicHolidays: false)
        )
        XCTAssertEqual(serviceCalendar.listedDates.first, validityStart)
        XCTAssertEqual(serviceCalendar.listedDates.last, serviceDate(2026, 8, 29))
        XCTAssertEqual(serviceCalendar.status(on: validityStart), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 28)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 29)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 8, 30)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 5)), .doesNotRun)
    }

    func testNumberedWeekdayRangeComposesWithPositiveAndNegativeExceptions() throws {
        let validityStart = serviceDate(2025, 12, 14)
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "jede do 3.XI. v 1-6,27.IX.,nejede 28.IX.",
            validityStart: validityStart,
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(
            serviceCalendar.rule.recurrence,
            .selectedDays(weekdays: Set(1...6), includesSundaysAndPublicHolidays: false)
        )
        XCTAssertEqual(serviceCalendar.rule.operatingRange, validityStart...serviceDate(2026, 11, 3))
        XCTAssertEqual(
            serviceCalendar.rule.additionalRunningRanges,
            [serviceDate(2026, 9, 27)...serviceDate(2026, 9, 27)]
        )
        XCTAssertEqual(
            serviceCalendar.rule.nonRunningRanges,
            [serviceDate(2026, 9, 28)...serviceDate(2026, 9, 28)]
        )
        XCTAssertEqual(serviceCalendar.recognizedDateRanges, [
            validityStart...serviceDate(2026, 11, 3),
            serviceDate(2026, 9, 27)...serviceDate(2026, 9, 27),
            serviceDate(2026, 9, 28)...serviceDate(2026, 9, 28),
        ])
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 26)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 27)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 28)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 29)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 11, 3)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 11, 4)), .doesNotRun)
    }

    func testWeekdayHyphenDoesNotConsumeALaterPositiveException() throws {
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "jede do 29.VIII. v 1-6,6.IX.",
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(
            serviceCalendar.rule.recurrence,
            .selectedDays(weekdays: Set(1...6), includesSundaysAndPublicHolidays: false)
        )
        XCTAssertEqual(
            serviceCalendar.rule.additionalRunningRanges,
            [serviceDate(2026, 9, 6)...serviceDate(2026, 9, 6)]
        )
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 5)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 6)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 9, 7)), .doesNotRun)
    }

    func testStandaloneNumberedWeekdaysOfferANoteApplicabilityCalendar() throws {
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "občerstvení (roznášková služba nebo samoobslužný automat) v 1-5,7",
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(serviceCalendar.rule.subject, .noteApplicability)
        XCTAssertEqual(
            serviceCalendar.rule.recurrence,
            .selectedDays(
                weekdays: Set([1, 2, 3, 4, 5, 7]),
                includesSundaysAndPublicHolidays: false
            )
        )
        XCTAssertTrue(serviceCalendar.listedDates.isEmpty)
        let destination = ServiceNotesView.calendarDestination(for: 0)
        let linkedContent = ServiceCalendarLink.noteApplicabilityContent(
            for: serviceCalendar,
            destination: destination
        )
        let linkedRuns = linkedContent.runs.filter { $0.link != nil }
        XCTAssertEqual(String(linkedContent.characters), serviceCalendar.note)
        XCTAssertEqual(linkedRuns.count, 1)
        XCTAssertEqual(String(linkedContent[linkedRuns[0].range].characters), "v 1-5,7")
        XCTAssertEqual(linkedRuns[0].link, destination)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 20)), .runs)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 25)), .doesNotRun)
        XCTAssertEqual(serviceCalendar.status(on: serviceDate(2026, 7, 26)), .runs)
        XCTAssertEqual(
            serviceCalendar.status(on: serviceDate(2025, 12, 13)),
            .outsideTimetableValidity
        )
    }

    func testServiceCalendarInitiallyShowsCurrentOrNearestValidityMonth() throws {
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "nejede 24.XII.",
            validityStart: serviceDate(2025, 12, 14),
            validityEnd: serviceDate(2026, 12, 12)
        ))

        XCTAssertEqual(
            serviceCalendar.initialVisibleMonth(on: serviceDate(2026, 7, 19)),
            serviceDate(2026, 7, 1)
        )
        XCTAssertEqual(
            serviceCalendar.initialVisibleMonth(on: serviceDate(2025, 11, 30)),
            serviceDate(2025, 12, 1)
        )
        XCTAssertEqual(
            serviceCalendar.initialVisibleMonth(on: serviceDate(2027, 1, 1)),
            serviceDate(2026, 12, 1)
        )
    }

    func testExactIDOSOperatingDaysOverrideTheInterpretedServiceNote() throws {
        let dateLimits = IDOSServiceDateLimits(
            referenceDate: idosServiceDate(2026, 7, 18),
            days: [
                .init(date: idosServiceDate(2026, 7, 18), status: .doesNotRun),
                .init(date: idosServiceDate(2026, 7, 19), status: .informationUnavailable),
                .init(date: idosServiceDate(2026, 7, 20), status: .runs),
            ]
        )
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "jede 19.VII.",
            validityStart: idosServiceDate(2026, 7, 1),
            validityEnd: idosServiceDate(2026, 7, 31),
            dateLimits: dateLimits
        ))

        XCTAssertTrue(serviceCalendar.usesExactOperatingDays)
        XCTAssertEqual(serviceCalendar.calendarStart, idosServiceDate(2026, 7, 18))
        XCTAssertEqual(serviceCalendar.calendarEnd, idosServiceDate(2026, 7, 20))
        XCTAssertEqual(serviceCalendar.status(on: idosServiceDate(2026, 7, 18)), .doesNotRun)
        XCTAssertEqual(
            serviceCalendar.status(on: idosServiceDate(2026, 7, 19)),
            .informationUnavailable
        )
        XCTAssertEqual(serviceCalendar.status(on: idosServiceDate(2026, 7, 20)), .runs)
    }

    func testExactOperatingDaysUseTheProviderCivilTimeZone() throws {
        let providerTimeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var providerCalendar = Calendar(identifier: .gregorian)
        providerCalendar.timeZone = providerTimeZone
        let providerDate = try XCTUnwrap(providerCalendar.date(from: DateComponents(
            year: 2026,
            month: 9,
            day: 7,
            hour: 23
        )))
        let limits = TransitServiceDateLimits(
            referenceDate: providerDate,
            days: [.init(date: providerDate, status: .runs)],
            timeZone: providerTimeZone
        )
        let validityStart = try XCTUnwrap(
            providerCalendar.date(byAdding: .day, value: -7, to: providerDate)
        )
        let validityEnd = try XCTUnwrap(
            providerCalendar.date(byAdding: .day, value: 7, to: providerDate)
        )
        let serviceCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "jede 7.IX.",
            validityStart: validityStart,
            validityEnd: validityEnd,
            dateLimits: limits,
            timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        ))

        XCTAssertEqual(serviceCalendar.calendar.timeZone.identifier, providerTimeZone.identifier)
        XCTAssertEqual(serviceCalendar.status(on: providerDate), .runs)
    }

    func testExactServiceDaysDoNotReplaceASeparateNoteApplicabilityRule() throws {
        let dateLimits = IDOSServiceDateLimits(
            referenceDate: serviceDate(2026, 7, 25),
            days: [.init(date: serviceDate(2026, 7, 25), status: .runs)]
        )
        let noteCalendar = try XCTUnwrap(StationTimetableServiceCalendar(
            note: "občerstvení v 1-5",
            validityStart: serviceDate(2026, 7, 1),
            validityEnd: serviceDate(2026, 7, 31),
            dateLimits: dateLimits
        ))

        XCTAssertFalse(noteCalendar.usesExactOperatingDays)
        XCTAssertEqual(noteCalendar.rule.subject, .noteApplicability)
        XCTAssertEqual(noteCalendar.status(on: serviceDate(2026, 7, 25)), .doesNotRun)
    }

    func testServiceDetailNotesDoNotInferOperatingDaysWhenExactIDOSDataIsAbsent() {
        let note = "jede 19.VII."
        let validity = IDOSTimetableValidity(
            validFrom: serviceDate(2026, 7, 1),
            validThrough: serviceDate(2026, 7, 31)
        )
        let withoutExactData = ServiceNotesView(
            notes: [note],
            timetableValidity: validity,
            requiresExactServiceOperatingDays: true
        )
        let dateLimits = IDOSServiceDateLimits(
            referenceDate: serviceDate(2026, 7, 19),
            days: [.init(date: serviceDate(2026, 7, 19), status: .runs)]
        )
        let withExactData = ServiceNotesView(
            notes: [note],
            timetableValidity: validity,
            serviceDateLimits: dateLimits,
            requiresExactServiceOperatingDays: true
        )
        let destination = ServiceNotesView.calendarDestination(for: 0)

        XCTAssertFalse(withoutExactData.linkedContent.runs.compactMap(\.link).contains(destination))
        XCTAssertTrue(withExactData.linkedContent.runs.compactMap(\.link).contains(destination))
    }

    func testStructuredProviderOperatingCalendarDoesNotRequireIDOSWording() {
        let information = TransitServiceInformation(
            text: "Operating dates",
            category: .operatingCalendar
        )
        let dateLimits = TransitServiceDateLimits(
            referenceDate: serviceDate(2026, 7, 19),
            days: [.init(date: serviceDate(2026, 7, 19), status: .runs)]
        )
        let validity = TransitTimetableValidity(
            validFrom: serviceDate(2026, 7, 1),
            validThrough: serviceDate(2026, 7, 31)
        )
        let notes = ServiceNotesView(
            notes: [information.text],
            serviceInformation: [information],
            timetableValidity: validity,
            serviceDateLimits: dateLimits,
            requiresExactServiceOperatingDays: true
        )

        XCTAssertTrue(
            notes.linkedContent.runs.compactMap(\.link).contains(
                ServiceNotesView.calendarDestination(for: 0)
            )
        )
    }

    func testStructuredProviderOperatingCalendarUsesExactDatesWithoutTimetableValidity() {
        let information = TransitServiceInformation(
            text: "Operating dates",
            category: .operatingCalendar
        )
        let dateLimits = TransitServiceDateLimits(
            referenceDate: serviceDate(2026, 7, 19),
            days: [.init(date: serviceDate(2026, 7, 19), status: .runs)]
        )
        let notes = ServiceNotesView(
            notes: [information.text],
            serviceInformation: [information],
            serviceDateLimits: dateLimits,
            requiresExactServiceOperatingDays: true
        )

        XCTAssertTrue(
            notes.linkedContent.runs.compactMap(\.link).contains(
                ServiceNotesView.calendarDestination(for: 0)
            )
        )
    }

    func testOptionClickRequestsRecognizedCalendarConditions() {
        XCTAssertTrue(ServiceCalendarOpeningOptions.showsRecognizedConditions(for: [.option]))
        XCTAssertTrue(ServiceCalendarOpeningOptions.showsRecognizedConditions(for: [.option, .shift]))
        XCTAssertFalse(ServiceCalendarOpeningOptions.showsRecognizedConditions(for: []))
        XCTAssertFalse(ServiceCalendarOpeningOptions.showsRecognizedConditions(for: [.command]))
    }

    func testServiceNotesCombineRowsIntoOneSelectableTextFlow() throws {
        let notes = [
            "Na trase spojení je toto plánované omezení provozu.",
            "Háje - Letňany",
            "A: vynechá zastávky Místek,Frýdlantská, Místek,Riviéra a Místek,Beskydská",
            "Dopravní podnik hl. m. Prahy, a.s.",
            "UPOZORNĚNÍ:",
            "Zastávka označená symbolem telefonu je nutná objednat.",
        ]
        let content = ServiceNotesView(notes: notes).linkedContent

        XCTAssertEqual(
            String(content.characters),
            "🚧 \(notes[0])\n🛤️ \(notes[1])\n🛤️ \(notes[2])\n🏢 \(notes[3])\n⚠️ \(notes[4])\n📞 \(notes[5])"
        )
        for index in notes.indices {
            let destination = ServiceInformationRuleLink.destination(for: index)
            let symbolRun = try XCTUnwrap(content.runs.first { $0.link == destination })
            XCTAssertEqual(
                String(content[symbolRun.range].characters),
                IDOSServiceInformation(text: notes[index]).symbol
            )
            XCTAssertEqual(ServiceInformationRuleLink.noteIndex(from: destination), index)
        }
        XCTAssertTrue(ServiceInformationRuleLink.shouldOpen(for: [.option]))
        XCTAssertTrue(ServiceInformationRuleLink.shouldOpen(for: [.option, .shift]))
        XCTAssertFalse(ServiceInformationRuleLink.shouldOpen(for: []))
        XCTAssertFalse(ServiceInformationRuleLink.shouldOpen(for: [.command]))
        XCTAssertEqual(ServiceNotesView.informationLineSpacing, 8)
    }

    func testTariffZoneNotesIndentWrappedLinesAndPreserveRuleLinksAndSharedText() throws {
        let heading = "TARIFNÍ OPATŘENÍ:"
        let zones = "Mezi zastávkami Ostrava,Hrabůvka,Benzina a Frýdek-Místek,Místek,Anenská se nacházejí tarifní zóny 1-2 (5 km), tarifní zóny 2-18-51 (2 km), tarifní zóna 51 (3 km), tarifní zóny 50-51 (2 km) a tarifní zóna 50 (1 km)."
        let next = "linka 985 [ODIS]"
        let line = AppLocalization.string("line %@", "985 [ODIS]")
        let service = TransitServiceDetail(
            id: "odis:15-1993-14.12.2026 12:29:00", name: "Bus 985", stops: [], information: [heading, zones, next]
        )
        let view = ServiceNotesView(notes: service.information, serviceInformation: service.serviceInformation)
        let content = try XCTUnwrap(ServiceNotesView.nativeContent(view.renderedNotes))
        XCTAssertEqual(content.string, "🎫 \(heading)\n🗺️ \(zones)\n🛤️ \(line)")
        for (index, symbol) in ["🎫", "🗺️", "🛤️"].enumerated() {
            let offset = (content.string as NSString).range(of: symbol).location
            let link = content.attribute(.link, at: offset, effectiveRange: nil) as? URL
            XCTAssertEqual(link, ServiceInformationRuleLink.destination(for: index))
            let style = try XCTUnwrap(content.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertEqual(style.firstLineHeadIndent, index == 1 ? 20 : 0)
            XCTAssertEqual(style.headIndent, style.firstLineHeadIndent)
        }
        let shared = CLIPlainTextPresentation().service(service)
        XCTAssertTrue(shared.hasSuffix("   🎫 \(heading)\n      🗺️ \(zones)\n   🛤️ \(line)"))
    }

    func testServiceNotesRetainAnExactStructuredProviderCategory() {
        let information = TransitServiceInformation(
            text: "Bistro car",
            category: .wheelchair
        )
        let content = ServiceNotesView(
            notes: [information.text],
            serviceInformation: [information]
        ).linkedContent

        XCTAssertEqual(String(content.characters), "\(information.symbol) \(information.text)")
        XCTAssertNotEqual(information.symbol, TransitServiceInformation(text: information.text).symbol)
    }

    func testServiceInformationStaysHiddenUntilDisclosureExpands() throws {
        let note = "Wi-Fi connection is available on board."
        func renderedHeight(isExpanded: Bool) -> CGFloat {
            let hostingView = NSHostingView(
                rootView: ServiceInformationDisclosure(
                    notes: [note],
                    isExpanded: .constant(isExpanded)
                )
                .frame(width: 400, alignment: .topLeading)
            )
            hostingView.layoutSubtreeIfNeeded()
            return hostingView.fittingSize.height
        }

        let collapsedHeight = renderedHeight(isExpanded: false)
        let expandedHeight = renderedHeight(isExpanded: true)
        XCTAssertGreaterThan(expandedHeight, collapsedHeight)
        let fare = NSHostingView(rootView: ConnectionFareSection(
            fares: [TransitConnectionFare(section: "Ostrava > Mošnov", tariffs: ["30 Kč"])],
            isExpanded: .constant(false)
        ).frame(width: 400))
        fare.layoutSubtreeIfNeeded()
        XCTAssertEqual(fare.fittingSize.height, collapsedHeight, accuracy: 1)

        var isExpanded = false
        let disclosure = ServiceInformationDisclosure(
            notes: [note],
            isExpanded: Binding(
                get: { isExpanded },
                set: { isExpanded = $0 }
            )
        )
            .frame(width: 400, height: collapsedHeight, alignment: .leading)
        let hostingView = NSHostingView(rootView: disclosure)
        hostingView.frame = NSRect(x: 0, y: 0, width: 400, height: collapsedHeight)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        for eventType in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: eventType,
                location: NSPoint(x: 200, y: hostingView.bounds.midY),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: eventType == .leftMouseDown ? 1 : 0
            )
            if let event {
                window.sendEvent(event)
            }
        }

        XCTAssertTrue(isExpanded)
    }

    func testStationTimetableRemarkDisclosuresStayHiddenUntilExpanded() {
        let note = "jede v pracovní dny"
        func renderedHeight(title: LocalizedStringKey, isExpanded: Bool) -> CGFloat {
            let hostingView = NSHostingView(
                rootView: StationTimetableRemarksDisclosure(
                    title: title,
                    systemImage: "info.circle",
                    values: [note],
                    calendarContext: [note],
                    isExpanded: .constant(isExpanded)
                )
                .frame(width: 400, alignment: .topLeading)
            )
            hostingView.layoutSubtreeIfNeeded()
            return hostingView.fittingSize.height
        }

        for title in [LocalizedStringKey("Notes"), LocalizedStringKey("Explanations")] {
            let collapsedHeight = renderedHeight(title: title, isExpanded: false)
            let expandedHeight = renderedHeight(title: title, isExpanded: true)

            XCTAssertGreaterThan(expandedHeight, collapsedHeight)
        }
    }

    func testSeparatedExplanationRetainsTimetableNoteCalendarContext() {
        let explanation = "A: jede 19.VII."
        let view = ServiceNotesView(
            notes: [explanation],
            calendarContext: ["platí od 1.7.2026 do 26.7.2026", explanation]
        )

        XCTAssertTrue(
            view.linkedContent.runs.compactMap(\.link).contains(
                ServiceNotesView.calendarDestination(for: 0)
            )
        )
    }

    func testStationTimetableDepartureMarkersExplainTheirMinutes() {
        let marked = StationTimetableDeparturePresentation(
            value: "16AB",
            explanations: [
                "A: jede jen do zastávky Háje",
                "B: nejede o prázdninách",
                "platí od 1.7.2026",
            ]
        )
        let unmarked = StationTimetableDeparturePresentation(
            value: "47",
            explanations: ["A: jede jen do zastávky Háje"]
        )

        XCTAssertEqual(marked.minute, "16")
        XCTAssertEqual(marked.marker, "AB")
        XCTAssertEqual(
            marked.explanation,
            "A: jede jen do zastávky Háje\nB: nejede o prázdninách"
        )
        XCTAssertEqual(unmarked.minute, "47")
        XCTAssertNil(unmarked.marker)
        XCTAssertNil(unmarked.explanation)
    }

    func testStationTimetableDepartureReferenceDoesNotInterpretProviderDisplayText() throws {
        let schedule = IDOSStationTimetableSchedule(
            label: "market days",
            hours: [IDOSStationTimetableHour(hour: "morning", departures: ["quarter past"])]
        )
        let reference = try XCTUnwrap(StationTimetableDepartureReference(
            scheduleIndex: 0,
            schedule: schedule,
            hourIndex: 0,
            departureIndex: 0
        ))

        XCTAssertEqual(reference.scheduleIndex, 0)
        XCTAssertEqual(reference.hourIndex, 0)
        XCTAssertEqual(reference.departureIndex, 0)
        XCTAssertEqual(reference.value, "quarter past")
    }

    func testResolvedSemanticDateAndTimePreserveTheSelectedDateAcrossTimeZones() throws {
        var tokyoCalendar = Calendar(identifier: .gregorian)
        tokyoCalendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let serviceDate = TransitDate(year: 2026, month: 8, day: 31)
        let displayedDateAndTime = try XCTUnwrap(serviceDate.date(
            in: tokyoCalendar,
            at: TransitTime(hour: 5, minute: 13)
        ))
        let displayedComponents = tokyoCalendar.dateComponents(
            [.year, .month, .day, .hour, .minute],
            from: displayedDateAndTime
        )
        XCTAssertEqual(displayedComponents.year, 2026)
        XCTAssertEqual(displayedComponents.month, 8)
        XCTAssertEqual(displayedComponents.day, 31)
        XCTAssertEqual(displayedComponents.hour, 5)
        XCTAssertEqual(displayedComponents.minute, 13)
    }

    func testStationTimetableTimesBecomeButtonsWhenTheyCanOpenServices() {
        var selectedIndex: Int?
        let departures = StationTimetableDepartureTimes(
            values: ["13", "35A"],
            explanations: ["A: runs only to stop Háje"],
            hour: "5",
            selectDeparture: { selectedIndex = $0 }
        )
        let hostingView = NSHostingView(
            rootView: departures.frame(width: 90, height: 30, alignment: .topLeading)
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 90, height: 30)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let secondDeparture = NSPoint(x: 60, y: hostingView.bounds.midY)
        for eventType in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: eventType,
                location: secondDeparture,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: eventType == .leftMouseDown ? 1 : 0
            )
            if let event {
                window.sendEvent(event)
            }
        }

        XCTAssertEqual(selectedIndex, 1)
    }

    func testOptionClickingStationTimetableTimeUsesItsOrdinaryAction() {
        var selectedIndex: Int?
        let departures = StationTimetableDepartureTimes(
            values: ["13", "35A"],
            explanations: ["A: runs only to stop Háje"],
            hour: "5",
            selectDeparture: { selectedIndex = $0 },
            searchDeparture: { _, _ in
                XCTFail("Option-click must not search Departures.")
            },
            searchConnection: { _, _ in
                XCTFail("Option-click must not search Connections.")
            }
        )
        let hostingView = NSHostingView(
            rootView: departures.frame(width: 90, height: 30, alignment: .topLeading)
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 90, height: 30)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        XCTAssertTrue(hostingView.allDescendantViews.compactMap {
            $0 as? OptionClickCaptureView
        }.isEmpty)

        let secondDeparture = NSPoint(x: 60, y: hostingView.bounds.midY)
        for eventType in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: eventType,
                location: secondDeparture,
                modifierFlags: [.option],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: eventType == .leftMouseDown ? 1 : 0
            )
            if let event {
                window.sendEvent(event)
            }
        }

        XCTAssertEqual(selectedIndex, 1)
    }

    func testSearchMenuDestinationsFollowOptionThenShiftOptionOrder() throws {
        let departureKeys = [
            DepartureSearchOpenDestination.currentWindow,
            .newTab,
            .newWindow,
        ].map(\.localizationKey)
        XCTAssertEqual(
            departureKeys,
            [
                "Find departures",
                "Find departures in new tab",
                "Find departures in new window",
            ]
        )
        let arrivalKeys = [
            DepartureSearchOpenDestination.currentWindow,
            .newTab,
            .newWindow,
        ].map { $0.localizationKey(for: .arrivals) }
        XCTAssertEqual(
            arrivalKeys,
            [
                "Find arrivals",
                "Find arrivals in new tab",
                "Find arrivals in new window",
            ]
        )
        let connectionKeys = [
            ConnectionSearchOpenDestination.currentWindow,
            .newTab,
            .newWindow,
        ].map(\.localizationKey)
        XCTAssertEqual(
            connectionKeys,
            [
                "Find a connection",
                "Find a connection in new tab",
                "Find a connection in new window",
            ]
        )
        let stationTimetableKeys = [
            StationTimetableOpenDestination.currentTab,
            .newTab,
            .newWindow,
        ].map(\.localizationKey)
        XCTAssertEqual(
            stationTimetableKeys,
            [
                "Open station timetable",
                "Open station timetable in new tab",
                "Open station timetable in new window",
            ]
        )

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        XCTAssertEqual(
            departureKeys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            [
                "Vyhledat odjezdy",
                "Vyhledat odjezdy v novém panelu",
                "Vyhledat odjezdy v novém okně",
            ]
        )
        XCTAssertEqual(
            arrivalKeys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            [
                "Vyhledat příjezdy",
                "Vyhledat příjezdy v novém panelu",
                "Vyhledat příjezdy v novém okně",
            ]
        )
        XCTAssertEqual(
            connectionKeys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            [
                "Vyhledat spojení",
                "Vyhledat spojení v novém panelu",
                "Vyhledat spojení v novém okně",
            ]
        )
        XCTAssertEqual(
            stationTimetableKeys.map {
                czech.localizedString(forKey: $0, value: nil, table: nil)
            },
            [
                "Otevřít zastávkový JŘ",
                "Otevřít zastávkový JŘ v novém panelu",
                "Otevřít zastávkový JŘ v novém okně",
            ]
        )
    }

    func testDepartureBoardSearchMenusFollowToolbarModeOrder() {
        let departuresOnly = DepartureBoardSearchOpenActions(
            openDepartures: { _ in },
            openArrivals: nil,
            openStationTimetable: nil
        )
        let arrivalsOnly = DepartureBoardSearchOpenActions(
            openDepartures: nil,
            openArrivals: { _ in },
            openStationTimetable: nil
        )
        let stationTimetablesOnly = DepartureBoardSearchOpenActions(
            openDepartures: nil,
            openArrivals: nil,
            openStationTimetable: { _ in }
        )
        let all = DepartureBoardSearchOpenActions(
            openDepartures: { _ in },
            openArrivals: { _ in },
            openStationTimetable: { _ in }
        )

        XCTAssertEqual(departuresOnly.availableSections, [.departures])
        XCTAssertEqual(arrivalsOnly.availableSections, [.departures])
        XCTAssertEqual(stationTimetablesOnly.availableSections, [.stationTimetables])
        XCTAssertEqual(all.availableSections, [.departures, .stationTimetables])
    }

    func testServiceStopSearchesUseTheStopInstantAndToolbarModeOrder() throws {
        let client = MockIDOSClient()
        let timetable = try IDOSTimetable.resolve("frydekmistek")
        let service = TransitServiceDetail(
            id: "dated-service-route",
            timetable: timetable,
            name: "Bus 980",
            date: "11. 9. 2026",
            stops: [
                TransitServiceStop(name: "Frýdek,Na Veselé", departureTime: "23:45"),
                TransitServiceStop(
                    name: "Frýdek-Místek,Místek,Anenská",
                    arrivalTime: "23:58",
                    departureTime: "00:03"
                ),
                TransitServiceStop(name: "Ostrava,Hrabůvka,Benzina", arrivalTime: "00:31"),
            ]
        )

        let middle = ServiceStopSearchSelectionFactory.selections(
            forStopAt: 1,
            in: service,
            client: client
        )
        let connection = try XCTUnwrap(middle.connection)
        XCTAssertEqual(connection.from, "Frýdek-Místek,Místek,Anenská")
        XCTAssertEqual(connection.to, "Ostrava,Hrabůvka,Benzina")
        XCTAssertEqual(connection.serviceDate, TransitDate(year: 2026, month: 9, day: 12))
        XCTAssertEqual(connection.serviceTime, TransitTime(hour: 0, minute: 3))

        let departure = try XCTUnwrap(middle.departure)
        XCTAssertEqual(departure.station, "Frýdek-Místek,Místek,Anenská")
        XCTAssertEqual(departure.serviceDate, TransitDate(year: 2026, month: 9, day: 12))
        XCTAssertEqual(departure.serviceTime, TransitTime(hour: 0, minute: 3))
        XCTAssertFalse(departure.isArrival)

        let arrival = try XCTUnwrap(middle.arrival)
        XCTAssertEqual(arrival.station, "Frýdek-Místek,Místek,Anenská")
        XCTAssertEqual(arrival.serviceDate, TransitDate(year: 2026, month: 9, day: 11))
        XCTAssertEqual(arrival.serviceTime, TransitTime(hour: 23, minute: 58))
        XCTAssertTrue(arrival.isArrival)

        let stationTimetable = try XCTUnwrap(middle.stationTimetable)
        XCTAssertEqual(stationTimetable.line, "Bus 980")
        XCTAssertEqual(stationTimetable.from, "Frýdek-Místek,Místek,Anenská")
        XCTAssertEqual(stationTimetable.to, "Ostrava,Hrabůvka,Benzina")
        XCTAssertEqual(
            stationTimetable.serviceDate,
            TransitDate(year: 2026, month: 9, day: 12)
        )

        let actions = ServiceStopSearchOpenActions(
            selections: middle,
            openConnection: { _, _ in },
            openDeparture: { _, _ in },
            openStationTimetable: { _, _ in }
        )
        XCTAssertEqual(
            actions.availableSections,
            [.connections, .departures, .stationTimetables]
        )

        let terminal = ServiceStopSearchSelectionFactory.selections(
            forStopAt: 2,
            in: service,
            client: client
        )
        XCTAssertEqual(terminal.connection?.from, "Frýdek,Na Veselé")
        XCTAssertEqual(terminal.connection?.to, "Ostrava,Hrabůvka,Benzina")
        XCTAssertEqual(terminal.connection?.serviceDate, TransitDate(year: 2026, month: 9, day: 11))
        XCTAssertEqual(terminal.connection?.serviceTime, TransitTime(hour: 23, minute: 45))
        XCTAssertEqual(terminal.stationTimetable?.from, "Frýdek,Na Veselé")
        XCTAssertEqual(terminal.stationTimetable?.to, "Ostrava,Hrabůvka,Benzina")
        XCTAssertEqual(
            terminal.stationTimetable?.serviceDate,
            TransitDate(year: 2026, month: 9, day: 11)
        )
        XCTAssertEqual(terminal.arrival?.station, "Ostrava,Hrabůvka,Benzina")
        XCTAssertEqual(terminal.arrival?.serviceDate, TransitDate(year: 2026, month: 9, day: 12))
        XCTAssertEqual(terminal.arrival?.serviceTime, TransitTime(hour: 0, minute: 31))
        XCTAssertEqual(terminal.arrival?.isArrival, true)
    }

    func testServiceStopRoutesKeepTheSearchedDestinationUntilPassingIt() throws {
        let client = MockIDOSClient()
        let timetable = try IDOSTimetable.resolve("frydekmistek")
        let service = TransitServiceDetail(
            id: "highlighted-service-route",
            timetable: timetable,
            name: "Bus 980",
            date: "13. 9. 2026",
            stops: [
                TransitServiceStop(name: "Frýdek,Dobrovského", departureTime: "08:00"),
                TransitServiceStop(name: "Frýdek,rest.U Gustlíčka", departureTime: "08:05"),
                TransitServiceStop(name: "Frýdek,Na Veselé", departureTime: "08:10"),
                TransitServiceStop(name: "Frýdek,žel.st.", departureTime: "08:20"),
                TransitServiceStop(
                    name: "Místek,Ostravská",
                    arrivalTime: "08:30",
                    departureTime: "08:31"
                ),
                TransitServiceStop(name: "Místek,Frýdlantská", departureTime: "08:40"),
                TransitServiceStop(name: "Místek,Riviéra", arrivalTime: "08:50"),
            ]
        )
        let highlight = ServiceRouteHighlight(
            fromStop: "Frýdek,Na Veselé",
            toStop: "Místek,Ostravská"
        )

        func selections(at index: Int) -> ServiceStopSearchSelections {
            ServiceStopSearchSelectionFactory.selections(
                forStopAt: index,
                in: service,
                routeHighlight: highlight,
                client: client
            )
        }

        let inside = selections(at: 3)
        XCTAssertEqual(inside.connection?.from, "Frýdek,žel.st.")
        XCTAssertEqual(inside.connection?.to, "Místek,Ostravská")
        XCTAssertEqual(inside.connection?.serviceTime, TransitTime(hour: 8, minute: 20))
        XCTAssertEqual(inside.stationTimetable?.from, "Frýdek,žel.st.")
        XCTAssertEqual(inside.stationTimetable?.to, "Místek,Ostravská")
        XCTAssertEqual(inside.departure?.station, "Frýdek,žel.st.")
        XCTAssertEqual(inside.arrival?.station, "Frýdek,žel.st.")
        XCTAssertEqual(inside.arrival?.isArrival, true)

        let originalDestination = selections(at: 4)
        XCTAssertEqual(originalDestination.connection?.from, "Frýdek,Na Veselé")
        XCTAssertEqual(originalDestination.connection?.to, "Místek,Ostravská")
        XCTAssertEqual(
            originalDestination.connection?.serviceTime,
            TransitTime(hour: 8, minute: 10)
        )
        XCTAssertEqual(originalDestination.stationTimetable?.from, "Frýdek,Na Veselé")
        XCTAssertEqual(originalDestination.stationTimetable?.to, "Místek,Ostravská")

        let beforeRange = selections(at: 1)
        XCTAssertEqual(beforeRange.connection?.from, "Frýdek,rest.U Gustlíčka")
        XCTAssertEqual(beforeRange.connection?.to, "Místek,Ostravská")
        XCTAssertEqual(beforeRange.connection?.serviceTime, TransitTime(hour: 8, minute: 5))
        XCTAssertEqual(beforeRange.stationTimetable?.from, "Frýdek,rest.U Gustlíčka")
        XCTAssertEqual(beforeRange.stationTimetable?.to, "Místek,Ostravská")

        let afterRange = selections(at: 5)
        XCTAssertEqual(afterRange.connection?.from, "Místek,Frýdlantská")
        XCTAssertEqual(afterRange.connection?.to, "Místek,Riviéra")
        XCTAssertEqual(afterRange.connection?.serviceTime, TransitTime(hour: 8, minute: 40))
        XCTAssertEqual(afterRange.stationTimetable?.from, "Místek,Frýdlantská")
        XCTAssertEqual(afterRange.stationTimetable?.to, "Místek,Riviéra")

        let terminal = selections(at: 6)
        XCTAssertEqual(terminal.connection?.from, "Frýdek,Dobrovského")
        XCTAssertEqual(terminal.connection?.to, "Místek,Riviéra")
        XCTAssertEqual(terminal.connection?.serviceTime, TransitTime(hour: 8, minute: 0))
        XCTAssertEqual(terminal.stationTimetable?.from, "Frýdek,Dobrovského")
        XCTAssertEqual(terminal.stationTimetable?.to, "Místek,Riviéra")
    }

    func testServiceStopSearchesRecoverTheInitialDateFromAnIDOSServiceIdentifier() throws {
        let client = MockIDOSClient()
        let timetable = try IDOSTimetable.resolve("frydekmistek")
        let service = TransitServiceDetail(
            id: "frydekmistek:0-980-11.09.2026 23:45:00",
            timetable: timetable,
            name: "Bus 980",
            stops: [
                TransitServiceStop(name: "Frýdek,Na Veselé", departureTime: "23:45"),
                TransitServiceStop(name: "Ostrava,Hrabůvka,Benzina", arrivalTime: "00:31"),
            ]
        )

        let selections = ServiceStopSearchSelectionFactory.selections(
            forStopAt: 1,
            in: service,
            client: client
        )

        XCTAssertEqual(
            selections.departure?.serviceDate,
            TransitDate(year: 2026, month: 9, day: 12)
        )
        XCTAssertEqual(selections.departure?.serviceTime, TransitTime(hour: 0, minute: 31))
        XCTAssertEqual(
            selections.arrival?.serviceDate,
            TransitDate(year: 2026, month: 9, day: 12)
        )
        XCTAssertEqual(selections.arrival?.serviceTime, TransitTime(hour: 0, minute: 31))
        XCTAssertEqual(selections.arrival?.isArrival, true)
    }

    func testStationTimetableSearchMenusFollowToolbarModeOrder() {
        func actions(
            connections: Bool,
            departures: Bool,
            arrivals: Bool
        ) -> StationTimetableSearchOpenActions {
            StationTimetableSearchOpenActions(
                canOpenConnections: connections,
                canOpenDepartures: departures,
                canOpenArrivals: arrivals,
                openConnections: { _ in },
                openDepartures: { _ in },
                openArrivals: { _ in }
            )
        }

        XCTAssertEqual(
            actions(connections: true, departures: true, arrivals: true).orderedSections,
            [.connections, .departures]
        )
        XCTAssertEqual(
            actions(connections: true, departures: false, arrivals: false).orderedSections,
            [.connections]
        )
        XCTAssertEqual(
            actions(connections: false, departures: true, arrivals: false).orderedSections,
            [.departures]
        )
        XCTAssertEqual(
            actions(connections: false, departures: false, arrivals: true).orderedSections,
            [.departures]
        )
    }

    func testStationTimetableStopDestinationsFollowCommandClickConvention() {
        XCTAssertEqual(MainSearchOpenDestination.preferred(for: []), .current)
        XCTAssertEqual(MainSearchOpenDestination.preferred(for: [.command]), .newTab)
        XCTAssertEqual(
            MainSearchOpenDestination.preferred(for: [.command, .shift]),
            .newWindow
        )
    }

    func testClickableStationTimetableMinuteKeepsItsPlainAppearance() throws {
        func renderedDeparture(selectDeparture: ((Int) -> Void)?) throws -> Data {
            let departures = StationTimetableDepartureTimes(
                values: ["23A"],
                explanations: ["A: runs only to stop Háje"],
                hour: "5",
                selectDeparture: selectDeparture
            )
            .frame(width: 45, height: 24, alignment: .topLeading)
            .background(Color.white)
            .environment(\.colorScheme, .light)
            let hostingView = NSHostingView(rootView: departures)
            hostingView.frame = NSRect(x: 0, y: 0, width: 45, height: 24)
            hostingView.layoutSubtreeIfNeeded()

            let bitmap = try XCTUnwrap(
                hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
            )
            hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
            let bitmapData = try XCTUnwrap(bitmap.bitmapData)
            return Data(bytes: bitmapData, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
        }

        let plainDeparture = try renderedDeparture(selectDeparture: nil)
        let clickableDeparture = try renderedDeparture(selectDeparture: { _ in })

        XCTAssertEqual(clickableDeparture, plainDeparture)
    }

    func testStationTimetableTimesRegisterForceClickPreviewsForResolvableServices() async throws {
        let client = MockIDOSClient()
        let departures = StationTimetableDepartureTimes(
            values: ["13", "35A"],
            explanations: ["A: runs only to stop Háje"],
            hour: "5",
            selectDeparture: { _ in },
            previewDeparture: { index in
                StationTimetableDeparturePreviewConfiguration(
                    client: client,
                    showsItemDetails: true,
                    showsStopNoteText: false,
                    resolveSelection: { ServiceSelection(id: "service-\(index)") }
                )
            }
        )
        let hostingView = NSHostingView(
            rootView: departures.frame(width: 90, height: 30, alignment: .topLeading)
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 90, height: 30)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        XCTAssertEqual(forceClickPreviewAttachmentCount(in: hostingView), 2)
        XCTAssertEqual(
            ResultPreviewLayout.serviceSize,
            CGSize(width: 400, height: 560)
        )
        let secondPreview = try XCTUnwrap(departures.previewDeparture?(1))
        let selection = await secondPreview.resolveSelection()
        XCTAssertEqual(
            selection?.id,
            AppTransitValueIdentity(
                dataSourceID: .idos,
                timetableIdentifier: TransitTimetable.defaultTimetable.identifier,
                valueIdentifier: "service-1"
            )
        )
        XCTAssertTrue(secondPreview.showsItemDetails)
        XCTAssertFalse(secondPreview.showsStopNoteText)
    }

    func testResolvableStationTimetableTimeOffersEverySupportedServiceAction() {
        let configuration = StationTimetableDeparturePreviewConfiguration(
            client: MockIDOSClient(),
            showsItemDetails: false,
            showsStopNoteText: false,
            resolveSelection: { nil }
        )

        XCTAssertEqual(
            configuration.contextActions,
            [.addToCalendar, .printPDF, .share]
        )
    }

    func testStationTimetableDepartureMarkersStayAttachedWhenTimesWrap() {
        let values = ["05A", "15B", "25C", "35A", "45B", "55C"]
        let explanations = ["A: první", "B: druhá", "C: třetí"]
        let departures = StationTimetableDepartureTimes(
            values: values,
            explanations: explanations
        )

        XCTAssertEqual(
            departures.presentations.map(\.minute),
            ["05", "15", "25", "35", "45", "55"]
        )
        XCTAssertEqual(
            departures.presentations.compactMap(\.marker),
            ["A", "B", "C", "A", "B", "C"]
        )

        let wide = NSHostingView(rootView: departures.frame(width: 280, alignment: .leading))
        let narrow = NSHostingView(rootView: departures.frame(width: 80, alignment: .leading))
        wide.layoutSubtreeIfNeeded()
        narrow.layoutSubtreeIfNeeded()

        XCTAssertGreaterThan(narrow.fittingSize.height, wide.fittingSize.height)
    }

    func testStationTimetableDepartureColumnsStayAlignedWithMarkers() {
        func renderedWidth(values: [String]) -> CGFloat {
            let departures = StationTimetableDepartureTimes(
                values: values,
                explanations: ["A: první", "BC: druhá"]
            )
            let hostingView = NSHostingView(rootView: departures)
            hostingView.layoutSubtreeIfNeeded()
            return hostingView.fittingSize.width
        }

        let expectedWidth = (3 * StationTimetableDepartureLayout.columnWidth)
            + (2 * StationTimetableDepartureLayout.columnSpacing)
        XCTAssertEqual(renderedWidth(values: ["05", "15", "25"]), expectedWidth, accuracy: 1)
        XCTAssertEqual(renderedWidth(values: ["05A", "15BC", "25"]), expectedWidth, accuracy: 1)
    }

    func testRouteStopMarkerIsAnOutlinedCircleWithAnOptionalCenter() throws {
        func centerBrightness(showsCenter: Bool) throws -> CGFloat {
            let marker = RouteStopMarker(
                color: .black,
                isEmphasized: showsCenter,
                showsCenter: showsCenter
            )
            .background(Color.white)
            .environment(\.colorScheme, .light)
            let hostingView = NSHostingView(rootView: marker)
            hostingView.frame = NSRect(
                x: 0,
                y: 0,
                width: RouteStopMarker.diameter,
                height: RouteStopMarker.diameter
            )
            hostingView.layoutSubtreeIfNeeded()

            let bitmap = try XCTUnwrap(
                hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
            )
            hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
            let color = try XCTUnwrap(
                bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?
                    .usingColorSpace(.deviceRGB)
            )
            return (color.redComponent + color.greenComponent + color.blueComponent) / 3
        }

        XCTAssertGreaterThan(try centerBrightness(showsCenter: false), 0.9)
        XCTAssertLessThan(try centerBrightness(showsCenter: true), 0.1)
    }

    func testStationTimetableTimelineHighlightsFromTheSelectedStopToTheEnd() {
        let presentations = (0..<5).map {
            StationTimetableStopTimelinePresentation(
                index: $0,
                stopCount: 5,
                selectedStopIndex: 2
            )
        }

        XCTAssertEqual(
            presentations.map(\.markerIsHighlighted),
            [false, false, true, true, true]
        )
        XCTAssertEqual(
            presentations.map(\.markerIsEmphasized),
            [false, false, true, false, false]
        )
        XCTAssertEqual(
            presentations.map(\.showsMarkerCenter),
            [true, false, true, false, true]
        )
        XCTAssertEqual(
            presentations.map(\.topConnectorIsHighlighted),
            [false, false, false, true, true]
        )
        XCTAssertEqual(
            presentations.map(\.bottomConnectorIsHighlighted),
            [false, false, true, true, false]
        )
    }

    func testStationTimetableStopNotesShareTheStopTextLeadingEdge() {
        XCTAssertEqual(
            StationTimetableStopTimelineLayout.textLeadingPadding,
            StationTimetableStopTimelineLayout.rowHorizontalPadding
                + StationTimetableStopTimelineLayout.minuteWidth
                + (2 * StationTimetableStopTimelineLayout.columnSpacing)
                + RouteStopMarker.diameter
        )
    }

    func testSelectedStationTimetableStopKeepsMetadataAndNoteColorsAligned() throws {
        let width: CGFloat = 80
        let rowHeight: CGFloat = 20
        func renderedColors(in colorScheme: ColorScheme) throws -> (NSColor, NSColor) {
            let view = VStack(spacing: 0) {
                Button {} label: {
                    Color.secondary.frame(width: width, height: rowHeight)
                }
                .buttonStyle(StationTimetableStopButtonStyle())
                .disabled(true)

                Color.secondary.frame(width: width, height: rowHeight)
            }
            .frame(width: width, height: rowHeight * 2)
            .background(colorScheme == .dark ? Color.black : Color.white)
            .environment(\.colorScheme, colorScheme)
            let hostingView = NSHostingView(rootView: view)
            hostingView.frame = NSRect(x: 0, y: 0, width: width, height: rowHeight * 2)
            hostingView.layoutSubtreeIfNeeded()

            let bitmap = try XCTUnwrap(
                hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
            )
            hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
            let x = bitmap.pixelsWide / 2
            return (
                try XCTUnwrap(
                    bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 4)?
                        .usingColorSpace(.deviceRGB)
                ),
                try XCTUnwrap(
                    bitmap.colorAt(x: x, y: (bitmap.pixelsHigh * 3) / 4)?
                        .usingColorSpace(.deviceRGB)
                )
            )
        }

        for colorScheme in [ColorScheme.light, .dark] {
            let (metadataColor, noteColor) = try renderedColors(in: colorScheme)
            XCTAssertEqual(metadataColor.redComponent, noteColor.redComponent, accuracy: 0.01)
            XCTAssertEqual(metadataColor.greenComponent, noteColor.greenComponent, accuracy: 0.01)
            XCTAssertEqual(metadataColor.blueComponent, noteColor.blueComponent, accuracy: 0.01)
            XCTAssertEqual(metadataColor.alphaComponent, noteColor.alphaComponent, accuracy: 0.01)
        }
    }

    func testRenderedStationTimetableTimelineConnectsAcrossAMiddleRow() throws {
        let width: CGFloat = 100
        let height: CGFloat = 50
        let timeline = StationTimetableStopTimeline(
            presentation: StationTimetableStopTimelinePresentation(
                index: 3,
                stopCount: 5,
                selectedStopIndex: 2
            )
        )
        .frame(width: width, height: height)
        .background(Color.white)
        .environment(\.colorScheme, .light)
        let hostingView = NSHostingView(rootView: timeline)
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hostingView.layoutSubtreeIfNeeded()

        let bitmap = try XCTUnwrap(
            hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
        )
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / hostingView.bounds.width
        let connectorBounds = try XCTUnwrap(
            inkBounds(
                in: bitmap,
                xRange: Int(
                    (StationTimetableStopTimelineLayout.markerCenterX - 1) * scale
                )..<Int(
                    (StationTimetableStopTimelineLayout.markerCenterX + 1) * scale
                ),
                maximumBrightness: 0.9
            )
        )

        XCTAssertEqual(connectorBounds.minY, 0, accuracy: 1)
        XCTAssertEqual(connectorBounds.maxY, CGFloat(bitmap.pixelsHigh), accuracy: 1)
    }

    func testWrappedStationTimetableRouteCentersBesideLineName() throws {
        let width: CGFloat = 320
        let heading = StationTimetableRouteHeading(
            lineTitle: "🚌 Bus 302",
            route: "Nové Dvory,Frýdecká skládka → Místek,Tesco",
            isLockout: false
        )
        .frame(width: width, alignment: .leading)
        .background(Color.white)
        .environment(\.colorScheme, .light)
        let hostingView = NSHostingView(rootView: heading)
        hostingView.frame = NSRect(origin: .zero, size: hostingView.fittingSize)
        hostingView.layoutSubtreeIfNeeded()

        let bitmap = try XCTUnwrap(
            hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
        )
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / hostingView.bounds.width
        let lineTitleBounds = try XCTUnwrap(
            inkBounds(
                in: bitmap,
                xRange: 0..<Int(108 * scale),
                maximumBrightness: 0.9
            )
        )
        let routeBounds = try XCTUnwrap(
            inkBounds(
                in: bitmap,
                xRange: Int(112 * scale)..<bitmap.pixelsWide,
                maximumBrightness: 0.9
            )
        )

        XCTAssertGreaterThan(routeBounds.height, lineTitleBounds.height)
        XCTAssertEqual(lineTitleBounds.midY, routeBounds.midY, accuracy: 2 * scale)
    }

    func testSelectableServiceNoteFlowRetainsCalendarPhoneAndWebLinks() {
        let view = ServiceNotesView(
            notes: ["jede v 1-5", "Informace: +420 123 456 789", "Web: www.KODIS.cz"],
            timetableValidity: IDOSTimetableValidity(
                validFrom: serviceDate(2026, 1, 1),
                validThrough: serviceDate(2026, 12, 31)
            )
        )
        let links = view.linkedContent.runs.compactMap(\.link)

        XCTAssertTrue(links.contains(ServiceNotesView.calendarDestination(for: 0)))
        XCTAssertTrue(links.contains(URL(string: "tel:+420123456789")!))
        XCTAssertTrue(links.contains(where: isKODISWebLink))
    }

    func testSelectableServiceNoteFlowKeepsTheSlovakBorderAbbreviationUnlinked() throws {
        let information = [
            TransitServiceInformation(text: "vlak je provozován na komerční riziko dopravce nebo na základě nabídkového řízení"),
            TransitServiceInformation(text: "pohraniční přechodový bod [CZ/SK]: Čadca št.hr."),
        ]
        let view = ServiceNotesView(
            notes: information.map(\.text),
            serviceInformation: information,
            timetableValidity: IDOSTimetableValidity(
                validFrom: serviceDate(2025, 12, 14),
                validThrough: serviceDate(2026, 12, 12)
            ),
            requiresExactServiceOperatingDays: true
        )
        let content = view.linkedContent
        let abbreviation = try XCTUnwrap(content.range(of: "št.hr."))
        let flags = try XCTUnwrap(content.range(of: "🇨🇿 🇸🇰"))
        XCTAssertTrue(content[abbreviation].runs.allSatisfy { $0.link == nil })
        XCTAssertTrue(content[flags].runs.allSatisfy { $0.link == nil })
        XCTAssertEqual(content.runs.compactMap(\.link), [
            ServiceInformationRuleLink.destination(for: 0),
            ServiceInformationRuleLink.destination(for: 1),
        ])

        let textual = ServiceNotesView(
            notes: information.map(\.text),
            serviceInformation: information,
            showsSymbolsAsText: true
        ).linkedContent
        XCTAssertNotNil(textual.range(of: AppLocalization.string("border crossing point %@", "[CZ/SK]: Čadca št.hr.")))
        XCTAssertNil(textual.range(of: "🇨🇿 🇸🇰"))
        XCTAssertTrue(textual.runs.allSatisfy { $0.appKit.toolTip == nil })
    }

    func testRenderedBorderFlagsShowSeparateCountryCodesWithoutLinks() throws {
        let note = "pohraniční přechodový bod [CZ/SK]: Čadca št.hr."
        let hostingView = NSHostingView(rootView: ServiceNotesView(
            notes: ["Web: www.KODIS.cz", note]
        ).frame(width: 300))
        hostingView.frame = NSRect(x: 0, y: 0, width: 300, height: 140)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let textView = try XCTUnwrap(
            hostingView.allDescendantViews.compactMap { $0 as? ServiceNotesNativeTextView }.first
        )
        let text = try XCTUnwrap(textView.textStorage)

        let visibleText = text.string as NSString
        let flags = visibleText.range(of: "🇨🇿 🇸🇰")
        let webLink = visibleText.range(of: "www.KODIS.cz")
        XCTAssertNotEqual(flags.location, NSNotFound)
        XCTAssertNotEqual(webLink.location, NSNotFound)
        guard flags.location != NSNotFound, webLink.location != NSNotFound else { return }

        var tooltips: [String] = []
        var tooltipLabels: [String] = []
        text.enumerateAttribute(
            ServiceNotesNativeTextView.flagCountryCode,
            in: NSRange(location: 0, length: text.length)
        ) { value, range, _ in
            if let code = value as? String {
                tooltips.append(code)
                tooltipLabels.append(visibleText.substring(with: range))
            }
        }
        XCTAssertEqual(tooltips, ["CZ", "SK"])
        XCTAssertEqual(tooltipLabels, ["🇨🇿", "🇸🇰"])
        let registered = textView.flagToolTips
        XCTAssertEqual(registered.map(\.region.code), ["CZ", "SK"])
        if registered.count == 2 {
            XCTAssertFalse(registered[0].region.rect.intersects(registered[1].region.rect))
        }
        for tooltip in registered {
            XCTAssertNotEqual(tooltip.tag, 0)
            XCTAssertEqual(
                textView.view(textView, stringForToolTip: tooltip.tag, point: tooltip.region.rect.origin, userData: nil),
                tooltip.region.code
            )
        }

        for index in flags.location..<NSMaxRange(flags) {
            XCTAssertNil(text.attribute(.link, at: index, effectiveRange: nil))
        }
        let webURL = try XCTUnwrap(text.attribute(.link, at: webLink.location, effectiveRange: nil) as? URL)
        XCTAssertTrue(isKODISWebLink(webURL))
        XCTAssertEqual(
            text.attribute(.underlineStyle, at: webLink.location, effectiveRange: nil) as? Int,
            NSUnderlineStyle.single.rawValue
        )
        let symbol = visibleText.range(of: "🛂")
        XCTAssertNotEqual(symbol.location, NSNotFound)
        if symbol.location != NSNotFound {
            XCTAssertEqual(
                text.attribute(.link, at: symbol.location, effectiveRange: nil) as? URL,
                ServiceInformationRuleLink.destination(for: 1)
            )
            XCTAssertNil(text.attribute(.underlineStyle, at: symbol.location, effectiveRange: nil))
        }
        XCTAssertTrue(textView.linkTextAttributes?.isEmpty == true)
        XCTAssertTrue(textView.isSelectable)
        XCTAssertFalse(textView.isEditable)
    }

    func testNonDatedAndOutOfValidityNotesDoNotOfferServiceCalendars() {
        XCTAssertNil(StationTimetableServiceCalendar(
            note: "A: jede jen do zastávky Háje",
            allNotes: ["platí od 1.7.2026 do 26.7.2026", "A: jede jen do zastávky Háje"]
        ))
        XCTAssertNil(StationTimetableServiceCalendar(
            note: "jede 19.VIII.",
            allNotes: ["platí od 1.7.2026 do 26.7.2026", "jede 19.VIII."]
        ))
        XCTAssertNil(StationTimetableServiceCalendar(
            note: "jede 19.VII.",
            allNotes: ["jede 19.VII."]
        ))
    }

    func testNoteTextTurnsPhoneNumbersIntoTelLinksWithoutChangingTheNote() {
        let value = "Informace: +420 123 456 789 nebo 800 123 456."
        let content = NoteText.linkedContent(value)

        XCTAssertEqual(String(content.characters), value)
        XCTAssertEqual(
            content.runs.compactMap { $0.link?.absoluteString },
            ["tel:+420123456789", "tel:800123456"]
        )
    }

    func testNoteTextTurnsWebAddressesIntoLinksWithoutChangingTheNote() {
        let value = "Více na www.KODIS.cz nebo https://idos.cz/en/."
        let content = NoteText.linkedContent(value)
        let links = content.runs.compactMap(\.link)

        XCTAssertEqual(String(content.characters), value)
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(links.first.map(isKODISWebLink), true)
        XCTAssertEqual(links.last?.absoluteString, "https://idos.cz/en/")
    }

    func testNoteTextKeepsTheSlovakStateBorderAbbreviationAsPlainText() {
        let value = "[CZ/SK]: Čadca št.hr. · https://idos.cz · +420 221 111 122"
        let content = NoteText.linkedContent(value)
        let linkedRuns = content.runs.filter { $0.link != nil }

        XCTAssertEqual(String(content.characters), value)
        XCTAssertEqual(linkedRuns.map { String(content[$0.range].characters) }, ["https://idos.cz", "+420 221 111 122"])
    }

    /// macOS supplies the scheme when the visible address has none.
    private func isKODISWebLink(_ url: URL) -> Bool {
        ["http://www.KODIS.cz", "https://www.KODIS.cz"].contains(url.absoluteString)
    }

    func testNoteTextDoesNotInterpretTimetableDatesAsPhoneNumbers() {
        let value = "platí od 1.7.2026 do 26.7.2026 · jede 19.VII."
        let content = NoteText.linkedContent(value)

        XCTAssertEqual(String(content.characters), value)
        XCTAssertTrue(content.runs.compactMap { $0.link }.isEmpty)
    }

    func testEnglishCountryNamesFollowTheAppLanguage() {
        XCTAssertEqual(
            AppLanguagePreference.localizedCountryName(fromProviderName: "Romania", language: .czech),
            "Rumunsko"
        )
        XCTAssertEqual(
            AppLanguagePreference.localizedCountryName(fromProviderName: "Romania", language: .english),
            "Romania"
        )
        XCTAssertNil(
            AppLanguagePreference.localizedCountryName(fromProviderName: "okres Vsetín", language: .czech)
        )
    }

    private func serviceDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        StationTimetableServiceCalendar.serviceCalendar.date(from: DateComponents(
            timeZone: StationTimetableServiceCalendar.serviceCalendar.timeZone,
            year: year,
            month: month,
            day: day
        ))!
    }

    /// Creates compatibility IDOS values in the provider's civil zone, independently of the test Mac's zone.
    private func idosServiceDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        let calendar = StationTimetableServiceCalendar.serviceCalendar(
            timeZone: IDOSDataSource.serviceTimeZone
        )
        return calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day
        ))!
    }

    func testResultDetailToolbarAndFileMenuShareFourPrimaryActions() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))

        XCTAssertEqual(
            ResultDetailAction.allCases,
            [.sendByEmail, .addToCalendar, .printPDF, .share]
        )
        let keys = [
            "Send by Email",
            "Add to Calendar",
            "Print…",
            "Share Link",
        ]
        XCTAssertEqual(
            keys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            [
                "Poslat na e-mail",
                "Přidat do Kalendáře",
                "Vytisknout…",
                "Sdílet odkaz",
            ]
        )
        XCTAssertEqual(
            keys.map { english.localizedString(forKey: $0, value: nil, table: nil) },
            keys
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Compose in Mail", value: nil, table: nil),
            "Napsat v Mailu"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Compose in Mail", value: nil, table: nil),
            "Compose in Mail"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Share Text", value: nil, table: nil),
            "Sdílet text"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Share Text", value: nil, table: nil),
            "Share Text"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Open Link", value: nil, table: nil),
            "Otevřít odkaz"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Open Link", value: nil, table: nil),
            "Open Link"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Download ICS File", value: nil, table: nil),
            "Stáhnout soubor ICS"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Download ICS File", value: nil, table: nil),
            "Download ICS File"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Download PDF File", value: nil, table: nil),
            "Stáhnout soubor PDF"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Download PDF File", value: nil, table: nil),
            "Download PDF File"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Refresh connections", value: nil, table: nil),
            "Obnovit spojení"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Refresh connections", value: nil, table: nil),
            "Refresh connections"
        )
    }

    func testConnectionEmailPlaceholderUsesLocaleAppropriateExampleAddress() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))

        XCTAssertEqual(
            czech.localizedString(forKey: "name@example.com", value: nil, table: nil),
            "jmeno@priklad.cz"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "name@example.com", value: nil, table: nil),
            "name@example.com"
        )
    }

    func testConnectionEmailMessageCreditsKastanInLocalizedIDOSFooter() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let projectWebsite = ConnectionEmailMessage.projectWebsite.absoluteString
        let czechAttribution = String(
            format: czech.localizedString(forKey: "using the Kaštan app %@", value: nil, table: nil),
            projectWebsite
        )
        let englishAttribution = String(
            format: english.localizedString(forKey: "using the Kaštan app %@", value: nil, table: nil),
            projectWebsite
        )

        let czechMessage = ConnectionEmailMessage.creditingKastan(
            in: "Vyhledáno na webu https://idos.cz",
            attribution: czechAttribution
        )
        XCTAssertEqual(
            czechMessage,
            "Vyhledáno na webu https://idos.cz pomocí aplikace Kaštan \(projectWebsite)"
        )
        XCTAssertEqual(
            ConnectionEmailMessage.creditingKastan(
                in: "Searched on the website https://idos.cz",
                attribution: englishAttribution
            ),
            "Searched on the website https://idos.cz using the Kaštan app \(projectWebsite)"
        )
        XCTAssertEqual(
            ConnectionEmailMessage.creditingKastan(in: czechMessage, attribution: czechAttribution),
            czechMessage
        )
        XCTAssertEqual(
            ConnectionEmailMessage.creditingKastan(in: "Prepared by IDOS", attribution: englishAttribution),
            "Prepared by IDOS"
        )
    }

    func testConnectionInformationDisclosureKeepsCarrierAndPhoneLinks() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        XCTAssertEqual(czech.localizedString(forKey: "Connection information", value: nil, table: nil),
                       "Informace o spojení")
        let carrierURL = try XCTUnwrap(URL(string: "http://www.slezsko.transdev.cz"))
        let information = [
            TransitConnectionInformation(
                text: "Transdev Slezsko a.s.; Frýdek-Místek; +420 602 554 902",
                links: [.init(label: "Transdev Slezsko a.s.", url: carrierURL)]
            ),
            TransitConnectionInformation(text: "Změna nástupiště při přestupu."),
        ]
        let content = NoteText.linkedContent(information)
        XCTAssertEqual(String(content.characters), information.map(\.text).joined(separator: "\n"))
        let linkedRuns = content.runs.filter { $0.link != nil }
        XCTAssertEqual(linkedRuns.map { String(content[$0.range].characters) },
                       ["Transdev Slezsko a.s.", "+420 602 554 902"])
        XCTAssertEqual(linkedRuns.compactMap { $0.link?.absoluteString },
                       [carrierURL.absoluteString, "tel:+420602554902"])

        func height(isExpanded: Bool) -> CGFloat {
            let view = NSHostingView(rootView: ConnectionInformationSection(
                information: information,
                isExpanded: .constant(isExpanded)
            ).frame(width: ConnectionDetailView.minimumWindowWidth - 48))
            view.layoutSubtreeIfNeeded()
            return view.fittingSize.height
        }
        XCTAssertGreaterThan(height(isExpanded: true), height(isExpanded: false))
    }

    func testFareTariffsUseEnDashesWithAndWithoutTicketSymbols() {
        let tariff = "60 Kč, Tarif ODIS - jízdné REGION - papírové jízdenky (tar. vzd. 20 km)"
        XCTAssertEqual(
            FareTariffPresentation.text(tariff, showsSymbolsAsText: false),
            "60 Kč, Tarif ODIS – jízdné REGION – 🎫\u{00A0}papírové jízdenky (tar. vzd. 20 km)"
        )
        XCTAssertEqual(
            FareTariffPresentation.text(tariff, showsSymbolsAsText: true),
            "60 Kč, Tarif ODIS – jízdné REGION – papírové jízdenky (tar. vzd. 20 km)"
        )
        XCTAssertEqual(
            FareTariffPresentation.text("Frýdek-Místek\u{00A0}-\u{00A0}zóny 2-18-51 – e-jízdenka", showsSymbolsAsText: true),
            "Frýdek-Místek\u{00A0}–\u{00A0}zóny 2-18-51 – e-jízdenka"
        )
    }

    func testFareTariffsKeepTheirWordingAndMarkTicketAndPaymentPhrases() {
        let examples = [
            (
                "20 Kč, Tarif MHD Frýdek-Místek (hotovost nebo platební karta)",
                "20 Kč, Tarif MHD Frýdek-Místek (💵\u{00A0}hotovost nebo 💳\u{00A0}platební karta)"
            ),
            (
                "Nákup papírových jízdenek hotovostí, platební kartou nebo ODISkou",
                "Nákup 🎫\u{00A0}papírových jízdenek 💵\u{00A0}hotovostí, 💳\u{00A0}platební kartou nebo 🪪\u{00A0}ODISkou"
            ),
            (
                "Paper tickets (cash or credit card), mobile app, SMS ticket or transit card",
                "🎫\u{00A0}Paper tickets (💵\u{00A0}cash or 💳\u{00A0}credit card), 📱\u{00A0}mobile app, 💬\u{00A0}SMS ticket or 🪪\u{00A0}transit card"
            ),
            (
                "Elektronická jízdenka nebo SMS jízdenka",
                "📱\u{00A0}Elektronická jízdenka nebo 💬\u{00A0}SMS jízdenka"
            ),
            ("20 Kč, Tarif ODIS, bezhotovostní platba", "20 Kč, Tarif ODIS, bezhotovostní platba"),
            ("20 CZK, ODIS fare, cashless", "20 CZK, ODIS fare, cashless"),
        ]
        for (tariff, expected) in examples {
            XCTAssertEqual(FareTariffPresentation.text(tariff, showsSymbolsAsText: false), expected)
            XCTAssertEqual(FareTariffPresentation.text(tariff, showsSymbolsAsText: true), tariff)
        }
    }

    func testTrafficRestrictionSectionKeepsTheProviderLinkAtCompactWidth() throws {
        let url = try XCTUnwrap(URL(string: "https://www.cd.cz/jizdni-rad/omezeni-provozu/vyluka/25773/"))
        let label = "Sedlnice – Mošnov, Ostrava Airport"
        let restriction = TransitConnectionInformation(
            text: "Na trase spojení je toto plánované omezení provozu: \(label)",
            links: [.init(label: label, url: url)]
        )
        let content = NoteText.linkedContent([restriction])
        let link = try XCTUnwrap(content.runs.first { $0.link != nil })
        XCTAssertEqual(String(content[link.range].characters), label)
        XCTAssertEqual(link.link, url)

        let width = ConnectionDetailView.minimumWindowWidth - 48
        let view = NSHostingView(rootView: TrafficRestrictionsSection(
            restrictions: [restriction],
            showsSymbolsAsText: false
        ).frame(width: width))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.fittingSize.width, width, accuracy: 1)
        XCTAssertGreaterThan(view.fittingSize.height, 48)
    }

    func testTrafficRestrictionKeepsDistinctLinksWithTheSameLabel() throws {
        let labels = ["Dlouhá Třebová - Třebovice v Čechách", "Lipník n.Bečvou - Drahotuše", "Lipník n.Bečvou - Drahotuše"]
        let destinations = try [427467, 439603, 454109].map {
            try XCTUnwrap(URL(string: "https://mapy.spravazeleznic.cz/mu/\($0)"))
        }
        let restriction = TransitConnectionInformation(
            text: "Na trase spojení je toto plánované omezení provozu: \(labels.joined(separator: ", "))",
            links: zip(labels, destinations).map { .init(label: $0.0, url: $0.1) }
        )
        let content = NoteText.linkedContent([restriction])
        let linkedRuns = content.runs.filter { $0.link != nil }

        XCTAssertEqual(String(content.characters), restriction.text)
        XCTAssertEqual(linkedRuns.map { String(content[$0.range].characters) }, labels)
        XCTAssertEqual(linkedRuns.compactMap(\.link), destinations)

        let formatted = TrafficRestrictionsSection.formattedContent([restriction])
        let displayedLabels = [
            "Dlouhá Třebová – Třebovice v Čechách",
            "Lipník n.Bečvou – Drahotuše",
            "Lipník n.Bečvou – Drahotuše",
        ]
        let formattedLinks = formatted.runs.filter { $0.link != nil }
        XCTAssertEqual(String(formatted.characters).components(separatedBy: "\n"), [
            "Na trase spojení je toto plánované omezení provozu:",
        ] + displayedLabels.map { " • \($0)" })
        XCTAssertEqual(formattedLinks.map { String(formatted[$0.range].characters) }, displayedLabels)
        XCTAssertEqual(formattedLinks.compactMap(\.link), destinations)

        let stationPair = "Ostrava-Svinov - Studénka"
        let single = TrafficRestrictionsSection.formattedContent([
            TransitConnectionInformation(text: "Úsek: \(stationPair).", links: [.init(label: stationPair, url: destinations[0])]),
        ])
        XCTAssertEqual(String(single.characters), "Úsek:\n • Ostrava-Svinov – Studénka.")
        XCTAssertEqual(single.runs.compactMap(\.link), [destinations[0]])
    }

    func testConnectionFareDisclosureWrapsTariffsAtTheCompactDetailWidth() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        XCTAssertEqual(czech.localizedString(forKey: "Fare", value: nil, table: nil), "Jízdné")
        XCTAssertEqual(czech.localizedString(forKey: "Section", value: nil, table: nil), "Úsek")
        XCTAssertEqual(czech.localizedString(forKey: "Tariff", value: nil, table: nil), "Tarif")

        func height(tariff: String, isExpanded: Bool) -> CGFloat {
            let view = NSHostingView(rootView: ConnectionFareSection(
                fares: [
                    TransitConnectionFare(section: "Frýdek,Na Veselé > Frýdek,žel.st.", tariffs: [tariff]),
                    TransitConnectionFare(section: "Frýdek,žel.st. > Místek,Ostravská", tariffs: ["20 Kč"]),
                ],
                isExpanded: .constant(isExpanded)
            ).frame(width: ConnectionDetailView.minimumWindowWidth - 48))
            view.layoutSubtreeIfNeeded()
            return view.fittingSize.height
        }

        let longTariff = "20 Kč, Tarif MHD Frýdek-Místek pro jednotlivou jízdu (hotovost nebo platební karta)"
        let expandedHeight = height(tariff: longTariff, isExpanded: true)
        XCTAssertGreaterThan(expandedHeight, height(tariff: longTariff, isExpanded: false))
        XCTAssertGreaterThan(expandedHeight, height(tariff: "20 Kč", isExpanded: true))
    }

    func testConnectionDetailToolbarOffersEveryAvailableActionSeparately() {
        XCTAssertEqual(
            ResultDetailAction.allCases.map(\.systemImage),
            [
                "envelope",
                "calendar.badge.plus",
                "printer",
                "square.and.arrow.up",
            ]
        )
        XCTAssertEqual(
            ResultDetailAction.availableActions(canSendByEmail: true),
            ResultDetailAction.allCases
        )
        XCTAssertEqual(
            ResultDetailAction.availableActions(canSendByEmail: false),
            [.addToCalendar, .printPDF, .share]
        )
    }

    func testResultActionsFollowProviderExportCapabilities() {
        let descriptor = TransitDataSourceDescriptor(
            id: "calendar-only",
            displayName: "Calendar Transit",
            capabilities: [.connections, .connectionCalendarExport]
        )
        let connectionAvailability = ResultDetailActionAvailability.connection(descriptor)
        let serviceAvailability = ResultDetailActionAvailability.service(descriptor)

        XCTAssertEqual(
            connectionAvailability,
            ResultDetailActionAvailability(
                canSendByEmail: false,
                canAddToCalendar: true,
                canExportPDF: false
            )
        )
        XCTAssertEqual(
            ResultDetailAction.availableActions(
                canSendByEmail: connectionAvailability.canSendByEmail,
                canAddToCalendar: connectionAvailability.canAddToCalendar,
                canExportPDF: connectionAvailability.canExportPDF
            ),
            [.addToCalendar, .share]
        )
        XCTAssertFalse(connectionAvailability.canComposeConnectionEmailInMail)
        XCTAssertFalse(serviceAvailability.canAddToCalendar)
        XCTAssertFalse(serviceAvailability.canExportPDF)

        let emailWithOneAttachment = ResultDetailActionAvailability.connection(
            TransitDataSourceDescriptor(
                id: "email-pdf",
                displayName: "Email PDF Transit",
                capabilities: [.connectionEmail, .connectionPDFExport]
            )
        )
        XCTAssertTrue(emailWithOneAttachment.canComposeConnectionEmailInMail)
    }

    func testOptionChangesIDOSConnectionEmailToMailComposition() {
        XCTAssertEqual(ConnectionEmailAction.preferred(for: []), .sendViaIDOS)
        XCTAssertEqual(ConnectionEmailAction.preferred(for: [.command]), .sendViaIDOS)
        XCTAssertEqual(ConnectionEmailAction.preferred(for: [.option]), .composeInMail)
        XCTAssertEqual(
            ConnectionEmailAction.preferred(for: [.option, .shift]),
            .composeInMail
        )
        XCTAssertEqual(ConnectionEmailAction.sendViaIDOS.systemImage, "envelope")
        XCTAssertEqual(ConnectionEmailAction.composeInMail.systemImage, "envelope.open")
        XCTAssertEqual(
            ResultDetailAction.sendByEmail.systemImage(emailAction: .composeInMail),
            ConnectionEmailAction.composeInMail.systemImage
        )
    }

    func testEmailToolbarKeepsItsWidthWhenOptionChangesDestination() {
        let idos = NSHostingView(
            rootView: OptionAlternateButtonLabel(
                primaryAction: ConnectionEmailAction.sendViaIDOS,
                alternateAction: ConnectionEmailAction.composeInMail,
                presentedAction: .sendViaIDOS,
                reservesAlternateWidth: true
            ) { action in
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.iconOnly)
            }
        )
        let mail = NSHostingView(
            rootView: OptionAlternateButtonLabel(
                primaryAction: ConnectionEmailAction.sendViaIDOS,
                alternateAction: ConnectionEmailAction.composeInMail,
                presentedAction: .composeInMail,
                reservesAlternateWidth: true
            ) { action in
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.iconOnly)
            }
        )

        XCTAssertEqual(idos.fittingSize, mail.fittingSize)
    }

    func testOptionChangesLinkSharingToPortableText() {
        XCTAssertEqual(ResultSharingAction.preferred(for: []), .link)
        XCTAssertEqual(ResultSharingAction.preferred(for: [.command]), .link)
        XCTAssertEqual(ResultSharingAction.preferred(for: [.option]), .text)
        XCTAssertEqual(
            ResultSharingAction.preferred(for: [.option, .shift]),
            .text
        )
        XCTAssertEqual(ResultSharingAction.link.systemImage, "square.and.arrow.up")
        XCTAssertEqual(ResultSharingAction.text.systemImage, "doc.plaintext")
        XCTAssertEqual(
            ResultDetailAction.share.systemImage(sharingAction: .text),
            ResultSharingAction.text.systemImage
        )
        XCTAssertEqual(
            ResultSharingAction.primary(hasLink: true, hasText: true),
            .link
        )
        XCTAssertEqual(
            ResultSharingAction.primary(hasLink: false, hasText: true),
            .text
        )
        XCTAssertEqual(
            ResultSharingAction.primary(hasLink: false, hasText: false),
            .link
        )
    }

    func testLazyServiceSharingFollowsPermanentLinkCapability() {
        XCTAssertTrue(IDOSDataSource.descriptor.supports(.servicePermanentLinks))
        XCTAssertFalse(MockTransitDataSource.descriptor.supports(.servicePermanentLinks))
    }

    func testShareToolbarKeepsItsWidthWhenOptionChangesRepresentation() {
        let link = NSHostingView(
            rootView: OptionAlternateButtonLabel(
                primaryAction: ResultSharingAction.link,
                alternateAction: ResultSharingAction.text,
                presentedAction: .link,
                reservesAlternateWidth: true
            ) { action in
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.iconOnly)
            }
        )
        let text = NSHostingView(
            rootView: OptionAlternateButtonLabel(
                primaryAction: ResultSharingAction.link,
                alternateAction: ResultSharingAction.text,
                presentedAction: .text,
                reservesAlternateWidth: true
            ) { action in
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.iconOnly)
            }
        )

        XCTAssertEqual(link.fittingSize, text.fittingSize)
    }

    func testOptionChangesAddToCalendarToICSDownload() {
        XCTAssertTrue(OptionAlternateButtonPlacement.menu.usesNativeAlternateWhenAvailable)
        XCTAssertFalse(OptionAlternateButtonPlacement.toolbar.usesNativeAlternateWhenAvailable)
        XCTAssertFalse(OptionAlternateButtonPlacement.menu.reservesAlternateLabelWidth)
        XCTAssertTrue(OptionAlternateButtonPlacement.toolbar.reservesAlternateLabelWidth)
        XCTAssertEqual(CalendarExportAction.preferred(for: []), .addToCalendar)
        XCTAssertEqual(CalendarExportAction.preferred(for: [.command]), .addToCalendar)
        XCTAssertEqual(CalendarExportAction.preferred(for: [.option]), .download)
        XCTAssertEqual(
            CalendarExportAction.preferred(for: [.option, .shift]),
            .download
        )
        XCTAssertEqual(CalendarExportAction.addToCalendar.systemImage, "calendar.badge.plus")
        XCTAssertEqual(CalendarExportAction.download.systemImage, "arrow.down.to.line")
        XCTAssertEqual(
            ResultDetailAction.addToCalendar.systemImage(calendarExportAction: .download),
            CalendarExportAction.download.systemImage
        )
    }

    func testPositionHelpSelectsTheQuestionMarkOrPhoneForModifierFlags() {
        XCTAssertFalse(OptionAlternateButtonPlacement.popover.usesNativeAlternateWhenAvailable)
        XCTAssertTrue(OptionAlternateButtonPlacement.popover.reservesAlternateLabelWidth)
        XCTAssertEqual(AppHelpTopic.position.systemImage, "questionmark.circle")
        XCTAssertEqual(AppHelpTopic.sms.systemImage, "iphone")

        let button = OptionAlternateButton(
            placement: .popover,
            primaryAction: AppHelpTopic.position,
            alternateAction: .sms,
            title: { $0.title },
            perform: { _ in }
        ) { topic in
            Image(systemName: topic.systemImage)
        }
        XCTAssertEqual(button.preferredAction(for: []), .position)
        XCTAssertEqual(button.preferredAction(for: .option), .sms)
        XCTAssertEqual(button.preferredAction(for: [.option, .shift]), .sms)
    }

    func testCalendarToolbarKeepsItsWidthWhenOptionChangesAction() {
        let addToCalendar = NSHostingView(
            rootView: OptionAlternateButtonLabel(
                primaryAction: CalendarExportAction.addToCalendar,
                alternateAction: CalendarExportAction.download,
                presentedAction: .addToCalendar,
                reservesAlternateWidth: true
            ) { action in
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.iconOnly)
            }
        )
        let download = NSHostingView(
            rootView: OptionAlternateButtonLabel(
                primaryAction: CalendarExportAction.addToCalendar,
                alternateAction: CalendarExportAction.download,
                presentedAction: .download,
                reservesAlternateWidth: true
            ) { action in
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.iconOnly)
            }
        )

        XCTAssertEqual(addToCalendar.fittingSize, download.fittingSize)
    }

    func testOptionChangesPDFPrintingToDownload() {
        XCTAssertEqual(PDFExportAction.preferred(for: []), .print)
        XCTAssertEqual(PDFExportAction.preferred(for: [.command]), .print)
        XCTAssertEqual(PDFExportAction.preferred(for: [.option]), .download)
        XCTAssertEqual(PDFExportAction.print.systemImage, "printer")
        XCTAssertEqual(PDFExportAction.download.systemImage, "arrow.down.doc")
        XCTAssertEqual(
            ResultDetailAction.printPDF.systemImage(pdfExportAction: .download),
            PDFExportAction.download.systemImage
        )
    }

    func testPDFPrinterRejectsInvalidDataBeforeOpeningPrintDialog() {
        XCTAssertThrowsError(try SystemPDFPrinter().print(
            pdfData: Data("Not a PDF".utf8),
            suggestedFileName: "Connection.pdf"
        )) { error in
            XCTAssertEqual(error as? PDFPrintError, .invalidDocument)
        }
    }

    func testPDFToolbarKeepsItsWidthWhenOptionChangesAction() {
        let print = NSHostingView(
            rootView: OptionAlternateButtonLabel(
                primaryAction: PDFExportAction.print,
                alternateAction: PDFExportAction.download,
                presentedAction: .print,
                reservesAlternateWidth: true
            ) { action in
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.iconOnly)
            }
        )
        let download = NSHostingView(
            rootView: OptionAlternateButtonLabel(
                primaryAction: PDFExportAction.print,
                alternateAction: PDFExportAction.download,
                presentedAction: .download,
                reservesAlternateWidth: true
            ) { action in
                Label(action.title, systemImage: action.systemImage)
                    .labelStyle(.iconOnly)
            }
        )

        XCTAssertEqual(print.fittingSize, download.fittingSize)
    }

    func testConnectionActionMenuShowsTheCopyItemOnlyWhenOpenedWithOption() {
        let menu = NSMenu()
        let share = NSMenuItem(title: "Share", action: nil, keyEquivalent: "")
        let copy = NSMenuItem(title: AppLocalization.string("Copy detail reference"), action: nil, keyEquivalent: "")
        menu.addItem(share)
        menu.addItem(copy)

        let openings: [NSEvent.ModifierFlags] = [[], .option, [], [.option, .shift], .shift]
        for modifiers in openings {
            ApplicationMainMenu.configureConnectionDetailReference(in: menu, modifierFlags: modifiers)
            XCTAssertEqual(copy.isHidden, !modifiers.contains(.option))
            XCTAssertFalse(share.isHidden)
        }
    }

    func testResultContextMenusKeepConnectionAndServiceActionsDistinct() throws {
        XCTAssertEqual(
            ResultContextAction.availableActions(for: .connection),
            [
                .selectConnection,
                .separator,
                .detail(.sendByEmail),
                .detail(.addToCalendar),
                .detail(.printPDF),
                .detail(.share),
            ]
        )
        XCTAssertEqual(
            ResultContextAction.availableActions(
                for: .connection,
                availability: ResultDetailActionAvailability(
                    canSendByEmail: false,
                    canAddToCalendar: true,
                    canExportPDF: true
                )
            ),
            [
                .selectConnection,
                .separator,
                .detail(.addToCalendar),
                .detail(.printPDF),
                .detail(.share),
            ]
        )
        XCTAssertEqual(
            ResultContextAction.availableActions(for: .service),
            [
                .preview,
                .separator,
                .detail(.addToCalendar),
                .detail(.printPDF),
                .detail(.share),
            ]
        )

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let keys = [
            "Select Connection",
            "Deselect Connection",
            "Preview service",
            "Open station timetable",
            "Open station timetable in new tab",
            "Open station timetable in new window",
        ]
        XCTAssertEqual(
            keys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            [
                "Vybrat spojení",
                "Odebrat z výběru",
                "Náhled spoje",
                "Otevřít zastávkový JŘ",
                "Otevřít zastávkový JŘ v novém panelu",
                "Otevřít zastávkový JŘ v novém okně",
            ]
        )
        XCTAssertEqual(
            keys.map { english.localizedString(forKey: $0, value: nil, table: nil) },
            keys
        )
    }

    func testServiceContextMenuKeepsDetailActionsAvailableBeforeServiceLoads() async {
        let client = MockIDOSClient()
        let model = ServiceDetailViewModel(id: "service-context-menu", client: client)
        let menu = ServiceContextMenuContent(
            model: model,
            showPreview: {}
        )

        XCTAssertNil(model.service)
        XCTAssertFalse(menu.detailActionsAreDisabled)
        let requestCount = await client.serviceDetailRequestCount
        XCTAssertEqual(requestCount, 0)
    }

    func testBusResultShowsFullLineNumberOnlyWithItemDetails() async {
        let client = MockIDOSClient()
        let timetable = IDOSTimetable(slug: "odis", displayName: "ODIS")
        let service = TransitServiceDetail(
            id: "bus", timetable: timetable, name: "Bus 980 (863980 57)", transportMode: .bus, stops: []
        )
        await client.configureServiceDetail(service)
        let model = ServiceDetailViewModel(id: service.id, timetable: timetable, client: client, loadsRouteMetadata: false)

        await model.loadResultName("Bus 980", mode: .bus, showsItemDetails: false)
        await model.loadResultName("S6", mode: .train, showsItemDetails: true)
        await model.loadResultName(service.name, mode: .bus, showsItemDetails: true)
        let requestsBeforeBus = await client.serviceDetailRequestCount
        XCTAssertEqual(requestsBeforeBus, 0)
        XCTAssertEqual(model.resultName(service.name, mode: .bus, showsItemDetails: true), "Bus 980 (863980)")
        XCTAssertEqual(model.resultName("Bus 980", mode: .bus, showsItemDetails: true), "Bus 980")

        await model.loadResultName("Bus 980", mode: .bus, showsItemDetails: true)
        XCTAssertEqual(model.resultName("Bus 980", mode: .bus, showsItemDetails: true), "Bus 980 (863980)")
        XCTAssertEqual(model.resultName("Bus 980", mode: .bus, showsItemDetails: false), "Bus 980")
        XCTAssertEqual(model.resultName("S6", mode: .train, showsItemDetails: true), "S6")
        let sharedService = await model.loadedService()
        XCTAssertEqual(sharedService, service)
        let requestsAfterBus = await client.serviceDetailRequestCount
        XCTAssertEqual(requestsAfterBus, 1)
        XCTAssertNil(model.timetableValidity)
        XCTAssertNil(model.serviceDateLimits)

        XCTAssertEqual(
            ServiceWindowTitlePresentation.title(for: service, dateIsUnderTitle: false, showsItemDetails: true),
            "🚌 Bus 980 (863980)"
        )
    }

    func testBusResultKeepsShortNameWhenServiceDetailIsUnavailable() async {
        let client = MockIDOSClient()
        await client.configureServiceDetailFailure(detail: "Offline")
        let model = ServiceDetailViewModel(id: "bus", client: client, loadsRouteMetadata: false)

        await model.loadResultName("Bus 980", mode: .bus, showsItemDetails: true)

        XCTAssertEqual(model.resultName("Bus 980", mode: .bus, showsItemDetails: true), "Bus 980")
        XCTAssertFalse(model.isLoading)
    }

    func testDeferredServiceShareLinkLoadsAndLocalizesItsPermanentURL() async {
        let sourceURL = "https://idos.cz/en/vlaky/spojeni/prehled/?p=context-menu"
        let client = MockIDOSClient()
        await client.configureServiceShareURL(sourceURL)
        let model = ServiceDetailViewModel(id: "service-share", client: client)

        let url = await model.localizedPermanentLink()

        XCTAssertEqual(
            url,
            AppLanguagePreference.localizedIDOSURL(from: sourceURL)
        )
        let requestCount = await client.serviceDetailRequestCount
        XCTAssertEqual(requestCount, 1)
    }

    func testDeferredServiceTextSharingLoadsTheCompletePlainTextResult() async {
        let client = MockIDOSClient()
        let model = ServiceDetailViewModel(id: "service-text-share", client: client)

        let text = await model.localizedShareText()

        XCTAssertEqual(text, model.service.map(CLIPlainTextPresentation().service))
        XCTAssertFalse(text?.isEmpty ?? true)
        let requestCount = await client.serviceDetailRequestCount
        XCTAssertEqual(requestCount, 1)
    }

    func testSharingPickerKeepsSystemServicesAndAddsOpeningTheProviderLink() throws {
        let url = try XCTUnwrap(URL(string: "https://idos.cz/en/vlaky/spojeni/prehled/?p=share"))
        var openedURL: URL?
        let presenter = ResultSharingServicePickerPresenter { openedURL = $0 }
        let nativeService = NSSharingService(
            title: "Native service",
            image: NSImage(size: NSSize(width: 18, height: 18)),
            alternateImage: nil,
            handler: {}
        )
        let picker = NSSharingServicePicker(items: [url])

        let services = presenter.sharingServicePicker(
            picker,
            sharingServicesForItems: [url],
            proposedSharingServices: [nativeService]
        )

        XCTAssertEqual(services.count, 2)
        XCTAssertIdentical(services.first, nativeService)
        let openService = try XCTUnwrap(services.last)
        XCTAssertEqual(openService.title, AppLocalization.string("Open Link"))
        XCTAssertEqual(openService.menuItemTitle, AppLocalization.string("Open Link"))

        openService.perform(withItems: [url])

        XCTAssertEqual(openedURL, url)
    }

    func testSharingPickerWaitsUntilItsTriggeringMenuActionReturns() async throws {
        let url = try XCTUnwrap(URL(string: "https://idos.cz/en/vlaky/spojeni/prehled/?p=share"))
        let sourceView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let sourceWindow = NSWindow(
            contentRect: sourceView.frame,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        sourceWindow.contentView = sourceView
        var triggeringActionReturned = false
        var presentationFollowedAction: Bool?
        let pickerPresented = expectation(description: "Sharing picker presentation was deferred")
        let presenter = ResultSharingServicePickerPresenter(
            activeSourceView: { sourceView },
            presentPicker: { _, _, presentedView in
                XCTAssertIdentical(presentedView, sourceView)
                presentationFollowedAction = triggeringActionReturned
                pickerPresented.fulfill()
            }
        )

        presenter.show(link: url)

        XCTAssertNil(presentationFollowedAction)
        triggeringActionReturned = true
        await fulfillment(of: [pickerPresented])
        XCTAssertEqual(presentationFollowedAction, true)
    }

    func testTextSharingKeepsSystemServicesWithoutOfferingLinkOpening() {
        let presenter = ResultSharingServicePickerPresenter()
        let nativeService = NSSharingService(
            title: "Native service",
            image: NSImage(size: NSSize(width: 18, height: 18)),
            alternateImage: nil,
            handler: {}
        )
        let picker = NSSharingServicePicker(items: ["Portable result"])

        let services = presenter.sharingServicePicker(
            picker,
            sharingServicesForItems: ["Portable result"],
            proposedSharingServices: [nativeService]
        )

        XCTAssertEqual(services.count, 1)
        XCTAssertIdentical(services.first, nativeService)
    }

    func testResultDetailCommandsFollowTheFocusedWindowState() {
        let ready = ResultDetailCommandContext(
            hasLoadedResult: true,
            isPerformingAction: false,
            permanentLink: URL(string: "https://idos.cz/"),
            shareText: "Portable result",
            performEmailAction: { _ in },
            performCalendarAction: { _ in },
            performPDFAction: { _ in }
        )
        let loading = ResultDetailCommandContext(
            hasLoadedResult: false,
            isPerformingAction: false,
            permanentLink: nil,
            shareText: nil,
            performCalendarAction: { _ in },
            performPDFAction: { _ in }
        )
        let exporting = ResultDetailCommandContext(
            hasLoadedResult: true,
            isPerformingAction: true,
            permanentLink: URL(string: "https://idos.cz/"),
            shareText: "Portable result",
            performCalendarAction: { _ in },
            performPDFAction: { _ in }
        )
        let textOnly = ResultDetailCommandContext(
            hasLoadedResult: true,
            isPerformingAction: false,
            permanentLink: nil,
            shareText: "Portable result",
            performCalendarAction: { _ in },
            performPDFAction: { _ in }
        )
        let unsupportedExports = ResultDetailCommandContext(
            hasLoadedResult: true,
            isPerformingAction: false,
            permanentLink: URL(string: "https://example.com/connection"),
            shareText: "Portable result",
            availability: ResultDetailActionAvailability(
                canSendByEmail: false,
                canAddToCalendar: false,
                canExportPDF: false
            ),
            performEmailAction: { _ in },
            performCalendarAction: { _ in },
            performPDFAction: { _ in }
        )

        XCTAssertTrue(ResultDetailAction.allCases.allSatisfy(ready.isEnabled))
        XCTAssertTrue(ResultDetailAction.allCases.allSatisfy { !loading.isEnabled($0) })
        XCTAssertTrue(ResultDetailAction.allCases.allSatisfy { !exporting.isEnabled($0) })
        XCTAssertTrue(textOnly.isEnabled(.share))
        XCTAssertFalse(textOnly.isEnabled(.sendByEmail))
        XCTAssertFalse(unsupportedExports.isEnabled(.sendByEmail))
        XCTAssertFalse(unsupportedExports.isEnabled(.addToCalendar))
        XCTAssertFalse(unsupportedExports.isEnabled(.printPDF))
        XCTAssertTrue(unsupportedExports.isEnabled(.share))
    }

    func testConnectionSharedTextMatchesTheLocalizedPlainCLIShape() throws {
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let connection = IDOSConnection(
            id: "connection-1",
            departureTime: "12:00",
            departureStation: "Praha hl.n.",
            arrivalTime: "14:30",
            arrivalStation: "Brno hl.n.",
            duration: "2 h 30 min",
            legs: [
                IDOSConnectionLeg(
                    name: "R 879 Svitava",
                    transportMode: .train,
                    departureTime: "12:00",
                    fromStation: "Praha hl.n.",
                    arrivalTime: "14:30",
                    toStation: "Brno hl.n."
                ),
            ]
        )
        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")

        let englishText = CLIPlainTextPresentation(bundle: english).connection(
            connection,
            timetable: timetable
        )
        let czechText = CLIPlainTextPresentation(bundle: czech).connection(
            connection,
            timetable: timetable
        )

        XCTAssertEqual(
            englishText,
            """
            🧭 Connections Praha hl.n. → Brno hl.n. (Trains):
            1. ➡️  Direct · ⚡ Shortest — 🕒 12:00 Praha hl.n. → 14:30 Brno hl.n. (2 h 30 min)
               🚆 R 879 Svitava Praha hl.n. 12:00 → 14:30 Brno hl.n.
            """
        )
        XCTAssertTrue(czechText.hasPrefix("🧭 Spojení Praha hl.n. → Brno hl.n. (Vlaky):"))
        XCTAssertTrue(czechText.contains("➡️  Přímý · ⚡ Nejrychlejší"))
        XCTAssertFalse(englishText.contains("\u{001B}"))
        XCTAssertFalse(englishText.contains(connection.id))
    }

    func testConnectionSharedTextPreservesAnotherProvidersTimetableName() throws {
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let timetable = TransitTimetable(
            dataSourceID: "municipal",
            identifier: "vlaky",
            displayName: "City Network"
        )
        let connection = TransitConnection(
            dataSourceID: "municipal",
            timetableIdentifier: "vlaky",
            id: "connection-1",
            departureTime: "12:00",
            departureStation: "Market",
            arrivalTime: "12:10",
            arrivalStation: "Museum",
            duration: "10 min",
            legs: []
        )

        let text = CLIPlainTextPresentation(bundle: english).connection(
            connection,
            timetable: timetable
        )

        XCTAssertTrue(text.contains("(City Network)"))
        XCTAssertFalse(text.contains("(Trains)"))
    }

    func testBatchConnectionTextIncludesTheSchedulesAndSharesAvailableLinks() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let presentation = CLIPlainTextPresentation(bundle: czech)
        let first = TransitConnection(
            id: "first",
            departureDate: TransitDate(year: 2026, month: 11, day: 27),
            departureTime: "23:42",
            departureStation: "Praha",
            arrivalTime: "00:54",
            arrivalStation: "Pardubice",
            duration: "1 h 12 min",
            legs: [TransitConnectionLeg(
                name: "R 879",
                transportMode: .train,
                departureTime: "23:42",
                fromStation: "Praha",
                arrivalTime: "00:54",
                toStation: "Pardubice"
            )],
            shareURL: "https://example.com/first"
        )
        let second = TransitConnection(
            id: "second",
            departureDate: TransitDate(year: 2026, month: 11, day: 28),
            departureTime: "00:12",
            departureStation: "Praha",
            arrivalTime: "01:45",
            arrivalStation: "Pardubice",
            duration: "1 h 33 min",
            legs: []
        )

        let selected = ConnectionBatch(connections: [first, second], isSelection: true)
        let printed = presentation.connections(selected, includesLinks: false)
        XCTAssertEqual(printed, """
            Vybraná spojení

            1. pátek 27. listopadu 2026 · 🕒 23:42 Praha → 00:54 Pardubice (1 h 12 min)
               🚆 R 879 Praha 23:42 → 00:54 Pardubice

            2. sobota 28. listopadu 2026 · 🕒 00:12 Praha → 01:45 Pardubice (1 h 33 min)
            """)
        let shared = presentation.connections(selected, includesLinks: true)
        XCTAssertTrue(shared.contains("\n   https://example.com/first\n\n2. "))
        XCTAssertEqual(shared.replacingOccurrences(of: "\n   https://example.com/first", with: ""), printed)
        let all = ConnectionBatch(connections: [first, second], isSelection: false)
        XCTAssertEqual(
            presentation.connections(all, includesLinks: true),
            shared.replacingOccurrences(of: "Vybraná spojení", with: "Všechna spojení")
        )
        XCTAssertEqual(
            presentation.connections(ConnectionBatch(connections: [], isSelection: false), includesLinks: true),
            ""
        )
        XCTAssertEqual(czech.localizedString(forKey: "Share All", value: nil, table: nil), "Sdílet vše")
        XCTAssertEqual(czech.localizedString(forKey: "Print All…", value: nil, table: nil), "Vytisknout vše…")
    }

    func testConnectionBatchActionLabelsUseLocalizedPluralForms() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let connection = connection(id: "selection-label")
        for (count, czechSelection, englishSelection) in [
            (1, "1 vybrané spojení", "1 selected connection"),
            (2, "2 vybraná spojení", "2 selected connections"),
            (4, "4 vybraná spojení", "4 selected connections"),
            (5, "5 vybraných spojení", "5 selected connections"),
            (21, "21 vybraných spojení", "21 selected connections"),
        ] {
            let batch = ConnectionBatch(connections: Array(repeating: connection, count: count), isSelection: true)
            XCTAssertEqual(
                ConnectionBatchAction.allCases.map { $0.localizedTitle(for: batch, bundle: czech) },
                ["Sdílet \(czechSelection)", "Vytisknout \(czechSelection)…", "Stáhnout \(czechSelection) jako PDF…"]
            )
            XCTAssertEqual(
                ConnectionBatchAction.allCases.map { $0.localizedTitle(for: batch, bundle: english) },
                ["Share \(englishSelection)", "Print \(englishSelection)…", "Download \(englishSelection) as PDF…"]
            )
        }
    }

    func testPrintingAndDownloadingLongConnectionSelectionPaginateTheSameItinerary() throws {
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: destination) }

        let lines = (1...160).map { "\($0). Praha 23:42 → Pardubice 00:54" }
        let text = lines.joined(separator: "\n")
        let title = "Selected Connections"
        let operation = ResultPrinting.operation(for: text, title: title)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.printInfo.jobDisposition = .save
        operation.printInfo.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = destination
        XCTAssertTrue(operation.run())

        let document = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertGreaterThan(document.pageCount, 1)
        let printed = try XCTUnwrap(document.string)
        for line in lines {
            XCTAssertTrue(printed.contains(line), "Missing printed line \(line)")
        }
        let downloadData = try ResultPrinting.pdfData(for: text, title: title)
        let download = try XCTUnwrap(PDFDocument(data: downloadData))
        XCTAssertEqual(download.pageCount, document.pageCount)
        XCTAssertEqual(download.string, printed)
    }

    func testConnectionHTMLForMailEscapesIDOSAndIntroductoryContent() throws {
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let connection = IDOSConnection(
            id: "connection-unsafe",
            departureTime: "12:00",
            departureStation: "Praha <script>alert(1)</script>",
            arrivalTime: "14:30",
            arrivalStation: "Brno & okolí",
            duration: "2 h 30 min",
            legs: [
                IDOSConnectionLeg(
                    name: "R <script>alert(2)</script>",
                    color: "red; background: url(unsafe)",
                    transportMode: .train,
                    departureTime: "12:00",
                    fromStation: "Praha <hl.n.>",
                    arrivalTime: "14:30",
                    toStation: "Brno & okolí"
                ),
            ]
        )

        let html = CLIPlainTextPresentation(bundle: english).connectionHTML(
            connection,
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            introductoryText: "Prepared <strong>by IDOS</strong> & Kaštan"
        )

        XCTAssertTrue(html.hasPrefix("<!doctype html>"))
        XCTAssertTrue(html.contains("Prepared &lt;strong&gt;by IDOS&lt;/strong&gt; &amp; Kaštan"))
        XCTAssertTrue(html.contains("Praha &lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertTrue(html.contains("Brno &amp; okolí"))
        XCTAssertTrue(html.contains("R &lt;script&gt;alert(2)&lt;/script&gt;"))
        XCTAssertTrue(html.contains("<table class=\"route-summary\">"))
        XCTAssertTrue(
            html.contains(
                "<th scope=\"row\">From</th><td>Praha &lt;script&gt;alert(1)&lt;/script&gt;</td>"
            )
        )
        XCTAssertFalse(html.contains("<dl>"))
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertFalse(html.contains("background: url(unsafe)"))
    }

    func testServiceSharedTextIncludesTheCompleteCLIStyleRoute() throws {
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let service = IDOSServiceDetail(
            id: "vlaky:service-1",
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            name: "R 879 Svitava",
            transportMode: .train,
            date: "24.7.2026",
            stops: [
                IDOSServiceStop(
                    name: "Praha hl.n.",
                    departureTime: "12:00",
                    tariffZone: "P",
                    platform: "4",
                    track: "2",
                    distance: "0 km",
                    notes: ["wheelchair accessible station"]
                ),
                IDOSServiceStop(
                    name: "Brno hl.n.",
                    arrivalTime: "14:30",
                    platformTrack: "3/1",
                    distance: "255 km",
                    notes: ["request stop"]
                ),
            ],
            information: ["České dráhy, a.s."]
        )

        let text = CLIPlainTextPresentation(bundle: english).service(service)

        XCTAssertEqual(
            text,
            """
            🚆 R 879 Svitava · Service (Trains)
               🆔 Service ID: vlaky:service-1
               📅 Date: Friday, July 24, 2026
            🛤️ Route:
            1. 📍 Praha hl.n. — Departure 12:00 · tariff zone P · platform 4 track 2 · 0 km
                  ♿ wheelchair accessible station
            2. 📍 Brno hl.n. — Arrival 14:30 · platform 3 track 1 · 255 km
                  🔔 request stop

            ℹ️ Information:
               🏢 České dráhy, a.s.
            """
        )
        XCTAssertFalse(text.contains("\u{001B}"))
    }

    func testDetailLayoutStacksControlsAtCompactWidths() {
        let layout = DetailLayout(availableWidth: 510)

        XCTAssertEqual(layout.containerWidth, 510)
        XCTAssertEqual(layout.horizontalPadding, 16)
        XCTAssertTrue(layout.usesStackedSearchControls)
    }

    func testDetailLayoutKeepsCompactPaddingThroughNarrowMainWindowWidths() {
        XCTAssertEqual(DetailLayout(availableWidth: 625).horizontalPadding, 16)
        XCTAssertEqual(DetailLayout(availableWidth: 649).horizontalPadding, 16)
        XCTAssertEqual(DetailLayout(availableWidth: 650).horizontalPadding, 24)
    }

    func testStationTimetableResultLayoutSplitsWideResultsInHalf() {
        let layout = StationTimetableResultLayout(availableWidth: 1_218)

        XCTAssertFalse(layout.usesSectionPicker)
        XCTAssertEqual(layout.columnWidth, 600)
        XCTAssertEqual(
            (2 * layout.columnWidth) + StationTimetableResultLayout.columnSpacing,
            layout.availableWidth
        )
    }

    func testStationTimetableResultLayoutUsesPickerBelowReadableColumnWidth() {
        let minimumTwoColumnWidth =
            (2 * StationTimetableResultLayout.minimumColumnWidth) +
            StationTimetableResultLayout.columnSpacing
        let fittedLayout = StationTimetableResultLayout(availableWidth: minimumTwoColumnWidth)
        let compactLayout = StationTimetableResultLayout(
            availableWidth: minimumTwoColumnWidth - 1
        )

        XCTAssertFalse(fittedLayout.usesSectionPicker)
        XCTAssertTrue(compactLayout.usesSectionPicker)
    }

    func testStationTimetableResultSectionPickerSelectsLocalizedContent() throws {
        var selection = StationTimetableResultSection.stops
        let picker = StationTimetableResultSectionPicker(selection: Binding(
            get: { selection },
            set: { selection = $0 }
        ))
        let hostingView = NSHostingView(rootView: picker)
        hostingView.frame = NSRect(x: 0, y: 0, width: 280, height: 40)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let control = try XCTUnwrap(
            hostingView.allDescendantViews.compactMap { $0 as? NSSegmentedControl }.first
        )
        XCTAssertEqual(control.segmentCount, 2)
        XCTAssertEqual(control.label(forSegment: 0), AppLocalization.string("Stops"))
        XCTAssertEqual(control.label(forSegment: 1), AppLocalization.string("Timetable"))
        XCTAssertEqual(selection, .stops)

        control.selectedSegment = 1
        control.sendAction(control.action, to: control.target)

        XCTAssertEqual(selection, .timetable)
    }

    func testSharedSearchActionUsesStationTimetableWidth() {
        XCTAssertEqual(SearchActionButton.contentWidth, 140)
    }

    func testMainWindowDefaultsToNarrowestUsableLocalizedSearchWorkspaceWidth() {
        let layout = DetailLayout(availableWidth: KastanApp.minimumMainWindowWidth)

        XCTAssertEqual(
            KastanApp.minimumMainWindowWidth,
            DetailLayout.minimumAvailableWidth(
                fittingContentWidth: JourneySearchHeaderLayout.minimumContentWidth
            )
        )
        XCTAssertEqual(KastanApp.defaultMainWindowWidth, KastanApp.minimumMainWindowWidth)
        XCTAssertEqual(layout.contentWidth, JourneySearchHeaderLayout.minimumContentWidth)
        XCTAssertGreaterThanOrEqual(
            layout.contentWidth,
            JourneyOptionRowLayout.minimumContentWidth
        )
        XCTAssertEqual(JourneyOptionRowLayout.fieldSpacing, 4)
        XCTAssertGreaterThan(
            JourneyOptionRowLayout.actionSpacing,
            JourneyOptionRowLayout.fieldSpacing
        )
        XCTAssertEqual(SearchTimetablePicker.favoriteSpacing(usesCompactLayout: true), 0)
        XCTAssertEqual(SearchTimetablePicker.favoriteSpacing(usesCompactLayout: false), 8)
        XCTAssertEqual(SearchTimetablePicker.pickerWidth, 236)
        XCTAssertEqual(SearchTimetablePicker.favoriteButtonWidth, 24)
        XCTAssertEqual(
            JourneySearchHeaderLayout.minimumContentWidth,
            SearchTimetablePicker.contentWidth(usesCompactLayout: true) +
                JourneySearchHeaderLayout.compactSpacing + SearchDatePickerLayout.buttonWidth
        )
        let endpointFieldWidth = ConnectionEndpointLayout.fieldWidth(contentWidth: layout.contentWidth)
        XCTAssertEqual(
            (2 * endpointFieldWidth) + ConnectionEndpointLayout.swapButtonWidth +
                (2 * ConnectionEndpointLayout.spacing),
            layout.contentWidth
        )
    }

    func testTransportModeRowCompressesOnlyItsFinalPicker() throws {
        let fullTransportWidth = StableWidthPopUpButton.catalogWidth(
            for: TransitConnectionTransportMode.localizedCatalogTitles
        )
        let contentWidth = JourneySearchHeaderLayout.minimumContentWidth
        let operationPicker = Picker(selection: .constant(TransitConnectionTransportModeFilterOperation.only)) {
            ForEach(TransitConnectionTransportModeFilterOperation.allCases, id: \.self) { operation in
                Text(verbatim: operation.localizedTitle).tag(operation)
            }
        } label: {
            Text(verbatim: JourneyOptionKind.transportMode.localizedTitle)
        }
        .labelsHidden()
        .fixedSize()

        let row = HStack(spacing: JourneyOptionRowLayout.actionSpacing) {
            HStack(spacing: JourneyOptionRowLayout.fieldSpacing) {
                JourneyOptionKindPicker(
                    selection: .constant(.transportMode),
                    availableKinds: JourneyOptionKind.allCases
                )
                .fixedSize(horizontal: true, vertical: false)
                .background(SearchSupplementLayoutProbe(name: "journey-option-kind"))

                HStack(spacing: JourneyOptionRowLayout.fieldSpacing) {
                    operationPicker
                        .background(SearchSupplementLayoutProbe(name: "transport-operation"))

                    JourneyTransportModePicker(
                        selection: .constant(.highestQualityTrain),
                        availableModes: TransitConnectionTransportMode.allCases
                    )
                    .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
                    .background(SearchSupplementLayoutProbe(name: "transport-mode"))
                    .layoutPriority(-1)
                }
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            Button {} label: {
                Label("Remove journey option", systemImage: "minus")
                    .labelStyle(.iconOnly)
                    .frame(width: JourneyOptionRowLayout.actionIconWidth, height: 14)
            }
            .buttonStyle(.bordered)
            .fixedSize()
            .background(SearchSupplementLayoutProbe(name: "remove-action"))

            Button {} label: {
                Label("Add journey option", systemImage: "plus")
                    .labelStyle(.iconOnly)
                    .frame(width: JourneyOptionRowLayout.actionIconWidth, height: 14)
            }
            .buttonStyle(.bordered)
            .fixedSize()
            .background(SearchSupplementLayoutProbe(name: "add-action"))
        }
        .frame(width: contentWidth, height: 28, alignment: .leading)
        let hostingView = NSHostingView(rootView: VStack(alignment: .leading, spacing: 0) {
            row
            operationPicker
                .background(SearchSupplementLayoutProbe(name: "full-transport-operation"))
                .frame(width: contentWidth, height: 28, alignment: .leading)
        })
        hostingView.frame = NSRect(x: 0, y: 0, width: contentWidth, height: 56)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let visibleControls = hostingView.allDescendantViews
            .compactMap { $0 as? NSControl }
            .filter { !$0.isHidden && $0.alphaValue > 0 && !$0.visibleRect.isEmpty }
        let popupButtons = visibleControls.compactMap { $0 as? NSPopUpButton }
        let probes = hostingView.allDescendantViews
            .compactMap { $0 as? SearchSupplementLayoutProbeView }
        func frame(of name: String) throws -> NSRect {
            let probe = try XCTUnwrap(probes.first { $0.name == name }, "Missing bounds for \(name)")
            return hostingView.convert(probe.bounds, from: probe)
        }
        let actionProbes = try ["remove-action", "add-action"].map { name in
            try XCTUnwrap(probes.first { $0.name == name })
        }
        let operationFrame = try frame(of: "transport-operation")
        let fullOperationWidth = try frame(of: "full-transport-operation").width
        let kindPopup = try XCTUnwrap(popupButtons.first {
            $0.accessibilityLabel() == AppLocalization.string("Journey option")
        })
        let transportPopup = try XCTUnwrap(popupButtons.first {
            $0.toolTip == TransitConnectionTransportMode.highestQualityTrain.localizedTitle
        })

        XCTAssertGreaterThan(fullOperationWidth, 0)
        XCTAssertEqual(operationFrame.width, fullOperationWidth, accuracy: 1)
        XCTAssertGreaterThanOrEqual(
            operationFrame.minX,
            try frame(of: "journey-option-kind").maxX
        )
        XCTAssertLessThanOrEqual(
            operationFrame.maxX,
            try frame(of: "transport-mode").minX
        )
        for control in visibleControls {
            let frame = hostingView.convert(control.bounds, from: control)
            XCTAssertGreaterThanOrEqual(frame.minX, -1)
            XCTAssertLessThanOrEqual(frame.maxX, contentWidth + 1)
        }
        XCTAssertLessThan(transportPopup.frame.width, transportPopup.intrinsicContentSize.width)
        XCTAssertLessThan(transportPopup.frame.width, fullTransportWidth)
        XCTAssertGreaterThanOrEqual(
            transportPopup.frame.width,
            JourneyOptionRowLayout.minimumFlexibleValueWidth
        )
        XCTAssertEqual(transportPopup.cell?.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(
            transportPopup.accessibilityValue() as? String,
            TransitConnectionTransportMode.highestQualityTrain.localizedTitle
        )
        XCTAssertGreaterThanOrEqual(kindPopup.frame.width, kindPopup.intrinsicContentSize.width - 0.5)
        for actionProbe in actionProbes {
            let frame = hostingView.convert(actionProbe.bounds, from: actionProbe)
            XCTAssertEqual(
                frame.width,
                JourneyOptionRowLayout.actionButtonWidth,
                accuracy: 0.5
            )
        }
        let addAction = try XCTUnwrap(actionProbes.last)
        let addActionFrame = hostingView.convert(addAction.bounds, from: addAction)
        XCTAssertEqual(addActionFrame.maxX, contentWidth, accuracy: 0.5)
    }

    func testJourneyValuePickerTruncatesItsTitleWithoutLosingItsValue() throws {
        var selection = true
        let selectedTitle = "A deliberately long selected journey option"
        let picker = TruncatingJourneyValuePicker(
            selection: Binding(
                get: { selection },
                set: { selection = $0 }
            ),
            choices: [(true, selectedTitle), (false, "Short")],
            accessibilityLabel: "Journey value"
        )
        .frame(width: JourneyOptionRowLayout.minimumFlexibleValueWidth, height: 28)
        let hostingView = NSHostingView(rootView: picker)
        hostingView.frame = NSRect(
            x: 0,
            y: 0,
            width: JourneyOptionRowLayout.minimumFlexibleValueWidth,
            height: 28
        )
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let popup = try XCTUnwrap(
            hostingView.allDescendantViews.compactMap { $0 as? NSPopUpButton }.first
        )

        XCTAssertEqual(
            popup.frame.width,
            JourneyOptionRowLayout.minimumFlexibleValueWidth,
            accuracy: 0.5
        )
        XCTAssertLessThan(popup.frame.width, popup.intrinsicContentSize.width)
        XCTAssertEqual(popup.cell?.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(popup.toolTip, selectedTitle)
        XCTAssertEqual(popup.accessibilityValue() as? String, selectedTitle)

        popup.selectItem(at: 1)
        popup.sendAction(popup.action, to: popup.target)

        XCTAssertFalse(selection)
    }

    func testJourneyValuePickerSizesFromSelectedValueInsteadOfLongestMenuChoice() throws {
        var selection = 60
        let selectedTitle = "1 hodina"
        let longestMenuTitle = "Mimořádně dlouhá jiná položka nabídky"
        let picker = TruncatingJourneyValuePicker(
            selection: Binding(
                get: { selection },
                set: { selection = $0 }
            ),
            choices: [(0, longestMenuTitle), (60, selectedTitle)],
            accessibilityLabel: "Nejdelší"
        )
        .fixedSize()
        let hostingView = NSHostingView(rootView: picker)
        hostingView.frame = NSRect(x: 0, y: 0, width: 400, height: 28)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let popup = try XCTUnwrap(
            hostingView.allDescendantViews.compactMap { $0 as? NSPopUpButton }.first
        )
        let selectedWidth = StableWidthPopUpButton.catalogWidth(for: [selectedTitle])
        let completeCatalogWidth = StableWidthPopUpButton.catalogWidth(
            for: [longestMenuTitle, selectedTitle]
        )

        XCTAssertEqual(
            popup.intrinsicContentSize.width,
            max(selectedWidth, JourneyOptionRowLayout.minimumFlexibleValueWidth),
            accuracy: 0.5
        )
        XCTAssertLessThan(popup.intrinsicContentSize.width, completeCatalogWidth)
        XCTAssertEqual(popup.itemTitles, [longestMenuTitle, selectedTitle])
        XCTAssertEqual(popup.titleOfSelectedItem, selectedTitle)
    }

    func testShortWalkingSubchoiceRendersTheIntendedFieldSpacingAtTheMinimumWindowWidth() throws {
        let conditionWidth = StableWidthPopUpButton.catalogWidth(
            for: JourneyOptionKind.localizedCatalogTitles
        )
        let editorWidth = JourneySearchHeaderLayout.minimumContentWidth - conditionWidth -
            (2 * JourneyOptionRowLayout.actionButtonWidth) -
            JourneyOptionRowLayout.fieldSpacing -
            (3 * JourneyOptionRowLayout.actionSpacing)
        let subchoiceTitle = "Pěší"
        let durationTitle = "i na začátku/konci"
        let editor = HStack(spacing: JourneyOptionRowLayout.fieldSpacing) {
            TruncatingJourneyValuePicker(
                selection: .constant(0),
                choices: [
                    (0, subchoiceTitle),
                    (1, "Mimořádně dlouhá jiná podvolba"),
                ],
                accessibilityLabel: "Přesuny"
            )
            .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)

            TruncatingJourneyValuePicker(
                selection: .constant(60),
                choices: [
                    (0, "jen při přestupu"),
                    (60, durationTitle),
                ],
                accessibilityLabel: subchoiceTitle
            )
            .frame(minWidth: JourneyOptionRowLayout.minimumFlexibleValueWidth)
            .layoutPriority(-1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: editorWidth, height: 28, alignment: .leading)
        let hostingView = NSHostingView(rootView: editor)
        hostingView.frame = NSRect(x: 0, y: 0, width: editorWidth, height: 28)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let popups = hostingView.allDescendantViews.compactMap { $0 as? NSPopUpButton }
        let subchoicePopup = try XCTUnwrap(popups.first { $0.toolTip == subchoiceTitle })
        let durationPopup = try XCTUnwrap(popups.first { $0.toolTip == durationTitle })
        let subchoiceFrame = hostingView.convert(subchoicePopup.bounds, from: subchoicePopup)
        let durationFrame = hostingView.convert(durationPopup.bounds, from: durationPopup)

        XCTAssertGreaterThanOrEqual(
            subchoicePopup.frame.width,
            JourneyOptionRowLayout.minimumFlexibleValueWidth - 0.5
        )
        XCTAssertGreaterThanOrEqual(
            durationPopup.frame.width,
            JourneyOptionRowLayout.minimumFlexibleValueWidth - 0.5
        )
        XCTAssertEqual(
            durationFrame.minX - subchoiceFrame.maxX,
            JourneyOptionRowLayout.fieldSpacing,
            accuracy: 0.5
        )
        XCTAssertEqual(subchoicePopup.titleOfSelectedItem, subchoiceTitle)
        XCTAssertEqual(durationPopup.titleOfSelectedItem, durationTitle)
    }

    func testCompactConnectionFormKeepsNativeControlsInsideWindow() {
        let width = KastanApp.minimumMainWindowWidth
        func assertControlsStayInsideWindow(
            model: ConnectionsViewModel,
            client: MockIDOSClient,
            context: String
        ) {
            let hostingView = NSHostingView(
                rootView: ConnectionsView(
                    model: model,
                    client: client,
                    showsConnectionBadges: false,
                    showsItemDetails: false,
                    showsServiceInformationText: false,
                    showsStopNoteText: false
                )
                    .frame(width: width, height: 600)
            )
            hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 600)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            let visibleControls = hostingView.allDescendantViews
                .compactMap { $0 as? NSControl }
                .filter { !$0.isHidden && $0.alphaValue > 0 && !$0.visibleRect.isEmpty }

            XCTAssertFalse(visibleControls.isEmpty, context)
            for control in visibleControls {
                let frame = hostingView.convert(control.bounds, from: control)
                XCTAssertGreaterThanOrEqual(
                    frame.minX,
                    -1,
                    "\(context): \(type(of: control)) exceeds the left edge"
                )
                XCTAssertLessThanOrEqual(
                    frame.maxX,
                    width + 1,
                    "\(context): \(type(of: control)) exceeds the right edge"
                )
            }
        }

        let currentClient = MockIDOSClient()
        assertControlsStayInsideWindow(
            model: ConnectionsViewModel(client: currentClient),
            client: currentClient,
            context: "Current instant"
        )

        let customClient = MockIDOSClient()
        let customModel = ConnectionsViewModel(client: customClient)
        customModel.date = serviceDate(2026, 12, 31)
        customModel.time = serviceDate(2026, 12, 31).addingTimeInterval(23 * 60 * 60 + 59 * 60)
        assertControlsStayInsideWindow(
            model: customModel,
            client: customClient,
            context: "Custom instant"
        )
    }

    func testTimetableFavoriteButtonDoesNotOverlapItsPicker() throws {
        for usesCompactLayout in [true, false] {
            let picker = SearchTimetablePicker(
                timetable: .constant(IDOSTimetable(slug: "vlaky", displayName: "Trains")),
                usesCompactLayout: usesCompactLayout
            )
            let hostingView = NSHostingView(
                rootView: picker
                    .frame(width: 320, height: 64, alignment: .topLeading)
                    .measuringSearchTimetableControls()
            )
            hostingView.frame = NSRect(x: 0, y: 0, width: 320, height: 64)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            let timetableFrame = try hostingView.frameOfSearchTimetableControl(.picker)
            let favoriteFrame = try hostingView.frameOfSearchTimetableControl(.favorite)
            let renderedGap = favoriteFrame.minX - timetableFrame.maxX

            XCTAssertGreaterThanOrEqual(
                renderedGap,
                SearchTimetablePicker.favoriteSpacing(usesCompactLayout: usesCompactLayout)
            )
            XCTAssertGreaterThanOrEqual(renderedGap, 0)
        }
    }

    func testPlaceInputSwapButtonUsesBorderlessStationTimetableStyle() throws {
        var didSwap = false
        let hostingView = NSHostingView(rootView: PlaceInputSwapButton(
            accessibilityLabel: "Swap departure and arrival",
            action: { didSwap = true }
        ))
        hostingView.frame = NSRect(x: 0, y: 0, width: 48, height: 48)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let button = try XCTUnwrap(
            hostingView.allDescendantViews.compactMap { $0 as? NSButton }.first
        )
        XCTAssertEqual(PlaceInputSwapButton.iconSize, 24)
        XCTAssertFalse(button.isBordered)

        button.performClick(nil)

        XCTAssertTrue(didSwap)
    }

    func testSearchActionAlignsWithTheTrailingSearchEdge() throws {
        func assertTrailingAlignment(
            controls: JourneySearchControls,
            width: CGFloat,
            context: String
        ) throws {
            let hostingView = NSHostingView(
                rootView: controls.frame(width: width, height: 100, alignment: .topLeading)
            )
            hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 100)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            let renderedTrailingEdge = try XCTUnwrap(
                hostingView.allDescendantViews
                    .map { hostingView.convert($0.bounds, from: $0).maxX }
                    .max(),
                context
            )

            XCTAssertEqual(
                renderedTrailingEdge,
                width + SearchActionButton.trailingVisualOffset,
                accuracy: 0.1,
                context
            )
        }

        for width in [490.0, 880.0] {
            try assertTrailingAlignment(
                controls: JourneySearchControls(
                    isSearching: false,
                    canSearch: true,
                    search: {}
                ),
                width: width,
                context: "Search-only row at \(width) points"
            )
            try assertTrailingAlignment(
                controls: JourneySearchControls(
                    isSearching: false,
                    canSearch: true,
                    supplement: JourneySearchControlsSupplement(
                        leading: EmptyView(),
                        adjacent: EmptyView(),
                        details: EmptyView()
                    ),
                    search: {}
                ),
                width: width,
                context: "Supplemented row at \(width) points"
            )
        }
    }

    func testJourneySearchHeaderFitsTheMinimumPaddedContentWidth() {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client)
        let layout = DetailLayout(availableWidth: KastanApp.minimumMainWindowWidth)
        let hostingView = NSHostingView(rootView: JourneySearchHeader(
            timetable: .constant(model.timetable),
            date: .constant(model.date),
            time: .constant(model.time),
            isArrival: .constant(model.isArrival),
            modeLabel: "Time means",
            departureLabel: "Departure",
            arrivalLabel: "Arrival",
            usesCurrentDateAndTime: model.usesCurrentDateAndTime,
            selectCurrentDateAndTime: {},
            showsCurrentDateAndTimeShortcut: false,
            usesCompactLayout: true
        ))

        hostingView.layoutSubtreeIfNeeded()

        XCTAssertEqual(
            hostingView.fittingSize.width,
            layout.contentWidth,
            accuracy: 0.5
        )
    }

    func testDateTimeHeadingAndButtonOfferNowWithoutOpeningTheEditor() throws {
        XCTAssertEqual(SearchDateShortcut.now.systemImage, "clock")
        let model = ConnectionsViewModel(client: MockIDOSClient())
        model.isArrival = true
        let now = serviceDate(2026, 8, 2).addingTimeInterval(10 * 60 * 60)
        let host = NSHostingView(rootView: JourneySearchHeader(
            timetable: .constant(model.timetable),
            date: Binding(get: { model.date }, set: { model.date = $0 }),
            time: Binding(get: { model.time }, set: { model.time = $0 }),
            isArrival: Binding(get: { model.isArrival }, set: { model.isArrival = $0 }),
            modeLabel: "Time means", departureLabel: "Departure", arrivalLabel: "Arrival",
            usesCurrentDateAndTime: false,
            selectCurrentDateAndTime: { model.selectCurrentDateAndTime(now: now) },
            showsCurrentDateAndTimeShortcut: false,
            usesCompactLayout: true
        ))
        try checkDateMenuOnHeadingAndButton(host, title: "Now") { selectNow in
            model.date = serviceDate(2026, 8, 1)
            model.time = model.date
            XCTAssertFalse(model.usesCurrentDateAndTime)
            selectNow()
            XCTAssertTrue(model.usesCurrentDateAndTime)
            XCTAssertEqual(model.date, now)
            XCTAssertEqual(model.time, now)
            XCTAssertTrue(model.isArrival)
        }
    }

    func testStationTimetableTodayMenuAndCalendarButtonKeepWeekScope() throws {
        XCTAssertEqual(SearchDateShortcut.today.systemImage, "calendar")
        let model = StationTimetablesViewModel(client: MockIDOSClient())
        let date = Binding(get: { model.date }, set: { model.date = $0 })
        let week = Binding(get: { model.wholeWeek }, set: { model.wholeWeek = $0 })
        let field = NSHostingView(rootView: StationTimetableDateSearchControl(date: date, wholeWeek: week))
        let editor = NSHostingView(rootView: StationTimetableDateEditor(date: date, wholeWeek: week))
        editor.frame.size = editor.fittingSize
        editor.layoutSubtreeIfNeeded()
        let buttons = editor.allDescendantViews.compactMap { $0 as? NSButton }
        let calendarButton = try XCTUnwrap(buttons.first { $0.title.isEmpty })
        let picker = try XCTUnwrap(editor.allDescendantViews.compactMap { $0 as? NSDatePicker }.first)
        let buttonFrame = editor.convert(calendarButton.bounds, from: calendarButton)
        XCTAssertGreaterThan(buttonFrame.minY, editor.convert(picker.bounds, from: picker).maxY)
        XCTAssertEqual(buttonFrame.maxX, editor.bounds.maxX - 16, accuracy: 1)

        for wholeWeek in [true, false] {
            model.wholeWeek = wholeWeek
            func checkToday(_ selectToday: () -> Void) {
                model.date = .distantPast
                selectToday()
                XCTAssertTrue(Calendar.current.isDateInToday(model.date))
                XCTAssertEqual(model.wholeWeek, wholeWeek)
            }
            try checkDateMenuOnHeadingAndButton(field, title: "Today", check: checkToday)
            checkToday { calendarButton.performClick(nil) }
        }
    }

    private func checkDateMenuOnHeadingAndButton<Content: View>(
        _ host: NSHostingView<Content>,
        title: String,
        check: (() -> Void) -> Void
    ) throws {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: host.fittingSize),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()

        for y in [SearchFieldHeader.contentHeight / 2, host.bounds.maxY - 12] {
            let point = NSPoint(x: host.bounds.maxX - SearchDatePickerLayout.buttonWidth + 24, y: y)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: .rightMouseDown, location: host.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            let menu = try XCTUnwrap(host.menu(for: event))
            menu.update()
            let item = try XCTUnwrap(menu.item(withTitle: AppLocalization.string(title)))
            XCTAssertNotNil(item.image)
            check { menu.performActionForItem(at: menu.index(of: item)) }
        }
    }

    func testTimetablePickerAppearsAbovePrimaryInputInEverySearchMode() throws {
        let width = KastanApp.minimumMainWindowWidth
        func assertTimetablePrecedesInput<Content: View>(
            _ content: Content,
            prompts: [String],
            mode: String
        ) throws {
            let hostingView = NSHostingView(
                rootView: content.frame(width: width, height: 600).measuringSearchTimetableControls()
            )
            hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 600)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            let descendants = hostingView.allDescendantViews
            let timetableFrame = try hostingView.frameOfSearchTimetableControl(.picker)
            let inputFields = try prompts.map { prompt in
                try XCTUnwrap(
                    descendants.compactMap { $0 as? NSTextField }.first {
                        $0.placeholderString == AppLocalization.string(prompt)
                    },
                    "\(mode) is missing its \(prompt) field"
                )
            }

            let inputFrames = inputFields.map { hostingView.convert($0.bounds, from: $0) }
            for inputFrame in inputFrames {
                if hostingView.isFlipped {
                    XCTAssertLessThan(timetableFrame.maxY, inputFrame.minY, mode)
                } else {
                    XCTAssertGreaterThan(timetableFrame.minY, inputFrame.maxY, mode)
                }
            }
        }

        let connectionsClient = MockIDOSClient()
        try assertTimetablePrecedesInput(
            ConnectionsView(
                model: ConnectionsViewModel(client: connectionsClient),
                client: connectionsClient,
                showsConnectionBadges: false,
                showsItemDetails: false,
                showsServiceInformationText: false,
                showsStopNoteText: false
            ),
            prompts: ["Departure place", "Arrival place"],
            mode: "Connections"
        )

        let departuresClient = MockIDOSClient()
        try assertTimetablePrecedesInput(
            DeparturesView(
                model: DeparturesViewModel(client: departuresClient),
                client: departuresClient,
                showsItemDetails: false,
                showsServiceInformationText: false,
                showsStopNoteText: false
            ),
            prompts: ["Station or stop"],
            mode: "Departures"
        )

        let stationTimetablesClient = MockIDOSClient()
        try assertTimetablePrecedesInput(
            StationTimetablesView(
                model: StationTimetablesViewModel(client: stationTimetablesClient),
                client: stationTimetablesClient,
                showsItemDetails: false,
                showsStopNoteText: false
            ),
            prompts: ["Line number or name", "Direction from", "Direction to"],
            mode: "Station Timetables"
        )
    }

    func testWideSearchControlsUseIntrinsicHeightAndKeepSupplementalControlsTogether() throws {
        let width: CGFloat = 880
        let controls = JourneySearchControls(
            isSearching: false,
            canSearch: true,
            supplement: JourneySearchControlsSupplement(
                leading: SearchSupplementLayoutProbe(name: "options")
                    .frame(width: 180, height: 22),
                adjacent: SearchSupplementLayoutProbe(name: "shortcut")
                    .frame(width: 150, height: 22),
                details: SearchSupplementLayoutProbe(name: "details")
                    .frame(height: 0)
            ),
            search: {}
        )
        .background(SearchSupplementLayoutProbe(name: "controls"))
        .frame(width: width, height: 420, alignment: .topLeading)
        let hostingView = NSHostingView(rootView: controls)
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 420)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let descendants = hostingView.allDescendantViews
        let probes = descendants.compactMap { $0 as? SearchSupplementLayoutProbeView }
        let controlsProbe = try XCTUnwrap(probes.first { $0.name == "controls" })
        let options = try XCTUnwrap(probes.first { $0.name == "options" })
        let shortcut = try XCTUnwrap(probes.first { $0.name == "shortcut" })

        let controlsFrame = hostingView.convert(controlsProbe.bounds, from: controlsProbe)
        let optionsFrame = hostingView.convert(options.bounds, from: options)
        let shortcutFrame = hostingView.convert(shortcut.bounds, from: shortcut)

        XCTAssertLessThan(controlsFrame.height, 120)
        XCTAssertEqual(shortcutFrame.minX - optionsFrame.maxX, 12, accuracy: 1)
        XCTAssertEqual(optionsFrame.midY, shortcutFrame.midY, accuracy: 1)
    }

    func testSearchWidthKeepsSupplementalControlsClustered() throws {
        struct Frames {
            let options: CGRect
            let directOnly: CGRect
        }

        func renderedFrames(width: CGFloat) throws -> Frames {
            let controls = JourneySearchControls(
                isSearching: false,
                canSearch: true,
                supplement: JourneySearchControlsSupplement(
                    leading: JourneyOptionsDisclosureHeader(isExpanded: .constant(false))
                        .background(SearchSupplementLayoutProbe(name: "options")),
                    adjacent: SearchSupplementLayoutProbe(name: "direct-only")
                        .frame(width: 150, height: 22),
                    details: EmptyView()
                ),
                search: {}
            )
            .frame(width: width, height: 140, alignment: .topLeading)
            let hostingView = NSHostingView(rootView: controls)
            hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 140)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            let descendants = hostingView.allDescendantViews
            let probes = descendants.compactMap { $0 as? SearchSupplementLayoutProbeView }
            let options = try XCTUnwrap(probes.first { $0.name == "options" })
            let directOnly = try XCTUnwrap(probes.first { $0.name == "direct-only" })
            XCTAssertTrue(descendants.compactMap { $0 as? NSSegmentedControl }.isEmpty)

            return Frames(
                options: hostingView.convert(options.bounds, from: options),
                directOnly: hostingView.convert(directOnly.bounds, from: directOnly)
            )
        }

        let frames = try [
            renderedFrames(width: 490),
            renderedFrames(width: 880),
            renderedFrames(width: 1_200),
        ]
        let baseline = try XCTUnwrap(frames.first)

        for current in frames {
            XCTAssertEqual(current.options.minX, baseline.options.minX, accuracy: 1)
            XCTAssertEqual(current.directOnly.minX, baseline.directOnly.minX, accuracy: 1)
            XCTAssertEqual(current.directOnly.minX - current.options.maxX, 12, accuracy: 1)
        }
    }

    func testExpandedSearchSupplementRevealsShortcutWithoutMovingHeading() throws {
        struct Frames {
            let options: CGRect
            let shortcut: CGRect?
            let details: CGRect
        }

        func renderedFrames(width: CGFloat, isExpanded: Bool) throws -> Frames {
            let controls = JourneySearchControls(
                isSearching: false,
                canSearch: true,
                supplement: JourneySearchControlsSupplement(
                    leading: SearchSupplementLayoutProbe(name: "options")
                        .frame(width: 180, height: 22),
                    adjacent: Group {
                        if isExpanded {
                            SearchSupplementLayoutProbe(name: "shortcut")
                                .frame(width: 150, height: 22)
                        }
                    },
                    details: SearchSupplementLayoutProbe(name: "details")
                        .frame(height: isExpanded ? 120 : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                ),
                search: {}
            )
            .frame(width: width, height: 420, alignment: .topLeading)
            let hostingView = NSHostingView(rootView: controls)
            hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 420)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            let descendants = hostingView.allDescendantViews
            let probes = descendants.compactMap { $0 as? SearchSupplementLayoutProbeView }
            let options = try XCTUnwrap(probes.first { $0.name == "options" })
            let details = try XCTUnwrap(probes.first { $0.name == "details" })

            return Frames(
                options: hostingView.convert(options.bounds, from: options),
                shortcut: probes.first { $0.name == "shortcut" }.map {
                    hostingView.convert($0.bounds, from: $0)
                },
                details: hostingView.convert(details.bounds, from: details)
            )
        }

        let widths = [
            DetailLayout(availableWidth: 652).contentWidth,
            DetailLayout(availableWidth: KastanApp.minimumMainWindowWidth).contentWidth,
        ]
        for width in widths {
            let collapsed = try renderedFrames(width: width, isExpanded: false)
            let expanded = try renderedFrames(width: width, isExpanded: true)
            let expandedShortcut = try XCTUnwrap(expanded.shortcut)

            XCTAssertEqual(collapsed.options.minX, expanded.options.minX, accuracy: 1)
            XCTAssertNil(collapsed.shortcut)
            XCTAssertEqual(expanded.options.midY, expandedShortcut.midY, accuracy: 1)
            XCTAssertEqual(expandedShortcut.minX - expanded.options.maxX, 12, accuracy: 1)
            XCTAssertLessThanOrEqual(expanded.details.maxX, width + 1)
        }
    }

    func testJourneyOptionsHeadingTogglesDisclosureAwayFromArrow() {
        var isExpanded = false
        let header = JourneyOptionsDisclosureHeader(isExpanded: Binding(
            get: { isExpanded },
            set: { isExpanded = $0 }
        ))
        .frame(width: 300, height: 28, alignment: .leading)
        let hostingView = NSHostingView(rootView: header)
        hostingView.frame = NSRect(x: 0, y: 0, width: 300, height: 28)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        for eventType in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: eventType,
                location: NSPoint(x: 180, y: hostingView.bounds.midY),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: eventType == .leftMouseDown ? 1 : 0
            )
            if let event {
                window.sendEvent(event)
            }
        }

        XCTAssertTrue(isExpanded)
    }

    func testSearchFieldShortcutsFollowTheOptionModifier() {
        XCTAssertTrue(SearchShortcutPresentation.isVisible(for: [.option]))
        XCTAssertTrue(SearchShortcutPresentation.isVisible(for: [.option, .shift]))
        XCTAssertFalse(SearchShortcutPresentation.isVisible(for: []))
        XCTAssertFalse(SearchShortcutPresentation.isVisible(for: [.command]))
    }

    func testDirectConnectionsShortcutAppearsForContextAndSticksAfterUse() {
        XCTAssertFalse(DirectConnectionsShortcutPresentation.isVisible(
            journeyOptionsAreExpanded: false,
            optionIsPressed: false,
            hasBeenUsed: false
        ))
        XCTAssertTrue(DirectConnectionsShortcutPresentation.isVisible(
            journeyOptionsAreExpanded: true,
            optionIsPressed: false,
            hasBeenUsed: false
        ))
        XCTAssertTrue(DirectConnectionsShortcutPresentation.isVisible(
            journeyOptionsAreExpanded: false,
            optionIsPressed: true,
            hasBeenUsed: false
        ))
        XCTAssertTrue(DirectConnectionsShortcutPresentation.isVisible(
            journeyOptionsAreExpanded: false,
            optionIsPressed: false,
            hasBeenUsed: true
        ))
    }

    func testSearchDateTimePresentationCombinesTheChosenDateAndTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 2,
            hour: 7,
            minute: 15
        )))
        let time = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2001,
            month: 1,
            day: 1,
            hour: 16,
            minute: 45
        )))

        let combined = JourneyDateTimePresentation.combinedValue(
            date: date,
            time: time,
            calendar: calendar
        )
        let components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: combined
        )

        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 8)
        XCTAssertEqual(components.day, 2)
        XCTAssertEqual(components.hour, 16)
        XCTAssertEqual(components.minute, 45)
        XCTAssertEqual(components.second, 0)
        XCTAssertEqual(
            JourneyDateTimePresentation.title(
                date: date,
                time: time,
                usesCurrentDateAndTime: true,
                locale: Locale(identifier: "en_GB"),
                calendar: calendar
            ),
            AppLocalization.string("Now")
        )

        let selectedTitle = JourneyDateTimePresentation.title(
            date: date,
            time: time,
            usesCurrentDateAndTime: false,
            locale: Locale(identifier: "en_GB"),
            calendar: calendar
        )
        XCTAssertTrue(selectedTitle.contains("Sunday, 2 August 2026"))
        XCTAssertTrue(selectedTitle.contains("16:45"))

        let czechTitle = JourneyDateTimePresentation.title(
            date: date,
            time: time,
            usesCurrentDateAndTime: false,
            locale: Locale(identifier: "cs_CZ"),
            calendar: calendar
        )
        XCTAssertTrue(czechTitle.contains("neděle 2. srpna 2026"))
        XCTAssertTrue(czechTitle.contains("16:45"))
    }

    func testDatesSpellOutTheWeekdayAndMonthInSearchSummariesAndProviderLabels() throws {
        let czech = Locale(identifier: "cs_CZ")
        let english = Locale(identifier: "en_GB")
        let date = try XCTUnwrap(TransitRequestFormatting.displayDateAndTime(
            serviceDate: TransitDate(year: 2026, month: 12, day: 1),
            serviceTime: TransitTime(hour: 11, minute: 32)
        ))
        let summary = SearchSummaryPresentation.connection(
            from: "Ostrava hl.n.",
            to: "Žilina",
            timetable: "Vlaky",
            date: TransitRequestFormatting.displayDate(from: date, locale: czech),
            time: TransitRequestFormatting.displayTime(from: date),
            mode: "Odjezd",
            via: [],
            transferLimit: ""
        )

        XCTAssertEqual(summary.detailText, "Vlaky · Odjezd úterý 1. prosince 2026 11:32")
        XCTAssertEqual(TransitRequestFormatting.displayDate(from: date, locale: english), "Tuesday, 1 December 2026")
        XCTAssertEqual(AppDatePresentation.providerLabel("01. 12. 2026 13:00", locale: czech), "úterý 1. prosince 2026 13:00")
        XCTAssertEqual(AppDatePresentation.providerLabel("1.12.2026 13:00", locale: english), "Tuesday, 1 December 2026 13:00")
        XCTAssertEqual(AppDatePresentation.providerLabel("31.11.2026", locale: czech), "31.11.2026")
        XCTAssertEqual(AppDatePresentation.providerLabel("13:00", locale: czech), "13:00")
        XCTAssertEqual(AppDatePresentation.historyLabel("7.12. po", locale: czech), "pondělí 7. prosince")
        XCTAssertEqual(AppDatePresentation.historyLabel("7.12. Mon", locale: english), "Monday, 7 December")
        XCTAssertEqual(AppDatePresentation.historyLabel("29.2. čt", locale: czech), "čtvrtek 29. února")
        XCTAssertEqual(AppDatePresentation.providerLabel("jede do 3.XII.", locale: czech), "jede do 3. prosince")
        XCTAssertEqual(AppDatePresentation.providerLabel("platí do 2026-12-03.", locale: czech, inProse: true), "platí do 3. prosince 2026 (čtvrtek).")
        XCTAssertEqual(
            AppDatePresentation.providerLabel("1.12.2026 – 3.12.2026", locale: czech),
            "úterý 1. prosince 2026 – čtvrtek 3. prosince 2026"
        )
    }

    func testFillCurrentDateAndTimeActionsPreserveUnselectedComponents() {
        let original = serviceDate(2026, 8, 1).addingTimeInterval(21 * 60 * 60)
        let current = serviceDate(2026, 8, 2).addingTimeInterval(10 * 60 * 60)

        let connections = ConnectionsViewModel(
            client: MockIDOSClient(),
            calendarImporter: RecordingCalendarImporter()
        )
        connections.selectCurrentDateAndTime(now: original)
        connections.selectCurrentDate(now: current)
        XCTAssertEqual(connections.date, current)
        XCTAssertEqual(connections.time, original)
        XCTAssertFalse(connections.usesCurrentDateAndTime)

        connections.selectCurrentDateAndTime(now: original)
        connections.selectCurrentTime(now: current)
        XCTAssertEqual(connections.date, original)
        XCTAssertEqual(connections.time, current)
        XCTAssertFalse(connections.usesCurrentDateAndTime)

        let departures = DeparturesViewModel(client: MockIDOSClient())
        departures.selectCurrentDateAndTime(now: original)
        departures.selectCurrentDate(now: current)
        XCTAssertEqual(departures.date, current)
        XCTAssertEqual(departures.time, original)
        XCTAssertFalse(departures.usesCurrentDateAndTime)

        departures.selectCurrentDateAndTime(now: original)
        departures.selectCurrentTime(now: current)
        XCTAssertEqual(departures.date, original)
        XCTAssertEqual(departures.time, current)
        XCTAssertFalse(departures.usesCurrentDateAndTime)

        let stationTimetables = StationTimetablesViewModel(client: MockIDOSClient())
        stationTimetables.date = original
        stationTimetables.selectCurrentDate(now: current)
        XCTAssertEqual(stationTimetables.date, current)
    }

    func testEditMenuSwapSupportsConnectionAndStationTimetableRoutes() {
        let connections = ConnectionsViewModel(
            client: MockIDOSClient(),
            calendarImporter: RecordingCalendarImporter()
        )
        connections.from = "Praha"
        connections.to = "Brno"
        connections.swapEndpoints()

        XCTAssertEqual(connections.from, "Brno")
        XCTAssertEqual(connections.to, "Praha")

        let stationTimetables = StationTimetablesViewModel(client: MockIDOSClient())
        stationTimetables.from = "Výchozí zastávka"
        stationTimetables.to = "Cílová zastávka"
        stationTimetables.swapDirectionStops()

        XCTAssertEqual(stationTimetables.from, "Cílová zastávka")
        XCTAssertEqual(stationTimetables.to, "Výchozí zastávka")
    }

    func testStationTimetableDepartureLinksRequireAdvertisedCapabilities() {
        struct LimitedSource: TransitDataSource {
            let descriptor: TransitDataSourceDescriptor
        }

        func model(_ capabilities: Set<TransitDataSourceCapability>) -> StationTimetablesViewModel {
            StationTimetablesViewModel(client: LimitedSource(
                descriptor: TransitDataSourceDescriptor(
                    id: "limited",
                    displayName: "Limited Transit",
                    capabilities: capabilities
                )
            ))
        }

        let timetableOnly = model([.stationTimetables])
        XCTAssertFalse(timetableOnly.canFindDepartureResults)
        XCTAssertFalse(timetableOnly.canFindHeaderDepartureResults)
        XCTAssertFalse(timetableOnly.canFindHeaderConnectionResults)
        XCTAssertFalse(timetableOnly.canOpenDepartureServices)

        let departuresWithoutResolution = model([.stationTimetables, .departures])
        XCTAssertFalse(departuresWithoutResolution.canFindDepartureResults)
        XCTAssertTrue(departuresWithoutResolution.canFindHeaderDepartureResults)
        XCTAssertFalse(departuresWithoutResolution.canFindHeaderConnectionResults)
        XCTAssertFalse(departuresWithoutResolution.canOpenDepartureServices)

        let headerSearchesWithoutResolution = model([
            .stationTimetables,
            .departures,
            .connections,
        ])
        XCTAssertFalse(headerSearchesWithoutResolution.canFindDepartureResults)
        XCTAssertFalse(headerSearchesWithoutResolution.canFindConnectionResults)
        XCTAssertTrue(headerSearchesWithoutResolution.canFindHeaderDepartureResults)
        XCTAssertTrue(headerSearchesWithoutResolution.canFindHeaderConnectionResults)

        let departures = model([
            .stationTimetables,
            .stationTimetableDepartureResolution,
            .departures,
        ])
        XCTAssertTrue(departures.canFindDepartureResults)
        XCTAssertTrue(departures.canFindHeaderDepartureResults)
        XCTAssertFalse(departures.canFindHeaderConnectionResults)
        XCTAssertFalse(departures.canOpenDepartureServices)

        let services = model([
            .stationTimetables,
            .stationTimetableDepartureResolution,
            .departures,
            .serviceDetails,
        ])
        XCTAssertTrue(services.canFindDepartureResults)
        XCTAssertTrue(services.canOpenDepartureServices)
    }

    func testClosedSearchDateTimePickerShowsModeWithoutEagerEditors() {
        let fixedDate = Date(timeIntervalSinceReferenceDate: 0)

        func assertClosedPicker(isArrival: Bool) {
            let hostingView = NSHostingView(rootView: JourneyDateTimePicker(
                date: .constant(fixedDate),
                time: .constant(fixedDate),
                isArrival: .constant(isArrival),
                modeLabel: "Time means",
                departureLabel: "Departure",
                arrivalLabel: "Arrival",
                usesCurrentDateAndTime: true,
                selectCurrentDateAndTime: {}
            ))
            hostingView.frame = NSRect(x: 0, y: 0, width: 240, height: 40)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            XCTAssertTrue(hostingView.allDescendantViews.compactMap { $0 as? NSDatePicker }.isEmpty)
            XCTAssertTrue(
                hostingView.allDescendantViews.compactMap { $0 as? NSSegmentedControl }.isEmpty
            )
            XCTAssertLessThanOrEqual(hostingView.fittingSize.height, 30)
        }

        assertClosedPicker(isArrival: false)
        assertClosedPicker(isArrival: true)
        let currentInstant = AppLocalization.string("Now").lowercased(with: .current)
        XCTAssertEqual(
            JourneyDateTimePresentation.closedTitle(
                date: fixedDate,
                time: fixedDate,
                isArrival: false,
                departureLabel: "Departure",
                arrivalLabel: "Arrival",
                usesCurrentDateAndTime: true
            ),
            "\(AppLocalization.string("Departure")) \(currentInstant)"
        )
        XCTAssertEqual(
            JourneyDateTimePresentation.closedTitle(
                date: fixedDate,
                time: fixedDate,
                isArrival: true,
                departureLabel: "Departure",
                arrivalLabel: "Arrival",
                usesCurrentDateAndTime: true
            ),
            "\(AppLocalization.string("Arrival")) \(currentInstant)"
        )
        XCTAssertEqual(SearchDatePickerLayout.buttonContentWidth, 190)
    }

    func testStationTimetableUsesTheCompactDateControlWithoutUnsupportedTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 2,
            hour: 16,
            minute: 45
        )))
        let midnight = calendar.startOfDay(for: date)
        let nextMidnight = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: midnight))
        let title = StationTimetableDatePresentation.title(
            date: date,
            wholeWeek: false,
            now: nextMidnight,
            locale: Locale(identifier: "en_GB"),
            calendar: calendar
        )
        XCTAssertTrue(title.contains("Sunday, 2 August 2026"))
        XCTAssertFalse(title.contains("16:45"))
        XCTAssertEqual(
            StationTimetableDatePresentation.title(
                date: date,
                wholeWeek: false,
                now: midnight.addingTimeInterval(-1),
                locale: Locale(identifier: "cs_CZ"),
                calendar: calendar
            ),
            "neděle 2. srpna 2026"
        )
        let wholeWeekTitle = StationTimetableDatePresentation.title(
            date: date,
            wholeWeek: true,
            now: nextMidnight,
            locale: Locale(identifier: "en_GB"),
            calendar: calendar
        )
        XCTAssertTrue(wholeWeekTitle.contains("Sunday, 2 August 2026"))
        let localizedWholeWeek = AppLocalization.string("Whole week")
        let inlineWholeWeek = String(try XCTUnwrap(localizedWholeWeek.first))
            .lowercased(with: Locale(identifier: "en_GB")) + String(localizedWholeWeek.dropFirst())
        XCTAssertEqual(wholeWeekTitle, "\(title) \(inlineWholeWeek)")
        XCTAssertFalse(wholeWeekTitle.contains("·"))

        let today = AppLocalization.string("Today")
        for now in [midnight, nextMidnight.addingTimeInterval(-1)] {
            XCTAssertEqual(
                StationTimetableDatePresentation.title(date: date, wholeWeek: false, now: now, calendar: calendar),
                today
            )
            XCTAssertEqual(
                StationTimetableDatePresentation.title(date: date, wholeWeek: true, now: now, calendar: calendar),
                "\(today) \(inlineWholeWeek)"
            )
        }

        let closedPicker = NSHostingView(rootView: StationTimetableDatePicker(
            date: .constant(date),
            wholeWeek: .constant(true)
        ))
        closedPicker.frame = NSRect(x: 0, y: 0, width: 240, height: 40)
        closedPicker.layoutSubtreeIfNeeded()
        XCTAssertTrue(closedPicker.allDescendantViews.compactMap { $0 as? NSDatePicker }.isEmpty)
        XCTAssertLessThanOrEqual(closedPicker.fittingSize.height, 45)

        let editor = NSHostingView(rootView: StationTimetableDateEditor(
            date: .constant(date),
            wholeWeek: .constant(false)
        ))
        editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.allDescendantViews.compactMap { $0 as? NSDatePicker }.count, 1)
    }

    func testStationTimetableScheduleHeadingSpellsOutTheWeekdayOnce() {
        XCTAssertEqual(
            AppDatePresentation.providerLabel("5.8.2026 Středa", locale: Locale(identifier: "cs_CZ")),
            "středa 5. srpna 2026"
        )
        XCTAssertEqual(
            AppDatePresentation.providerLabel("17.7.2026 fri", locale: Locale(identifier: "en_GB")),
            "Friday, 17 July 2026"
        )
        XCTAssertEqual(
            AppDatePresentation.providerLabel("6.8.2026 Jeudi", locale: Locale(identifier: "fr_FR")),
            "jeudi 6 août 2026"
        )
        XCTAssertEqual(
            AppDatePresentation.providerLabel("7.8.2026 freitag", locale: Locale(identifier: "de_DE")),
            "Freitag, 7. August 2026"
        )
        XCTAssertEqual(
            AppDatePresentation.providerLabel("8.8.2026 土曜日", locale: Locale(identifier: "ja_JP")),
            "2026年8月8日 土曜日"
        )
    }

    func testStationTimetableSearchHeaderFitsTheMinimumPaddedContentWidth() {
        let model = StationTimetablesViewModel(client: MockIDOSClient())
        let layout = DetailLayout(availableWidth: KastanApp.minimumMainWindowWidth)
        let header = StationTimetableSearchHeader(
            timetable: .constant(model.timetable),
            date: .constant(model.date),
            wholeWeek: .constant(model.wholeWeek),
            usesCompactLayout: true
        )
        let hostingView = NSHostingView(rootView: header)

        hostingView.layoutSubtreeIfNeeded()

        XCTAssertLessThanOrEqual(hostingView.fittingSize.width, layout.contentWidth)
    }

    func testODISMunicipalityAndLineMatchHeaderColumnsAtCompactAndWideWidths() throws {
        func assertFieldsMatchHeaderColumns(width: CGFloat) throws -> CGFloat {
            let client = MockIDOSClient()
            let model = StationTimetablesViewModel(client: client)
            model.selectTimetable(slug: "odis")
            let hostingView = NSHostingView(rootView: StationTimetablesView(
                model: model,
                client: client,
                showsItemDetails: false,
                showsStopNoteText: false
            ).frame(width: width, height: 600).measuringSearchTimetableControls())
            hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 600)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            let descendants = hostingView.allDescendantViews
            let municipalityNames = model.municipalities.map(\.name)
            let municipalityPicker = try XCTUnwrap(
                descendants.compactMap { $0 as? NSPopUpButton }.first {
                    $0.itemTitles == municipalityNames
                }
            )
            let timetableFrame = try hostingView.frameOfSearchTimetableControl(.picker)
            let lineField = try XCTUnwrap(
                descendants.compactMap { $0 as? NSTextField }.first {
                    $0.placeholderString == AppLocalization.string("Line number or name")
                }
            )
            let municipalityFrame = hostingView.convert(
                municipalityPicker.bounds,
                from: municipalityPicker
            )
            let lineFrame = hostingView.convert(lineField.bounds, from: lineField)
            let layout = DetailLayout(availableWidth: width)
            let dateControl = NSHostingView(rootView: StationTimetableDateSearchControl(
                date: .constant(model.date),
                wholeWeek: .constant(model.wholeWeek)
            ))
            dateControl.layoutSubtreeIfNeeded()

            XCTAssertEqual(model.municipalities.count, 12)
            XCTAssertEqual(model.municipality?.name, "Ostrava")
            XCTAssertEqual(municipalityFrame.minX, timetableFrame.minX, accuracy: 1)
            XCTAssertEqual(municipalityFrame.width, SearchTimetablePicker.controlWidth, accuracy: 1)
            XCTAssertEqual(timetableFrame.width, SearchTimetablePicker.pickerWidth, accuracy: 1)
            XCTAssertEqual(lineFrame.width, dateControl.fittingSize.width, accuracy: 1)
            XCTAssertEqual(
                lineFrame.maxX,
                width - layout.horizontalPadding,
                accuracy: 1
            )
            XCTAssertLessThan(municipalityFrame.maxX, lineFrame.minX)
            XCTAssertEqual(municipalityFrame.midY, lineFrame.midY, accuracy: 2)

            let municipalityIndex = try XCTUnwrap(
                model.municipalities.firstIndex(where: { $0.name == "Havířov" })
            )
            municipalityPicker.selectItem(at: municipalityIndex)
            municipalityPicker.sendAction(
                municipalityPicker.action,
                to: municipalityPicker.target
            )
            XCTAssertEqual(model.municipality?.name, "Havířov")
            return lineFrame.width
        }

        let compactLineWidth = try assertFieldsMatchHeaderColumns(
            width: KastanApp.minimumMainWindowWidth
        )
        let wideLineWidth = try assertFieldsMatchHeaderColumns(width: 900)
        XCTAssertEqual(compactLineWidth, wideLineWidth, accuracy: 1)
    }

    func testIREDOOffersItsPublishedMunicipalityPicker() throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.selectTimetable(slug: "iredo")
        let municipalityNames = [
            "Dvůr Králové nad Labem", "Chrudim", "Náchod", "Přelouč",
            "Rychnov nad Kněžnou", "Týniště nad Orlicí", "Vrchlabí",
        ]
        let width = KastanApp.minimumMainWindowWidth
        let hostingView = NSHostingView(rootView: StationTimetablesView(
            model: model,
            client: client,
            showsItemDetails: false,
            showsStopNoteText: false
        ).frame(width: width, height: 600))
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 600)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        XCTAssertEqual(model.municipalities.map(\.name), municipalityNames)
        XCTAssertEqual(model.municipality?.name, "Dvůr Králové nad Labem")
        let municipalityPicker = try XCTUnwrap(
            hostingView.allDescendantViews.compactMap { $0 as? NSPopUpButton }.first {
                $0.itemTitles == municipalityNames
            }
        )
        let chrudimIndex = try XCTUnwrap(
            model.municipalities.firstIndex(where: { $0.name == "Chrudim" })
        )

        municipalityPicker.selectItem(at: chrudimIndex)
        municipalityPicker.sendAction(
            municipalityPicker.action,
            to: municipalityPicker.target
        )

        XCTAssertEqual(model.municipality?.name, "Chrudim")
    }

    func testIDOLOffersItsPublishedMunicipalityPicker() throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.selectTimetable(slug: "idol")
        let municipalityNames = [
            "Česká Lípa", "Jablonec nad Nisou", "Liberec", "Turnov",
        ]
        let width = KastanApp.minimumMainWindowWidth
        let hostingView = NSHostingView(rootView: StationTimetablesView(
            model: model,
            client: client,
            showsItemDetails: false,
            showsStopNoteText: false
        ).frame(width: width, height: 600))
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: 600)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        XCTAssertEqual(model.municipalities.map(\.name), municipalityNames)
        XCTAssertEqual(model.municipality?.name, "Česká Lípa")
        let municipalityPicker = try XCTUnwrap(
            hostingView.allDescendantViews.compactMap { $0 as? NSPopUpButton }.first {
                $0.itemTitles == municipalityNames
            }
        )
        let liberecIndex = try XCTUnwrap(
            model.municipalities.firstIndex(where: { $0.name == "Liberec" })
        )

        municipalityPicker.selectItem(at: liberecIndex)
        municipalityPicker.sendAction(
            municipalityPicker.action,
            to: municipalityPicker.target
        )

        XCTAssertEqual(model.municipality?.name, "Liberec")
    }

    func testAdditionalIntegratedSystemsOfferTheirPublishedMunicipalities() {
        let cases: [(slug: String, names: [String], defaultName: String)] = [
            (
                "idsok",
                ["Hranice", "Olomouc", "Prostějov", "Přerov", "Šumperk", "Zábřeh"],
                "Hranice"
            ),
            (
                "duk",
                [
                    "Bílina", "Děčín", "Chomutov", "Klášterec nad Ohří", "Most-Litvínov",
                    "Roudnice nad Labem", "Teplice", "Ústí nad Labem", "Varnsdorf",
                ],
                "Ústí nad Labem"
            ),
            (
                "idpk",
                ["Domažlice", "Klatovy", "Plzeň", "Rokycany", "Stříbro", "Tachov"],
                "Plzeň"
            ),
            ("idzk", ["Uherské Hradiště", "Vsetín"], "Uherské Hradiště"),
            (
                "ideska",
                [
                    "České Budějovice", "Český Krumlov", "Jindřichův Hradec", "Milevsko",
                    "Písek", "Strakonice", "Tábor", "Vimperk",
                ],
                "České Budějovice"
            ),
        ]
        let model = StationTimetablesViewModel(client: MockIDOSClient())

        for item in cases {
            model.selectTimetable(slug: item.slug)

            XCTAssertEqual(model.municipalities.map(\.name), item.names, item.slug)
            XCTAssertEqual(model.municipality?.name, item.defaultName, item.slug)
        }
    }

    func testStationTimetableSearchHeaderMatchesJourneyHeaderHeight() {
        let fixedDate = Date(timeIntervalSinceReferenceDate: 0)
        let stationHeader = NSHostingView(rootView: StationTimetableSearchHeader(
            timetable: .constant(AppTimetableDefaults.search),
            date: .constant(fixedDate),
            wholeWeek: .constant(false),
            usesCompactLayout: true
        ))
        let journeyHeader = NSHostingView(rootView: JourneySearchHeader(
            timetable: .constant(AppTimetableDefaults.search),
            date: .constant(fixedDate),
            time: .constant(fixedDate),
            isArrival: .constant(false),
            modeLabel: "Time means",
            departureLabel: "Departure",
            arrivalLabel: "Arrival",
            usesCurrentDateAndTime: true,
            selectCurrentDateAndTime: {},
            showsCurrentDateAndTimeShortcut: false,
            usesCompactLayout: true
        ))

        stationHeader.layoutSubtreeIfNeeded()
        journeyHeader.layoutSubtreeIfNeeded()

        XCTAssertEqual(
            stationHeader.fittingSize.height,
            journeyHeader.fittingSize.height,
            accuracy: 0.5
        )
    }

    func testDateTimePopoverOffersNowWithoutChangingTheSelectedMode() throws {
        try checkDateTimePopover(mode: "Time means", departure: "Departure", arrival: "Arrival")
        try checkDateTimePopover(mode: "Board type", departure: "Departures", arrival: "Arrivals")
    }

    private func checkDateTimePopover(mode modeLabel: String, departure: String, arrival: String) throws {
        let fixedDate = Date(timeIntervalSinceReferenceDate: 0)
        var isArrival = false
        var didSelectNow = false
        let editor = JourneyDateTimeEditor(
            date: .constant(fixedDate),
            time: .constant(fixedDate),
            isArrival: Binding(
                get: { isArrival },
                set: { isArrival = $0 }
            ),
            modeLabel: modeLabel,
            departureLabel: departure,
            arrivalLabel: arrival,
            selectCurrentDateAndTime: { didSelectNow = true }
        )
        let hostingView = NSHostingView(rootView: editor)
        hostingView.frame = NSRect(x: 0, y: 0, width: 360, height: 240)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let descendants = hostingView.allDescendantViews
        XCTAssertEqual(descendants.compactMap { $0 as? NSDatePicker }.count, 2)
        let visibleLabels = descendants.compactMap { $0 as? NSTextField }.map(\.stringValue)
        XCTAssertFalse(visibleLabels.contains(AppLocalization.string("Date and time")))
        XCTAssertFalse(visibleLabels.contains(AppLocalization.string(modeLabel)))
        XCTAssertFalse(visibleLabels.contains(AppLocalization.string("Now")))
        XCTAssertFalse(visibleLabels.contains(AppLocalization.string("Done")))
        let nowButton = try XCTUnwrap(descendants.compactMap { $0 as? NSButton }.first)
        XCTAssertTrue(nowButton.title.isEmpty)

        let mode = try XCTUnwrap(descendants.compactMap { $0 as? NSSegmentedControl }.first)
        // Compare usable widths since the popover and its closed button have different padding.
        let contentWidth = hostingView.fittingSize.width - 2 * 16
        XCTAssertLessThanOrEqual(contentWidth, SearchDatePickerLayout.buttonContentWidth)
        XCTAssertEqual(mode.alignmentRect(forFrame: mode.frame).width, contentWidth, accuracy: 1)
        XCTAssertEqual(mode.segmentCount, 2)
        XCTAssertEqual(mode.label(forSegment: 0), AppLocalization.string(departure))
        XCTAssertEqual(mode.label(forSegment: 1), AppLocalization.string(arrival))

        mode.selectedSegment = 1
        mode.sendAction(mode.action, to: mode.target)
        XCTAssertTrue(isArrival)

        let modeFrame = hostingView.convert(mode.bounds, from: mode)
        let nowFrame = hostingView.convert(nowButton.bounds, from: nowButton)
        XCTAssertEqual(nowFrame.maxX, modeFrame.maxX, accuracy: 1)
        XCTAssertGreaterThan(nowFrame.minY, modeFrame.maxY)
        XCTAssertFalse(didSelectNow)
        nowButton.performClick(nil)
        XCTAssertTrue(didSelectNow)
        XCTAssertTrue(isArrival)
    }

    func testDateTimeNowShortcutDoesNotResizeItsHeader() {
        let hiddenHeader = NSHostingView(rootView: SearchFieldHeader(
            title: "Date and time",
            shortcutTitle: "Now",
            showsShortcut: false,
            action: {}
        ))
        let visibleHeader = NSHostingView(rootView: SearchFieldHeader(
            title: "Date and time",
            shortcutTitle: "Now",
            showsShortcut: true,
            action: {}
        ))

        XCTAssertEqual(hiddenHeader.fittingSize.width, visibleHeader.fittingSize.width, accuracy: 0.5)
        XCTAssertEqual(hiddenHeader.fittingSize.height, visibleHeader.fittingSize.height, accuracy: 0.5)
    }

    func testDetailLayoutUsesHorizontalControlsWhenEnoughSpaceIsAvailable() {
        let layout = DetailLayout(availableWidth: 900)

        XCTAssertEqual(layout.containerWidth, 900)
        XCTAssertEqual(layout.horizontalPadding, 24)
        XCTAssertFalse(layout.usesStackedSearchControls)
    }

    func testDetailLayoutUsesTheEntireDetailWidth() {
        let layout = DetailLayout(availableWidth: 1400)

        XCTAssertEqual(layout.containerWidth, 1400)
        XCTAssertEqual(layout.contentWidth, 1352)
    }

    func testResultPullTriggerLoadsEachScrollableEdgeOncePerGesture() {
        var trigger = SearchResultPullTrigger()
        let documentFrame = CGRect(x: 0, y: 0, width: 700, height: 1_000)
        let topPull = SearchResultScrollMetrics(
            visibleBounds: CGRect(x: 0, y: -48, width: 700, height: 500),
            documentFrame: documentFrame,
            documentIsFlipped: true
        )
        let resting = SearchResultScrollMetrics(
            visibleBounds: CGRect(x: 0, y: 0, width: 700, height: 500),
            documentFrame: documentFrame,
            documentIsFlipped: true
        )
        let bottomPull = SearchResultScrollMetrics(
            visibleBounds: CGRect(x: 0, y: 548, width: 700, height: 500),
            documentFrame: documentFrame,
            documentIsFlipped: true
        )

        XCTAssertEqual(
            trigger.edgeToLoad(
                metrics: topPull,
                canLoadEarlier: true,
                canLoadLater: true,
                isLoadingEarlier: false,
                isLoadingLater: false
            ),
            .earlier
        )
        XCTAssertNil(
            trigger.edgeToLoad(
                metrics: topPull,
                canLoadEarlier: true,
                canLoadLater: true,
                isLoadingEarlier: false,
                isLoadingLater: false
            )
        )
        XCTAssertNil(
            trigger.edgeToLoad(
                metrics: resting,
                canLoadEarlier: true,
                canLoadLater: true,
                isLoadingEarlier: false,
                isLoadingLater: false
            )
        )
        XCTAssertEqual(
            trigger.edgeToLoad(
                metrics: bottomPull,
                canLoadEarlier: true,
                canLoadLater: true,
                isLoadingEarlier: false,
                isLoadingLater: false
            ),
            .later
        )
        XCTAssertNil(
            trigger.edgeToLoad(
                metrics: SearchResultScrollMetrics(
                    visibleBounds: CGRect(x: 0, y: -48, width: 700, height: 500),
                    documentFrame: CGRect(x: 0, y: 0, width: 700, height: 300),
                    documentIsFlipped: true
                ),
                canLoadEarlier: true,
                canLoadLater: true,
                isLoadingEarlier: false,
                isLoadingLater: false
            )
        )
    }

    func testNativePullMonitorObservesElasticScrollBoundsAtBothEdges() {
        let scrollView = NSScrollView(frame: CGRect(x: 0, y: 0, width: 700, height: 500))
        scrollView.contentView = ElasticTestClipView(
            frame: CGRect(x: 0, y: 0, width: 700, height: 500)
        )
        scrollView.documentView = FlippedScrollDocumentView(
            frame: CGRect(x: 0, y: 0, width: 700, height: 1_000)
        )
        var loadedEdges: [SearchResultPagingEdge] = []
        let monitor = SearchResultPullMonitor(
            canLoadEarlier: true,
            canLoadLater: true,
            isLoadingEarlier: false,
            isLoadingLater: false,
            load: { loadedEdges.append($0) }
        )
        let coordinator = monitor.makeCoordinator()
        coordinator.attach(to: scrollView)

        scrollView.contentView.bounds.origin.y = -SearchResultPullTrigger.activationDistance
        NotificationCenter.default.post(
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        scrollView.contentView.bounds.origin.y = 0
        coordinator.evaluateCurrentPosition()
        scrollView.contentView.bounds.origin.y = 548
        NotificationCenter.default.post(
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        XCTAssertEqual(loadedEdges, [.earlier, .later])
        XCTAssertEqual(scrollView.verticalScrollElasticity, .allowed)
        coordinator.detach()
    }

    func testDetailPullRefreshUsesOnlyTheTopEdgeEvenWithShortContent() {
        var trigger = SearchResultPullTrigger()
        func pull(to offset: CGFloat) -> SearchResultPagingEdge? {
            trigger.edgeToLoad(
                metrics: SearchResultScrollMetrics(
                    visibleBounds: CGRect(x: 0, y: offset, width: 400, height: 500),
                    documentFrame: CGRect(x: 0, y: 0, width: 400, height: 300),
                    documentIsFlipped: true
                ),
                canLoadEarlier: true,
                canLoadLater: false,
                isLoadingEarlier: false,
                isLoadingLater: false,
                allowsShortContent: true
            )
        }

        XCTAssertNil(pull(to: 70))
        XCTAssertNil(pull(to: -47))
        XCTAssertEqual(pull(to: -48), .earlier)
        XCTAssertNil(pull(to: -70))
        XCTAssertNil(pull(to: 0))
        XCTAssertEqual(pull(to: -48), .earlier)
    }

    func testResultPagingProgressLabelsAreLocalized() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let keys = ["Loading earlier results…", "Loading later results…"]

        XCTAssertEqual(
            keys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            ["Načítání dřívějších výsledků…", "Načítání následujících výsledků…"]
        )
        XCTAssertEqual(
            keys.map { english.localizedString(forKey: $0, value: nil, table: nil) },
            keys
        )
    }

    func testFreshConnectionSearchReplacesExistingResultsWithProgress() {
        XCTAssertEqual(
            ConnectionResultsPresentation.resolve(
                isSearching: true,
                hasCompletedSearch: false,
                hasConnections: true,
                hasError: false
            ),
            .searching
        )
        XCTAssertEqual(
            ConnectionResultsPresentation.resolve(
                isSearching: false,
                hasCompletedSearch: true,
                hasConnections: true,
                hasError: false
            ),
            .connections
        )
        XCTAssertEqual(
            ConnectionResultsPresentation.resolve(
                isSearching: false,
                hasCompletedSearch: false,
                hasConnections: false,
                hasError: false
            ),
            .empty
        )
        XCTAssertEqual(
            ConnectionResultsPresentation.resolve(
                isSearching: false,
                hasCompletedSearch: true,
                hasConnections: false,
                hasError: false
            ),
            .noResults
        )
    }

    func testConnectionNoResultsGuidanceIsLocalized() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let keys = ["No connections found", "Try a different time, route, or timetable."]

        XCTAssertEqual(
            keys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            ["Žádné spojení nenalezeno", "Zkuste jiný čas, trasu nebo jízdní řád."]
        )
        XCTAssertEqual(
            keys.map { english.localizedString(forKey: $0, value: nil, table: nil) },
            keys
        )
    }

    func testConnectionCheckboxesFollowOptionAndWhetherAnyConnectionIsSelected() async throws {
        let model = ConnectionsViewModel(client: MockIDOSClient())
        model.from = "Praha"
        model.to = "Brno"
        await model.search()
        let id = try XCTUnwrap(model.connections.first?.appIdentity)

        func showsCheckboxes(optionIsPressed: Bool) -> Bool {
            ConnectionResultsPresentation.showsSelectionCheckboxes(
                optionIsPressed: optionIsPressed,
                hasSelection: !model.selectedConnectionIDs.isEmpty
            )
        }

        XCTAssertFalse(showsCheckboxes(optionIsPressed: false))
        XCTAssertTrue(showsCheckboxes(optionIsPressed: true))
        model.setConnectionSelected(true, id: id)
        XCTAssertTrue(showsCheckboxes(optionIsPressed: false))
        model.setConnectionSelected(false, id: id)
        XCTAssertTrue(showsCheckboxes(optionIsPressed: true))
        XCTAssertFalse(showsCheckboxes(optionIsPressed: false))
    }

    func testFastestConnectionBadgesMirrorCLIDurationComparison() {
        let connections = [
            connection(id: "slower", duration: "3 h 40 min"),
            connection(id: "fastest-hours", duration: "3 hod 15 min"),
            connection(id: "fastest-minutes", duration: "195 min"),
            connection(id: "unknown", duration: "unknown"),
        ]

        XCTAssertEqual(
            ConnectionResultsPresentation.shortestConnectionIDs(in: connections),
            Set(["fastest-hours", "fastest-minutes"])
        )
        XCTAssertTrue(
            ConnectionResultsPresentation.shortestConnectionIDs(
                in: [connection(id: "unknown", duration: "unknown")]
            ).isEmpty
        )
    }

    func testConnectionTransferSummaryLocalizesServiceChangesWithoutCountingWalks() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        var result = connection(id: "transfer-count")
        let ride = TransitConnectionLeg(
            name: "R 879",
            transportMode: .train,
            departureTime: result.departureTime,
            fromStation: result.departureStation,
            arrivalTime: result.arrivalTime,
            toStation: result.arrivalStation
        )
        var walk = ride
        walk.transportMode = .walk

        XCTAssertNil(ConnectionResultsPresentation.transferSummary(for: result, bundle: czech))
        result.legs = [walk]
        XCTAssertEqual(ConnectionResultsPresentation.transferSummary(for: result, bundle: czech), "bez přestupu")

        for (count, czechLabel, englishLabel) in [
            (0, "bez přestupu", "no transfers"),
            (1, "1 přestup", "1 transfer"),
            (2, "2 přestupy", "2 transfers"),
            (4, "4 přestupy", "4 transfers"),
            (5, "5 přestupů", "5 transfers"),
        ] {
            result.legs = [walk] + (0...count).flatMap { _ in [ride, walk] }
            XCTAssertEqual(ConnectionResultsPresentation.transferSummary(for: result, bundle: czech), czechLabel)
            XCTAssertEqual(ConnectionResultsPresentation.transferSummary(for: result, bundle: english), englishLabel)
        }
    }

    func testConnectionBadgesUseSFSymbolsAndLocalizedLabels() throws {
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))

        XCTAssertEqual(ConnectionBadgeKind.direct.systemImage, "arrow.right")
        XCTAssertEqual(ConnectionBadgeKind.shortest.systemImage, "bolt.fill")
        for kind in [ConnectionBadgeKind.direct, .shortest] {
            XCTAssertNotNil(NSImage(systemSymbolName: kind.systemImage, accessibilityDescription: nil))
        }
        XCTAssertEqual(ConnectionBadgeKind.direct.label(bundle: english), "Direct")
        XCTAssertEqual(ConnectionBadgeKind.shortest.label(bundle: english), "Shortest")
        XCTAssertEqual(ConnectionBadgeKind.direct.label(bundle: czech), "Přímé")
        XCTAssertEqual(ConnectionBadgeKind.shortest.label(bundle: czech), "Nejrychlejší")
    }

    func testConnectionBadgesFollowTheGlobalVisibilityPreference() {
        XCTAssertEqual(
            ConnectionBadgePresentation.visibleKinds(
                showsBadges: false,
                isDirect: true,
                isShortest: true
            ),
            []
        )
        XCTAssertEqual(
            ConnectionBadgePresentation.visibleKinds(
                showsBadges: true,
                isDirect: true,
                isShortest: true
            ),
            [.direct, .shortest]
        )
        XCTAssertEqual(
            ConnectionBadgePresentation.visibleKinds(
                showsBadges: true,
                isDirect: false,
                isShortest: true
            ),
            [.shortest]
        )
    }

    func testItemDetailsFollowTheGlobalVisibilityPreference() {
        XCTAssertNil(
            ResultMetadata.visible(
                showsDetails: false,
                "Czech Railways",
                "Delay 12 min",
                "Zone P",
                "Track 2",
                "0 km"
            )
        )
        XCTAssertEqual(
            ResultMetadata.visible(
                showsDetails: true,
                "Czech Railways",
                "Delay 12 min",
                "Zone P",
                "Track 2",
                "0 km"
            ),
            "Czech Railways · Delay 12 min · Zone P · Track 2 · 0 km"
        )
    }

    func testCompactStopDetailsUseRawValuesAndLocalizedHelpInSymbolMode() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let czechValues = ResultMetadata.compactStation(
            tariffZone: " 50, 51 ",
            platform: "2",
            track: "3",
            platformTrack: " 2 / 3 ",
            bundle: czech
        )
        XCTAssertEqual(
            czechValues,
            [
                ResultMetadata.CompactItem(
                    text: "50,51",
                    helpText: "zóny 50 a\u{00A0}51"
                ),
                ResultMetadata.CompactItem(
                    text: "2/3",
                    helpText: "nástupiště 2, kolej 3"
                ),
            ]
        )
        XCTAssertEqual(
            ResultMetadata.compactStation(
                tariffZone: "50",
                platform: "2",
                track: "3",
                bundle: czech
            ),
            [
                ResultMetadata.CompactItem(text: "50", helpText: "zóna 50"),
                ResultMetadata.CompactItem(
                    text: "2/3",
                    helpText: "nástupiště 2, kolej 3"
                ),
            ]
        )
        XCTAssertEqual(
            ResultMetadata.compactStationTimetable(
                tariffZone: "50,51",
                platform: "1",
                bundle: czech
            ),
            [
                ResultMetadata.CompactItem(
                    text: "50,51",
                    helpText: "zóny 50 a\u{00A0}51"
                ),
                ResultMetadata.CompactItem(text: "1", helpText: "stanoviště 1"),
            ]
        )
        XCTAssertEqual(
            ResultMetadata.compactStation(
                tariffZone: "50,51",
                platform: nil,
                platformTrack: "2/3",
                bundle: english
            ),
            [
                ResultMetadata.CompactItem(
                    text: "50,51",
                    helpText: "Zones 50 and 51"
                ),
                ResultMetadata.CompactItem(
                    text: "2/3",
                    helpText: "Platform 2, track 3"
                ),
            ]
        )

        XCTAssertEqual(
            ResultMetadata.compactStopValues(
                showsDetails: true,
                showsSymbolsAsText: false,
                czechValues
            ),
            czechValues
        )
        XCTAssertTrue(ResultMetadata.compactStopValues(
            showsDetails: false,
            showsSymbolsAsText: false,
            czechValues
        ).isEmpty)
        XCTAssertTrue(ResultMetadata.compactStopValues(
            showsDetails: true,
            showsSymbolsAsText: true,
            czechValues
        ).isEmpty)
    }

    func testConnectionLegDetailsOmitTariffZonesAndTheCompactDeparturePlatform() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        var leg = IDOSConnectionLeg(
            name: "R 879 Svitava",
            transportMode: .train,
            departureTime: "12:00",
            fromStation: "Praha hl.n.",
            fromTariffZone: "ambiguous-from-zone",
            fromPlatform: "4",
            arrivalTime: "14:30",
            toStation: "Brno hl.n.",
            toTariffZone: "ambiguous-to-zone",
            carrier: "Czech Railways",
            delay: "Departure tends to be on time"
        )

        let historical = ResultMetadata.punctuality(leg.delay)
        let metadata = ResultMetadata.connectionLeg(leg, punctuality: historical, showsDetails: true)

        XCTAssertEqual(metadata, "Czech Railways")
        XCTAssertFalse(metadata?.contains("ambiguous-from-zone") ?? true)
        XCTAssertFalse(metadata?.contains("ambiguous-to-zone") ?? true)
        XCTAssertEqual(
            ResultMetadata.compactConnectionPlatform(leg, bundle: czech),
            ResultMetadata.CompactItem(text: "4", helpText: "nástupiště 4")
        )
        XCTAssertNil(ResultMetadata.connectionLeg(leg, punctuality: historical, showsDetails: false))

        leg.delay = "Current delay of 23 minutes"
        let current = ResultMetadata.punctuality(leg.delay)
        XCTAssertEqual(
            ResultMetadata.connectionLeg(leg, punctuality: current, showsDetails: true),
            "Czech Railways"
        )
    }

    func testConnectionLegPlatformsOfferCompleteLocalizedTextAndCompactFallback() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let train = IDOSConnectionLeg(
            name: "S6",
            transportMode: .train,
            departureTime: "18:01",
            fromStation: "Frýdek-Místek",
            fromPlatform: " 2 / 3 ",
            arrivalTime: "18:29",
            toStation: "Ostrava-Stodolní"
        )
        var bus = train
        bus.transportMode = .bus
        bus.fromPlatform = "2/3"

        XCTAssertNil(ResultMetadata.connectionLeg(train, punctuality: nil, showsDetails: true))
        XCTAssertNil(ResultMetadata.connectionLeg(bus, punctuality: nil, showsDetails: true))
        XCTAssertEqual(
            ResultMetadata.compactConnectionPlatform(train, bundle: czech),
            ResultMetadata.CompactItem(
                text: "2/3",
                helpText: "nástupiště 2, kolej 3"
            )
        )
        XCTAssertEqual(
            ResultMetadata.compactConnectionPlatform(bus, bundle: czech),
            ResultMetadata.CompactItem(text: "2/3", helpText: "nástupiště 2/3")
        )
        XCTAssertEqual(
            ResultMetadata.platformTrackDescription("2/3/4"),
            AppLocalization.string("platform/track %@", "2/3/4")
        )
        XCTAssertEqual(
            ResultMetadata.station(
                tariffZone: nil,
                platform: "2",
                track: "3",
                platformTrack: "2/3"
            ),
            [
                AppLocalization.string("Platform %@", "2"),
                AppLocalization.string("track %@", "3"),
            ].joined(separator: " ")
        )
        XCTAssertEqual(
            ResultMetadata.station(
                tariffZone: nil,
                platform: "2",
                track: "3"
            ),
            [
                AppLocalization.string("Platform %@", "2"),
                AppLocalization.string("track %@", "3"),
            ].joined(separator: " ")
        )
    }

    func testAdaptiveConnectionPlatformPrefersFullTextAndKeepsAOneLineFallback() {
        let value = ResultMetadata.CompactItem(
            text: "2/3",
            helpText: "nástupiště 2, kolej 3"
        )
        let preferred = NSHostingView(
            rootView: AdaptiveConnectionPlatform(value: value)
                .fixedSize()
        )
        let constrained = NSHostingView(
            rootView: AdaptiveConnectionPlatform(value: value)
                .frame(width: 30)
        )
        let fullLabel = NSHostingView(
            rootView: Text(verbatim: value.helpText)
                .font(.caption)
                .fixedSize()
        )
        let compactLabel = NSHostingView(
            rootView: Text(verbatim: value.text)
                .font(.caption)
                .fixedSize()
        )

        XCTAssertEqual(
            preferred.fittingSize.width,
            fullLabel.fittingSize.width,
            accuracy: 0.5
        )
        XCTAssertGreaterThan(fullLabel.fittingSize.width, 30)
        XCTAssertLessThan(compactLabel.fittingSize.width, 30)
        XCTAssertEqual(
            constrained.fittingSize.height,
            preferred.fittingSize.height,
            accuracy: 0.5
        )
        XCTAssertLessThan(constrained.fittingSize.height, 24)
    }

    func testServiceInformationUsesSymbolsUntilTheSharedTextPreferenceIsEnabled() throws {
        let information = [
            IDOSServiceInformation(text: "Train also consists of 1st class coaches"),
            IDOSServiceInformation(text: "Carriage with a wireless internet connection"),
            IDOSServiceInformation(text: "Carriage of registered luggage (until full capacity)"),
            IDOSServiceInformation(text: "spoj je obsluhován nízkopodlažním vozidlem"),
        ]
        let presentation = ServiceInformationPresentation(values: information)
        let labels = ["first-class seating also available", "carriage with Wi-Fi",
                      "carriage of registered luggage (until full capacity)", "low-floor service"]
            .map { AppLocalization.string($0) }

        XCTAssertEqual(
            presentation.content(showsText: SymbolTextPreference.defaultValue),
            "1️⃣ 🛜 🚲 ♿"
        )
        XCTAssertEqual(
            presentation.content(showsText: true),
            labels.joined(separator: " · ")
        )
        XCTAssertEqual(presentation.accessibilityLabel, labels.joined(separator: ". "))
        XCTAssertEqual(presentation.helpText, labels.joined(separator: "\n"))

        let compactView = NSHostingView(
            rootView: ServiceInformationSummary(values: information, showsText: false)
        )
        compactView.frame = NSRect(x: 0, y: 0, width: 240, height: 40)
        compactView.layoutSubtreeIfNeeded()
        XCTAssertEqual(
            compactView.allDescendantViews.compactMap { $0 as? OptionClickCaptureView }.count,
            information.count
        )

        let accessibilityInformation = IDOSServiceInformation(text: "bezbariérový spoj")
        let rule = ServiceInformationRulePresentation(information: accessibilityInformation)
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        XCTAssertEqual(
            rule.explanation(bundle: czech),
            "Použité pravidlo: obsahuje „bezbarierovy spoj“."
        )
        XCTAssertEqual(
            rule.explanation(bundle: english),
            "Matched rule: contains “bezbarierovy spoj”."
        )
    }

    func testStopNotesUseSymbolsUntilTheSharedTextPreferenceIsEnabled() throws {
        let notes = [
            "zastávka na znamení",
            "wheelchair accessible stop",
            "železniční stanice",
            "přestup na Metro",
            "Traffic restrictions",
            "Board using the front door",
        ]

        let compact = StopNotePresentation(
            notes: notes,
            showsText: SymbolTextPreference.defaultValue
        )
        XCTAssertEqual(
            compact.symbols.map(\.emoji),
            ["🔔", "♿", "🚉", "🚇", "🚧"]
        )
        XCTAssertEqual(compact.symbols.map(\.note), Array(notes.prefix(5)))
        XCTAssertEqual(
            compact.symbols.map(\.matchedRule),
            [
                "na znameni",
                "wheelchair accessible",
                "zeleznicni stanice",
                "metro",
                "traffic restriction",
            ]
        )
        XCTAssertEqual(compact.textNotes, ["Board using the front door"])

        let signalSymbol = try XCTUnwrap(compact.symbols.first)
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        XCTAssertEqual(
            signalSymbol.ruleExplanation(bundle: czech),
            "Použité pravidlo: obsahuje „na znameni“."
        )
        XCTAssertEqual(
            signalSymbol.ruleExplanation(bundle: english),
            "Matched rule: contains “na znameni”."
        )

        let textual = StopNotePresentation(notes: notes, showsText: true)
        XCTAssertTrue(textual.symbols.isEmpty)
        XCTAssertEqual(textual.textNotes, notes)
    }

    func testStopNotesIdentifyReplacementBusStopsInBothIDOSLanguages() {
        let notes = ["Náhradní autobusová doprava", "Replacement bus service"]
        let presentation = StopNotePresentation(notes: notes, showsText: false)

        XCTAssertEqual(presentation.symbols.map(\.emoji), ["🚌", "🚌"])
        XCTAssertEqual(presentation.symbols.map(\.note), notes)
        XCTAssertTrue(presentation.textNotes.isEmpty)
    }

    func testRenderedStopNoteOptionClickOpensRulePopover() throws {
        let symbol = try XCTUnwrap(
            StopNotePresentation(notes: ["zastávka na znamení"], showsText: false).symbols.first
        )
        let hostingView = NSHostingView(
            rootView: StopNoteSymbols(values: [symbol])
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 120, height: 40)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        defer {
            window.childWindows?.forEach { $0.close() }
            window.orderOut(nil)
        }
        hostingView.layoutSubtreeIfNeeded()
        let clickView = try XCTUnwrap(
            hostingView.allDescendantViews.compactMap { $0 as? OptionClickCaptureView }.first
        )
        let clickLocation = clickView.convert(
            NSPoint(x: clickView.bounds.midX, y: clickView.bounds.midY),
            to: nil
        )
        let ordinaryClick = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: clickLocation,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))
        let optionClick = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: clickLocation,
            modifierFlags: [.option],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1
        ))
        let commandClick = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: clickLocation,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 1
        ))

        XCTAssertFalse(OptionClickCaptureView.handles(ordinaryClick))
        XCTAssertTrue(OptionClickCaptureView.handles(optionClick))
        XCTAssertFalse(OptionClickCaptureView.handles(commandClick))
        XCTAssertTrue(ModifierClickCaptureView.handles(
            commandClick,
            requiredModifierFlags: .command
        ))
        XCTAssertGreaterThan(clickView.frame.width, 0)
        XCTAssertGreaterThan(clickView.frame.height, 0)
        XCTAssertFalse(clickView.captures(ordinaryClick))
        XCTAssertTrue(clickView.captures(optionClick))
        XCTAssertNil(clickView.hitTest(NSPoint(x: 1, y: 1)))

        XCTAssertIdentical(clickView.process(ordinaryClick), ordinaryClick)
        XCTAssertTrue(window.childWindows?.isEmpty ?? true)

        XCTAssertNil(clickView.process(optionClick))
        for _ in 0..<100 where window.childWindows?.isEmpty ?? true {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(window.childWindows?.isEmpty ?? true)
    }

    func testLinkedServiceInformationPopoverUsesTheOptionClickLocationWithoutConsumingIt() throws {
        var capturedAnchor: UnitPoint?
        let anchorView = OptionClickCaptureView(consumesEvent: false) { anchor in
            capturedAnchor = anchor
        }
        anchorView.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        let window = NSWindow(
            contentRect: anchorView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = anchorView
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let localClick = NSPoint(x: 30, y: 25)
        let click = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: anchorView.convert(localClick, to: nil),
            modifierFlags: [.option],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        ))

        XCTAssertIdentical(anchorView.process(click), click)
        let anchor = try XCTUnwrap(capturedAnchor)
        XCTAssertEqual(anchor.x, 0.15, accuracy: 0.000_001)
        XCTAssertEqual(anchor.y, 0.25, accuracy: 0.000_001)
    }

    func testBilingualStopNamesStyleThePolishNameInsideParentheses() throws {
        for name in ["Český Těšín (Czeski Cieszyn)", "Třinec centrum (Trzyniec Centrum)", "Návsí (Nawsie)"] {
            let presented = StopNamePresentation.attributedName(name)
            let alternate = try XCTUnwrap(presented.runs.last)
            let nameStart = try XCTUnwrap(name.lastIndex(of: "("))

            XCTAssertEqual(String(presented.characters), name)
            XCTAssertEqual(String(presented[alternate.range].characters), String(name[nameStart...]))
            XCTAssertEqual(alternate.swiftUI.font, .callout)
            XCTAssertEqual(alternate.swiftUI.foregroundColor, .secondary)
            XCTAssertNil(presented.runs.first?.swiftUI.font)
            XCTAssertNil(presented.runs.first?.swiftUI.foregroundColor)
        }

        for name in ["Karviná hl.n.", "Praha (Letiště Václava Havla)", "Návsí (MHD)", "Čadca (Nawsie)"] {
            XCTAssertEqual(StopNamePresentation.attributedName(name), AttributedString(name))
        }
    }

    func testRenderedServiceStopAlignsItsMarkerAndTitleWithoutDetails() throws {
        let row = ServiceStopRow(
            stop: IDOSServiceStop(name: "Ostrava střed", departureTime: "15:24"),
            isFirst: true,
            isLast: true,
            hasHighlight: false,
            isHighlighted: false,
            isHighlightBoundary: false,
            topIsHighlighted: false,
            bottomIsHighlighted: false,
            highlightedColor: .blue,
            showsItemDetails: false,
            showsStopNoteText: false
        )
        let hostingView = NSHostingView(
            rootView: row
                .frame(width: 320)
                .background(Color.white)
                .environment(\.colorScheme, .light)
        )
        hostingView.frame = NSRect(origin: .zero, size: hostingView.fittingSize)
        hostingView.layoutSubtreeIfNeeded()

        let bitmap = try XCTUnwrap(
            hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
        )
        hostingView.cacheDisplay(in: hostingView.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / hostingView.bounds.width
        let markerBounds = try XCTUnwrap(
            inkBounds(
                in: bitmap,
                xRange: Int(8 * scale)..<Int(30 * scale),
                maximumBrightness: 0.9
            )
        )
        let titleBounds = try XCTUnwrap(
            inkBounds(
                in: bitmap,
                xRange: Int(34 * scale)..<Int(220 * scale),
                maximumBrightness: 0.6
            )
        )
        let completeInkBounds = try XCTUnwrap(
            inkBounds(
                in: bitmap,
                xRange: 0..<bitmap.pixelsWide,
                maximumBrightness: 0.9
            )
        )

        XCTAssertEqual(markerBounds.midY, titleBounds.midY, accuracy: 2 * scale)
        XCTAssertGreaterThanOrEqual(
            completeInkBounds.minX / scale,
            ServiceStopTimelineLayout.rowHorizontalPadding - 2
        )
        XCTAssertGreaterThanOrEqual(
            CGFloat(bitmap.pixelsWide - 1) / scale - completeInkBounds.maxX / scale,
            ServiceStopTimelineLayout.rowHorizontalPadding - 2
        )
        XCTAssertGreaterThanOrEqual(completeInkBounds.minY / scale, 4)
        XCTAssertGreaterThanOrEqual(
            CGFloat(bitmap.pixelsHigh - 1) / scale - completeInkBounds.maxY / scale,
            4
        )
    }

    func testServiceStopDetailsMoveInlineWhileSymbolsRemainCompact() {
        let stop = IDOSServiceStop(
            name: "Praha hl.n.",
            tariffZone: "P,0,B",
            platformTrack: "2/3"
        )
        func renderedHeight(showsDetails: Bool, showsSymbolsAsText: Bool) -> CGFloat {
            let row = ServiceStopRow(
                stop: stop,
                isFirst: true,
                isLast: true,
                hasHighlight: false,
                isHighlighted: false,
                isHighlightBoundary: false,
                topIsHighlighted: false,
                bottomIsHighlighted: false,
                highlightedColor: .blue,
                showsItemDetails: showsDetails,
                showsStopNoteText: showsSymbolsAsText
            )
            return NSHostingView(rootView: row.frame(width: 500)).fittingSize.height
        }

        let hiddenHeight = renderedHeight(showsDetails: false, showsSymbolsAsText: false)
        let compactHeight = renderedHeight(showsDetails: true, showsSymbolsAsText: false)
        let expandedHeight = renderedHeight(showsDetails: true, showsSymbolsAsText: true)

        XCTAssertEqual(compactHeight, hiddenHeight, accuracy: 1)
        XCTAssertGreaterThan(expandedHeight, compactHeight)
    }

    func testAdaptiveConnectionBadgeStaysOneLineAtCompactWidth() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let full = NSHostingView(
            rootView: AdaptiveConnectionBadge(kind: .shortest, bundle: czech)
                .frame(width: 130)
        )
        let compact = NSHostingView(
            rootView: AdaptiveConnectionBadge(kind: .shortest, bundle: czech)
                .frame(width: 32)
        )

        XCTAssertEqual(compact.fittingSize.height, full.fittingSize.height, accuracy: 0.5)
        XCTAssertLessThan(compact.fittingSize.height, 30)
    }

    func testCollapsedSearchSummariesPreserveSubmittedQueryContext() {
        let connection = SearchSummaryPresentation.connection(
            from: " Praha ",
            to: " Brno ",
            timetable: "Vlaky",
            date: "16.7.2026",
            time: "14:30",
            mode: "Odjezd",
            via: ["", "Jihlava"],
            transferLimit: "Jen přímé"
        )
        let arrival = SearchSummaryPresentation.connection(
            from: "Praha",
            to: "Brno",
            timetable: "Vlaky",
            date: "16.7.2026",
            time: "15:00",
            mode: "Příjezd",
            via: [],
            transferLimit: ""
        )
        let departures = SearchSummaryPresentation.station(
            name: " Ostrava-Svinov ",
            timetable: "ODIS",
            date: "16.7.2026",
            time: "15:00",
            mode: "Odjezdy"
        )

        XCTAssertEqual(connection.title, "Praha → Brno")
        XCTAssertEqual(
            connection.details,
            ["Vlaky", "Odjezd 16.7.2026 14:30", AppLocalization.string("via %@", "Jihlava"), "Jen přímé"]
        )
        XCTAssertEqual(arrival.detailText, "Vlaky · Příjezd 16.7.2026 15:00")
        XCTAssertEqual(departures.title, "Ostrava-Svinov")
        XCTAssertEqual(departures.detailText, "ODIS · 16.7.2026 15:00 · Odjezdy")
    }

    func testToolbarOffersExactlyTheThreeIDOSSearchModes() {
        XCTAssertEqual(AppSection.allCases, [.connections, .departures, .stationTimetables])
        XCTAssertEqual(AppWindow.connectionDetail, "connection-detail")
    }

    func testSearchModesFollowTheActiveDataSourceCapabilities() {
        let descriptor = TransitDataSourceDescriptor(
            id: "limited",
            displayName: "Limited Transit",
            capabilities: [.departures, .stationTimetables]
        )

        XCTAssertEqual(
            AppSection.available(for: descriptor),
            [.departures, .stationTimetables]
        )
    }

    func testMainWindowSceneValueKeepsSameProviderWindowsDistinctAndRestorable() throws {
        let stationTimetableSelection = StationTimetableSelection(
            timetable: IDOSTimetable(slug: "pid", displayName: "PID"),
            municipality: nil,
            line: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš",
            serviceDate: TransitDate(year: 2026, month: 9, day: 11),
            wholeWeek: false
        )
        let first = MainWindowSceneValue(
            id: UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!,
            dataSourceID: .idos,
            initialStationTimetableSelection: stationTimetableSelection
        )
        let second = MainWindowSceneValue(
            id: UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!,
            dataSourceID: .idos
        )

        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.dataSourceID, second.dataSourceID)
        XCTAssertNil(second.initialConnectionSelection)
        XCTAssertNil(second.initialStationTimetableSelection)
        XCTAssertNil(second.initialDepartureSelection)
        XCTAssertNil(second.initialDepartureSearchTransferID)
        XCTAssertEqual(
            try JSONDecoder().decode(
                MainWindowSceneValue.self,
                from: JSONEncoder().encode(first)
            ),
            first
        )
    }

    func testLastClosedMainWindowDataSourceIgnoresMockAndRejectsRemovedSources() throws {
        let suiteName = "cz.glutexo.kastan.tests.last-closed.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.removePersistentDomain(forName: suiteName)

        let preference = LastClosedMainWindowDataSource(defaults: defaults)
        XCTAssertEqual(
            preference.resolvedDataSourceID(in: .builtIn),
            TransitDataSourceID.idos
        )

        preference.remember(.idos)
        preference.remember(.mock)
        XCTAssertEqual(preference.dataSourceID, .idos)
        XCTAssertEqual(
            LastClosedMainWindowDataSource(defaults: defaults)
                .resolvedDataSourceID(in: .builtIn),
            TransitDataSourceID.idos
        )

        defaults.set(
            TransitDataSourceID.mock.rawValue,
            forKey: LastClosedMainWindowDataSource.storageKey
        )
        let migratedPreference = LastClosedMainWindowDataSource(defaults: defaults)
        XCTAssertNil(migratedPreference.dataSourceID)
        XCTAssertNil(defaults.string(forKey: LastClosedMainWindowDataSource.storageKey))
        XCTAssertEqual(migratedPreference.resolvedDataSourceID(in: .builtIn), .idos)

        defaults.set("removed-provider", forKey: LastClosedMainWindowDataSource.storageKey)
        XCTAssertEqual(
            LastClosedMainWindowDataSource(defaults: defaults)
                .resolvedDataSourceID(in: .builtIn),
            TransitDataSourceID.idos
        )
    }

    func testMainWindowCloseObserverRecordsOnlyItsWindowAtActualCloseTime() {
        let observedWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let otherWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        var currentDataSourceID = TransitDataSourceID.idos
        var recordedDataSourceIDs: [TransitDataSourceID] = []
        let coordinator = MainWindowCloseObserver.Coordinator {
            recordedDataSourceIDs.append(currentDataSourceID)
        }
        coordinator.install(on: observedWindow)

        NotificationCenter.default.post(
            name: NSWindow.willCloseNotification,
            object: otherWindow
        )
        XCTAssertTrue(recordedDataSourceIDs.isEmpty)

        currentDataSourceID = .mock
        NotificationCenter.default.post(
            name: NSWindow.willCloseNotification,
            object: observedWindow
        )
        XCTAssertEqual(recordedDataSourceIDs, [.mock])

        coordinator.uninstall()
        NotificationCenter.default.post(
            name: NSWindow.willCloseNotification,
            object: observedWindow
        )
        XCTAssertEqual(recordedDataSourceIDs, [.mock])
    }

    func testWindowCommandPolicyCountsOnlyRegularSourcesAndKeepsShortcutsRegular() throws {
        let idos = AppSourceSelectionTestSource(
            id: .idos,
            name: "IDOS",
            timetableIdentifier: "idos",
            capabilities: [.timetables, .connections]
        )
        let municipal = AppSourceSelectionTestSource(
            id: "municipal",
            name: "Municipal Transit",
            timetableIdentifier: "municipal",
            capabilities: [.timetables, .departures]
        )
        let mock = AppSourceSelectionTestSource(
            id: .mock,
            name: "Kaštan Mock",
            timetableIdentifier: "mock",
            capabilities: [.timetables, .connections]
        )
        let singleRegularRegistry = try TransitDataSourceRegistry(
            dataSources: [idos],
            defaultDataSourceID: .idos,
            explicitDataSources: [mock]
        )
        let multipleRegularRegistry = try TransitDataSourceRegistry(
            dataSources: [municipal, idos],
            defaultDataSourceID: .idos,
            explicitDataSources: [mock]
        )
        let singlePolicy = AppWindowCommandPolicy(registry: singleRegularRegistry)
        let multiplePolicy = AppWindowCommandPolicy(registry: multipleRegularRegistry)

        XCTAssertFalse(singlePolicy.usesProviderSubmenus)
        XCTAssertEqual(singlePolicy.regularDataSources.map(\.id), [.idos])
        XCTAssertEqual(singlePolicy.mockDataSource?.id, .mock)
        XCTAssertTrue(multiplePolicy.usesProviderSubmenus)
        XCTAssertEqual(
            multiplePolicy.preferredRegularDataSourceID(
                focusedDataSourceID: "municipal",
                lastClosedDataSourceID: .idos
            ),
            "municipal"
        )
        XCTAssertEqual(
            multiplePolicy.preferredRegularDataSourceID(
                focusedDataSourceID: .mock,
                lastClosedDataSourceID: "municipal"
            ),
            "municipal"
        )
        XCTAssertEqual(
            multiplePolicy.preferredRegularDataSourceID(
                focusedDataSourceID: .mock,
                lastClosedDataSourceID: .mock
            ),
            TransitDataSourceID.idos
        )
    }

    func testExplicitMockCanInitializeAWindowButCannotEnterOrdinaryPickersOrFavorites() throws {
        let idos = AppSourceSelectionTestSource(
            id: .idos,
            name: "IDOS",
            timetableIdentifier: "idos",
            capabilities: [.timetables, .connections]
        )
        let municipal = AppSourceSelectionTestSource(
            id: "municipal",
            name: "Municipal Transit",
            timetableIdentifier: "municipal",
            capabilities: [.timetables, .departures]
        )
        let mock = AppSourceSelectionTestSource(
            id: .mock,
            name: "Kaštan Mock",
            timetableIdentifier: "mock",
            capabilities: [.timetables, .connections]
        )
        let registry = try TransitDataSourceRegistry(
            dataSources: [municipal, idos],
            defaultDataSourceID: .idos,
            explicitDataSources: [mock]
        )
        let selection = AppDataSourceSelection(
            registry: registry,
            initialDataSourceID: .mock
        )

        XCTAssertEqual(selection.selectedDataSourceID, .mock)
        XCTAssertFalse(selection.showsSourceSelector)
        XCTAssertEqual(Set(selection.timetables.map(\.dataSourceID)), [.idos, "municipal"])
        XCTAssertFalse(selection.selectDataSource(.mock))

        var section = AppSection.connections
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: Binding(get: { section }, set: { section = $0 }),
            dataSourceSelection: .constant(.mock),
            dataSourceDescriptors: registry.descriptors,
            allowsDataSourceSelection: selection.showsSourceSelector
        )
        XCTAssertFalse(
            coordinator.toolbarDefaultItemIdentifiers(coordinator.toolbar).contains(.dataSource)
        )
        XCTAssertNil(coordinator.toolbar(
            coordinator.toolbar,
            itemForItemIdentifier: .dataSource,
            willBeInsertedIntoToolbar: true
        ))

        XCTAssertTrue(selection.selectDataSource("municipal"))
        XCTAssertEqual(selection.selectedDataSourceID, "municipal")
        XCTAssertFalse(selection.selectDataSource(.mock))
    }

    func testMainWindowDataSourceSelectionStartsAtRegistryDefaultAndRebuildsProviderState() throws {
        let idos = AppSourceSelectionTestSource(
            id: .idos,
            name: "IDOS",
            timetableIdentifier: "shared",
            capabilities: [.timetables, .connections]
        )
        let municipal = AppSourceSelectionTestSource(
            id: "municipal",
            name: "Municipal Transit",
            timetableIdentifier: "shared",
            capabilities: [.timetables, .departures]
        )
        let registry = try TransitDataSourceRegistry(
            dataSources: [municipal, idos],
            defaultDataSourceID: .idos
        )
        let selection = AppDataSourceSelection(registry: registry)
        let otherWindowSelection = AppDataSourceSelection(registry: registry)
        let idosWorkspace = selection.workspace
        idosWorkspace.connectionsModel.from = "Provider-owned state"

        XCTAssertEqual(selection.selectedDataSourceID, .idos)
        XCTAssertTrue(selection.showsSourceSelector)
        XCTAssertEqual(selection.timetables.map(\.identifier), ["shared", "shared"])
        XCTAssertEqual(Set(selection.timetables.map(\.appIdentity)).count, 2)
        XCTAssertTrue(selection.selectDataSource("municipal"))
        XCTAssertEqual(selection.selectedDataSourceID, "municipal")
        XCTAssertEqual(otherWindowSelection.selectedDataSourceID, .idos)
        XCTAssertNotIdentical(selection.workspace, otherWindowSelection.workspace)
        XCTAssertNotIdentical(selection.workspace, idosWorkspace)
        XCTAssertEqual(selection.workspace.availableSections, [.departures])
        XCTAssertEqual(selection.workspace.connectionsModel.from, "")

        let municipalWorkspace = selection.workspace
        XCTAssertFalse(selection.selectDataSource("missing"))
        XCTAssertIdentical(selection.workspace, municipalWorkspace)
        XCTAssertTrue(selection.selectDataSource(.idos))
        XCTAssertNotIdentical(selection.workspace, idosWorkspace)
        XCTAssertNotIdentical(selection.workspace, municipalWorkspace)
        XCTAssertEqual(selection.workspace.connectionsModel.from, "")
    }

    func testSingleSourceWindowOmitsSourceSelectorAndFavoritesNeedNoProviderSubtitle() throws {
        let idos = AppSourceSelectionTestSource(
            id: .idos,
            name: "IDOS",
            timetableIdentifier: "shared",
            capabilities: [.timetables, .connections]
        )
        let registry = try TransitDataSourceRegistry(
            dataSources: [idos],
            defaultDataSourceID: .idos
        )
        let selection = AppDataSourceSelection(registry: registry)
        let presentation = FavoriteTimetableSourcePresentation(
            descriptors: registry.descriptors
        )

        XCTAssertFalse(selection.showsSourceSelector)
        XCTAssertNil(presentation.sourceName(for: idos.defaultTimetable))

        var section = AppSection.connections
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: Binding(get: { section }, set: { section = $0 }),
            dataSourceDescriptors: registry.descriptors
        )
        XCTAssertFalse(
            coordinator.toolbarDefaultItemIdentifiers(coordinator.toolbar).contains(.dataSource)
        )
        XCTAssertNil(coordinator.toolbar(
            coordinator.toolbar,
            itemForItemIdentifier: .dataSource,
            willBeInsertedIntoToolbar: true
        ))
    }

    func testMultiSourceToolbarSelectsProviderAndRefreshesSupportedModes() throws {
        let descriptors = [
            TransitDataSourceDescriptor(
                id: .idos,
                displayName: "IDOS",
                capabilities: [.connections]
            ),
            TransitDataSourceDescriptor(
                id: "municipal",
                displayName: "Municipal Transit",
                capabilities: [.departures]
            ),
        ]
        var sourceID = TransitDataSourceID.idos
        var section = AppSection.connections
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: Binding(get: { section }, set: { section = $0 }),
            sections: [.connections],
            dataSourceSelection: Binding(get: { sourceID }, set: { sourceID = $0 }),
            dataSourceDescriptors: descriptors
        )

        XCTAssertEqual(
            coordinator.toolbarDefaultItemIdentifiers(coordinator.toolbar).first,
            .dataSource
        )
        let sourceItem = try XCTUnwrap(coordinator.toolbar(
            coordinator.toolbar,
            itemForItemIdentifier: .dataSource,
            willBeInsertedIntoToolbar: true
        ))
        let sourceControl = try XCTUnwrap(sourceItem.view as? NSPopUpButton)
        XCTAssertEqual(sourceControl.itemTitles, ["IDOS", "Municipal Transit"])

        sourceControl.selectItem(at: 1)
        sourceControl.sendAction(sourceControl.action, to: sourceControl.target)
        XCTAssertEqual(sourceID, "municipal")

        coordinator.toolbar.insertItem(withItemIdentifier: .searchMode, at: 0)
        section = .departures
        coordinator.update(
            selection: Binding(get: { section }, set: { section = $0 }),
            sections: [.departures],
            dataSourceSelection: Binding(get: { sourceID }, set: { sourceID = $0 }),
            dataSourceDescriptors: descriptors
        )
        let modeControl = try XCTUnwrap(
            coordinator.toolbar.items.first { $0.itemIdentifier == .searchMode }?.view
                as? NSSegmentedControl
        )
        XCTAssertEqual(modeControl.segmentCount, 1)
        XCTAssertEqual(modeControl.label(forSegment: 0), AppLocalization.string("Departures"))

        let presentation = FavoriteTimetableSourcePresentation(descriptors: descriptors)
        let municipalTimetable = TransitTimetable(
            dataSourceID: "municipal",
            identifier: "shared",
            displayName: "Shared"
        )
        XCTAssertEqual(presentation.sourceName(for: municipalTimetable), "Municipal Transit")
    }

    func testConnectionOptionEditorsFollowTheProviderContract() {
        let limited = AppSourceSelectionTestSource(
            id: "limited",
            name: "Limited",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.via, .maximumWalkingTime]
        )
        let model = ConnectionsViewModel(client: limited)
        let firstID = model.journeyOptions[0].id

        XCTAssertEqual(model.supportedJourneyOptionKinds, [.via, .walkingDistances])
        XCTAssertEqual(model.supportedWalkingConstraints, [.maximumWalkingTime])
        XCTAssertEqual(
            model.availableJourneyOptionKinds(for: firstID),
            [.via, .walkingDistances]
        )
        XCTAssertFalse(model.supportsOnlyDirect)
        model.setOnlyDirect(true)
        XCTAssertFalse(model.onlyDirect)
        model.setJourneyOptionKind(.transfers, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].kind, .via)
        XCTAssertTrue(model.transferLimitLabel.isEmpty)
        model.setJourneyOptionKind(.walkingDistances, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].kind, .walkingDistances)
        XCTAssertEqual(model.journeyOptions[0].walkingConstraint, .maximumWalkingTime)
        model.setWalkingConstraint(.maximumCityWalkingTime, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].walkingConstraint, .maximumWalkingTime)

        let requirementLimited = AppSourceSelectionTestSource(
            id: "requirements",
            name: "Requirements",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.lowFloorConnectionsOnly, .preferBusyRoutes]
        )
        let requirementModel = ConnectionsViewModel(client: requirementLimited)

        XCTAssertEqual(requirementModel.supportedJourneyOptionKinds, [.onlyConnections, .preference])
        XCTAssertEqual(requirementModel.supportedConnectionRequirements, [.lowFloorConnectionsOnly])
        XCTAssertEqual(requirementModel.supportedJourneyPreferences, [.busyRoutes])
        requirementModel.addJourneyOption()
        let requirementID = requirementModel.journeyOptions[0].id
        XCTAssertEqual(requirementModel.journeyOptions[0].kind, .onlyConnections)
        XCTAssertEqual(requirementModel.journeyOptions[0].connectionRequirement, .lowFloorConnectionsOnly)
        requirementModel.setConnectionRequirement(.trainConnectionsForPassengersWithChildren, for: requirementID)
        XCTAssertEqual(requirementModel.journeyOptions[0].connectionRequirement, .lowFloorConnectionsOnly)
        requirementModel.addJourneyOption(after: requirementID)
        let preferenceID = requirementModel.journeyOptions[1].id
        XCTAssertEqual(requirementModel.journeyOptions[1].kind, .preference)
        XCTAssertEqual(requirementModel.journeyOptions[1].preference, .busyRoutes)
        requirementModel.setJourneyPreference(.trainsOverBuses, for: preferenceID)
        XCTAssertEqual(requirementModel.journeyOptions[1].preference, .busyRoutes)

        let walkingLimited = AppSourceSelectionTestSource(
            id: "walking",
            name: "Walking",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.sameNameWalkingTransfersOnly]
        )
        let walkingModel = ConnectionsViewModel(client: walkingLimited)

        XCTAssertEqual(walkingModel.supportedJourneyOptionKinds, [.walkingDistances])
        XCTAssertEqual(
            walkingModel.supportedWalkingConstraints,
            [.sameNameWalkingTransfersOnly]
        )
        walkingModel.addJourneyOption()
        let walkingID = walkingModel.journeyOptions[0].id
        XCTAssertEqual(walkingModel.journeyOptions[0].kind, .walkingDistances)
        XCTAssertEqual(
            walkingModel.journeyOptions[0].walkingConstraint,
            .sameNameWalkingTransfersOnly
        )
        walkingModel.setWalkingConstraint(.walkToNearbyStops, for: walkingID)
        XCTAssertEqual(
            walkingModel.journeyOptions[0].walkingConstraint,
            .sameNameWalkingTransfersOnly
        )

        let transportLimited = AppSourceSelectionTestSource(
            id: "transport",
            name: "Transport",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.transportModeFilters]
        )
        let transportModel = ConnectionsViewModel(client: transportLimited)

        XCTAssertEqual(transportModel.supportedJourneyOptionKinds, [.transportMode])
        XCTAssertEqual(
            transportModel.supportedTransportModes,
            TransitConnectionTransportMode.allCases
        )
        transportModel.addJourneyOption()
        XCTAssertEqual(transportModel.journeyOptions[0].kind, .transportMode)
        XCTAssertEqual(
            transportModel.journeyOptions[0].transportMode,
            .highestQualityTrain
        )

        let unavailable = AppSourceSelectionTestSource(
            id: "plain",
            name: "Plain",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections]
        )
        let unavailableModel = ConnectionsViewModel(client: unavailable)
        XCTAssertTrue(unavailableModel.journeyOptions.isEmpty)
        XCTAssertFalse(unavailableModel.hasConfigurableConnectionOptions)
    }

    func testNonViaConnectionOptionStaysInactiveUntilExplicitlyAdded() async throws {
        let requestRecorder = AppConnectionRequestRecorder()
        let source = AppSourceSelectionTestSource(
            id: "limited",
            name: "Limited",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.maximumTransfers],
            connectionRequestRecorder: requestRecorder
        )
        let model = ConnectionsViewModel(client: source)
        model.from = "Praha"
        model.to = "Brno"

        XCTAssertTrue(model.journeyOptions.isEmpty)
        XCTAssertTrue(model.canAddJourneyOption)
        XCTAssertTrue(model.transferLimitLabel.isEmpty)

        await model.search()

        var request = await requestRecorder.lastRequest
        XCTAssertNil(request?.maxTransfers)

        model.addJourneyOption()
        let option = try XCTUnwrap(model.journeyOptions.first)
        XCTAssertEqual(option.kind, .transfers)
        XCTAssertEqual(option.transferConstraint, .maximumTransfers)
        XCTAssertEqual(option.maximumTransfers, 4)
        XCTAssertTrue(model.canRemoveJourneyOption(id: option.id))
        model.removeJourneyOption(id: option.id)
        XCTAssertTrue(model.journeyOptions.isEmpty)

        await model.search()

        request = await requestRecorder.lastRequest
        XCTAssertNil(request?.maxTransfers)
    }

    func testClearingDirectOnlyDoesNotReactivateAProviderDefaultConstraint() async {
        let requestRecorder = AppConnectionRequestRecorder()
        let source = AppSourceSelectionTestSource(
            id: "direct-and-limit",
            name: "Direct and limit",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.onlyDirect, .maximumTransfers],
            connectionRequestRecorder: requestRecorder
        )
        let model = ConnectionsViewModel(client: source)
        model.from = "Praha"
        model.to = "Brno"

        model.setOnlyDirect(true)
        XCTAssertEqual(model.journeyOptions.first?.maximumTransfers, 0)
        model.setOnlyDirect(false)
        XCTAssertTrue(model.journeyOptions.isEmpty)

        await model.search()

        let request = await requestRecorder.lastRequest
        XCTAssertEqual(request?.onlyDirect, false)
        XCTAssertNil(request?.maxTransfers)
    }

    func testDirectOnlyPreventsAddingASparseProviderTransferTimeCondition() {
        let source = AppSourceSelectionTestSource(
            id: "direct-and-transfer-time",
            name: "Direct and transfer time",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.onlyDirect, .minimumTransferTime]
        )
        let model = ConnectionsViewModel(client: source)

        XCTAssertTrue(model.canAddJourneyOption)
        model.setOnlyDirect(true)

        XCTAssertTrue(model.onlyDirect)
        XCTAssertTrue(model.journeyOptions.isEmpty)
        XCTAssertFalse(model.canAddJourneyOption)
    }

    func testZeroTransferLimitSuppressesTransferTimeWithoutUnsupportedDirectFlag() async throws {
        let requestRecorder = AppConnectionRequestRecorder()
        let source = AppSourceSelectionTestSource(
            id: "transfer-limits",
            name: "Transfer limits",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.maximumTransfers, .minimumTransferTime],
            connectionRequestRecorder: requestRecorder
        )
        let model = ConnectionsViewModel(client: source)
        model.from = "Praha"
        model.to = "Brno"
        model.addJourneyOption()
        let maximumTransfers = try XCTUnwrap(model.journeyOptions.first)
        model.addJourneyOption(after: maximumTransfers.id)
        model.journeyOptions[1].minimumTransferTime = 5

        model.setMaximumTransfers(0, for: maximumTransfers.id)

        XCTAssertTrue(model.hasNoTransfers)
        XCTAssertFalse(model.onlyDirect)
        XCTAssertEqual(model.journeyOptions.map(\.kind), [.transfers])
        XCTAssertEqual(model.journeyOptions.map(\.transferConstraint), [.maximumTransfers])
        XCTAssertFalse(model.canAddJourneyOption)
        XCTAssertFalse(
            model.availableTransferConstraints(for: maximumTransfers.id).contains(.minimumTransferTime)
        )

        await model.search()

        let request = await requestRecorder.lastRequest
        XCTAssertEqual(request?.onlyDirect, false)
        XCTAssertEqual(request?.maxTransfers, 0)
        XCTAssertNil(request?.minimumTransferTime)
    }

    func testDirectOnlyShortcutIsAlwaysVisibleWhenItIsTheProvidersOnlyOption() {
        XCTAssertTrue(DirectConnectionsShortcutPresentation.isVisible(
            journeyOptionsAreExpanded: false,
            optionIsPressed: false,
            hasBeenUsed: false,
            isOnlyConfigurableOption: true
        ))

        let directOnly = AppSourceSelectionTestSource(
            id: "direct",
            name: "Direct",
            timetableIdentifier: "network",
            capabilities: [.timetables, .connections],
            connectionOptions: [.onlyDirect]
        )
        let model = ConnectionsViewModel(client: directOnly)
        model.setOnlyDirect(true)

        XCTAssertTrue(model.supportsOnlyDirect)
        XCTAssertTrue(model.supportedJourneyOptionKinds.isEmpty)
        XCTAssertTrue(model.onlyDirect)
        XCTAssertTrue(model.journeyOptions.isEmpty)
    }

    func testForceClickPreviewPrefersTheSmallestLatestTargetUnderThePointer() throws {
        let connectionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let serviceID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let newerEqualTargetID = try XCTUnwrap(
            UUID(uuidString: "00000000-0000-0000-0000-000000000003")
        )
        let targets = [
            ForceClickPreviewTargetFrame(
                id: connectionID,
                frame: CGRect(x: 0, y: 0, width: 500, height: 320),
                registrationOrder: 0,
                acceptsPressure: true
            ),
            ForceClickPreviewTargetFrame(
                id: serviceID,
                frame: CGRect(x: 24, y: 40, width: 452, height: 72),
                registrationOrder: 1,
                acceptsPressure: true
            ),
        ]

        XCTAssertEqual(
            ForceClickPreviewTargetResolver.targetID(at: CGPoint(x: 100, y: 70), in: targets),
            serviceID
        )
        XCTAssertEqual(
            ForceClickPreviewTargetResolver.targetID(at: CGPoint(x: 100, y: 220), in: targets),
            connectionID
        )
        XCTAssertNil(
            ForceClickPreviewTargetResolver.targetID(at: CGPoint(x: 600, y: 220), in: targets)
        )
        XCTAssertEqual(
            ForceClickPreviewTargetResolver.targetID(
                at: CGPoint(x: 100, y: 70),
                in: targets + [ForceClickPreviewTargetFrame(
                    id: newerEqualTargetID,
                    frame: CGRect(x: 24, y: 40, width: 452, height: 72),
                    registrationOrder: 2,
                    acceptsPressure: true
                )]
            ),
            newerEqualTargetID
        )
    }

    func testForceClickPreviewIgnoresTargetsOutsideHoveredContent() throws {
        let serviceID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        XCTAssertNil(
            ForceClickPreviewTargetResolver.targetID(
                at: CGPoint(x: 100, y: 70),
                in: [ForceClickPreviewTargetFrame(
                    id: serviceID,
                    frame: CGRect(x: 0, y: 0, width: 500, height: 320),
                    registrationOrder: 0,
                    acceptsPressure: false
                )]
            )
        )
    }

    func testConnectionCardRegistersSeparateForceClickTargetsForTheHeaderAndItsService() {
        var displayedConnection = connection(id: "connection-preview-targets")
        displayedConnection.legs = [
            IDOSConnectionLeg(
                name: "R 879 Svitava",
                id: "vlaky:service-preview",
                transportMode: .train,
                departureTime: "12:00",
                fromStation: "Praha hl.n.",
                arrivalTime: "14:30",
                toStation: "Brno hl.n."
            ),
        ]
        let card = ConnectionCard(
            number: 1,
            connection: displayedConnection,
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            client: MockIDOSClient(),
            isShortest: true,
            showsConnectionBadges: false,
            showsItemDetails: false,
            showsServiceInformationText: false,
            showsStopNoteText: false,
            isPerformingAction: false,
            timeFrameCoordinateSpace: nil,
            openConnection: {},
            openService: { _ in },
            performEmailAction: { _ in },
            performCalendarAction: { _ in },
            performPDFAction: { _ in },
            fallbackServiceDate: nil,
            openStationTimetable: nil,
            openDepartures: nil
        )
        let hostingView = NSHostingView(rootView: card.frame(width: 700))
        hostingView.frame = NSRect(x: 0, y: 0, width: 700, height: 300)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        XCTAssertEqual(forceClickPreviewAttachmentCount(in: hostingView), 2)
        XCTAssertEqual(ResultPreviewLayout.connectionSize, CGSize(width: 400, height: 560))
        XCTAssertEqual(ResultPreviewLayout.serviceSize, CGSize(width: 400, height: 560))
    }

    func testConnectionCardMakesRoomForNoticesAndLivePunctualityOnTheAffectedLeg() {
        func cardHeight(
            for leg: TransitConnectionLeg,
            showsItemDetails: Bool = false,
            showsLiveDelays: Bool = true
        ) -> CGFloat {
            var result = connection(id: "replacement-bus-overview")
            result.legs = [leg]
            let card = ConnectionCard(
                number: 1,
                connection: result,
                timetable: .defaultTimetable,
                client: MockIDOSClient(),
                isShortest: false,
                showsConnectionBadges: false,
                showsItemDetails: showsItemDetails,
                showsServiceInformationText: false,
                showsStopNoteText: false,
                isPerformingAction: false,
                timeFrameCoordinateSpace: nil,
                openConnection: {},
                openService: { _ in },
                performEmailAction: { _ in },
                performCalendarAction: { _ in },
                performPDFAction: { _ in },
                fallbackServiceDate: nil,
                openStationTimetable: nil,
                openDepartures: nil
            )
            return NSHostingView(
                rootView: card
                    .frame(width: 400)
                    .environment(\.showsLiveDelays, showsLiveDelays)
            ).fittingSize.height
        }

        var leg = TransitConnectionLeg(
            name: "S4 (Os 3008)",
            id: "vlaky:train-3008",
            transportMode: .train,
            departureTime: "16:57",
            fromStation: "Ostrava hl.n.",
            arrivalTime: "17:31",
            toStation: "Mošnov,Ostrava Airport"
        )
        let heightWithoutNotice = cardHeight(for: leg)
        let busNotice = TransitServiceInformation(text: "alternate bus service")
        let trafficRestriction = TransitServiceInformation(text: "Traffic restrictions")

        for notice in [busNotice, trafficRestriction] {
            leg.serviceInformation = [notice]
            XCTAssertGreaterThan(cardHeight(for: leg), heightWithoutNotice + 14, notice.text)
        }

        let heightWithOneNotice = cardHeight(for: leg)
        leg.serviceInformation = [busNotice, trafficRestriction]
        XCTAssertGreaterThan(cardHeight(for: leg), heightWithOneNotice + 14)

        leg.serviceInformation = []
        leg.delay = "Departure tends to be on time"
        XCTAssertEqual(cardHeight(for: leg), heightWithoutNotice)
        for liveStatus in ["Current delay of 23 minutes", "Currently no delay"] {
            leg.delay = liveStatus
            XCTAssertEqual(cardHeight(for: leg), heightWithoutNotice)
            XCTAssertEqual(cardHeight(for: leg, showsLiveDelays: false), heightWithoutNotice)
            XCTAssertGreaterThan(
                cardHeight(for: leg, showsItemDetails: true),
                heightWithoutNotice + 14,
                liveStatus
            )
            XCTAssertEqual(
                cardHeight(for: leg, showsItemDetails: true, showsLiveDelays: false),
                heightWithoutNotice
            )
        }
    }

    func testClickingTrafficRestrictionTargetsTheAffectedServiceSection() throws {
        var result = connection(id: "restriction-click")
        result.legs = [TransitConnectionLeg(
            name: "S4 (Os 3008)",
            id: "vlaky:train-3008",
            departureTime: "16:57",
            fromStation: "Ostrava hl.n.",
            arrivalTime: "17:31",
            toStation: "Mošnov,Ostrava Airport",
            serviceInformation: [TransitServiceInformation(text: "Traffic restrictions")]
        )]
        var openedServices: [ServiceSelection] = []
        let card = ConnectionCard(
            number: nil,
            connection: result,
            timetable: .defaultTimetable,
            client: MockIDOSClient(),
            isShortest: false,
            showsConnectionBadges: false,
            showsItemDetails: false,
            showsServiceInformationText: false,
            showsStopNoteText: false,
            isPerformingAction: false,
            timeFrameCoordinateSpace: nil,
            openConnection: nil,
            openService: { openedServices.append($0) },
            performEmailAction: { _ in },
            performCalendarAction: { _ in },
            performPDFAction: { _ in },
            fallbackServiceDate: nil,
            openStationTimetable: nil,
            openDepartures: nil
        )
        let frame = NSRect(x: 0, y: 0, width: 450, height: 245)
        let hostingView = NSHostingView(rootView: card.frame(width: frame.width))
        hostingView.frame = frame
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let targets = hostingView.allDescendantViews.compactMap { $0 as? ForceClickPreviewAttachmentView }
        XCTAssertEqual(targets.count, 2)
        let warning = try XCTUnwrap(targets.min {
            $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height
        })
        let point = warning.convert(NSPoint(x: warning.bounds.midX, y: warning.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ))
            window.sendEvent(event)
        }

        XCTAssertEqual(openedServices.map(\.serviceID), ["vlaky:train-3008"])
        XCTAssertTrue(openedServices.first?.opensAtTrafficRestrictions == true)
    }

    func testCompactLiveDelayReservesSpaceOnlyForVisibleNonzeroOffsets() {
        func fittingWidth(for delay: String, showsLiveDelays: Bool = true) -> CGFloat {
            NSHostingView(
                rootView: CompactLiveDelay(punctuality: ResultMetadata.punctuality(delay))
                    .environment(\.showsLiveDelays, showsLiveDelays)
            ).fittingSize.width
        }

        XCTAssertGreaterThan(fittingWidth(for: "Current delay of 23 minutes"), 0)
        XCTAssertGreaterThan(fittingWidth(for: "Current delay of -3 minutes"), 0)
        XCTAssertEqual(fittingWidth(for: "Current delay of 23 minutes", showsLiveDelays: false), 0)
        XCTAssertEqual(fittingWidth(for: "Currently no delay"), 0)
        XCTAssertEqual(fittingWidth(for: "Departure tends to be delayed"), 0)
    }

    func testDelayHistoryIndicatorFollowsDelayVisibilityInBothPresentations() {
        func fittingWidth(showsDelayInformation: Bool, showsSymbolsAsText: Bool) -> CGFloat {
            let indicator = DelayHistoryIndicator(
                punctuality: ResultMetadata.punctuality("Departure tends to be delayed"),
                showsSymbolsAsText: showsSymbolsAsText
            )
            return NSHostingView(rootView: indicator.environment(\.showsLiveDelays, showsDelayInformation))
                .fittingSize.width
        }

        for showsSymbolsAsText in [false, true] {
            XCTAssertGreaterThan(fittingWidth(showsDelayInformation: true, showsSymbolsAsText: showsSymbolsAsText), 0)
            XCTAssertEqual(fittingWidth(showsDelayInformation: false, showsSymbolsAsText: showsSymbolsAsText), 0)
        }
    }

    func testFullDelayBadgeIncludesTheHistoricalWordingInTheServiceHeader() {
        let punctuality = ResultMetadata.punctuality("Departure tends to be delayed")
        let indicator = DelayHistoryIndicator(punctuality: punctuality, showsSymbolsAsText: false)
        let iconWidth = NSHostingView(rootView: indicator).fittingSize.width

        func fittingWidth(includesHistory: Bool, showsSymbolsAsText: Bool, showsDelayInformation: Bool = true) -> CGFloat {
            let badge = DelayBadge(
                punctuality: punctuality,
                showsSymbolsAsText: showsSymbolsAsText,
                includesHistory: includesHistory
            )
            return NSHostingView(rootView: badge.environment(\.showsLiveDelays, showsDelayInformation))
                .fittingSize.width
        }

        XCTAssertEqual(fittingWidth(includesHistory: false, showsSymbolsAsText: false), 0)
        for showsSymbolsAsText in [false, true] {
            XCTAssertGreaterThan(fittingWidth(includesHistory: true, showsSymbolsAsText: showsSymbolsAsText), iconWidth)
            XCTAssertEqual(
                fittingWidth(includesHistory: true, showsSymbolsAsText: showsSymbolsAsText, showsDelayInformation: false),
                0
            )
        }
    }

    func testEstimatedTimesApplyOnlyNonzeroLiveOffsetsAndWrapAtMidnight() {
        let delayed = ResultMetadata.punctuality("Current delay of 23 minutes")
        let early = ResultMetadata.punctuality("Aktuální zpoždění −3 minuty")

        XCTAssertEqual(delayed?.adjustedTime("9:56"), "10:19")
        XCTAssertEqual(delayed?.adjustedTime("23:52"), "00:15")
        XCTAssertEqual(early?.adjustedTime("00:02"), "23:59")
        XCTAssertNil(delayed?.adjustedTime("—"))
        XCTAssertNil(delayed?.adjustedTime("9:99"))
        XCTAssertNil(ResultMetadata.punctuality("Currently no delay")?.adjustedTime("09:56"))
        XCTAssertNil(ResultMetadata.punctuality("Departure tends to be delayed")?.adjustedTime("09:56"))

        func fittingWidth(showsLiveDelays: Bool) -> CGFloat {
            NSHostingView(rootView: ScheduledResultTime(scheduled: "23:52", punctuality: delayed)
                .environment(\.showsLiveDelays, showsLiveDelays)).fittingSize.width
        }
        XCTAssertGreaterThan(fittingWidth(showsLiveDelays: true), fittingWidth(showsLiveDelays: false))
    }

    func testLivePunctualityTintUsesTheDelayThresholds() {
        let expectedTints: [(minutes: Int, color: Color)] = [
            (-3, .green), (0, .green), (5, .green),
            (6, .yellow), (15, .yellow),
            (16, .orange), (30, .orange),
            (31, .red), (75, .red),
        ]
        for (minutes, color) in expectedTints {
            let punctuality = ResultMetadata.punctuality("Current delay of \(minutes) minutes")
            XCTAssertEqual(punctuality?.tint(for: .dark), color, "\(minutes) minutes")
        }
    }

    func testConnectionEstimatesUseOnlyTheCorrespondingEndpointServices() {
        var result = connection(id: "estimated-endpoints")
        result.legs = [
            TransitConnectionLeg(
                name: "First train",
                departureTime: result.departureTime,
                fromStation: result.departureStation,
                arrivalTime: "13:00",
                toStation: "Transfer station",
                delay: "Current delay of 23 minutes"
            ),
            TransitConnectionLeg(
                name: "Second train",
                departureTime: "13:20",
                fromStation: "Transfer station",
                arrivalTime: result.arrivalTime,
                toStation: result.arrivalStation,
                delay: "Aktuální zpoždění −3 minuty"
            ),
        ]
        let times = ConnectionResultTimes(connection: result)
        XCTAssertEqual(times.departurePunctuality?.adjustedTime(result.departureTime), "12:23")
        XCTAssertEqual(times.arrivalPunctuality?.adjustedTime(result.arrivalTime), "14:27")

        result.legs[1].delay = nil
        XCTAssertNil(ConnectionResultTimes(connection: result).arrivalPunctuality)
        result.legs[0].transportMode = .walk
        XCTAssertFalse(ConnectionResultTimes(connection: result).hasAdjustedTime)
    }

    func testIDOSServicePositionUsesExactServiceIdentifierAndRequestedLanguage() throws {
        let selection = ServiceSelection(id: "vlaky:0-40490-01.12.2026 13:06:00")
        let position = try XCTUnwrap(IDOSServicePositionRequest(
            selection: selection,
            client: IDOSDataSource(),
            language: .english
        ))
        XCTAssertEqual(
            position.request.url?.absoluteString,
            "https://idos.cz/en/vlaky/Ajax/DepTrainPosition?callback=idosCallback"
        )
        XCTAssertEqual(position.request.httpMethod, "POST")
        let data = try XCTUnwrap(position.request.httpBody)
        var form = URLComponents()
        form.percentEncodedQuery = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(form.queryItems?.contains(URLQueryItem(name: "trainDetail[train]", value: "40490")) == true)
        XCTAssertTrue(form.queryItems?.contains(
            URLQueryItem(name: "trainDetail[dateFromValue]", value: "2026-12-01T00:00:00")
        ) == true)
        XCTAssertNil(IDOSServicePositionRequest(
            selection: selection,
            client: MockTransitDataSource()
        ))
    }

    func testServicePositionReportKeepsOnlyReportedRouteAndCurrentFields() throws {
        let html = """
        <p class="owner">Praha hl.n. &gt;&gt; Žilina</p>
        <table class="delay__table"><tbody>
         <tr><td>Informace ze stanice:</td><td>Řečany nad Labem</td><td><img></td></tr>
         <tr><td>Pravideln&#253; odjezd:</td><td>13:01</td><td></td></tr>
         <tr><td>Skutečn&#253; odjezd:</td><td>1.12.2026 13:00</td><td></td></tr>
         <tr><td>Aktu&#225;ln&#237; zpožděn&#237;:</td><td>0 min</td><td></td></tr>
        </tbody></table>
        <table class="history_position__table"><tr><td>Date</td><td>30.11.</td></tr></table>
        """
        let json = try JSONSerialization.data(withJSONObject: ["content": html, "hasError": false])
        let report = try ServicePositionReport(data: Data("idosCallback(\(String(decoding: json, as: UTF8.self)));".utf8))
        XCTAssertEqual(report.route, "Praha hl.n. → Žilina")
        XCTAssertEqual(report.currentDelayMinutes, 0)
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        XCTAssertEqual(
            ServicePositionReport.heading(route: report.route, bundle: czech),
            "Poloha spoje · Praha hl.n. → Žilina"
        )
        XCTAssertEqual(ServicePositionReport.heading(route: nil, bundle: czech), "Poloha spoje")
        XCTAssertEqual(report.fields, [
            .init(label: "Informace ze stanice:", value: "Řečany nad Labem"),
            .init(label: "Pravidelný odjezd:", value: "13:01"),
            .init(label: "Skutečný odjezd:", value: "1.12.2026 13:00"),
            .init(label: "Aktuální zpoždění:", value: "0 min"),
        ])
        let unavailable = Data(#"{"hasError":false,"content":"<p>No current position</p>"}"#.utf8)
        XCTAssertTrue(try ServicePositionReport(data: unavailable).fields.isEmpty)
    }

    func testIDOSDelayHistoryLooksUpTheExactLegInTheConnectionPermalink() throws {
        let selection = ServiceSelection(
            id: "vlaky:0-6956-02.12.2026 04:16:00",
            delayHistoryURL: "https://idos.cz/vlaky/spojeni/prehled/?p=exact-connection"
        )
        let history = try XCTUnwrap(IDOSServicePositionRequest(
            selection: selection, client: IDOSDataSource(), language: .english
        )?.history)
        XCTAssertEqual(history.permalink.path, "/en/vlaky/spojeni/prehled")

        let html = """
        var connResult = new Conn.ConnResult(params, null, {"handle":987,"searchItem":{"sCombId":"Vlak"},
        "connData":[{"connId":123,"trains":[
        {"ttIndex":0,"train":6956,"dateFromValue":"2026-12-01T00:00:00","timeFrom":"04:16"},
        {"ttIndex":0,"train":6956,"dateFrom":"2.12.","dateFromValue":"2026-12-02T00:00:00","timeFrom":"4:16",
        "timeTo":"15:52","fromKey":5434364,"toKey":5457076,"delayQuery":"X1_0#56:142"}]}]});
        """
        let request = try history.reportRequest(from: html)
        XCTAssertEqual(request.url?.absoluteString, "https://idos.cz/en/vlaky/Ajax/TrainPosition?callback=idosCallback")
        XCTAssertEqual(request.httpMethod, "POST")
        let body = try XCTUnwrap(request.httpBody)
        var form = URLComponents()
        form.percentEncodedQuery = String(decoding: body, as: UTF8.self)
        let items = try XCTUnwrap(form.queryItems)
        XCTAssertTrue(items.contains(URLQueryItem(name: "trainDetail[trainIndex]", value: "1")))
        XCTAssertTrue(items.contains(URLQueryItem(name: "trainDetail[fromKey]", value: "5434364")))
        XCTAssertTrue(items.contains(URLQueryItem(name: "trainDetail[toKey]", value: "5457076")))
        XCTAssertTrue(items.contains(URLQueryItem(name: "trainDetail[delayQuery]", value: "X1_0#56:142")))
        XCTAssertTrue(items.contains(URLQueryItem(name: "handle", value: "987")))
        XCTAssertThrowsError(try history.reportRequest(from: html.replacingOccurrences(of: "4:16", with: "4:17")))

        let foreign = ServiceSelection(
            id: selection.serviceID,
            delayHistoryURL: "https://example.com/vlaky/spojeni/prehled/?p=exact-connection"
        )
        XCTAssertNil(IDOSServicePositionRequest(selection: foreign, client: IDOSDataSource())?.history)
    }

    func testDelayHistoryParsesSignedAndMissingDepartureAndArrivalValues() throws {
        let html = """
        <table class="history_position__table">
         <tr><td>Datum</td><td>Ostrava hl.n.</td><td>Praha hl.n.</td><td></td></tr>
         <tr><td></td><td>zpoždění na odjezdu</td><td>zpoždění na příjezdu</td><td></td></tr>
         <tr><td>1.12. &#250;t</td><td><div class="delay-bubble">0 min</div></td><td>31 min</td><td></td></tr>
         <tr><td>30.11. po</td><td></td><td>&#8722;2 min</td><td></td></tr>
        </table>
        """
        let json = try JSONSerialization.data(withJSONObject: ["content": html])
        let history = try XCTUnwrap(ServicePositionReport(data: json).history)
        XCTAssertEqual(history.departureStop, "Ostrava hl.n.")
        XCTAssertEqual(history.arrivalStop, "Praha hl.n.")
        XCTAssertEqual(history.days, [
            .init(date: "1.12. út", departureDelay: 0, arrivalDelay: 31),
            .init(date: "30.11. po", departureDelay: nil, arrivalDelay: -2),
        ])
    }

    func testClickingCompactDelayOpensPositionWithoutOpeningTheServiceRow() throws {
        let selection = ServiceSelection(id: "vlaky:0-40490-01.12.2026 13:06:00")
        let position = try XCTUnwrap(IDOSServicePositionRequest(
            selection: selection,
            client: IDOSDataSource(baseURL: URL(fileURLWithPath: "/nonexistent"))
        ))
        var openedService = false
        let view = Button {
            openedService = true
        } label: {
            HStack(spacing: 0) {
                Text("LE 1258").frame(width: 100)
                CompactLiveDelay(punctuality: ResultMetadata.punctuality("Current delay of 23 minutes"), position: position)
                    .frame(width: 100)
            }
            .frame(width: 200, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = NSRect(x: 0, y: 0, width: 200, height: 40)
        let window = NSWindow(contentRect: hostingView.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer {
            window.childWindows?.forEach { $0.close() }
            window.orderOut(nil)
        }

        for eventType in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: eventType,
                location: NSPoint(x: 150, y: 20),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: eventType == .leftMouseDown ? 1 : 0
            ))
            window.sendEvent(event)
        }
        for _ in 0..<100 where window.childWindows?.isEmpty ?? true {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(openedService)
        XCTAssertFalse(window.childWindows?.isEmpty ?? true)
    }

    func testForceClickingEitherDelayPresentationOpensOnlyTheServicePreview() throws {
        let selection = ServiceSelection(id: "vlaky:0-40490-01.12.2026 13:06:00")
        let position = try XCTUnwrap(IDOSServicePositionRequest(
            selection: selection,
            client: IDOSDataSource(baseURL: URL(fileURLWithPath: "/nonexistent"))
        ))
        let punctuality = ResultMetadata.punctuality("Current delay of 23 minutes")

        for showsDetails in [false, true] {
            var serviceOpened = false
            var servicePreviewOpened = false
            var suppressed = false
            let suppression = Binding(get: { suppressed }, set: { suppressed = $0 })
            let view = Button {
                if !suppressed { serviceOpened = true }
            } label: {
                HStack(spacing: 0) {
                    Text("LE 1258").frame(width: 100)
                    Group {
                        if showsDetails {
                            DelayBadge(
                                punctuality: punctuality,
                                showsSymbolsAsText: false,
                                position: position,
                                suppressesPrimaryAction: suppression
                            )
                        } else {
                            CompactLiveDelay(
                                punctuality: punctuality,
                                position: position,
                                suppressesPrimaryAction: suppression
                            )
                        }
                    }
                    .frame(width: 250)
                }
                .frame(width: 350, height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .forceClickAction(acceptsPressure: { true }, suppressesPrimaryAction: suppression) {
                servicePreviewOpened = true
            }
            let hostingView = NSHostingView(rootView: view)
            hostingView.frame = NSRect(x: 0, y: 0, width: 350, height: 50)
            let window = NSWindow(contentRect: hostingView.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            defer {
                ForceClickPreviewMonitor.shared.finishPressure()
                window.childWindows?.forEach { $0.close() }
                window.orderOut(nil)
            }

            XCTAssertEqual(forceClickPreviewAttachmentCount(in: hostingView), 1)
            let location = CGPoint(x: 225, y: 25)

            func sendMouseEvent(_ type: NSEvent.EventType) throws {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type,
                    location: location,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0,
                    clickCount: 1,
                    pressure: type == .leftMouseDown ? 1 : 0
                ))
                window.sendEvent(event)
            }

            let monitor = ForceClickPreviewMonitor.shared
            try sendMouseEvent(.leftMouseDown)
            monitor.showPreview(in: window, at: location)
            XCTAssertTrue(suppressed)
            XCTAssertTrue(servicePreviewOpened)
            monitor.finishPressure()
            try sendMouseEvent(.leftMouseUp)
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            XCTAssertTrue(window.childWindows?.isEmpty ?? true)
            XCTAssertFalse(suppressed)
            XCTAssertFalse(serviceOpened)

            try sendMouseEvent(.leftMouseDown)
            try sendMouseEvent(.leftMouseUp)
            for _ in 0..<100 where window.childWindows?.isEmpty ?? true {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            XCTAssertEqual(window.childWindows?.count, 1)
            XCTAssertFalse(serviceOpened)
        }
    }

    func testConnectionRouteSummaryAppearsOnlyWhenItAddsEndpointInformation() {
        var result = connection(id: "route-summary")
        XCTAssertTrue(ConnectionResultsPresentation.showsRouteSummary(for: result))

        let directLeg = TransitConnectionLeg(
            name: "R 879",
            departureTime: result.departureTime,
            fromStation: result.departureStation,
            arrivalTime: result.arrivalTime,
            toStation: result.arrivalStation
        )
        result.legs = [directLeg]
        XCTAssertFalse(ConnectionResultsPresentation.showsRouteSummary(for: result))

        var firstLeg = directLeg
        firstLeg.toStation = "Pardubice hl.n."
        var lastLeg = directLeg
        lastLeg.fromStation = firstLeg.toStation
        result.legs = [firstLeg, lastLeg]
        XCTAssertFalse(ConnectionResultsPresentation.showsRouteSummary(for: result))

        result.legs[0].fromStation = "Praha-Libeň"
        XCTAssertTrue(ConnectionResultsPresentation.showsRouteSummary(for: result))
        result.legs[0].fromStation = result.departureStation
        result.legs[1].toStation = "Brno-Židenice"
        XCTAssertTrue(ConnectionResultsPresentation.showsRouteSummary(for: result))
    }

    func testOneClickOnEachConnectionSummaryRowOpensItsWindow() throws {
        for showsConnectionBadges in [false, true] {
            for heightFraction in [0.25, 0.75] {
                XCTAssertEqual(
                    try connectionCardOpenCount(
                        atHeightFraction: heightFraction,
                        showsConnectionBadges: showsConnectionBadges
                    ),
                    1
                )
            }
        }
    }

    func testCommandClickingEachConnectionSummaryRowStillOpensItsWindow() throws {
        for heightFraction in [0.25, 0.75] {
            XCTAssertEqual(
                try connectionCardOpenCount(
                    atHeightFraction: heightFraction,
                    modifierFlags: .command,
                    showsConnectionBadges: true
                ),
                1
            )
        }
    }

    func testNativeToolbarKeepsTheModePickerAheadOfOverflowActions() throws {
        var selection = AppSection.connections
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: Binding(
                get: { selection },
                set: { selection = $0 }
            )
        )

        XCTAssertEqual(coordinator.toolbar.centeredItemIdentifiers, [.searchMode])
        XCTAssertEqual(
            coordinator.toolbarDefaultItemIdentifiers(coordinator.toolbar),
            [.flexibleSpace, .searchMode, .flexibleSpace]
        )

        let modeItem = try XCTUnwrap(
            coordinator.toolbar(
                coordinator.toolbar,
                itemForItemIdentifier: .searchMode,
                willBeInsertedIntoToolbar: true
            )
        )
        XCTAssertEqual(modeItem.visibilityPriority, .user)
        let favorites = NSToolbarItem.Identifier("cz.glutexo.kastan.favorite-timetables")
        XCTAssertFalse(coordinator.toolbarAllowedItemIdentifiers(coordinator.toolbar).contains(favorites))
        XCTAssertNil(coordinator.toolbar(coordinator.toolbar, itemForItemIdentifier: favorites, willBeInsertedIntoToolbar: false))

        let modeControl = try XCTUnwrap(modeItem.view as? NSSegmentedControl)
        XCTAssertEqual(modeControl.segmentCount, AppSection.allCases.count)
        XCTAssertEqual(modeControl.frame.width, modeControl.fittingSize.width, accuracy: 0.5)

        modeControl.selectedSegment = 1
        modeControl.sendAction(modeControl.action, to: modeControl.target)
        XCTAssertEqual(selection, .departures)
    }

    func testNativeToolbarIncludesOnlyProviderSupportedModes() throws {
        var selection = AppSection.departures
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: Binding(
                get: { selection },
                set: { selection = $0 }
            ),
            sections: [.departures]
        )
        let modeItem = try XCTUnwrap(
            coordinator.toolbar(
                coordinator.toolbar,
                itemForItemIdentifier: .searchMode,
                willBeInsertedIntoToolbar: true
            )
        )
        let modeControl = try XCTUnwrap(modeItem.view as? NSSegmentedControl)

        XCTAssertEqual(modeControl.segmentCount, 1)
        XCTAssertEqual(modeControl.label(forSegment: 0), AppLocalization.string("Departures"))

        modeControl.selectedSegment = 0
        modeControl.sendAction(modeControl.action, to: modeControl.target)
        XCTAssertEqual(selection, .departures)
    }

    func testNativeToolbarUsesIconsWhenNarrowAndRestoresLabelsWhenWidened() throws {
        var selection = AppSection.connections
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: Binding(get: { selection }, set: { selection = $0 }),
            connectionBatch: ConnectionBatch(connections: [connection(id: "mode-toolbar")], isSelection: false),
            refreshAction: ResultRefreshAction(isEnabled: true, perform: {})
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 950, height: 540),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        coordinator.install(on: window)
        defer { coordinator.uninstall() }

        let item = try XCTUnwrap(coordinator.toolbar.items.first { $0.itemIdentifier == .searchMode })
        let labels = AppSection.allCases.map { AppLocalization.string($0.localizationKey) }
        let wideControl = try XCTUnwrap(item.view as? NSSegmentedControl)
        XCTAssertEqual(labels.indices.compactMap(wideControl.label(forSegment:)), labels)

        window.setContentSize(NSSize(width: KastanApp.minimumMainWindowWidth, height: 540))
        let compactControl = try XCTUnwrap(item.view as? NSSegmentedControl)
        XCTAssertLessThan(compactControl.fittingSize.width, wideControl.fittingSize.width)
        XCTAssertTrue(labels.indices.allSatisfy { compactControl.label(forSegment: $0)?.isEmpty != false })
        XCTAssertEqual(labels.indices.compactMap(compactControl.toolTip(forSegment:)), labels)
        XCTAssertEqual(labels.indices.compactMap { compactControl.image(forSegment: $0)?.accessibilityDescription }, labels)

        compactControl.selectedSegment = 2
        compactControl.sendAction(compactControl.action, to: compactControl.target)
        XCTAssertEqual(selection, .stationTimetables)
        XCTAssertEqual(item.menuFormRepresentation?.submenu?.items.last?.state, .on)

        // The labels fit once the other controls have room, without reserving space for a title.
        window.setContentSize(NSSize(width: wideControl.fittingSize.width + 300, height: 540))
        let restoredControl = try XCTUnwrap(item.view as? NSSegmentedControl)
        XCTAssertEqual(labels.indices.compactMap(restoredControl.label(forSegment:)), labels)
        XCTAssertEqual(restoredControl.selectedSegment, 2)
    }

    func testNativeToolbarKeepsBatchActionsAndTheirOverflowLabelsInSync() throws {
        let selection = Binding.constant(AppSection.connections)
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: selection
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 630, height: 540),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        coordinator.install(on: window)
        defer { coordinator.uninstall() }

        let otherCoordinator = MainWindowToolbarInstaller.Coordinator(
            selection: .constant(.departures)
        )
        let otherWindow = NSWindow(
            contentRect: window.contentRect(forFrameRect: window.frame),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        otherCoordinator.install(on: otherWindow)
        defer { otherCoordinator.uninstall() }
        XCTAssertNotEqual(coordinator.toolbar.identifier, otherCoordinator.toolbar.identifier)
        let otherItems = otherCoordinator.toolbar.items.map(\.itemIdentifier)

        func updateBatch(_ batch: ConnectionBatch?, pdfAction: PDFExportAction = .print, refresh: Bool = false) {
            coordinator.update(
                selection: selection,
                sections: AppSection.allCases,
                dataSourceSelection: .constant(.idos),
                dataSourceDescriptors: [.idos],
                connectionBatch: batch,
                pdfAction: pdfAction,
                refreshAction: refresh ? ResultRefreshAction(isEnabled: true, perform: {}) : nil
            )
        }

        let expectedIDs: [NSToolbarItem.Identifier] = [.shareConnectionBatch, .printConnectionBatch]
        let initialIDs = coordinator.toolbar.items.map(\.itemIdentifier)
        func batchItems() -> [NSToolbarItem] {
            coordinator.toolbar.items.filter { expectedIDs.contains($0.itemIdentifier) }
        }

        XCTAssertTrue(batchItems().isEmpty)
        XCTAssertFalse(coordinator.toolbar.items.contains { $0.itemIdentifier == .space })
        let connection = connection(id: "toolbar-batch")
        updateBatch(ConnectionBatch(connections: [connection], isSelection: false))
        let groupedIDs = initialIDs + expectedIDs
        XCTAssertEqual(coordinator.toolbar.items.map(\.itemIdentifier), groupedIDs)
        XCTAssertEqual(
            coordinator.toolbarDefaultItemIdentifiers(coordinator.toolbar),
            groupedIDs
        )
        let allItems = batchItems()
        XCTAssertEqual(allItems.map(\.itemIdentifier), expectedIDs)
        XCTAssertEqual(allItems.map(\.label), ["Share All", "Print All…"].map { AppLocalization.string($0) })
        XCTAssertTrue(allItems.allSatisfy { $0.visibilityPriority == .high && $0.action != nil })

        for count in [1, 2, 5] {
            let selectedBatch = ConnectionBatch(
                connections: Array(repeating: connection, count: count),
                isSelection: true
            )
            updateBatch(selectedBatch)
            let selectionItems = batchItems()
            let selectedTitles = ConnectionBatchAction.toolbarActions.map { $0.localizedTitle(for: selectedBatch) }
            XCTAssertEqual(selectionItems.map(\.label), selectedTitles)
            XCTAssertEqual(selectionItems.compactMap(\.toolTip), selectedTitles)
            XCTAssertEqual(selectionItems.compactMap { $0.menuFormRepresentation?.title }, selectedTitles)
            for (original, updated) in zip(allItems, selectionItems) {
                XCTAssertIdentical(original, updated)
            }
        }

        let selected = ConnectionBatch(connections: [connection], isSelection: true)
        let pdfItem = try XCTUnwrap(allItems.last)
        let printIconSize = try XCTUnwrap(pdfItem.image).size
        updateBatch(selected, pdfAction: .download)
        XCTAssertIdentical(batchItems().last, pdfItem)
        XCTAssertEqual(pdfItem.image?.size, printIconSize)
        let downloadTitle = ConnectionBatchAction.downloadPDF.localizedTitle(for: selected)
        XCTAssertEqual(pdfItem.label, downloadTitle)
        XCTAssertEqual(pdfItem.toolTip, downloadTitle)
        XCTAssertEqual(pdfItem.menuFormRepresentation?.title, downloadTitle)
        updateBatch(selected)
        XCTAssertEqual(pdfItem.label, ConnectionBatchAction.print.localizedTitle(for: selected))
        XCTAssertEqual(pdfItem.image?.size, printIconSize)

        updateBatch(nil)
        XCTAssertTrue(batchItems().isEmpty)
        XCTAssertFalse(coordinator.toolbar.items.contains { $0.itemIdentifier == .space })
        XCTAssertEqual(coordinator.toolbar.items.map(\.itemIdentifier), initialIDs)

        // Refresh can appear on its own or before the two actions for connection results.
        updateBatch(nil, refresh: true)
        XCTAssertEqual(coordinator.toolbar.items.map(\.itemIdentifier), initialIDs + [.refreshResults])
        updateBatch(selected, refresh: true)
        XCTAssertEqual(coordinator.toolbar.items.map(\.itemIdentifier), initialIDs + [.refreshResults] + expectedIDs)
        updateBatch(selected)
        XCTAssertEqual(coordinator.toolbar.items.map(\.itemIdentifier), groupedIDs)
        updateBatch(selected, refresh: true)
        XCTAssertEqual(coordinator.toolbar.items.map(\.itemIdentifier), initialIDs + [.refreshResults] + expectedIDs)

        updateBatch(selected, pdfAction: .download)
        XCTAssertEqual(batchItems().last?.image?.size, printIconSize)
        XCTAssertEqual(otherCoordinator.toolbar.items.map(\.itemIdentifier), otherItems)
    }

    func testMainWindowToolbarPreservesSavedWindowFrame() {
        var selection = AppSection.connections
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: Binding(
                get: { selection },
                set: { selection = $0 }
            )
        )
        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 80, width: 1_080, height: 720),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let openingTopLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        let savedFrameName = "KastanAppTests-main-window-\(UUID().uuidString)"
        XCTAssertTrue(window.setFrameAutosaveName(savedFrameName))
        defer {
            coordinator.uninstall()
            NSWindow.removeFrame(usingName: savedFrameName)
        }

        coordinator.install(on: window)

        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).width, 1_080, accuracy: 0.5)
        XCTAssertEqual(window.frame.minX, openingTopLeft.x, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, openingTopLeft.y, accuracy: 0.5)
        XCTAssertEqual(window.frameAutosaveName, savedFrameName)
    }

    func testMainWindowToolbarExpandsUnsupportedSavedNarrowFrame() {
        var selection = AppSection.connections
        let coordinator = MainWindowToolbarInstaller.Coordinator(
            selection: Binding(
                get: { selection },
                set: { selection = $0 }
            )
        )
        let window = NSWindow(
            contentRect: NSRect(x: 120, y: 80, width: 390, height: 720),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        let openingTopLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        let savedFrameName = "KastanAppTests-main-window-\(UUID().uuidString)"
        XCTAssertTrue(window.setFrameAutosaveName(savedFrameName))
        defer {
            coordinator.uninstall()
            NSWindow.removeFrame(usingName: savedFrameName)
        }

        coordinator.install(on: window)

        XCTAssertEqual(
            window.contentRect(forFrameRect: window.frame).width,
            KastanApp.minimumMainWindowWidth,
            accuracy: 0.5
        )
        XCTAssertEqual(window.contentMinSize.width, KastanApp.minimumMainWindowWidth)
        XCTAssertEqual(window.frame.minX, openingTopLeft.x, accuracy: 0.5)
        XCTAssertEqual(window.frame.maxY, openingTopLeft.y, accuracy: 0.5)
        XCTAssertEqual(window.frameAutosaveName, savedFrameName)
    }

    func testAboutKaštanRemainsInTheApplicationMenu() throws {
        let appMenu = try XCTUnwrap(NSApplication.shared.mainMenu?.items.first?.submenu)
        XCTAssertTrue(appMenu.items.contains { $0.title == AppLocalization.string("About Kaštan") })
    }

    func testTimetableCatalogIsSplitIntoGeneralIntegratedAndCityGroups() {
        XCTAssertEqual(
            AppTimetableGroup.general.timetables.map(\.slug),
            ["vlakyautobusymhdvse", "vlaky", "autobusy", "vlakyautobusy"]
        )
        XCTAssertEqual(
            AppTimetableGroup.integratedSystems.timetables.map(\.slug),
            [
                "pid", "idsjmk", "odis", "idol", "idsok", "iredo", "duk", "idpk", "idzk",
                "ideska",
            ]
        )
        XCTAssertTrue(
            AppTimetableGroup.cityTransport.timetables.allSatisfy {
                $0.displayName.hasPrefix("Urban Public Transport ")
            }
        )
        let citySlugs = Set(AppTimetableGroup.cityTransport.timetables.map(\.slug))
        XCTAssertEqual(citySlugs.count, 104)
        XCTAssertTrue(
            Set([
                "ceskykrumlov", "milevsko", "vimperk", "novemestonamorave", "dvurkralove",
                "kostelecnadorlici", "rychnov", "jablonec", "ustinadorlici", "kralupy",
                "ricany", "roudnice", "varnsdorf",
            ]).isSubset(of: citySlugs)
        )
        XCTAssertFalse(citySlugs.contains("praha"))
        XCTAssertEqual(
            AppTimetableGroup.cityTransport.timetables.first { $0.slug == "karlovyvary" }?.appDisplayName,
            "Karlovy Vary"
        )
        let groupedSlugs = Set(AppTimetableGroup.allCases.flatMap { $0.timetables.map(\.slug) })
        XCTAssertEqual(groupedSlugs, Set(IDOSTimetable.known.map(\.slug)))
        XCTAssertEqual(groupedSlugs.count, 118)
        XCTAssertTrue(groupedSlugs.isDisjoint(with: ["vlakyautobusymhd", "brandys", "mnisekpodbrdy"]))
        XCTAssertEqual(
            AppTimetableGroup.stationTimetables.prefix(11).map(\.slug),
            [
                "vlaky", "pid", "idsjmk", "odis", "idol", "idsok", "iredo", "duk", "idpk",
                "idzk", "ideska",
            ]
        )
        XCTAssertTrue(
            AppTimetableGroup.stationTimetables.dropFirst(11).allSatisfy {
                $0.displayName.hasPrefix("Urban Public Transport ")
            }
        )
    }

    func testEverySearchModeDefaultsToTrains() {
        let client = MockIDOSClient()

        XCTAssertEqual(AppTimetableDefaults.search.slug, "vlaky")
        XCTAssertEqual(ConnectionsViewModel(client: client).timetable.slug, "vlaky")
        XCTAssertEqual(DeparturesViewModel(client: client).timetable.slug, "vlaky")
        XCTAssertEqual(StationTimetablesViewModel(client: client).timetable.slug, "vlaky")
        XCTAssertEqual(AppTimetableGroup.stationTimetables.first?.slug, "vlaky")
    }

    func testLastSelectedTimetablePersistsPerDataSourceAndRemovesStaleValues() throws {
        let suiteName = "cz.glutexo.kastan.tests.last-timetable.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.removePersistentDomain(forName: suiteName)

        let trains = try XCTUnwrap(TransitTimetable.known.first { $0.identifier == "vlaky" })
        let pid = try XCTUnwrap(TransitTimetable.known.first { $0.identifier == "pid" })
        let municipal = TransitTimetable(
            dataSourceID: "municipal",
            identifier: "network",
            displayName: "Municipal Network"
        )
        let preference = LastSelectedTimetable(defaults: defaults)

        preference.remember(pid)
        preference.remember(municipal)

        let restored = LastSelectedTimetable(defaults: defaults)
        XCTAssertEqual(restored.timetable(for: .idos, in: [trains, pid]), pid)
        XCTAssertEqual(restored.timetable(for: "municipal", in: [municipal]), municipal)
        XCTAssertNil(restored.timetable(for: .idos, in: [trains]))
        XCTAssertNil(LastSelectedTimetable(defaults: defaults).timetable(for: .idos, in: [trains, pid]))
        XCTAssertEqual(
            LastSelectedTimetable(defaults: defaults).timetable(for: "municipal", in: [municipal]),
            municipal
        )
    }

    func testLastSelectedTimetableNeverPersistsTheMockCatalog() throws {
        let suiteName = "cz.glutexo.kastan.tests.last-mock-timetable.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.removePersistentDomain(forName: suiteName)

        let pid = try XCTUnwrap(TransitTimetable.known.first { $0.identifier == "pid" })
        defaults.set(
            [
                TransitDataSourceID.idos.rawValue: pid.identifier,
                TransitDataSourceID.mock.rawValue: MockTransitDataSource.timetable.identifier,
            ],
            forKey: LastSelectedTimetable.storageKey
        )

        let preference = LastSelectedTimetable(defaults: defaults)
        XCTAssertEqual(preference.timetable(for: .idos, in: TransitTimetable.known), pid)
        XCTAssertNil(preference.timetable(for: .mock, in: [MockTransitDataSource.timetable]))
        XCTAssertNil(
            defaults.dictionary(forKey: LastSelectedTimetable.storageKey)?[
                TransitDataSourceID.mock.rawValue
            ]
        )

        preference.remember(MockTransitDataSource.timetable)
        XCTAssertNil(
            defaults.dictionary(forKey: LastSelectedTimetable.storageKey)?[
                TransitDataSourceID.mock.rawValue
            ]
        )
    }

    func testEverySearchModeUpdatesAndNewWorkspaceRestoresLastSelectedTimetable() throws {
        let suiteName = "cz.glutexo.kastan.tests.workspace-timetable.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.removePersistentDomain(forName: suiteName)

        let client = MockIDOSClient()
        let pid = try XCTUnwrap(TransitTimetable.known.first { $0.identifier == "pid" })
        let odis = try XCTUnwrap(TransitTimetable.known.first { $0.identifier == "odis" })
        let preference = LastSelectedTimetable(defaults: defaults)
        let workspace = AppDataSourceWorkspace(
            client: client,
            lastSelectedTimetable: preference
        )

        workspace.connectionsModel.timetable = pid
        XCTAssertEqual(
            LastSelectedTimetable(defaults: defaults).timetable(for: .idos, in: TransitTimetable.known),
            pid
        )

        workspace.departuresModel.timetable = odis
        XCTAssertEqual(
            LastSelectedTimetable(defaults: defaults).timetable(for: .idos, in: TransitTimetable.known),
            odis
        )

        workspace.stationTimetablesModel.selectTimetable(slug: pid.identifier)
        XCTAssertEqual(
            LastSelectedTimetable(defaults: defaults).timetable(for: .idos, in: TransitTimetable.known),
            pid
        )

        let restoredWorkspace = AppDataSourceWorkspace(
            client: client,
            lastSelectedTimetable: LastSelectedTimetable(defaults: defaults)
        )
        XCTAssertEqual(restoredWorkspace.connectionsModel.timetable, pid)
        XCTAssertEqual(restoredWorkspace.departuresModel.timetable, pid)
        XCTAssertEqual(restoredWorkspace.stationTimetablesModel.timetable, pid)
    }

    func testFavoriteTimetablesPersistKnownUniqueSlugsInOrder() {
        var favorites = TimetableFavorites(slugs: ["vlaky", "unknown", "vlaky", "odis"])

        XCTAssertEqual(favorites.slugs, ["vlaky", "odis"])
        XCTAssertEqual(favorites.timetables.map(\.slug), ["vlaky", "odis"])

        favorites.toggle(IDOSTimetable(slug: "vlaky", displayName: "Trains"))
        favorites.toggle(IDOSTimetable(slug: "pid", displayName: "Prague + PID"))

        XCTAssertEqual(favorites.slugs, ["odis", "pid"])
        XCTAssertEqual(TimetableFavorites(serialized: favorites.serialized), favorites)
        let savedBeforeCatalogChange = TimetableFavorites(
            serialized: #"["brandys","vlakyautobusymhd","mnisekpodbrdy","pid"]"#
        )
        XCTAssertEqual(savedBeforeCatalogChange.timetables.map(\.slug), ["pid"])
    }

    func testFavoriteTimetablesKeepEqualIdentifiersFromDifferentSourcesDistinct() {
        let idos = TransitTimetable(
            dataSourceID: .idos,
            identifier: "shared",
            displayName: "IDOS Shared"
        )
        let municipal = TransitTimetable(
            dataSourceID: "municipal",
            identifier: "shared",
            displayName: "Municipal Shared"
        )
        let catalog = [idos, municipal]
        var favorites = TimetableFavorites(serialized: "[]", catalog: catalog)

        favorites.toggle(idos)
        favorites.toggle(municipal)

        let restored = TimetableFavorites(serialized: favorites.serialized, catalog: catalog)
        let pickerOptions = AppTimetablePickerOptions(
            favoriteTimetables: restored.timetables,
            allowedTimetables: catalog
        )
        XCTAssertTrue(restored.contains(idos))
        XCTAssertTrue(restored.contains(municipal))
        XCTAssertEqual(restored.timetables, catalog)
        XCTAssertEqual(pickerOptions.favoriteTimetables, catalog)
        XCTAssertNotEqual(idos.appIdentity, municipal.appIdentity)
    }

    func testFavoriteTimetablesRetainOtherProviderReferencesWhileOneCatalogIsActive() {
        let idos = TransitTimetable(
            dataSourceID: .idos,
            identifier: "vlaky",
            displayName: "Trains"
        )
        let municipal = TransitTimetable(
            dataSourceID: "municipal",
            identifier: "network",
            displayName: "Municipal Network"
        )
        var allFavorites = TimetableFavorites(serialized: "[]", catalog: [idos, municipal])
        allFavorites.toggle(idos)
        allFavorites.toggle(municipal)

        var idosFavorites = TimetableFavorites(
            serialized: allFavorites.serialized,
            catalog: [idos]
        )
        idosFavorites.toggle(idos)

        let restored = TimetableFavorites(
            serialized: idosFavorites.serialized,
            catalog: [idos, municipal]
        )
        XCTAssertFalse(restored.contains(idos))
        XCTAssertTrue(restored.contains(municipal))
    }

    func testFavoriteTimetablesRemainInTheirCatalogSections() {
        let options = AppTimetablePickerOptions(favoriteSlugs: ["vlaky", "odis"])

        let slugs = options.rows(matching: "  ").map(\.timetable.slug)
        XCTAssertEqual(Array(slugs.prefix(2)), ["vlaky", "odis"])
        XCTAssertEqual(Array(slugs.dropFirst(2)), AppTimetableGroup.allCases.flatMap(\.timetables).map(\.slug))
        XCTAssertEqual(options.rows(matching: "oDiS").map(\.timetable.slug), ["odis"])
        XCTAssertTrue(options.rows(matching: "odisxyz").isEmpty)
    }

    func testTimetablePickerFiltersOnlyAvailableTimetablesIncludingFavorites() throws {
        let catalog = TransitTimetable.known
        let buses = try XCTUnwrap(catalog.first { $0.slug == "autobusy" })
        let odis = try XCTUnwrap(catalog.first { $0.slug == "odis" })
        let stationOptions = AppTimetablePickerOptions(
            favoriteTimetables: [buses, odis],
            allowedTimetables: AppTimetableGroup.stationTimetables
        )
        XCTAssertFalse(stationOptions.rows(matching: "").contains { $0.timetable == buses })
        XCTAssertTrue(stationOptions.rows(matching: buses.appDisplayName).isEmpty)
        XCTAssertEqual(stationOptions.rows(matching: "odis").map(\.timetable), [odis])
        XCTAssertEqual(stationOptions.rows(matching: "mistek").map(\.timetable.appDisplayName), ["Frýdek-Místek"])
    }

    func testTimetableIDsAndShortcutsOnlyAppearWhileHoldingOption() throws {
        let examples = [
            "vlaky": "vlaky, v, t",
            "vlakyautobusy": "vlakyautobusy, va, av, tb, bt",
            "vlakyautobusymhdvse": "vlakyautobusymhdvse, vše, all",
            "idsjmk": "idsjmk, jmk, brno, bm",
            "zdarnadsazavou": "zdarnadsazavou, žr, žns, žs",
            "odis": "odis",
        ]
        for (id, expected) in examples {
            let timetable = try XCTUnwrap(TransitTimetable.known.first { $0.identifier == id })
            let hidden = TimetableShortcutHint(timetable: timetable, optionIsPressed: false)
            let visible = TimetableShortcutHint(timetable: timetable, optionIsPressed: true)
            XCTAssertNil(hidden.text)
            XCTAssertEqual(visible.text, expected)
            let hintSize = NSHostingView(rootView: visible).fittingSize
            XCTAssertGreaterThan(hintSize.width, 0)
            XCTAssertLessThan(hintSize.height, NSHostingView(rootView: Text(expected)).fittingSize.height)
        }

        let custom = TransitTimetable(dataSourceID: .idos, identifier: "custom", displayName: "Custom")
        let regional = TransitTimetable(dataSourceID: "regional", identifier: "vlaky", displayName: "Regional")
        for timetable in [custom, regional] {
            XCTAssertNil(TimetableShortcutHint(timetable: timetable, optionIsPressed: true).text)
        }
    }

    func testTimetableRowsKeepTheirHeightWhenOptionShowsHintsBelowNames() {
        let width = SearchTimetablePicker.catalogWidth
        XCTAssertLessThanOrEqual(width, 290)
        // Allow for the checkmark, margins, and a visible scroll bar.
        let available = width - 66
        for timetable in TransitTimetable.known {
            let name = NSHostingView(rootView: Text(timetable.appDisplayName)).fittingSize
            let hint = TimetableShortcutHint(timetable: timetable, optionIsPressed: true)
            XCTAssertNotNil(hint.text, timetable.identifier)
            let hintSize = NSHostingView(rootView: hint).fittingSize
            XCTAssertLessThanOrEqual(max(name.width, hintSize.width), available, timetable.identifier)

            let label = TimetablePickerLabel(timetable: timetable, optionIsPressed: true)
            let size = NSHostingView(rootView: label).fittingSize
            XCTAssertEqual(size.width, max(name.width, hintSize.width), accuracy: 1, timetable.identifier)
            let height = NSHostingView(rootView: label.frame(width: available)).fittingSize.height
            XCTAssertGreaterThanOrEqual(height, name.height + hintSize.height, timetable.identifier)

            let plain = TimetablePickerLabel(timetable: timetable, optionIsPressed: false)
            let plainHeight = NSHostingView(rootView: plain.frame(width: available)).fittingSize.height
            XCTAssertEqual(plainHeight, height, timetable.identifier)
            XCTAssertLessThanOrEqual(height, 34, timetable.identifier)
        }
    }

    func testTimetableShortcutsRankFirstInPickersAndFavorites() {
        let catalog = TransitTimetable.known
        let picker = AppTimetablePickerOptions(favoriteSlugs: ["vlaky", "ustinadlabem", "zdarnadsazavou"])
        let examples = [
            "vlaky": ["v", "T"], "autobusy": ["a", "B"], "vlakyautobusy": ["va", "av", "tb", "bt"],
            "vlakyautobusymhdvse": ["vše", "vse", "all"], "pid": ["pha", "Praha", "pid"],
            "idsjmk": ["IDSJMK", "jmk", "bm"], "odis": ["ODIS"], "havirov": ["ha", "hav"],
            "ustinadlabem": [" ÚnL ", "unl", "úl", "UL"], "zdarnadsazavou": ["ŽR", "zr", "žns", "zns", "žs", "zs"],
            "karlovyvary": ["kv"], "kolin": ["ko"], "marianskelazne": ["ml"],
            "zlin": ["zao", "zo"], "novemestonamorave": ["nmnm", "nmm"],
        ]
        for (expected, queries) in examples {
            for query in queries {
                let sections = catalog.timetableSections(matching: query)
                XCTAssertEqual(sections.first?.timetables.map(\.identifier), [expected], query)
                let rows = picker.rows(matching: query).map(\.timetable.identifier)
                XCTAssertEqual(rows.first, expected, query)
                XCTAssertEqual(rows, sections.flatMap(\.timetables).map(\.identifier), query)
                XCTAssertEqual(Set(rows).count, rows.count, query)
            }
        }
        let matches = picker.rows(matching: "ov").map(\.timetable.identifier)
        XCTAssertEqual(matches.first, "ostrava")
        XCTAssertTrue(matches.contains("havirov"))
    }

    func testTimetableWordPrefixesInPickersAndFavorites() {
        let catalog = TransitTimetable.known
        let picker = AppTimetablePickerOptions(favoriteSlugs: ["vlakyautobusy", "zdarnadsazavou", "velkemezirici"])
        let examples = [
            "vla aut": ["vlakyautobusy"], "TRA  bu": ["vlakyautobusy"],
            "ž n s": ["zdarnadsazavou"], " Z N S ": ["zdarnadsazavou"], "ž sá": ["zdarnadsazavou"],
            "mhd žď n sá": ["zdarnadsazavou"], "úst n lab": ["ustinadlabem"],
            "frý mís": ["frydekmistek"], "zl otr": ["zlin"], "id jm": ["idsjmk"],
            "v mez": ["valasskemezirici", "velkemezirici"], "aut vla": [],
        ]
        for (query, expected) in examples {
            let favorites = catalog.timetableSections(matching: query).flatMap(\.timetables)
            XCTAssertEqual(favorites.map(\.identifier), expected, query)
            XCTAssertEqual(picker.rows(matching: query).map(\.timetable), favorites, query)
        }
        XCTAssertEqual(picker.rows(matching: "vla").first?.timetable.identifier, "vlasim")
    }

    func testTimetableWordPrefixesRespectTheAvailableCatalog() {
        let station = AppTimetablePickerOptions(allowedTimetables: AppTimetableGroup.stationTimetables)
        XCTAssertTrue(station.rows(matching: "vla aut").isEmpty)
        XCTAssertEqual(station.rows(matching: "z n s").map(\.timetable.identifier), ["zdarnadsazavou"])
        let other = TransitTimetable(dataSourceID: "regional", identifier: "vlakyautobusy", displayName: "Local network")
        XCTAssertTrue([other].timetableSections(matching: "vla aut").isEmpty)
        XCTAssertEqual([other].matchingTimetableNameOrID("loc net"), [other])
    }

    func testTimetableIDsStaySearchableWhileTypingInPickersAndFavorites() throws {
        let catalog = TransitTimetable.known
        let id = "vlakyautobusymhdvse"
        let all = try XCTUnwrap(catalog.first { $0.identifier == id })
        let picker = AppTimetablePickerOptions(favoriteTimetables: [all])

        for length in 1...id.count {
            let query = String(id.prefix(length))
            let rows = picker.rows(matching: query).map(\.timetable)
            XCTAssertEqual(rows.filter { $0 == all }, [all], query)
            XCTAssertEqual(rows, catalog.timetableSections(matching: query).flatMap(\.timetables), query)
        }
        for query in [id, " VLAKYAUTOBUSYMHDVŠE ", "mhdvse", "autobusymhd"] {
            XCTAssertEqual(picker.rows(matching: query).map(\.timetable), [all], query)
        }
        let trainMatches = picker.rows(matching: "vlaky").map(\.timetable.identifier)
        XCTAssertEqual(trainMatches.first, "vlaky")
        XCTAssertTrue(trainMatches.contains(id))

        let other = TransitTimetable(dataSourceID: "regional", identifier: id, displayName: "Regional")
        let limited = AppTimetableGroup.stationTimetables + [other]
        for query in [id, "vlakyauto", "mhdvse"] {
            XCTAssertTrue(limited.timetableSections(matching: query).isEmpty, query)
        }
    }

    func testSharedTimetableShortcutsKeepBothCitiesWithinTheAvailableCatalog() throws {
        let options = AppTimetablePickerOptions(favoriteSlugs: ["velkemezirici"])
        XCTAssertEqual(options.rows(matching: "VM").map(\.timetable.slug), ["valasskemezirici", "velkemezirici"])
        XCTAssertEqual(options.rows(matching: "kno").map(\.timetable.slug), ["klasterecnadohri", "kostelecnadorlici"])

        let city = try XCTUnwrap(TransitTimetable.known.first { $0.slug == "velkemezirici" })
        let other = TransitTimetable(dataSourceID: "regional", identifier: city.slug, displayName: "Regional")
        let limited = AppTimetablePickerOptions(allowedTimetables: [other, city])
        XCTAssertEqual(limited.rows(matching: "vm").map(\.timetable), [city])
        XCTAssertTrue(limited.rows(matching: "val").isEmpty)
        XCTAssertEqual(limited.rows(matching: "reg").map(\.timetable), [other])

        let station = AppTimetablePickerOptions(allowedTimetables: AppTimetableGroup.stationTimetables)
        XCTAssertEqual(station.rows(matching: "fm").first?.timetable.slug, "frydekmistek")
        XCTAssertFalse(station.rows(matching: "va").contains { $0.timetable.slug == "vlakyautobusy" })
        XCTAssertFalse(station.rows(matching: "a").contains { $0.timetable.slug == "autobusy" })
    }

    func testIDOSShortcutCatalogMatchesTheAvailableCityNetworks() {
        let ids = Set(TransitTimetable.known.map(\.identifier))
        let shortcuts = IDOSTimetableShortcuts.byIdentifier
        XCTAssertTrue(Set(shortcuts.keys).isSubset(of: ids))
        for city in AppTimetableGroup.cityTransport.timetables {
            let aliases = shortcuts[city.identifier] ?? []
            XCTAssertTrue(([city.identifier] + aliases).contains {
                $0.count <= 3 && AppTimetableSection.shortcutIDs(for: $0) == [city.identifier]
            }, city.identifier)
        }
    }

    func testFavoritesSearchMatchesDisplayedNamesWithoutCaseOrDiacritics() {
        let city = TransitTimetable(dataSourceID: .idos, identifier: "city", displayName: "Urban Public Transport Děčín")
        let second = TransitTimetable(dataSourceID: "regional", identifier: "city", displayName: "Děčín a okolí")
        let trains = TransitTimetable(dataSourceID: .idos, identifier: "vlaky", displayName: "Trains")
        let catalog = [city, second, trains]

        XCTAssertEqual(catalog.matchingTimetableNameOrID("  eCiN "), [city, second])
        XCTAssertEqual(catalog.matchingTimetableNameOrID("Děčín a"), [second])
        XCTAssertEqual(catalog.matchingTimetableNameOrID(trains.appDisplayName), [trains])
        XCTAssertTrue(catalog.matchingTimetableNameOrID("Urban Public Transport").isEmpty)
        XCTAssertTrue(catalog.matchingTimetableNameOrID("city").isEmpty)
        XCTAssertEqual(catalog.matchingTimetableNameOrID(" \n "), catalog)
        XCTAssertEqual(catalog.matchingTimetableNameOrID(""), catalog)
    }

    func testFavoriteManagerKeepsEveryTimetableInItsCatalogGroup() {
        let favorites = TimetableFavorites(slugs: ["vlaky", "odis"])
        let groupedTimetables = AppTimetableGroup.allCases.flatMap(\.timetables)

        XCTAssertEqual(groupedTimetables.count, IDOSTimetable.known.count)
        XCTAssertEqual(Set(groupedTimetables.map(\.slug)), Set(IDOSTimetable.known.map(\.slug)))
        XCTAssertTrue(favorites.contains(groupedTimetables.first { $0.slug == "vlaky" }!))
        XCTAssertTrue(favorites.contains(groupedTimetables.first { $0.slug == "odis" }!))
        XCTAssertFalse(favorites.contains(groupedTimetables.first { $0.slug == "pid" }!))
    }

    func testSuggestionPresentationLocalizesMetadataAndRemovesRepeatedRegion() {
        let municipality = PlaceSuggestionPresentation(
            suggestion: IDOSSuggestion(
                text: "Frýdek-Místek",
                description: "municipality, district Frýdek-Místek, trains, buses, urban public transport"
            )
        )
        let station = PlaceSuggestionPresentation(
            suggestion: IDOSSuggestion(
                text: "Frýdek-Místek",
                description: "station, district Frýdek-Místek, trains",
                region: "district Frýdek-Místek"
            )
        )
        let genericStation = PlaceSuggestionPresentation(
            suggestion: IDOSSuggestion(
                text: "Frýdek-Místek",
                description: "station, district Frýdek-Místek"
            )
        )
        let busStop = PlaceSuggestionPresentation(
            suggestion: IDOSSuggestion(
                text: "Frýdek-Místek,Frýdek,magistrát",
                description: "stop, district Frýdek-Místek, buses, PT",
                region: "district Frýdek-Místek"
            )
        )
        let romanianMunicipality = PlaceSuggestionPresentation(
            suggestion: IDOSSuggestion(text: "Roznov", description: "Romania"),
            countryLanguage: .czech
        )
        let borough = PlaceSuggestionPresentation(
            suggestion: IDOSSuggestion(
                text: "Smíchov/Praha",
                description: "borough, district Praha, trains, buses, PT"
            )
        )
        let servedAddress = PlaceSuggestionPresentation(
            suggestion: IDOSSuggestion(
                text: "Aš, Sokolská",
                description: "address, district Cheb, buses"
            )
        )

        XCTAssertEqual(municipality.emoji, "🏘️")
        XCTAssertEqual(municipality.kind, .municipality)
        XCTAssertEqual(station.emoji, "🚆")
        XCTAssertEqual(station.kind, .train)
        XCTAssertEqual(genericStation.emoji, "🚉")
        XCTAssertEqual(genericStation.kind, .station)
        XCTAssertEqual(busStop.kind, .bus)
        XCTAssertEqual(station.detail?.components(separatedBy: " · ").count, 3)
        XCTAssertEqual(
            station.detail?.components(separatedBy: " · ").filter { $0.contains("Frýdek-Místek") }.count,
            1
        )
        XCTAssertEqual(busStop.emoji, "🚌")
        XCTAssertEqual(busStop.detail?.components(separatedBy: " · ").count, 4)
        XCTAssertEqual(romanianMunicipality.detail, "Rumunsko")
        XCTAssertEqual(borough.kind, .borough)
        XCTAssertEqual(borough.emoji, "🏙️")
        XCTAssertEqual(servedAddress.kind, .address)
        XCTAssertEqual(servedAddress.emoji, "📍")
    }

    func testStationTimetableLineSuggestionsUseTransportIconsInsteadOfAPlacePin() {
        let suggestions: [(text: String, iconID: Int?, emoji: String)] = [
            ("302", 4, "🚌"),
            ("A", 5, "🚇"),
            ("S2", 14, "🚆"),
            ("9", 15, "🚋"),
            ("Trolleybus 25", 4, "🚎"),
            ("Line X", nil, "🛣️"),
        ]

        for suggestion in suggestions {
            let presentation = PlaceSuggestionPresentation(
                suggestion: IDOSSuggestion(
                    text: suggestion.text,
                    description: "First terminal-Second terminal",
                    iconId: suggestion.iconID
                ),
                scope: .stationTimetableLines
            )

            XCTAssertEqual(presentation.emoji, suggestion.emoji)
            XCTAssertNotEqual(presentation.emoji, "📍")
        }
    }

    func testPlaceSuggestionVisibilityFiltersOnlyConfiguredIDOSPlaceTypes() {
        let suggestions = [
            IDOSSuggestion(text: "Aš, Sokolská", description: "address, district Cheb, buses"),
            IDOSSuggestion(text: "Smíchov/Praha", description: "borough, district Praha, trains, buses, PT"),
            IDOSSuggestion(text: "Praha", description: "municipality, district Praha, trains, buses, PT"),
            IDOSSuggestion(text: "Praha hl.n.", description: "station, district Praha, trains"),
            IDOSSuggestion(text: "Praha,,Anděl", description: "stop, district Praha, buses, PT"),
        ]
        let hidden = PlaceSuggestionVisibility(mode: .exclude, selectedTypes: [.address, .borough, .municipality])

        XCTAssertEqual(
            suggestions.filter(PlaceSuggestionVisibility.defaultValue.includes).map(\.text),
            suggestions.map(\.text)
        )
        XCTAssertEqual(
            suggestions.filter(hidden.includes).map(\.text),
            ["Praha hl.n.", "Praha,,Anděl"]
        )
    }

    func testPlaceTypeFilterUsesIDOSKindInsteadOfTransportMetadata() {
        let station = IDOSSuggestion(text: "Frýdek-Místek", description: "station, district Frýdek-Místek, trains")
        let stop = IDOSSuggestion(text: "Frýdek-Místek", description: "stop, district Frýdek-Místek, trains, buses")
        let municipality = IDOSSuggestion(text: "Frýdek-Místek", description: "obec, okres Frýdek-Místek")
        let entrance = IDOSSuggestion(text: "Muzeum", description: "access for disabled, PT")
        let unknown = IDOSSuggestion(text: "Unknown", description: "unrecognized, trains")
        let otherProvider = TransitSuggestion(dataSourceID: .mock, text: "Mock", description: "municipality")
        let candidates = [station, stop, municipality, entrance, unknown, otherProvider]
        XCTAssertEqual(candidates.filter(PlaceSuggestionVisibility.defaultValue.includes), candidates)
        XCTAssertEqual(
            candidates.filter(PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station]).includes),
            [station, otherProvider]
        )
        XCTAssertEqual(
            candidates.filter(PlaceSuggestionVisibility(mode: .exclude, selectedTypes: [.station, .stop]).includes),
            [municipality, entrance, unknown, otherProvider]
        )
        XCTAssertEqual(IDOSPlaceType(suggestion: IDOSSuggestion(text: "X", description: "ZASTÁVKA (MHD), okres Praha")), .stop)
        XCTAssertEqual(
            candidates.filter(PlaceSuggestionVisibility(mode: .only, selectedTypes: [.accessibleEntrance]).includes),
            [entrance, otherProvider]
        )
    }

    func testStationAutocompleteUsesTheSameFilter() async throws {
        let client = MockIDOSClient()
        let station = IDOSSuggestion(text: "Frýdek-Místek", description: "station, trains")
        let stop = IDOSSuggestion(text: "Frýdek-Místek", description: "stop, buses")
        await client.configureSuggestions([stop, station])
        let model = PlaceSuggestionsModel(client: client, scope: .stations)
        model.update(
            query: "Frýdek-Místek", timetable: .defaultTimetable,
            visibility: PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station])
        )
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertEqual(model.suggestions, [station])
        model.updateVisibility(PlaceSuggestionVisibility(mode: .only, selectedTypes: [.stop]))
        XCTAssertEqual(model.suggestions, [stop])
    }

    func testFilteredDepartureSearchResolvesTheStationInsteadOfAnUnfilteredName() async throws {
        let client = MockIDOSClient()
        let station = IDOSSuggestion(text: "Frýdek-Místek", description: "station, trains", value: "100003", value2: "10357")
        let stop = IDOSSuggestion(text: "Frýdek-Místek", description: "stop, buses", value: "100004", value2: "999")
        await client.configureSuggestions([stop, station])
        let model = DeparturesViewModel(client: client)
        model.station = "Frýdek-Místek"
        let filter = PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station])
        await model.search(visibility: filter)
        let request = await client.lastDeparturesRequest
        XCTAssertEqual(request?.stationSelection, TransitPlaceSelection(suggestion: station))

        // Explicit choices retain their exact identity even after a filter change.
        model.stationSelection = try XCTUnwrap(PlaceFieldSelection(suggestion: stop))
        await model.search(visibility: filter)
        let explicit = await client.lastDeparturesRequest
        XCTAssertEqual(explicit?.stationSelection, TransitPlaceSelection(suggestion: stop))
    }

    func testFilteredConnectionSearchResolvesUntypedEndpointAndRetainsExplicitChoice() async throws {
        let client = MockIDOSClient()
        let station = IDOSSuggestion(text: "Frýdek-Místek", description: "station, trains", value: "100003", value2: "10357")
        let municipality = IDOSSuggestion(text: "Frýdek-Místek", description: "municipality", value: "100004", value2: "999")
        let arrival = IDOSSuggestion(text: "Ostrava", description: "municipality", value: "100004", value2: "123")
        await client.configureSuggestions([municipality, station])
        let model = ConnectionsViewModel(client: client)
        model.from = "Frýdek-Místek"
        model.to = "Ostrava"
        model.toSelection = try XCTUnwrap(PlaceFieldSelection(suggestion: arrival))
        let filter = PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station])
        await model.search(visibility: filter)
        let request = await client.lastConnectionRequest
        XCTAssertEqual(request?.fromSelection, TransitPlaceSelection(suggestion: station))
        XCTAssertEqual(request?.toSelection, TransitPlaceSelection(suggestion: arrival))
    }

    func testTransferredStationBoardSearchUsesActivePlaceFilter() async throws {
        let client = MockIDOSClient()
        let station = IDOSSuggestion(text: "Frýdek-Místek", description: "station, trains", value: "100003", value2: "10357")
        let stop = IDOSSuggestion(text: "Frýdek-Místek", description: "stop, buses", value: "100004", value2: "999")
        await client.configureSuggestions([stop, station])
        let filter = PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station])

        for isArrival in [false, true] {
            let workspace = AppDataSourceWorkspace(
                client: client,
                initialDepartureSelection: DepartureSearchSelection(
                    timetable: .defaultTimetable,
                    station: "Frýdek-Místek",
                    serviceDate: TransitDate(year: 2026, month: 9, day: 13),
                    serviceTime: TransitTime(hour: 17, minute: 30),
                    isArrival: isArrival
                )
            )
            let model = workspace.departuresModel
            XCTAssertTrue(model.startsWithInitialSelection)
            await model.loadInitialSelectionIfNeeded(visibility: filter)
            let request = await client.lastDeparturesRequest
            XCTAssertEqual(request?.stationSelection, TransitPlaceSelection(suggestion: station))
            XCTAssertEqual(request?.isArrival, isArrival)
            XCTAssertFalse(model.startsWithInitialSelection)

            let count = await client.departureRequests.count
            await model.loadInitialSelectionIfNeeded(visibility: .defaultValue)
            let finalCount = await client.departureRequests.count
            XCTAssertEqual(count, finalCount)
        }
    }

    func testTransferredConnectionSearchUsesActivePlaceFilter() async throws {
        let client = MockIDOSClient()
        let departure = IDOSSuggestion(text: "Frýdek-Místek", description: "station, trains", value: "100003", value2: "10357")
        let arrival = IDOSSuggestion(text: "Ostrava", description: "station, trains", value: "100003", value2: "123")
        let municipality = IDOSSuggestion(text: "Frýdek-Místek", description: "municipality", value: "100004", value2: "999")
        await client.configureSuggestions([municipality, departure, arrival])
        let selection = ConnectionSearchSelection(
            timetable: .defaultTimetable,
            from: "Frýdek-Místek",
            to: "Ostrava",
            serviceDate: TransitDate(year: 2026, month: 9, day: 13),
            serviceTime: TransitTime(hour: 17, minute: 30)
        )
        let workspace = AppDataSourceWorkspace(client: client, initialConnectionSelection: selection)
        let model = workspace.connectionsModel
        XCTAssertTrue(model.startsWithInitialSelection)
        await model.loadInitialSelectionIfNeeded(
            visibility: PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station])
        )
        let request = await client.lastConnectionRequest
        XCTAssertEqual(request?.fromSelection, TransitPlaceSelection(suggestion: departure))
        XCTAssertEqual(request?.toSelection, TransitPlaceSelection(suggestion: arrival))
        XCTAssertFalse(model.startsWithInitialSelection)
        XCTAssertNil(model.errorMessage)
    }

    func testTransferredSearchesDoNotSubmitExcludedNames() async throws {
        let client = MockIDOSClient()
        let municipality = IDOSSuggestion(text: "Frýdek-Místek", description: "municipality", value: "100004", value2: "999")
        await client.configureSuggestions([municipality])
        let filter = PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station])
        let date = TransitDate(year: 2026, month: 9, day: 13)
        let time = TransitTime(hour: 17, minute: 30)
        let connections = AppDataSourceWorkspace(
            client: client,
            initialConnectionSelection: ConnectionSearchSelection(
                timetable: .defaultTimetable, from: "Frýdek-Místek", to: "Ostrava",
                serviceDate: date, serviceTime: time
            )
        ).connectionsModel
        let departures = AppDataSourceWorkspace(
            client: client,
            initialDepartureSelection: DepartureSearchSelection(
                timetable: .defaultTimetable, station: "Frýdek-Místek", serviceDate: date, serviceTime: time
            )
        ).departuresModel

        await connections.loadInitialSelectionIfNeeded(visibility: filter)
        await departures.loadInitialSelectionIfNeeded(visibility: filter)
        let connectionRequest = await client.lastConnectionRequest
        let departureRequest = await client.lastDeparturesRequest
        XCTAssertNil(connectionRequest)
        XCTAssertNil(departureRequest)
        XCTAssertNotNil(connections.errorMessage)
        XCTAssertNotNil(departures.errorMessage)
        XCTAssertFalse(connections.isSearchFormCollapsed)
        XCTAssertFalse(departures.isSearchFormCollapsed)
    }

    func testFilteredLookupDoesNotFallBackToExcludedOrAmbiguousNames() async throws {
        let client = MockIDOSClient()
        let filter = PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station])
        let municipality = IDOSSuggestion(text: "Frýdek-Místek", description: "municipality", value: "100004", value2: "999")
        await client.configureSuggestions([municipality])
        do {
            _ = try await filter.resolve("Frýdek-Místek", existing: nil, client: client, timetable: .defaultTimetable)
            XCTFail("An excluded place must not silently become free text.")
        } catch FilteredPlaceLookupError.noMatch(let text) {
            XCTAssertEqual(text, "Frýdek-Místek")
        }
        let stations = [
            IDOSSuggestion(text: "Frýdek-Místek", description: "station", value: "100003", value2: "1"),
            IDOSSuggestion(text: "Frýdek-Místek", description: "station", value: "100003", value2: "2"),
        ]
        await client.configureSuggestions(stations)
        do {
            _ = try await filter.resolve("Frýdek-Místek", existing: nil, client: client, timetable: .defaultTimetable)
            XCTFail("An ambiguous choice must be selected by the user.")
        } catch FilteredPlaceLookupError.ambiguous(let text) {
            XCTAssertEqual(text, "Frýdek-Místek")
        }
    }

    func testExactSuggestionSelectionCarriesALocalizedVisibleType() throws {
        let selection = try XCTUnwrap(PlaceFieldSelection(suggestion: IDOSSuggestion(
            selectedText: "Frýdek-Místek",
            text: "Frýdek-Místek",
            description: "station, district Frýdek-Místek, trains",
            value: "100003",
            value2: "10357"
        )))
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))

        XCTAssertEqual(selection.idosSelection.text, "Frýdek-Místek")
        XCTAssertEqual(selection.kind, .train)
        let keys = ["municipality", "train", "bus"]
        XCTAssertEqual(
            keys.map { czech.localizedString(forKey: $0, value: nil, table: nil) },
            ["obec", "vlak", "autobus"]
        )
        XCTAssertEqual(
            keys.map { english.localizedString(forKey: $0, value: nil, table: nil) },
            ["municipality", "train", "bus"]
        )
    }

    func testCurrentLocationMenuTargetsOnlyTheEditedConnectionEndpoint() throws {
        var requests: [ConnectionEndpoint] = []
        func field(_ prompt: LocalizedStringKey, disabled: Bool = false, action: (() -> Void)? = nil) -> some View {
            PlaceAutocompleteField(
                prompt: prompt, text: .constant(""), timetable: .defaultTimetable,
                scope: .places, client: MockIDOSClient(),
                isHeaderShortcutDisabled: disabled, currentLocationAction: action
            )
        }
        let host = NSHostingView(rootView: VStack {
            field("Departure place") { requests.append(.from) }
            field("Arrival place") { requests.append(.to) }
            field("Via place")
            field("Departure place", disabled: true) { XCTFail("Location is unavailable") }
        })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: .titled, backing: .buffered, defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()

        let fields = host.allDescendantViews.compactMap { $0 as? NSTextField }.filter(\.isEditable)
            .sorted { host.convert($0.bounds, from: $0).minY < host.convert($1.bounds, from: $1).minY }
        XCTAssertEqual(fields.count, 4)
        let title = AppLocalization.string("Current location")
        for (index, field) in fields.enumerated() {
            XCTAssertTrue(window.makeFirstResponder(field))
            let menu = NSMenu()
            let paste = menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
            XCTAssertTrue(menu.items.contains(paste))
            if index == 2 {
                XCTAssertNil(menu.item(withTitle: title))
                continue
            }
            let location = try XCTUnwrap(menu.item(withTitle: title))
            XCTAssertEqual(location.image?.accessibilityDescription, title)
            XCTAssertEqual(location.isEnabled, index != 3)
            if location.isEnabled {
                XCTAssertEqual(requests.count, index)
                menu.performActionForItem(at: menu.index(of: location))
            }
        }
        XCTAssertEqual(requests, [.from, .to])
    }

    func testStationMenuFillsCurrentLocationForDeparturesAndArrivals() async throws {
        let provider = StubCurrentLocationProvider(result: .success(CurrentLocationCoordinate(
            latitude: 49.8213, longitude: 18.2095
        )))
        let client = MockIDOSClient()
        let model = DeparturesViewModel(client: client, currentLocationProvider: provider)
        model.timetable = IDOSTimetable(slug: "odis", displayName: "ODIS")
        let host = NSHostingView(rootView: DeparturesView(
            model: model, client: client, showsItemDetails: false,
            showsServiceInformationText: false, showsStopNoteText: false
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
            styleMask: .titled, backing: .buffered, defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        let station = try XCTUnwrap(host.allDescendantViews.compactMap { $0 as? NSTextField }.first {
            $0.placeholderString == AppLocalization.string("Station or stop")
        })
        XCTAssertTrue(window.makeFirstResponder(station))
        let menu = NSMenu()
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        let title = AppLocalization.string("Current location")
        let item = try XCTUnwrap(menu.item(withTitle: title))
        XCTAssertEqual(item.image?.accessibilityDescription, title)
        XCTAssertTrue(item.isEnabled)
        XCTAssertEqual(provider.requestCount, 0)
        menu.performActionForItem(at: menu.index(of: item))
        for _ in 0..<100 where model.stationSelection == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.station, title)
        let selection = try XCTUnwrap(model.stationSelection)
        XCTAssertTrue(selection.isCurrentLocation)
        XCTAssertEqual(selection.text, title)
        let idosName = AppLanguagePreference.transitLanguage == .czech ? "Moje poloha" : "My location"
        XCTAssertEqual(selection.placeSelection.text, idosName)
        XCTAssertTrue(PlaceFieldSelection.matchesCurrentLocation(idosName))
        for arrival in [false, true] {
            model.isArrival = arrival
            await model.search()
            let request = await client.lastDeparturesRequest
            XCTAssertEqual(request?.station, selection.placeSelection.text)
            XCTAssertEqual(request?.stationSelection, selection.placeSelection)
            XCTAssertEqual(request?.isArrival, arrival)
        }
        XCTAssertEqual(provider.requestCount, 1)

        model.timetable = IDOSTimetable(slug: "pid", displayName: "Prague + PID")
        XCTAssertNil(model.stationSelection)
        await model.search()
        let newRequest = await client.lastDeparturesRequest
        XCTAssertEqual(newRequest?.stationSelection?.timetableIdentifier, "pid")
        XCTAssertEqual(provider.requestCount, 2)
    }

    func testEditingStationCancelsLocationAndIgnoresLateResult() async {
        let started = expectation(description: "Station lookup started")
        let provider = PendingCurrentLocationProvider { started.fulfill() }
        let model = DeparturesViewModel(client: MockIDOSClient(), currentLocationProvider: provider)
        model.station = "Ostrava"
        let lookup = Task { await model.fillCurrentLocation() }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertFalse(model.canSearch)
        model.station = "Brno"
        XCTAssertTrue(model.canSearch)
        XCTAssertEqual(provider.cancellationCount, 1)
        provider.finish(CurrentLocationCoordinate(latitude: 49, longitude: 16))
        _ = await lookup.value
        XCTAssertEqual(model.station, "Brno")
        XCTAssertNil(model.stationSelection)
        XCTAssertNil(model.errorMessage)
    }

    func testDeniedStationLocationDoesNotSubmitTheLabelAsFreeText() async {
        let provider = StubCurrentLocationProvider(result: .failure(.permissionDenied))
        let client = MockIDOSClient()
        let model = DeparturesViewModel(client: client, currentLocationProvider: provider)
        model.station = AppLocalization.string("Current location")
        await model.search()
        let request = await client.lastDeparturesRequest
        XCTAssertNil(request)
        XCTAssertFalse(model.isLocatingStation)
        XCTAssertEqual(model.errorMessage, CurrentLocationErrorPresentation.message(for: CurrentLocationError.permissionDenied))
    }

    func testCurrentLocationFillsEitherConnectionEndpointAndClearsItsOpaqueValueAcrossTimetables() async {
        let provider = StubCurrentLocationProvider(result: .success(CurrentLocationCoordinate(
            latitude: 49.197391,
            longitude: 16.619124
        )))
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(
            client: client,
            calendarImporter: RecordingCalendarImporter(),
            currentLocationProvider: provider
        )
        let locationText = AppLocalization.string("Current location")

        await model.fillCurrentLocation(in: .from)

        XCTAssertEqual(model.from, locationText)
        XCTAssertTrue(model.fromSelection?.isCurrentLocation == true)
        XCTAssertNil(model.fromSelection?.kind)

        model.timetable = IDOSTimetable(slug: "pid", displayName: "Prague + PID")
        XCTAssertEqual(model.from, locationText)
        XCTAssertNil(model.fromSelection)

        model.from = "Praha"
        model.to = "Brno"
        await model.fillCurrentLocation(in: .to)
        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertEqual(model.to, locationText)
        XCTAssertTrue(model.toSelection?.isCurrentLocation == true)
        XCTAssertEqual(request?.to, model.toSelection?.placeSelection.text)
        XCTAssertEqual(request?.toSelection, model.toSelection?.idosSelection)
        XCTAssertEqual(provider.requestCount, 2)
    }

    func testEditingAnEndpointUnblocksMockSearchDuringLocationLookup() async {
        let started = expectation(description: "Location lookup started")
        let provider = PendingCurrentLocationProvider { started.fulfill() }
        let model = ConnectionsViewModel(
            client: MockTransitDataSource(),
            currentLocationProvider: provider
        )
        model.from = "Mockov"

        let lookup = Task { await model.fillCurrentLocation(in: .to) }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(model.locatingEndpoint, .to)

        model.from = "Mockov "
        XCTAssertEqual(model.locatingEndpoint, .to)
        XCTAssertEqual(provider.cancellationCount, 0)
        model.to = "Testov"
        XCTAssertNil(model.locatingEndpoint)
        XCTAssertTrue(model.canSearch)
        XCTAssertEqual(provider.cancellationCount, 1)

        await model.search()
        XCTAssertEqual(model.connections.first?.departureStation, "Mockov")
        XCTAssertEqual(model.connections.first?.arrivalStation, "Testov")

        provider.finish(CurrentLocationCoordinate(latitude: 49, longitude: 16))
        await lookup.value
        XCTAssertEqual(model.to, "Testov")
        XCTAssertNil(model.toSelection)
        XCTAssertNil(model.errorMessage)
    }

    func testCurrentLocationIsReencodedForTheNewTimetableBeforeSearching() async throws {
        let provider = StubCurrentLocationProvider(result: .success(CurrentLocationCoordinate(
            latitude: 49.197391,
            longitude: 16.619124
        )))
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(
            client: client,
            calendarImporter: RecordingCalendarImporter(),
            currentLocationProvider: provider
        )
        let locationText = AppLocalization.string("Current location")

        await model.fillCurrentLocation(in: .from)
        model.to = "Brno"
        model.timetable = IDOSTimetable(slug: "pid", displayName: "Prague + PID")

        await model.search()

        let recordedRequest = await client.lastConnectionRequest
        let request = try XCTUnwrap(recordedRequest)
        XCTAssertEqual(model.from, locationText)
        XCTAssertEqual(request.fromSelection?.timetableIdentifier, "pid")
        XCTAssertEqual(request.fromSelection, model.fromSelection?.placeSelection)
        XCTAssertEqual(provider.requestCount, 2)
    }

    func testTypedCurrentLocationResolvesBeforeConnectionSearch() async {
        let provider = StubCurrentLocationProvider(result: .success(CurrentLocationCoordinate(
            latitude: 49.197391,
            longitude: 16.619124
        )))
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(
            client: client,
            calendarImporter: RecordingCalendarImporter(),
            currentLocationProvider: provider
        )
        let locationText = AppLocalization.string("Current location")
        model.from = "  \(locationText.uppercased())  "
        model.to = "Brno"

        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertEqual(model.from, locationText)
        XCTAssertEqual(model.to, "Brno")
        XCTAssertTrue(model.fromSelection?.isCurrentLocation == true)
        XCTAssertEqual(request?.fromSelection, model.fromSelection?.idosSelection)
        XCTAssertNil(request?.toSelection)
        XCTAssertEqual(provider.requestCount, 1)
    }

    func testTypedCurrentLocationFailureStopsTheConnectionSearch() async {
        let provider = StubCurrentLocationProvider(
            result: .failure(CurrentLocationError.permissionDenied)
        )
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(
            client: client,
            calendarImporter: RecordingCalendarImporter(),
            currentLocationProvider: provider
        )
        model.from = AppLocalization.string("Current location")
        model.to = "Brno"

        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertNil(request)
        XCTAssertNil(model.locatingEndpoint)
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(
            model.errorMessage,
            AppLocalization.string(
                "Location access was denied. Allow Kaštan to use your location in System Settings."
            )
        )
    }

    func testCurrentLocationPermissionFailureIsActionable() async {
        let provider = StubCurrentLocationProvider(
            result: .failure(CurrentLocationError.permissionDenied)
        )
        let model = ConnectionsViewModel(
            client: MockIDOSClient(),
            calendarImporter: RecordingCalendarImporter(),
            currentLocationProvider: provider
        )

        await model.fillCurrentLocation(in: .from)

        XCTAssertNil(model.fromSelection)
        XCTAssertNil(model.locatingEndpoint)
        XCTAssertEqual(
            model.errorMessage,
            AppLocalization.string(
                "Location access was denied. Allow Kaštan to use your location in System Settings."
            )
        )
    }

    func testCurrentLocationShortcutRequiresSourceCapability() async {
        struct LimitedSource: TransitDataSource {
            let descriptor = TransitDataSourceDescriptor(
                id: "limited",
                displayName: "Limited Transit",
                capabilities: [.connections]
            )
        }

        let provider = StubCurrentLocationProvider(result: .success(CurrentLocationCoordinate(
            latitude: 49.197391,
            longitude: 16.619124
        )))
        let model = ConnectionsViewModel(
            client: LimitedSource(),
            calendarImporter: RecordingCalendarImporter(),
            currentLocationProvider: provider
        )

        XCTAssertFalse(model.canFillCurrentLocation)
        await model.fillCurrentLocation(in: .from)
        let board = DeparturesViewModel(client: LimitedSource(), currentLocationProvider: provider)
        XCTAssertFalse(board.canFillCurrentLocation)
        await board.fillCurrentLocation()
        XCTAssertNil(board.stationSelection)
        XCTAssertEqual(provider.requestCount, 0)
        XCTAssertNil(model.fromSelection)
    }

    func testLocationPermissionPromptIsLocalized() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let key = "NSLocationWhenInUseUsageDescription"
        let configuredDescription = try XCTUnwrap(
            Bundle.main.object(forInfoDictionaryKey: key) as? String
        )

        XCTAssertFalse(configuredDescription.isEmpty)
        XCTAssertNotEqual(czech.localizedString(forKey: key, value: nil, table: "InfoPlist"), key)
        XCTAssertNotEqual(english.localizedString(forKey: key, value: nil, table: "InfoPlist"), key)
    }

    func testSelectedPlaceTypeMarkerStaysWithinACompactInput() {
        let fieldSize = CGSize(width: 160, height: 28)
        let marker = SelectedPlaceTypeMarker(
            text: "Frenštát pod Radhoštěm,,u škol",
            kind: .bus,
            fieldSize: fieldSize
        )
        let hostingView = NSHostingView(rootView: marker)

        XCTAssertEqual(hostingView.fittingSize.width, fieldSize.width, accuracy: 0.5)
        XCTAssertEqual(hostingView.fittingSize.height, fieldSize.height, accuracy: 0.5)
    }

    func testHeaderlessPlaceAutocompleteFitsTheJourneyOptionRow() {
        let field = PlaceAutocompleteField(
            prompt: "Via place",
            text: .constant(""),
            timetable: .defaultTimetable,
            scope: .places,
            client: MockIDOSClient()
        )
        .frame(width: 320)
        let hostingView = NSHostingView(rootView: field)

        XCTAssertGreaterThan(hostingView.fittingSize.height, 0)
        XCTAssertLessThanOrEqual(hostingView.fittingSize.height, 28)
    }

    func testPlaceFieldSelectionAcceptsProviderOwnedSuggestionWithoutIDOSValues() throws {
        let suggestion = TransitSuggestion(
            dataSourceID: "municipal",
            timetableIdentifier: "metro",
            identifier: "place:river-market",
            selectedText: "River Market",
            text: "River Market station",
            description: "metro station"
        )

        let selection = try XCTUnwrap(PlaceFieldSelection(suggestion: suggestion))

        XCTAssertEqual(selection.text, "River Market")
        XCTAssertEqual(selection.placeSelection.dataSourceID, "municipal")
        XCTAssertEqual(selection.placeSelection.identifier, "place:river-market")
        XCTAssertFalse(selection.isCurrentLocation)
    }

    func testSuggestionButtonAcceptsClicksAcrossTheFullRow() {
        var didSelect = false
        let row = PlaceSuggestionButton(
            suggestion: IDOSSuggestion(
                text: "Rožnov pod Radhoštěm",
                description: "municipality, district Vsetín"
            ),
            action: { didSelect = true }
        )
        .frame(width: 320)
        let hostingView = NSHostingView(rootView: row)
        hostingView.frame = NSRect(x: 0, y: 0, width: 320, height: 56)

        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let location = NSPoint(x: 300, y: hostingView.bounds.midY)
        for eventType in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: eventType,
                location: location,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: eventType == .leftMouseDown ? 1 : 0
            )
            if let event {
                window.sendEvent(event)
            }
        }

        XCTAssertTrue(didSelect)
    }

    func testDelayForecastIsLocalizedWithoutChangingScheduledTimes() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let forecast = try XCTUnwrap(ResultMetadata.punctuality("Delay is not expected", bundle: czech))
        XCTAssertEqual(forecast.text, "Zpoždění se neočekává")
        XCTAssertEqual(forecast.status, .forecast)
        XCTAssertNil(forecast.itemDetail)
        XCTAssertNil(forecast.compactDelay)
        XCTAssertNil(forecast.adjustedTime("17:28"))
        XCTAssertEqual(ResultMetadata.punctuality("Nepředpokládá se zpoždění", bundle: english)?.text, "Delay is not expected")
        XCTAssertEqual(ResultMetadata.punctuality("Aktuální zpoždění 3 min", bundle: english)?.text, "Current delay of 3 minutes")
    }

    func testServiceNoticesFollowTheLanguageInSummariesAndSharedText() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        let wifi = "ve vlaku řazen vůz s bezdrátovým připojením k internetu"
        let tickets = "platí také jízdní doklady IREDO a IDS JMK (Březová n.Svitavou→Letovice)"
        let original = "Informace dopravce: " + wifi
        let route = TransitServiceDetail(
            id: "vlaky:service-1", name: "R19",
            stops: [.init(name: "Letovice", notes: ["přestup na Metro"])],
            information: [wifi, "linka R19", tickets, original]
        )
        let text = CLIPlainTextPresentation(bundle: english).service(route)
        XCTAssertTrue(text.contains("carriage with Wi-Fi"))
        XCTAssertTrue(text.contains("transfer to the underground"))
        XCTAssertTrue(text.contains("line R19"))
        XCTAssertTrue(text.contains("also accepts tickets for IREDO and IDS JMK (Březová n.Svitavou→Letovice)"))
        XCTAssertTrue(text.contains(original))
        XCTAssertEqual(route.information, [wifi, "linka R19", tickets, original])
        XCTAssertEqual(IDOSText.notice("Carriage with a wireless internet connection", bundle: czech), wifi)
        XCTAssertEqual(IDOSText.notice("A: runs only to stop Háje", bundle: czech), "A: jede jen do zastávky Háje")
        XCTAssertEqual(IDOSText.notice("x: request stop", bundle: czech), "x: na znamení")
        XCTAssertEqual(IDOSText.notice("platí od 1.7.2026 do 2.7.2026", bundle: english), "valid from 1.7.2026 to 2.7.2026")
        XCTAssertEqual(IDOSText.label("Scheduled departure:", bundle: czech), "Pravidelný odjezd:")
        XCTAssertEqual(IDOSText.label("Skutečný příjezd:", bundle: english), "Actual arrival:")
        XCTAssertEqual(IDOSText.duration("3 hod 40 min", bundle: english), "3 h 40 min")
    }

    func testMixedProviderDatesCountriesAndDiagnostics() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let locale = Locale(identifier: "cs_CZ")
        XCTAssertEqual(AppDatePresentation.providerLabel("17.7.2026 Friday", locale: locale), "pátek 17. července 2026")
        XCTAssertEqual(AppDatePresentation.historyLabel("17.7. Fri", locale: locale), "pátek 17. července")
        XCTAssertEqual(AppErrorPresentation.detail("The request timed out.", bundle: czech), "Vypršel časový limit požadavku.")
        XCTAssertEqual(AppErrorPresentation.detail("E-123", bundle: czech), "E-123")
        let selection = try XCTUnwrap(PlaceFieldSelection(suggestion: TransitSuggestion(
            selectedText: "Wien; Austria", text: "Wien", description: "municipality, Austria", value: "1", value2: "15997"
        )))
        XCTAssertEqual(selection.displayName(language: .czech), "Wien; Rakousko")
        XCTAssertEqual(selection.placeSelection.text, "Wien; Austria")
        XCTAssertEqual(AppLanguagePreference.localizedCountryName(fromProviderName: "Great Britain", language: .czech), "Spojené království")
        let stop = PlaceSuggestionPresentation(
            suggestion: TransitSuggestion(text: "Wien", description: "zastávka (U1), autobusy, Rakousko"),
            countryLanguage: .english
        )
        XCTAssertEqual(stop.kind, .bus)
        XCTAssertEqual(stop.detail, "\(AppLocalization.string("stop")) (U1) · \(AppLocalization.string("buses")) · Austria")
        let entrance = PlaceSuggestionPresentation(suggestion: TransitSuggestion(text: "Praha", description: "access for disabled"))
        XCTAssertEqual(entrance.kind, .accessibleEntrance)
        XCTAssertEqual(entrance.detail, AppLocalization.string("access for disabled"))
    }

    func testDelayPresentationLocalizesKnownStatesAndLiveMinuteCounts() throws {
        let knownStates: [(key: String, czechSource: String, status: ResultMetadata.Punctuality.Status)] = [
            ("Currently no delay", "Aktuálně bez zpoždění", .onTime),
            ("Delay is not expected", "Zpoždění se neočekává", .forecast),
            ("Departure tends to be on time", "Odjezd bývá včas", .historical(isDelayed: false)),
            ("Arrival tends to be on time", "Příjezd bývá včas", .historical(isDelayed: false)),
            ("Departure tends to be delayed", "Odjezd bývá zpožděn", .historical(isDelayed: true)),
            ("Arrival tends to be delayed", "Příjezd bývá zpožděn", .historical(isDelayed: true)),
        ]
        for state in knownStates {
            let expected = AppLocalization.string(state.key)
            let punctuality = ResultMetadata.Punctuality(text: expected, status: state.status)
            XCTAssertEqual(ResultMetadata.punctuality(" \(state.key) "), punctuality)
            XCTAssertEqual(ResultMetadata.punctuality(" \(state.czechSource) "), punctuality)
        }
        XCTAssertEqual(ResultMetadata.punctuality("Příjezd bývá zpožděn")?.tint(for: .dark), .yellow)
        XCTAssertEqual(ResultMetadata.punctuality("Odjezd bývá včas")?.tint(for: .dark), .green)
        XCTAssertEqual(ResultMetadata.punctuality("Delay 12 min")?.itemDetail, "Delay 12 min")
        XCTAssertNil(ResultMetadata.punctuality("  "))
        XCTAssertNil(ResultMetadata.punctuality(nil))

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))
        XCTAssertEqual(
            ResultMetadata.punctuality(" Current delay of 1 minute ", bundle: czech)?.text,
            "Aktuální zpoždění 1 minuta"
        )
        XCTAssertEqual(
            ResultMetadata.punctuality("Current delay of 4 minutes", bundle: czech)?.text,
            "Aktuální zpoždění 4 minuty"
        )
        XCTAssertEqual(
            ResultMetadata.punctuality("Current delay of 7 minutes", bundle: czech)?.text,
            "Aktuální zpoždění 7 minut"
        )
        XCTAssertEqual(
            ResultMetadata.punctuality("Aktuální zpoždění 1 minuta", bundle: english)?.text,
            "Current delay of 1 minute"
        )
        XCTAssertEqual(
            ResultMetadata.punctuality("Aktuální zpoždění 4 minuty", bundle: english)?.text,
            "Current delay of 4 minutes"
        )
        let delayed = ResultMetadata.punctuality("Current delay of 23 minutes", bundle: czech)
        XCTAssertEqual(delayed?.text, "Aktuální zpoždění 23 minut")
        XCTAssertEqual(delayed?.compactDelay, "+23 m")
        XCTAssertEqual(ResultMetadata.punctuality("Current delay of +23 minutes")?.compactDelay, "+23 m")
        let early = ResultMetadata.punctuality("Aktuální zpoždění −3 minuty", bundle: czech)
        XCTAssertEqual(early?.text, "Aktuální náskok 3 minuty")
        XCTAssertEqual(early?.compactDelay, "−3 m")
        XCTAssertNil(ResultMetadata.punctuality("Current delay of 0 minutes")?.compactDelay)
        XCTAssertEqual(
            knownStates.map { czech.localizedString(forKey: $0.key, value: nil, table: nil) },
            [
                "Aktuálně bez zpoždění",
                "Zpoždění se neočekává",
                "Odjezd bývá včas",
                "Příjezd bývá včas",
                "Odjezd bývá zpožděn",
                "Příjezd bývá zpožděn",
            ]
        )
        XCTAssertEqual(
            knownStates.map { english.localizedString(forKey: $0.key, value: nil, table: nil) },
            knownStates.map { $0.key }
        )
    }

    func testServiceRouteHighlightMatchesSearchStopsAndDirection() {
        let stops = [
            IDOSServiceStop(name: "Frýdek,Dobrovského"),
            IDOSServiceStop(name: "Frýdek,T.G.Masaryka"),
            IDOSServiceStop(name: "Frýdek,magistrát"),
            IDOSServiceStop(name: "Místek,Anenská")
        ]

        XCTAssertEqual(
            ServiceRouteHighlight(fromStop: "Frýdek-Místek,Frýdek,magistrát").range(in: stops),
            2...3
        )
        XCTAssertEqual(
            ServiceRouteHighlight(
                fromStop: "Frýdek,T.G.Masaryka",
                toStop: "Frýdek,magistrát"
            ).range(in: stops),
            1...2
        )
        XCTAssertEqual(
            ServiceRouteHighlight(toStop: "Frýdek,T.G.Masaryka").range(in: stops),
            0...1
        )
        XCTAssertEqual(
            ServiceRouteHighlight(fromStop: "Frýdek-Místek,Frýdek,magistrát").departureIndex(in: stops),
            2
        )
        XCTAssertNil(ServiceRouteHighlight(toStop: "Frýdek,T.G.Masaryka").departureIndex(in: stops))
    }

    func testServiceRouteInitialScrollWaitsForLoadedWindowLayout() async {
        var didScroll = false
        let scrollCompleted = expectation(description: "Initial route scroll was deferred")

        ServiceRouteInitialScroll.afterWindowLayout {
            didScroll = true
            scrollCompleted.fulfill()
        }

        XCTAssertFalse(didScroll)
        await fulfillment(of: [scrollCompleted])
        XCTAssertTrue(didScroll)
    }

    func testServiceRouteInitialScrollUsesNaturalContentBoundsAndSafeTopInset() {
        XCTAssertEqual(ServiceRouteInitialScroll.topClearance(for: .window), 16)
        XCTAssertEqual(ServiceRouteInitialScroll.topClearance(for: .preview), 20)
        XCTAssertFalse(ServiceRouteInitialScroll.needsPositioning(
            departureIndex: 0,
            viewportHeight: 520,
            routeBottom: 800
        ))
        XCTAssertFalse(ServiceRouteInitialScroll.needsPositioning(
            departureIndex: 2,
            viewportHeight: 520,
            routeBottom: 500
        ))
        XCTAssertTrue(ServiceRouteInitialScroll.needsPositioning(
            departureIndex: 2,
            viewportHeight: 520,
            routeBottom: 800
        ))
        XCTAssertEqual(
            ServiceRouteInitialScroll.anchor(
                viewportHeight: 520,
                departureHeight: 64,
                topClearance: 16
            ).y,
            16 / 456,
            accuracy: 0.000_001
        )
    }

    func testServicePreviewInitiallyScrollsToTheSearchedDepartureStop() async throws {
        let client = MockIDOSClient()
        let service = IDOSServiceDetail(
            id: "service-preview-scroll",
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            name: "R 879 Svitava",
            transportMode: .train,
            date: "30.7.2026",
            stops: (0..<30).map { index in
                IDOSServiceStop(
                    name: "Stop \(index)",
                    departureTime: String(format: "12:%02d", index)
                )
            }
        )
        await client.configureServiceDetail(service)

        let hostingView = NSHostingView(rootView: PresentedServicePreviewTestHost(
            selection: ServiceSelection(
                id: service.id,
                highlight: ServiceRouteHighlight(fromStop: "Stop 10", toStop: "Stop 14")
            ),
            client: client
        ))
        hostingView.frame = NSRect(x: 0, y: 0, width: 180, height: 80)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        defer {
            window.childWindows?.forEach { $0.close() }
            window.orderOut(nil)
        }

        let pendingScrollView = await waitForServicePreviewScrollView(in: window)
        let scrollView = try XCTUnwrap(pendingScrollView)
        defer { scrollView.window?.close() }
        let didReachDeparture = await waitForServicePreviewInitialScroll(in: scrollView)
        let requestCount = await client.serviceDetailRequestCount
        let documentHeight = try XCTUnwrap(scrollView.documentView).frame.height

        XCTAssertEqual(requestCount, 1)
        XCTAssertGreaterThan(documentHeight, scrollView.documentVisibleRect.height)
        XCTAssertTrue(
            didReachDeparture,
            "The preview should skip the route stops preceding the searched departure " +
                "(visible minY: \(scrollView.documentVisibleRect.minY), document height: \(documentHeight))."
        )
    }

    func testServiceRestrictionsAreInitiallyVisibleInTheWindowAndPreview() async throws {
        let client = MockIDOSClient()
        let service = IDOSServiceDetail(
            id: "service-restriction-scroll",
            name: "R 879 Svitava",
            stops: (0..<36).map { index in
                IDOSServiceStop(name: "Stop \(index)", departureTime: String(format: "12:%02d", index))
            },
            trafficRestrictions: [TransitConnectionInformation(text: "Engineering works between Stop 3 and Stop 4")]
        )
        await client.configureServiceDetail(service)
        let selection = ServiceSelection(
            id: service.id,
            highlight: ServiceRouteHighlight(fromStop: "Stop 3", toStop: "Stop 4")
        ).openingAtTrafficRestrictions()

        for presentation in [ResultDetailPresentation.window, .preview] {
            let content = Group {
                if presentation == .preview {
                    PresentedServicePreviewTestHost(selection: selection, client: client)
                } else {
                    ServiceDetailView(
                        selection: selection,
                        client: client,
                        showsItemDetails: false,
                        showsStopNoteText: false
                    )
                }
            }
            let hostingView = NSHostingView(rootView: content)
            hostingView.frame = NSRect(x: 0, y: 0, width: 440, height: 560)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            defer {
                window.childWindows?.forEach { $0.close() }
                window.orderOut(nil)
            }

            var scrollView: NSScrollView?
            if presentation == .preview {
                scrollView = await waitForServicePreviewScrollView(in: window)
            } else {
                for _ in 0..<100 {
                    scrollView = hostingView.allDescendantViews.compactMap { $0 as? NSScrollView }.first
                    if scrollView != nil { break }
                    try await Task.sleep(for: .milliseconds(10))
                }
            }
            let scroll = try XCTUnwrap(scrollView)

            var reachedRestrictions = false
            for _ in 0..<100 {
                if let document = scroll.documentView, scroll.documentVisibleRect.minY > 100,
                   scroll.documentVisibleRect.maxY >= document.bounds.maxY - 5 {
                    reachedRestrictions = true
                    break
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertTrue(reachedRestrictions, "The \(presentation) should scroll past the route to the restriction section.")
        }
    }

    func testServicePreviewNearRouteEndKeepsTheNaturalDocumentHeight() async throws {
        let service = IDOSServiceDetail(
            id: "service-preview-natural-end",
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            name: "R 879 Svitava",
            transportMode: .train,
            date: "30.7.2026",
            stops: (0..<18).map { index in
                IDOSServiceStop(
                    name: "Stop \(index)",
                    departureTime: String(format: "12:%02d", index)
                )
            }
        )

        func renderedDocumentHeight(highlight: ServiceRouteHighlight?) async throws -> CGFloat {
            let client = MockIDOSClient()
            await client.configureServiceDetail(service)
            let hostingView = NSHostingView(rootView: PresentedServicePreviewTestHost(
                selection: ServiceSelection(id: service.id, highlight: highlight),
                client: client
            ))
            hostingView.frame = NSRect(x: 0, y: 0, width: 180, height: 80)
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            defer {
                window.childWindows?.forEach { $0.close() }
                window.orderOut(nil)
            }

            let pendingScrollView = await waitForServicePreviewScrollView(in: window)
            let scrollView = try XCTUnwrap(pendingScrollView)
            defer { scrollView.window?.close() }
            let pendingDocumentHeight = await stableDocumentHeight(in: scrollView)
            return try XCTUnwrap(pendingDocumentHeight)
        }

        let naturalHeight = try await renderedDocumentHeight(highlight: nil)
        let positionedHeight = try await renderedDocumentHeight(
            highlight: ServiceRouteHighlight(fromStop: "Stop 16", toStop: "Stop 17")
        )

        XCTAssertEqual(positionedHeight, naturalHeight, accuracy: 1)
    }

    func testTrafficRestrictionScopeFollowsTheSelectedIDOSLeg() throws {
        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        var leg = TransitConnectionLeg(
            name: "S4 (Os 3008)",
            id: "service-3008",
            departureTime: "16:57",
            fromStation: "Ostrava hl.n.",
            arrivalTime: "17:07",
            toStation: "Ostrava-Svinov"
        )
        let unaffected = try XCTUnwrap(ServiceSelection(leg: leg, timetable: timetable))
        let restored = try JSONDecoder().decode(ServiceSelection.self, from: JSONEncoder().encode(unaffected))
        XCTAssertFalse(unaffected.includesTrafficRestrictions)
        XCTAssertFalse(restored.includesTrafficRestrictions)

        leg.departureTime = "17:08"
        leg.fromStation = "Ostrava-Svinov"
        leg.arrivalTime = "17:31"
        leg.toStation = "Mošnov,Ostrava Airport"
        leg.serviceInformation = [TransitServiceInformation(text: "Omezení provozu")]
        let affected = try XCTUnwrap(ServiceSelection(leg: leg, timetable: timetable))
        XCTAssertTrue(affected.includesTrafficRestrictions)
        let targeted = affected.openingAtTrafficRestrictions()
        let restoredTarget = try JSONDecoder().decode(ServiceSelection.self, from: JSONEncoder().encode(targeted))
        XCTAssertEqual(restoredTarget, targeted)
        XCTAssertNotEqual(restoredTarget, affected)
        XCTAssertEqual(restoredTarget.id, affected.id)
        XCTAssertTrue(restoredTarget.opensAtTrafficRestrictions)
        XCTAssertTrue(ServiceSelection(id: affected.serviceID, timetable: timetable).includesTrafficRestrictions)
    }

    func testServiceSelectionRoundTripsThroughWindowState() throws {
        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        let selection = ServiceSelection(
            id: "service-301",
            timetable: timetable,
            highlight: ServiceRouteHighlight(fromStop: "Frýdlant n. O.", toStop: "Ostravice")
        )

        let data = try JSONEncoder().encode(selection)
        let decoded = try JSONDecoder().decode(ServiceSelection.self, from: data)

        XCTAssertEqual(decoded, selection)
        XCTAssertEqual(decoded.serviceID, "service-301")
        XCTAssertEqual(decoded.timetable, timetable)
        XCTAssertEqual(decoded.dataSourceID, .idos)
        XCTAssertEqual(
            decoded.id,
            AppTransitValueIdentity(
                dataSourceID: .idos,
                timetableIdentifier: "vlaky",
                valueIdentifier: "service-301"
            )
        )
    }

    func testServiceDetailUsesTheSelectedLegsLivePunctuality() throws {
        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        var leg = TransitConnectionLeg(
            name: "EC 145 Ostravan",
            id: "service-145",
            departureTime: "19:46",
            fromStation: "Ostrava hl.n.",
            arrivalTime: "21:24",
            toStation: "Žilina",
            delay: "Current delay of 23 minutes"
        )

        let delayed = try XCTUnwrap(ServiceSelection(leg: leg, timetable: timetable))
        let restored = try JSONDecoder().decode(ServiceSelection.self, from: JSONEncoder().encode(delayed))
        XCTAssertEqual(delayed.punctuality?.status, .offset(minutes: 23))
        XCTAssertEqual(restored, delayed)
        XCTAssertEqual(restored.punctuality, delayed.punctuality)

        leg.delay = "Currently no delay"
        let onTime = try XCTUnwrap(ServiceSelection(leg: leg, timetable: timetable))
        XCTAssertEqual(onTime.punctuality?.status, .onTime)
        XCTAssertEqual(onTime.id, delayed.id)
        XCTAssertNotEqual(onTime, delayed)

        leg.delay = "Departure tends to be on time"
        let historyURL = "https://idos.cz/vlaky/spojeni/prehled/?p=connection"
        let historical = try XCTUnwrap(ServiceSelection(leg: leg, timetable: timetable, delayHistoryURL: historyURL))
        let restoredHistory = try JSONDecoder().decode(ServiceSelection.self, from: JSONEncoder().encode(historical))
        XCTAssertEqual(restoredHistory.punctuality?.status, .historical(isDelayed: false))
        XCTAssertEqual(restoredHistory.delayHistoryURL, historyURL)
    }

    func testServiceSelectionRestoresLegacyWindowStateAsIDOS() throws {
        let data = Data(#"{"id":"legacy-service"}"#.utf8)

        let decoded = try JSONDecoder().decode(ServiceSelection.self, from: data)

        XCTAssertEqual(decoded.serviceID, "legacy-service")
        XCTAssertEqual(decoded.timetable, .defaultTimetable)
        XCTAssertEqual(decoded.dataSourceID, .idos)
        XCTAssertTrue(decoded.includesTrafficRestrictions)
        XCTAssertFalse(decoded.opensAtTrafficRestrictions)
        XCTAssertNil(decoded.punctuality)
        XCTAssertEqual(
            decoded.id,
            AppTransitValueIdentity(
                dataSourceID: .idos,
                timetableIdentifier: TransitTimetable.defaultTimetable.identifier,
                valueIdentifier: "legacy-service"
            )
        )
    }

    func testServiceDetailLoadsUsingTheSelectionsExactTimetable() async {
        let client = MockIDOSClient()
        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        let model = ServiceDetailViewModel(
            id: "train-301",
            timetable: timetable,
            client: client
        )

        await model.load()

        let requestedTimetables = await client.serviceDetailRequestTimetables
        XCTAssertEqual(requestedTimetables, [timetable])
    }

    func testServiceRefreshReplacesTheRouteAndKeepsItIfANewRequestFails() async {
        let client = MockIDOSClient()
        let first = IDOSServiceDetail(id: "service-1", name: "Original route", stops: [])
        let updated = IDOSServiceDetail(id: "service-1", name: "Updated route", stops: [])
        await client.configureServiceDetail(first)
        let model = ServiceDetailViewModel(id: first.id, client: client)
        await model.load()
        XCTAssertEqual(model.service, first)

        await client.configureServiceDetail(updated)
        await model.refresh()
        XCTAssertEqual(model.service, updated)
        XCTAssertFalse(model.isLoading)

        await client.configureServiceDetailFailure(detail: "Offline")
        await model.refresh()
        XCTAssertEqual(model.service, updated)
        XCTAssertNotNil(model.errorMessage)
        let requestCount = await client.serviceDetailRequestCount
        XCTAssertEqual(requestCount, 3)
    }

    func testOpeningServiceDetailRequestsFareForTheHighlightedStopsAndBoardingDate() async {
        actor FareSource: IDOSClienting, TransitServiceFareProviding {
            nonisolated let descriptor = TransitDataSourceDescriptor.idos
            let service: TransitServiceDetail
            let fareRequested: XCTestExpectation
            var requestedRange: ClosedRange<Int>?
            var requestedDate: TransitDate?

            init(service: TransitServiceDetail, fareRequested: XCTestExpectation) {
                self.service = service
                self.fareRequested = fareRequested
            }

            func serviceDetail(
                id: String,
                timetable: TransitTimetable,
                language: TransitLanguage
            ) async throws -> TransitServiceDetail {
                service
            }

            func serviceFares(
                for service: TransitServiceDetail,
                stopRange: ClosedRange<Int>,
                departureDate: TransitDate,
                language: TransitLanguage
            ) async throws -> [TransitConnectionFare] {
                requestedRange = stopRange
                requestedDate = departureDate
                fareRequested.fulfill()
                return [TransitConnectionFare(section: "Benzina > Náměstí", tariffs: ["106 Kč, Tarif ODIS"])]
            }
        }

        let service = TransitServiceDetail(
            id: "bus-985",
            name: "Bus 985",
            date: "30.11.2026",
            stops: [
                TransitServiceStop(name: "Výchozí", departureTime: "23:50"),
                TransitServiceStop(name: "Benzina", departureTime: "00:15"),
                TransitServiceStop(name: "Náměstí", arrivalTime: "00:45"),
                TransitServiceStop(name: "Konečná", arrivalTime: "01:05"),
            ]
        )
        let fareRequested = expectation(description: "Opening the service detail requests its fares")
        let source = FareSource(service: service, fareRequested: fareRequested)
        let hostingView = NSHostingView(rootView: ServiceDetailView(
            selection: ServiceSelection(
                id: service.id,
                timetable: service.timetable,
                highlight: ServiceRouteHighlight(fromStop: "Benzina", toStop: "Náměstí")
            ),
            client: source,
            showsItemDetails: false,
            showsStopNoteText: false
        ))
        hostingView.frame = NSRect(x: 0, y: 0, width: 520, height: 640)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .titled,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        await fulfillment(of: [fareRequested], timeout: 2)
        let range = await source.requestedRange
        let date = await source.requestedDate
        XCTAssertEqual(range, 1...2)
        XCTAssertEqual(date, TransitDate(year: 2026, month: 12, day: 1))
    }

    func testServiceDetailShowsReplacementBusBeforeExpandingInformation() async {
        let client = MockIDOSClient()
        let service = TransitServiceDetail(
            id: "train-3008",
            name: "S4 (Os 3008)",
            transportMode: .train,
            stops: [TransitServiceStop(name: "Studénka"), TransitServiceStop(name: "Mošnov,Ostrava Airport")],
            information: ["Náhradní autobusová doprava (Studénka → Mošnov,Ostrava Airport)"]
        )
        await client.configureServiceDetail(service)
        let hostingView = NSHostingView(rootView: ServiceDetailView(
            selection: ServiceSelection(id: service.id),
            client: client,
            showsItemDetails: false,
            showsStopNoteText: false
        ))
        hostingView.frame = NSRect(x: 0, y: 0, width: ServiceDetailView.minimumWindowWidth, height: 520)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .titled,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        for _ in 0..<100 {
            hostingView.layoutSubtreeIfNeeded()
            if hostingView.allDescendantViews.contains(where: { $0 is OptionClickCaptureView }) {
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("The replacement bus symbol should be visible when the service detail opens")
    }

    func testServiceDetailWindowLoadsARetargetedSelection() async {
        let client = MockIDOSClient()
        let selectionModel = ServiceDetailWindowSelectionTestModel(
            selection: ServiceSelection(id: "bus-13112")
        )
        let hostingView = NSHostingView(
            rootView: ServiceDetailWindowSelectionTestHost(
                selectionModel: selectionModel,
                client: client
            )
        )
        hostingView.frame = NSRect(x: 0, y: 0, width: 520, height: 640)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .titled,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        let loadedInitialSelection = await waitForServiceDetailRequests(1, from: client)
        XCTAssertTrue(loadedInitialSelection)

        selectionModel.selection = ServiceSelection(id: "train-13104")

        let loadedRetargetedSelection = await waitForServiceDetailRequests(2, from: client)
        let requestIDs = await client.serviceDetailRequestIDs
        XCTAssertTrue(loadedRetargetedSelection)
        XCTAssertEqual(requestIDs, ["bus-13112", "train-13104"])
    }

    func testCompleteServiceDetailRendersAtCompactWindowWidth() {
        XCTAssertEqual(ServiceDetailView.defaultWindowWidth, 400)
        XCTAssertEqual(ServiceDetailView.minimumWindowWidth, 400)

        let hostingView = NSHostingView(
            rootView: ServiceDetailView(
                selection: ServiceSelection(id: "service-1"),
                client: MockIDOSClient(),
                showsItemDetails: false,
                showsStopNoteText: false
            )
            .frame(width: ServiceDetailView.minimumWindowWidth, height: 520)
        )
        hostingView.frame = NSRect(
            x: 0,
            y: 0,
            width: ServiceDetailView.minimumWindowWidth,
            height: 520
        )
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .titled,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        hostingView.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        XCTAssertEqual(
            hostingView.frame.size,
            NSSize(width: ServiceDetailView.minimumWindowWidth, height: 520)
        )
        XCTAssertGreaterThan(hostingView.fittingSize.height, 0)
    }

    func testServiceDateMovesIntoWindowTitleOnlyAfterScrollingOutOfView() {
        let service = IDOSServiceDetail(
            id: "tram-4",
            name: "Tram 4",
            transportMode: .tram,
            date: "19.7.2026",
            stops: []
        )

        XCTAssertEqual(
            ServiceWindowTitlePresentation.title(for: service, dateIsUnderTitle: false),
            "🚋 Tram 4"
        )
        XCTAssertEqual(
            ServiceWindowTitlePresentation.title(
                for: service,
                dateIsUnderTitle: true,
                locale: Locale(identifier: "en_GB")
            ),
            "🚋 Tram 4 · Sunday, 19 July 2026"
        )
        XCTAssertEqual(
            ServiceWindowTitlePresentation.title(
                for: service,
                dateIsUnderTitle: true,
                locale: Locale(identifier: "cs_CZ")
            ),
            "🚋 Tram 4 · neděle 19. července 2026"
        )
        XCTAssertFalse(
            ServiceWindowTitlePresentation.dateIsUnderTitle(
                frame: CGRect(x: 0, y: -18, width: 80, height: 19)
            )
        )
        XCTAssertTrue(
            ServiceWindowTitlePresentation.dateIsUnderTitle(
                frame: CGRect(x: 0, y: -19, width: 80, height: 19)
            )
        )
    }

    func testConnectionTimeMovesIntoWindowTitleOnlyAfterScrollingOutOfView() {
        let connection = connection(id: "connection-title")

        XCTAssertEqual(
            ConnectionWindowTitlePresentation.title(for: connection, timeIsUnderTitle: false),
            "Praha hl.n. → Brno hl.n."
        )
        XCTAssertEqual(
            ConnectionWindowTitlePresentation.title(for: connection, timeIsUnderTitle: true),
            "Praha hl.n. → Brno hl.n. · 12:00 → 14:30"
        )
        XCTAssertFalse(
            ConnectionWindowTitlePresentation.timeIsUnderTitle(
                frame: CGRect(x: 0, y: -27, width: 150, height: 28)
            )
        )
        XCTAssertTrue(
            ConnectionWindowTitlePresentation.timeIsUnderTitle(
                frame: CGRect(x: 0, y: -28, width: 150, height: 28)
            )
        )
    }

    func testCompleteConnectionRoundTripsThroughWindowState() throws {
        let selection = ConnectionSelection(
            connection: connection(id: "connection-window", timetableIdentifier: "vlaky"),
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains")
        )

        let data = try JSONEncoder().encode(selection)
        let decoded = try JSONDecoder().decode(ConnectionSelection.self, from: data)

        XCTAssertEqual(decoded, selection)
        XCTAssertEqual(
            decoded.id,
            AppTransitValueIdentity(
                dataSourceID: .idos,
                timetableIdentifier: "vlaky",
                valueIdentifier: "connection-window"
            )
        )
        XCTAssertEqual(Set([decoded, selection]).count, 1)
    }

    func testOptionConnectionDetailKeepsItsReferenceAndCopiesOnlyTheCompactValue() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://idos.cz"))
        var result = connection(id: "connection-reference", timetableIdentifier: "vlaky")
        result.shareURL = "https://idos.cz/en/vlaky/spojeni/prehled/?p=abc.123%2Btoken%2F%3D&utm_source=idos"
        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        let standard = ConnectionSelection(connection: result, timetable: timetable)
        let option = ConnectionSelection(connection: result, timetable: timetable, revealsDetailReference: true)

        XCTAssertNil(standard.detailReference(baseURL: baseURL))
        XCTAssertNotEqual(standard, option)
        XCTAssertEqual(Set([standard, option]).count, 2)

        let restored = try JSONDecoder().decode(ConnectionSelection.self, from: JSONEncoder().encode(option))
        XCTAssertTrue(restored.revealsDetailReference)
        let reference = try XCTUnwrap(restored.detailReference(baseURL: baseURL))
        XCTAssertEqual(reference.value, "vlaky:abc.123+token/=")

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(reference.copy(to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), reference.value)
    }

    func testConnectionDetailReferenceUsesTheTimetableInTheIDOSPermalink() throws {
        let baseURL = try XCTUnwrap(URL(string: "https://idos.cz"))
        let reference = ConnectionDetailReference(permalink: "/pid/spojeni/prehled/?p=reference_1-", baseURL: baseURL)
        XCTAssertEqual(reference?.value, "pid:reference_1-")

        for url in [
            "https://example.com/vlaky/spojeni/prehled/?p=token",
            "https://idos.cz/vlaky/spojeni/vysledky/?p=token",
            "https://idos.cz/vlaky/spojeni/prehled/?p=",
            "https://idos.cz/vlaky/spojeni/prehled/?p=first&p=second",
            "https://idos.cz/vlaky/spojeni/prehled/?p=has%20spaces",
        ] {
            XCTAssertNil(ConnectionDetailReference(permalink: url, baseURL: baseURL), url)
        }
    }

    func testConnectionSelectionRestoresLegacyIDOSWindowTimetable() throws {
        struct LegacySelection: Encodable {
            let connection: TransitConnection
            let timetable: TransitTimetable
        }

        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        let data = try JSONEncoder().encode(
            LegacySelection(
                connection: connection(id: "legacy-connection"),
                timetable: timetable
            )
        )

        let decoded = try JSONDecoder().decode(ConnectionSelection.self, from: data)

        XCTAssertEqual(decoded.connection.dataSourceID, .idos)
        XCTAssertEqual(decoded.connection.timetableIdentifier, timetable.identifier)
        XCTAssertEqual(decoded.timetable, timetable)
        XCTAssertFalse(decoded.revealsDetailReference)
    }

    func testConnectionSelectionCannotRouteThroughAnotherProvider() {
        let municipalConnection = TransitConnection(
            dataSourceID: "municipal",
            timetableIdentifier: "metro",
            id: "connection-42",
            departureTime: "08:00",
            departureStation: "River Market",
            arrivalTime: "08:10",
            arrivalStation: "Museum",
            duration: "10 min",
            legs: []
        )

        let selection = ConnectionSelection(
            connection: municipalConnection,
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains")
        )

        XCTAssertEqual(selection.dataSourceID, TransitDataSourceID("municipal"))
        XCTAssertEqual(selection.timetable.dataSourceID, TransitDataSourceID("municipal"))
        XCTAssertEqual(selection.timetable.identifier, "metro")
    }

    func testResultOwnershipDoesNotFollowAMutableTimetablePicker() {
        let idos = TransitTimetable(
            dataSourceID: .idos,
            identifier: "shared",
            displayName: "IDOS Shared"
        )
        let municipal = TransitTimetable(
            dataSourceID: "municipal",
            identifier: "shared",
            displayName: "Municipal Shared"
        )
        let connection = TransitConnection(
            dataSourceID: municipal.dataSourceID,
            timetableIdentifier: municipal.identifier,
            id: "same-result-id",
            departureTime: "08:00",
            departureStation: "River Market",
            arrivalTime: "08:10",
            arrivalStation: "Museum",
            duration: "10 min",
            legs: []
        )
        let departure = TransitDeparture(
            dataSourceID: municipal.dataSourceID,
            timetableIdentifier: municipal.identifier,
            id: "same-result-id",
            time: "08:00",
            lineName: "M1",
            destination: "Museum"
        )

        XCTAssertEqual(connection.appTimetable(in: [idos, municipal]), municipal)
        XCTAssertEqual(departure.appTimetable(in: [idos, municipal]), municipal)
        let expectedIdentity = AppTransitValueIdentity(
            dataSourceID: "municipal",
            timetableIdentifier: "shared",
            valueIdentifier: "same-result-id"
        )
        XCTAssertEqual(connection.appIdentity, expectedIdentity)
        XCTAssertEqual(departure.appIdentity, expectedIdentity)

        XCTAssertNotEqual(
            AppTransitValueIdentity(
                dataSourceID: "municipal:shared",
                timetableIdentifier: "same",
                valueIdentifier: "result:id"
            ),
            AppTransitValueIdentity(
                dataSourceID: "municipal",
                timetableIdentifier: "shared:same",
                valueIdentifier: "result:id"
            )
        )
    }

    func testCompleteConnectionDetailRendersAtCompactWindowWidth() {
        XCTAssertEqual(ConnectionDetailView.defaultWindowWidth, 400)
        XCTAssertEqual(ConnectionDetailView.minimumWindowWidth, 400)
        var result = connection(id: "connection-detail", timetableIdentifier: "vlaky")
        let token = String(repeating: "abc.123-", count: 25)
        result.shareURL = "https://idos.cz/vlaky/spojeni/prehled/?p=\(token)"

        for revealsDetailReference in [false, true] {
            let selection = ConnectionSelection(
                connection: result,
                timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
                revealsDetailReference: revealsDetailReference
            )
            let hostingView = NSHostingView(
                rootView: ConnectionDetailView(
                    selection: selection,
                    client: MockIDOSClient(),
                    showsConnectionBadges: false,
                    showsItemDetails: false,
                    showsServiceInformationText: false,
                    showsStopNoteText: false
                )
                    .frame(width: ConnectionDetailView.minimumWindowWidth, height: 500)
            )
            hostingView.frame = NSRect(
                x: 0,
                y: 0,
                width: ConnectionDetailView.minimumWindowWidth,
                height: 500
            )
            let window = NSWindow(
                contentRect: hostingView.frame,
                styleMask: .titled,
                backing: .buffered,
                defer: false
            )
            window.contentView = hostingView
            window.makeKeyAndOrderFront(nil)
            hostingView.layoutSubtreeIfNeeded()
            defer { window.orderOut(nil) }

            XCTAssertEqual(
                hostingView.frame.size,
                NSSize(width: ConnectionDetailView.minimumWindowWidth, height: 500)
            )
            XCTAssertGreaterThan(hostingView.fittingSize.height, 0)
        }
    }

    func testConnectionSearchBuildsCompleteIDOSRequest() async {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client, calendarImporter: RecordingCalendarImporter())
        model.from = "Praha"
        model.to = " Brno "
        model.timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        let fromSelection = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(text: "Praha", listID: "100003", itemID: "5457076"),
            kind: .train
        )
        let viaSelection = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(
                text: "Pardubice",
                listID: "100003",
                itemID: "5456463"
            ),
            kind: .train
        )
        model.fromSelection = fromSelection
        model.journeyOptions = [
            JourneyOptionEntry(viaPlace: " Pardubice ", viaSelection: viaSelection),
            JourneyOptionEntry(viaPlace: ""),
            JourneyOptionEntry(viaPlace: "Olomouc"),
            JourneyOptionEntry(
                kind: .transportMode,
                transportModeFilterOperation: .only,
                transportMode: .regionalTrain
            ),
            JourneyOptionEntry(
                kind: .transportMode,
                transportModeFilterOperation: .only,
                transportMode: .cityTrolleybus
            ),
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .maximumTransfers,
                maximumTransfers: 2
            ),
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .minimumTransferTime,
                minimumTransferTime: 5
            ),
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .maximumTransferTime,
                maximumTransferTime: 360
            ),
            JourneyOptionEntry(
                kind: .walkingDistances,
                walkingConstraint: .maximumWalkingTime,
                maximumWalkingTime: 45
            ),
            JourneyOptionEntry(
                kind: .walkingDistances,
                walkingConstraint: .maximumCityWalkingTime,
                maximumCityWalkingTime: 20
            ),
            JourneyOptionEntry(
                kind: .walkingDistances,
                walkingConstraint: .walkToNearbyStops,
                walkToNearbyStops: false
            ),
            JourneyOptionEntry(
                kind: .walkingDistances,
                walkingConstraint: .sameNameWalkingTransfersOnly,
                sameNameWalkingTransfersOnly: true
            ),
            JourneyOptionEntry(
                kind: .onlyConnections,
                connectionRequirement: .wheelchairAccessibleConnectionsOnly
            ),
            JourneyOptionEntry(
                kind: .onlyConnections,
                connectionRequirement: .lowFloorConnectionsOnly
            ),
            JourneyOptionEntry(
                kind: .onlyConnections,
                connectionRequirement: .trainConnectionsForWheelchairPassengers
            ),
            JourneyOptionEntry(
                kind: .onlyConnections,
                connectionRequirement: .trainConnectionsForPassengersWithChildren
            ),
            JourneyOptionEntry(
                kind: .onlyConnections,
                connectionRequirement: .connectionsForPassengersWithBicycles
            ),
            JourneyOptionEntry(kind: .preference, preference: .busyRoutes),
            JourneyOptionEntry(kind: .preference, preference: .trainsOverBuses),
            JourneyOptionEntry(
                kind: .onlyConnections,
                connectionRequirement: .withBedsOrCouchettes
            ),
        ]
        model.isArrival = true

        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertEqual(request?.from, "Praha")
        XCTAssertEqual(request?.to, "Brno")
        XCTAssertEqual(request?.fromSelection, fromSelection.idosSelection)
        XCTAssertNil(request?.toSelection)
        XCTAssertEqual(request?.via, ["Pardubice", "Olomouc"])
        XCTAssertEqual(request?.viaSelections?.count, 2)
        XCTAssertEqual(request?.viaSelections?[0], viaSelection.idosSelection)
        XCTAssertNil(request?.viaSelections?[1])
        XCTAssertEqual(request?.transportModeFilter, .init(
            operation: .only,
            modes: [.regionalTrain, .cityTrolleybus]
        ))
        XCTAssertEqual(request?.timetable.slug, "vlaky")
        XCTAssertNil(request?.date)
        XCTAssertNil(request?.time)
        XCTAssertEqual(request?.serviceDate, TransitRequestFormatting.serviceDate(from: model.date))
        XCTAssertEqual(request?.serviceTime, TransitRequestFormatting.serviceTime(from: model.time))
        XCTAssertEqual(request?.isArrival, true)
        XCTAssertEqual(request?.maxTransfers, 2)
        XCTAssertEqual(request?.minimumTransferTime, 5)
        XCTAssertEqual(request?.maximumTransferTime, 360)
        XCTAssertEqual(request?.maximumWalkingTime, 45)
        XCTAssertEqual(request?.maximumCityWalkingTime, 20)
        XCTAssertEqual(request?.walkToNearbyStops, false)
        XCTAssertEqual(request?.sameNameWalkingTransfersOnly, true)
        XCTAssertEqual(request?.wheelchairAccessibleConnectionsOnly, true)
        XCTAssertEqual(request?.lowFloorConnectionsOnly, true)
        XCTAssertEqual(request?.preferTrainsOverBuses, true)
        XCTAssertEqual(request?.trainConnectionsForWheelchairPassengers, true)
        XCTAssertEqual(request?.trainConnectionsForPassengersWithChildren, true)
        XCTAssertEqual(request?.connectionsForPassengersWithBicycles, true)
        XCTAssertEqual(request?.preferBusyRoutes, true)
        XCTAssertEqual(request?.bedOrCouchettePreference, .use)
        XCTAssertEqual(request?.resultLimit, 10)
        let searchLanguage = await client.lastConnectionSearchLanguage
        XCTAssertEqual(searchLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertEqual(model.connections.first?.id, "connection-1")
        XCTAssertTrue(model.hasCompletedSearch)
        XCTAssertNil(model.errorMessage)
    }

    func testCarrierAndLineRowsBuildIndependentLists() async throws {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client, calendarImporter: RecordingCalendarImporter())
        model.from = "Praha"
        model.to = "Brno"
        let firstCarrier = try XCTUnwrap(model.journeyOptions.first?.id)
        model.setJourneyOptionKind(.carriers, for: firstCarrier)
        model.journeyOptions[0].filterName = " České dráhy "
        model.setNameFilterOperation(.exclude, for: firstCarrier)
        model.addJourneyOption(after: firstCarrier)
        XCTAssertEqual(model.journeyOptions.map(\.kind), [.carriers, .carriers])
        XCTAssertEqual(model.journeyOptions.map(\.nameFilterOperation), [.exclude, .exclude])
        let secondCarrier = model.journeyOptions[1].id
        model.journeyOptions[1].filterName = "RegioJet"
        model.addJourneyOption(after: secondCarrier)
        let firstLine = model.journeyOptions[2].id
        model.setJourneyOptionKind(.lines, for: firstLine)
        model.journeyOptions[2].filterName = "R19"
        model.addJourneyOption(after: firstLine)
        model.journeyOptions[3].filterName = "Ex3"
        model.addJourneyOption(after: model.journeyOptions[3].id)
        model.journeyOptions[4].filterName = " "

        model.setNameFilterOperation(.only, for: secondCarrier)
        XCTAssertEqual(model.journeyOptions[0].nameFilterOperation, .only)
        model.setNameFilterOperation(.exclude, for: firstCarrier)
        XCTAssertEqual(model.journeyOptions[1].nameFilterOperation, .exclude)
        XCTAssertEqual(model.journeyOptions.suffix(3).map(\.nameFilterOperation), [.only, .only, .only])

        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertEqual(request?.carrierFilter, .init(operation: .exclude, names: ["České dráhy", "RegioJet"]))
        XCTAssertEqual(request?.lineFilter, .init(operation: .only, names: ["R19", "Ex3"]))
    }

    func testUntouchedConnectionDateAndTimeStayCurrentUntilSearchOrEditing() async {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client, calendarImporter: RecordingCalendarImporter())
        let firstNow = serviceDate(2026, 8, 1).addingTimeInterval(21 * 60 * 60)
        let nextMorning = serviceDate(2026, 8, 2).addingTimeInterval(10 * 60 * 60)

        model.refreshCurrentDateAndTime(now: firstNow)
        model.refreshCurrentDateAndTime(now: nextMorning)

        XCTAssertEqual(model.date, nextMorning)
        XCTAssertEqual(model.time, nextMorning)
        XCTAssertTrue(model.usesCurrentDateAndTime)

        model.from = "Praha"
        model.to = "Brno"
        await model.search()
        model.refreshCurrentDateAndTime(now: serviceDate(2026, 8, 3))

        XCTAssertEqual(model.date, nextMorning)
        XCTAssertEqual(model.time, nextMorning)
        XCTAssertFalse(model.usesCurrentDateAndTime)

        let editedModel = ConnectionsViewModel(
            client: MockIDOSClient(),
            calendarImporter: RecordingCalendarImporter()
        )
        editedModel.refreshCurrentDateAndTime(now: firstNow)
        editedModel.time = nextMorning
        editedModel.refreshCurrentDateAndTime(now: serviceDate(2026, 8, 3))

        XCTAssertEqual(editedModel.date, firstNow)
        XCTAssertEqual(editedModel.time, nextMorning)
        XCTAssertFalse(editedModel.usesCurrentDateAndTime)

        editedModel.selectCurrentDateAndTime(now: firstNow)

        XCTAssertEqual(editedModel.date, firstNow)
        XCTAssertEqual(editedModel.time, firstNow)
        XCTAssertTrue(editedModel.usesCurrentDateAndTime)
    }

    func testConnectionPlaceSelectionsFollowSwapAndClearAfterEditing() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let station = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(text: "Frýdek-Místek", listID: "100003", itemID: "10357"),
            kind: .train
        )
        let municipality = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(text: "Ostrava", listID: "1", itemID: "10278"),
            kind: .municipality
        )
        model.from = station.text
        model.fromSelection = station
        model.to = municipality.text
        model.toSelection = municipality

        model.swapEndpoints()

        XCTAssertEqual(model.from, municipality.text)
        XCTAssertEqual(model.fromSelection, municipality)
        XCTAssertEqual(model.fromSelection?.kind, .municipality)
        XCTAssertEqual(model.to, station.text)
        XCTAssertEqual(model.toSelection, station)
        XCTAssertEqual(model.toSelection?.kind, .train)

        model.to = "Frýdek-Místek,Frýdek,aut.nádr."

        XCTAssertNil(model.toSelection)

        model.fromSelection = municipality
        model.timetable = IDOSTimetable(slug: "pid", displayName: "Prague + PID")

        XCTAssertNil(model.fromSelection)
    }

    func testViaPlaceSelectionsClearAfterEditingOrChangingTimetable() {
        let selection = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(
                text: "Pardubice hl.n.",
                listID: "100003",
                itemID: "5456463"
            ),
            kind: .train
        )
        var entry = JourneyOptionEntry(
            viaPlace: selection.text,
            viaSelection: selection
        )

        entry.viaPlace = "Pardubice centrum"

        XCTAssertNil(entry.viaSelection)

        let model = ConnectionsViewModel(
            client: MockIDOSClient(),
            calendarImporter: RecordingCalendarImporter()
        )
        model.journeyOptions = [JourneyOptionEntry(
            viaPlace: selection.text,
            viaSelection: selection
        )]

        model.timetable = IDOSTimetable(slug: "pid", displayName: "Prague + PID")

        XCTAssertNil(model.journeyOptions[0].viaSelection)
    }

    func testBedOrCouchetteRequirementsFollowTheSelectedTimetable() async {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(
            client: client,
            calendarImporter: RecordingCalendarImporter()
        )
        let option = JourneyOptionEntry(
            kind: .onlyConnections,
            connectionRequirement: .withBedsOrCouchettes
        )
        model.journeyOptions = [option]

        XCTAssertTrue(model.supportedConnectionRequirements.contains(.withBedsOrCouchettes))
        XCTAssertTrue(model.supportedConnectionRequirements.contains(.withoutBedsOrCouchettes))
        XCTAssertEqual(model.bedOrCouchettePreference, .use)

        model.timetable = IDOSTimetable(slug: "autobusy", displayName: "Buses")

        XCTAssertFalse(model.supportedConnectionRequirements.contains(.withBedsOrCouchettes))
        XCTAssertFalse(model.supportedConnectionRequirements.contains(.withoutBedsOrCouchettes))
        XCTAssertEqual(model.journeyOptions, [JourneyOptionEntry(id: option.id)])
        model.from = "Praha"
        model.to = "Brno"
        await model.search()
        let request = await client.lastConnectionRequest
        XCTAssertNil(request?.bedOrCouchettePreference)

        model.timetable = IDOSTimetable(slug: "vlakyautobusy", displayName: "Trains + Buses")

        XCTAssertTrue(model.supportedConnectionRequirements.contains(.withBedsOrCouchettes))
        XCTAssertTrue(model.supportedConnectionRequirements.contains(.withoutBedsOrCouchettes))
        model.journeyOptions = [JourneyOptionEntry(
            id: option.id,
            kind: .onlyConnections,
            connectionRequirement: .withoutBedsOrCouchettes
        )]
        await model.search()
        let negativeRequest = await client.lastConnectionRequest
        XCTAssertEqual(negativeRequest?.bedOrCouchettePreference, .doNotUse)
    }

    func testPublishedConnectionOptionsReplaceChoicesWhenTimetableChanges() async throws {
        struct DiscoveredSource: IDOSClienting {
            let descriptor = TransitDataSourceDescriptor.idos
            let recorder: MockIDOSClient

            func knownConnectionSearchOptions(for timetable: TransitTimetable) -> TransitConnectionSearchOptions? {
                nil
            }

            func connectionSearchOptions(
                for timetable: TransitTimetable,
                language: TransitLanguage
            ) async throws -> TransitConnectionSearchOptions {
                if timetable.slug == "vlaky" {
                    return .init(
                        options: [.via, .transportModeFilters, .trainsWithoutCompulsoryReservationOnly],
                        transportModes: [.regionalTrain]
                    )
                }
                return .init(
                    options: [.via, .transportModeFilters, .wheelchairAccessibleConnectionsOnly],
                    transportModes: [.cityMetro, .cityNightTram]
                )
            }

            func findConnectionsPage(
                request: TransitConnectionRequest,
                language: TransitLanguage
            ) async throws -> TransitConnectionPage {
                try await recorder.findConnectionsPage(request: request, language: language)
            }
        }

        let recorder = MockIDOSClient()
        let model = ConnectionsViewModel(
            client: DiscoveredSource(recorder: recorder),
            preferredTimetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            calendarImporter: RecordingCalendarImporter()
        )
        model.from = "Praha"
        model.to = "Brno"
        XCTAssertTrue(model.supportedJourneyOptionKinds.isEmpty)
        await model.loadConnectionSearchOptions()

        XCTAssertEqual(model.timetable.slug, "vlaky")
        XCTAssertEqual(model.supportedConnectionRequirements, [.trainsWithoutCompulsoryReservationOnly])
        XCTAssertEqual(model.supportedTransportModes, [.regionalTrain])
        let via = try XCTUnwrap(model.journeyOptions.first?.id)
        model.journeyOptions[0].viaPlace = "Pardubice"
        model.addJourneyOption(after: via)
        let reservation = model.journeyOptions[1].id
        model.setJourneyOptionKind(.onlyConnections, for: reservation)
        model.addJourneyOption(after: reservation)
        let mode = model.journeyOptions[2].id
        model.setJourneyOptionKind(.transportMode, for: mode)
        await model.search()
        let trainRequest = await recorder.lastConnectionRequest
        XCTAssertEqual(trainRequest?.trainsWithoutCompulsoryReservationOnly, true)
        XCTAssertEqual(trainRequest?.transportModeFilter?.modes, [.regionalTrain])

        model.timetable = IDOSTimetable(slug: "pid", displayName: "Prague + PID")
        XCTAssertTrue(model.supportedJourneyOptionKinds.isEmpty)
        await model.loadConnectionSearchOptions()

        XCTAssertEqual(model.supportedConnectionRequirements, [.wheelchairAccessibleConnectionsOnly])
        XCTAssertEqual(model.supportedTransportModes, [.cityMetro, .cityNightTram])
        XCTAssertEqual(model.journeyOptions.map(\.id), [via])
        XCTAssertEqual(model.viaPlaceNames, ["Pardubice"])
        await model.search()
        let cityRequest = await recorder.lastConnectionRequest
        XCTAssertNil(cityRequest?.trainsWithoutCompulsoryReservationOnly)
        XCTAssertNil(cityRequest?.transportModeFilter)
        XCTAssertEqual(cityRequest?.via, ["Pardubice"])
    }

    func testEveryPublishedIDOSTimetableCombinationUpdatesEditorAndSearchRequest() async throws {
        typealias Option = TransitConnectionOption
        typealias Mode = TransitConnectionTransportMode

        // One timetable per distinct combination published by the IDOS Connections form on 2026-11-30.
        let common: Set<Option> = [
            .onlyDirect, .via, .transportModeFilters, .carrierFilter, .lineFilter,
            .maximumTransfers, .minimumTransferTime, .maximumTransferTime,
            .maximumWalkingTime, .walkToNearbyStops, .sameNameWalkingTransfersOnly, .preferBusyRoutes,
        ]
        let lowFloor: Set<Option> = [.lowFloorConnectionsOnly]
        let accessible = lowFloor.union([.wheelchairAccessibleConnectionsOnly])
        let busOptions = lowFloor.union([.connectionsForPassengersWithBicycles])
        let railPassengerOptions: Set<Option> = [
            .trainConnectionsForWheelchairPassengers, .trainConnectionsForPassengersWithChildren,
            .connectionsForPassengersWithBicycles,
        ]
        let railOptions = railPassengerOptions.union([.bedOrCouchettePreference, .trainsWithoutCompulsoryReservationOnly])
        let mixedOptions = railOptions.union(lowFloor).union([.preferTrainsOverBuses])
        let regionalOptions = railPassengerOptions.union(lowFloor).union([.maximumCityWalkingTime, .preferTrainsOverBuses])
        let accessibleRegionalOptions = regionalOptions.union([.wheelchairAccessibleConnectionsOnly])
        let rail: Set<Mode> = [
            .highestQualityTrain, .higherQualityTrain, .interregionalTrain, .regionalTrain, .bus, .ship, .other,
        ]
        let buses: Set<Mode> = [.localBus, .longDistanceBus, .internationalBus]
        let tramAndTrolley: Set<Mode> = [.cityTram, .cityTrolleybus]
        let cityTramBusTrolley = tramAndTrolley.union([.cityBus])
        let cityWithShipAndTrain = cityTramBusTrolley.union([.cityShip, .cityTrain])
        let urbanWithoutDemand = Set(Mode.allCases.filter { $0.group == .cityTransport }).subtracting([.cityDemandResponsive])
        let railAndBus = rail.union(buses)
        let profiles: [(slug: String, options: Set<Option>, modes: Set<Mode>)] = [
            ("vlakyautobusymhdvse", mixedOptions.union([.maximumCityWalkingTime]), Set(Mode.allCases)),
            ("vlaky", railOptions, rail),
            ("autobusy", busOptions, buses.union(tramAndTrolley).union([.cityDemandResponsive])),
            ("vlakyautobusy", mixedOptions, railAndBus.union(tramAndTrolley).union([.cityDemandResponsive])),
            ("pid", accessibleRegionalOptions, railAndBus.union(urbanWithoutDemand)),
            ("idsjmk", busOptions.union(accessible), buses.union(cityWithShipAndTrain).union([.cityDemandResponsive])),
            ("odis", accessibleRegionalOptions, railAndBus.union(cityTramBusTrolley).union([.cityCableway])),
            ("idol", regionalOptions, railAndBus.union(cityTramBusTrolley).union([.cityDemandResponsive])),
            ("idsok", regionalOptions, railAndBus.union(cityTramBusTrolley)),
            ("duk", regionalOptions, railAndBus.union(cityTramBusTrolley).union([.cityCableway, .cityShip])),
            ("idzk", regionalOptions, railAndBus.union([.cityBus])),
            ("ostrava", accessible, cityTramBusTrolley),
            ("adamov", [], cityWithShipAndTrain),
            ("as", [], [.cityBus]),
            ("benesov", lowFloor, urbanWithoutDemand),
            ("bilina", lowFloor, [.cityBus]),
            ("ceskebudejovice", lowFloor, [.cityBus, .cityTrolleybus]),
            ("hodonin", accessible, cityWithShipAndTrain),
            ("hradeckralove", [], [.cityBus, .cityTrolleybus]),
            ("jablonec", lowFloor, [.cityBus, .cityDemandResponsive]),
            ("karlovyvary", [], [.cityBus, .cityCableway]),
            ("kolin", accessible, urbanWithoutDemand),
            ("liberec", lowFloor, [.cityTram, .cityBus, .cityDemandResponsive]),
            ("most", lowFloor, [.cityTram, .cityBus]),
            ("plzen", lowFloor, cityTramBusTrolley),
            ("trinec", lowFloor, [.cityBus, .cityCableway]),
            ("ustinadlabem", lowFloor, [.cityBus, .cityCableway, .cityTrolleybus]),
        ]

        struct PublishedForms: IDOSClienting {
            let descriptor = TransitDataSourceDescriptor.idos
            let recorder: MockIDOSClient
            let forms: [String: TransitConnectionSearchOptions]

            func knownConnectionSearchOptions(for timetable: TransitTimetable) -> TransitConnectionSearchOptions? {
                nil
            }

            func connectionSearchOptions(
                for timetable: TransitTimetable,
                language: TransitLanguage
            ) async throws -> TransitConnectionSearchOptions {
                try XCTUnwrap(forms[timetable.slug], timetable.slug)
            }

            func findConnectionsPage(
                request: TransitConnectionRequest,
                language: TransitLanguage
            ) async throws -> TransitConnectionPage {
                try await recorder.findConnectionsPage(request: request, language: language)
            }
        }

        let recorder = MockIDOSClient()
        let forms = Dictionary(uniqueKeysWithValues: profiles.map { profile in
            let options = TransitConnectionSearchOptions(
                options: common.union(profile.options),
                transportModes: profile.modes
            )
            return (profile.slug, options)
        })
        let model = ConnectionsViewModel(client: PublishedForms(recorder: recorder, forms: forms))
        model.from = "Praha"
        model.to = "Brno"
        for profile in profiles {
            model.timetable = try IDOSTimetable.resolve(profile.slug)
            // Populate a draft as if the user had previously selected every timetable-dependent condition.
            model.journeyOptions = [JourneyOptionEntry(viaPlace: "Pardubice")] +
                Mode.allCases.map { JourneyOptionEntry(kind: .transportMode, transportMode: $0) } +
                JourneyConnectionRequirement.allCases.filter { $0 != .withoutBedsOrCouchettes }.map {
                    JourneyOptionEntry(kind: .onlyConnections, connectionRequirement: $0)
                } + [
                    JourneyOptionEntry(kind: .walkingDistances, walkingConstraint: .maximumCityWalkingTime),
                    JourneyOptionEntry(kind: .preference, preference: .trainsOverBuses),
                ]
            await model.loadConnectionSearchOptions()

            let message = "IDOS timetable: \(profile.slug)"
            XCTAssertTrue(model.supportsOnlyDirect, message)
            XCTAssertEqual(Set(model.supportedTransportModes), profile.modes, message)
            XCTAssertEqual(Set(model.journeyOptions.filter { $0.kind == .transportMode }.map(\.transportMode)),
                           profile.modes, message)
            XCTAssertEqual(Set(model.supportedTransferConstraints), Set(JourneyTransferConstraint.allCases), message)
            XCTAssertEqual(Set(model.supportedWalkingConstraints), Set(JourneyWalkingConstraint.allCases.filter {
                $0 != .maximumCityWalkingTime || profile.options.contains(.maximumCityWalkingTime)
            }), message)
            XCTAssertEqual(Set(model.supportedConnectionRequirements), Set(JourneyConnectionRequirement.allCases.filter {
                profile.options.contains($0.transitConnectionOption)
            }), message)
            XCTAssertEqual(Set(model.supportedJourneyPreferences.map(\.transitConnectionOption)),
                           profile.options.intersection([.preferTrainsOverBuses]).union([.preferBusyRoutes]), message)
            XCTAssertEqual(model.supportedJourneyOptionKinds.contains(.onlyConnections),
                           !model.supportedConnectionRequirements.isEmpty, message)
            XCTAssertTrue([.via, .carriers, .lines].allSatisfy(model.supportedJourneyOptionKinds.contains), message)

            await model.search()
            let submitted = await recorder.lastConnectionRequest
            let request = try XCTUnwrap(submitted, message)
            XCTAssertEqual(request.timetable.slug, profile.slug, message)
            XCTAssertEqual(request.via, ["Pardubice"], message)
            XCTAssertEqual(Set(request.transportModeFilter?.modes ?? []), profile.modes, message)
            XCTAssertEqual(request.maximumCityWalkingTime, profile.options.contains(.maximumCityWalkingTime) ? 10 : nil, message)
            XCTAssertEqual(request.bedOrCouchettePreference, profile.options.contains(.bedOrCouchettePreference) ? .use : nil, message)
            let toggles: [(Option, Bool?)] = [
                (.wheelchairAccessibleConnectionsOnly, request.wheelchairAccessibleConnectionsOnly),
                (.lowFloorConnectionsOnly, request.lowFloorConnectionsOnly),
                (.trainConnectionsForWheelchairPassengers, request.trainConnectionsForWheelchairPassengers),
                (.trainConnectionsForPassengersWithChildren, request.trainConnectionsForPassengersWithChildren),
                (.connectionsForPassengersWithBicycles, request.connectionsForPassengersWithBicycles),
                (.trainsWithoutCompulsoryReservationOnly, request.trainsWithoutCompulsoryReservationOnly),
                (.preferTrainsOverBuses, request.preferTrainsOverBuses),
            ]
            for (option, submittedValue) in toggles {
                XCTAssertEqual(submittedValue, profile.options.contains(option) ? true : nil, "\(message), \(option)")
            }
        }
    }

    func testJourneyOptionRowsCanBeAddedAndRemovedWithoutDroppingTheLastField() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let firstID = model.journeyOptions[0].id

        XCTAssertFalse(model.canRemoveJourneyOption(id: firstID))

        model.journeyOptions[0].viaPlace = "Pardubice"
        XCTAssertTrue(model.canRemoveJourneyOption(id: firstID))
        model.journeyOptions[0].viaPlace = ""
        XCTAssertFalse(model.canRemoveJourneyOption(id: firstID))

        model.addJourneyOption(after: firstID)
        XCTAssertEqual(model.journeyOptions.count, 2)
        XCTAssertTrue(model.canRemoveJourneyOption(id: firstID))

        let secondID = model.journeyOptions[1].id
        model.journeyOptions[1].viaPlace = "Olomouc"
        model.removeJourneyOption(id: firstID)
        XCTAssertEqual(model.viaPlaceNames, ["Olomouc"])
        XCTAssertTrue(model.canRemoveJourneyOption(id: secondID))

        model.removeJourneyOption(id: secondID)
        XCTAssertEqual(model.journeyOptions, [JourneyOptionEntry(id: secondID)])
        XCTAssertFalse(model.canRemoveJourneyOption(id: secondID))
    }

    func testBedOrCouchetteRequirementsAreMutuallyExclusiveAcrossRows() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let firstID = model.journeyOptions[0].id

        model.setJourneyOptionKind(.onlyConnections, for: firstID)
        model.setConnectionRequirement(.withBedsOrCouchettes, for: firstID)
        model.addJourneyOption(after: firstID)
        let secondID = model.journeyOptions[1].id
        model.setJourneyOptionKind(.onlyConnections, for: secondID)

        XCTAssertEqual(model.bedOrCouchettePreference, .use)
        XCTAssertTrue(
            model.availableConnectionRequirements(for: firstID).contains(.withBedsOrCouchettes)
        )
        XCTAssertTrue(
            model.availableConnectionRequirements(for: firstID).contains(.withoutBedsOrCouchettes)
        )
        XCTAssertFalse(
            model.availableConnectionRequirements(for: secondID).contains(.withBedsOrCouchettes)
        )
        XCTAssertFalse(
            model.availableConnectionRequirements(for: secondID).contains(.withoutBedsOrCouchettes)
        )

        let secondRequirement = model.journeyOptions[1].connectionRequirement
        model.setConnectionRequirement(.withoutBedsOrCouchettes, for: secondID)
        XCTAssertEqual(model.journeyOptions[1].connectionRequirement, secondRequirement)

        model.setConnectionRequirement(.withoutBedsOrCouchettes, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].connectionRequirement, .withoutBedsOrCouchettes)
        XCTAssertEqual(model.bedOrCouchettePreference, .doNotUse)
    }

    func testOnlyConnectionsCanRepeatWithDistinctRequirements() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let firstID = model.journeyOptions[0].id

        model.setJourneyOptionKind(.onlyConnections, for: firstID)
        model.addJourneyOption(after: firstID)
        let secondID = model.journeyOptions[1].id
        model.setJourneyOptionKind(.onlyConnections, for: secondID)

        XCTAssertEqual(model.journeyOptions[0].connectionRequirement, .wheelchairAccessibleConnectionsOnly)
        XCTAssertEqual(model.journeyOptions[1].connectionRequirement, .lowFloorConnectionsOnly)
        XCTAssertTrue(model.availableJourneyOptionKinds(for: firstID).contains(.onlyConnections))
        XCTAssertTrue(model.availableJourneyOptionKinds(for: secondID).contains(.onlyConnections))
        XCTAssertTrue(
            model.availableConnectionRequirements(for: firstID)
                .contains(.wheelchairAccessibleConnectionsOnly)
        )
        XCTAssertFalse(
            model.availableConnectionRequirements(for: firstID)
                .contains(.lowFloorConnectionsOnly)
        )

        model.setConnectionRequirement(.lowFloorConnectionsOnly, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].connectionRequirement, .wheelchairAccessibleConnectionsOnly)

        model.setConnectionRequirement(.trainConnectionsForWheelchairPassengers, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].connectionRequirement, .trainConnectionsForWheelchairPassengers)
        XCTAssertTrue(
            model.availableConnectionRequirements(for: secondID)
                .contains(.wheelchairAccessibleConnectionsOnly)
        )
        XCTAssertFalse(
            model.availableConnectionRequirements(for: secondID)
                .contains(.trainConnectionsForWheelchairPassengers)
        )
    }

    func testPreferenceCanRepeatWithDistinctChoices() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let firstID = model.journeyOptions[0].id

        model.setJourneyOptionKind(.preference, for: firstID)
        model.addJourneyOption(after: firstID)
        let secondID = model.journeyOptions[1].id
        model.setJourneyOptionKind(.preference, for: secondID)

        XCTAssertEqual(model.journeyOptions[0].preference, .busyRoutes)
        XCTAssertEqual(model.journeyOptions[1].preference, .trainsOverBuses)
        XCTAssertEqual(model.preferBusyRoutes, true)
        XCTAssertEqual(model.preferTrainsOverBuses, true)
        XCTAssertTrue(model.availableJourneyOptionKinds(for: firstID).contains(.preference))
        XCTAssertTrue(model.availableJourneyOptionKinds(for: secondID).contains(.preference))
        XCTAssertEqual(model.availableJourneyPreferences(for: firstID), [.busyRoutes])
        XCTAssertEqual(model.availableJourneyPreferences(for: secondID), [.trainsOverBuses])

        model.setJourneyPreference(.trainsOverBuses, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].preference, .busyRoutes)

        model.removeJourneyOption(id: secondID)
        model.setJourneyPreference(.trainsOverBuses, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].preference, .trainsOverBuses)
        XCTAssertNil(model.preferBusyRoutes)
        XCTAssertEqual(model.preferTrainsOverBuses, true)
    }

    func testTransportModeCanRepeatWithDistinctChoicesUnderOneSharedOperation() {
        let model = ConnectionsViewModel(
            client: MockIDOSClient(),
            calendarImporter: RecordingCalendarImporter()
        )
        let firstID = model.journeyOptions[0].id

        model.setJourneyOptionKind(.transportMode, for: firstID)
        model.addJourneyOption(after: firstID)
        let secondID = model.journeyOptions[1].id
        model.setJourneyOptionKind(.transportMode, for: secondID)
        model.setTransportMode(.cityBus, for: secondID)
        model.setTransportModeFilterOperation(.exclude, for: secondID)

        XCTAssertEqual(model.journeyOptions.map(\.kind), [.transportMode, .transportMode])
        XCTAssertEqual(model.journeyOptions[0].transportMode, .highestQualityTrain)
        XCTAssertEqual(model.journeyOptions[0].transportModeFilterOperation, .exclude)
        XCTAssertEqual(model.journeyOptions[1].transportMode, .cityBus)
        XCTAssertEqual(model.journeyOptions[1].transportModeFilterOperation, .exclude)
        XCTAssertEqual(model.transportModeFilter, .init(
            operation: .exclude,
            modes: [.highestQualityTrain, .cityBus]
        ))
        XCTAssertFalse(model.availableTransportModes(for: firstID).contains(.cityBus))
        XCTAssertFalse(
            model.availableTransportModes(for: secondID).contains(.highestQualityTrain)
        )

        model.setTransportMode(.cityBus, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].transportMode, .highestQualityTrain)

        model.setTransportModeFilterOperation(.only, for: firstID)
        XCTAssertTrue(model.journeyOptions.allSatisfy {
            $0.transportModeFilterOperation == .only
        })

        model.removeJourneyOption(id: secondID)
        model.setTransportMode(.cityBus, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].transportMode, .cityBus)
    }

    func testWalkingOptionsShareOneRepeatableConditionWithDistinctSubchoices() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let firstID = model.journeyOptions[0].id

        model.setJourneyOptionKind(.walkingDistances, for: firstID)
        model.addJourneyOption(after: firstID)
        let secondID = model.journeyOptions[1].id
        model.setJourneyOptionKind(.walkingDistances, for: secondID)
        model.addJourneyOption(after: secondID)
        let thirdID = model.journeyOptions[2].id
        model.setJourneyOptionKind(.walkingDistances, for: thirdID)
        model.addJourneyOption(after: thirdID)
        let fourthID = model.journeyOptions[3].id
        model.setJourneyOptionKind(.walkingDistances, for: fourthID)

        XCTAssertEqual(
            model.journeyOptions.map(\.kind),
            Array(repeating: .walkingDistances, count: 4)
        )
        XCTAssertEqual(
            model.journeyOptions.map(\.walkingConstraint),
            JourneyWalkingConstraint.allCases
        )
        XCTAssertEqual(model.maximumWalkingTime, 60)
        XCTAssertEqual(model.maximumCityWalkingTime, 10)
        XCTAssertEqual(model.walkToNearbyStops, true)
        XCTAssertEqual(model.sameNameWalkingTransfersOnly, false)
        for (id, constraint) in zip(
            [firstID, secondID, thirdID, fourthID],
            JourneyWalkingConstraint.allCases
        ) {
            XCTAssertTrue(model.availableJourneyOptionKinds(for: id).contains(.walkingDistances))
            XCTAssertEqual(model.availableWalkingConstraints(for: id), [constraint])
        }

        model.setWalkingConstraint(.maximumCityWalkingTime, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].walkingConstraint, .maximumWalkingTime)

        model.removeJourneyOption(id: fourthID)
        model.setWalkingConstraint(.sameNameWalkingTransfersOnly, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].walkingConstraint, .sameNameWalkingTransfersOnly)
        XCTAssertNil(model.maximumWalkingTime)
        XCTAssertEqual(model.maximumCityWalkingTime, 10)
        XCTAssertEqual(model.walkToNearbyStops, true)
        XCTAssertEqual(model.sameNameWalkingTransfersOnly, false)
    }

    func testTransfersCanRepeatWithDistinctConstraints() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let firstID = model.journeyOptions[0].id

        model.setJourneyOptionKind(.transfers, for: firstID)
        model.addJourneyOption(after: firstID)
        let secondID = model.journeyOptions[1].id
        model.setJourneyOptionKind(.transfers, for: secondID)
        model.addJourneyOption(after: secondID)
        let thirdID = model.journeyOptions[2].id
        model.setJourneyOptionKind(.transfers, for: thirdID)

        XCTAssertEqual(
            model.journeyOptions.map(\.transferConstraint),
            [.maximumTransfers, .minimumTransferTime, .maximumTransferTime]
        )
        XCTAssertTrue(model.availableJourneyOptionKinds(for: firstID).contains(.transfers))
        XCTAssertEqual(model.availableTransferConstraints(for: firstID), [.maximumTransfers])
        XCTAssertEqual(model.availableTransferConstraints(for: secondID), [.minimumTransferTime])
        XCTAssertEqual(model.availableTransferConstraints(for: thirdID), [.maximumTransferTime])

        model.setTransferConstraint(.minimumTransferTime, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].transferConstraint, .maximumTransfers)

        model.removeJourneyOption(id: secondID)
        model.setTransferConstraint(.minimumTransferTime, for: firstID)
        XCTAssertEqual(model.journeyOptions[0].transferConstraint, .minimumTransferTime)
        XCTAssertNil(model.maximumTransfers)
        XCTAssertEqual(model.minimumTransferTime, -1)
    }

    func testDirectOnlyShortcutAddsVisibleZeroTransferCondition() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let placeholder = model.journeyOptions[0]

        model.setOnlyDirect(true)

        XCTAssertTrue(model.onlyDirect)
        XCTAssertEqual(model.journeyOptions.count, 2)
        XCTAssertEqual(model.journeyOptions[0], placeholder)
        XCTAssertEqual(model.journeyOptions[1].kind, .transfers)
        XCTAssertEqual(model.journeyOptions[1].transferConstraint, .maximumTransfers)
        XCTAssertEqual(model.journeyOptions[1].maximumTransfers, 0)

        model.setOnlyDirect(false)

        XCTAssertFalse(model.onlyDirect)
        XCTAssertEqual(model.journeyOptions, [placeholder])

        model.setOnlyDirect(true)
        let directOptionID = model.journeyOptions[1].id
        model.setMaximumTransfers(1, for: directOptionID)

        XCTAssertFalse(model.onlyDirect)
        XCTAssertEqual(model.journeyOptions[1].kind, .transfers)
        XCTAssertEqual(model.journeyOptions[1].transferConstraint, .maximumTransfers)
        XCTAssertEqual(model.journeyOptions[1].maximumTransfers, 1)
    }

    func testDirectOnlyShortcutRemovesOnlyTransferTimeConditions() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let viaOption = JourneyOptionEntry(viaPlace: "Pardubice")
        let transferOption = JourneyOptionEntry(
            kind: .transfers,
            transferConstraint: .maximumTransfers,
            maximumTransfers: 3
        )
        let walkingOption = JourneyOptionEntry(
            kind: .walkingDistances,
            walkingConstraint: .maximumWalkingTime,
            maximumWalkingTime: 45
        )
        model.journeyOptions = [
            viaOption,
            transferOption,
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .minimumTransferTime,
                minimumTransferTime: 5
            ),
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .maximumTransferTime,
                maximumTransferTime: 360
            ),
            walkingOption,
        ]

        XCTAssertFalse(model.onlyDirect)

        model.setOnlyDirect(true)
        model.setOnlyDirect(true)

        XCTAssertTrue(model.onlyDirect)
        XCTAssertEqual(model.journeyOptions.count, 3)
        XCTAssertEqual(model.journeyOptions.map(\.id), [viaOption.id, transferOption.id, walkingOption.id])
        XCTAssertEqual(model.maximumTransfers, 0)
        XCTAssertNil(model.minimumTransferTime)
        XCTAssertNil(model.maximumTransferTime)
        XCTAssertEqual(model.maximumWalkingTime, 45)
        XCTAssertEqual(model.availableTransferConstraints(for: transferOption.id), [.maximumTransfers])
        XCTAssertTrue(model.availableJourneyOptionKinds(for: transferOption.id).contains(.transfers))

        model.setOnlyDirect(false)

        XCTAssertFalse(model.onlyDirect)
        XCTAssertEqual(model.journeyOptions.map(\.id), [viaOption.id, walkingOption.id])
        XCTAssertTrue(
            model.availableJourneyOptionKinds(for: viaOption.id).contains(.transfers)
        )
        model.setJourneyOptionKind(.transfers, for: viaOption.id)
        XCTAssertEqual(model.journeyOptions[0].maximumTransfers, 3)
        model.setTransferConstraint(.minimumTransferTime, for: viaOption.id)
        XCTAssertEqual(model.journeyOptions[0].minimumTransferTime, 5)
    }

    func testZeroTransfersEnablesDirectOnlyAndRestoresRemovedTransferValuesWhenReadded() {
        let model = ConnectionsViewModel(client: MockIDOSClient(), calendarImporter: RecordingCalendarImporter())
        let transferOption = JourneyOptionEntry(
            kind: .transfers,
            transferConstraint: .maximumTransfers,
            maximumTransfers: 3
        )
        model.journeyOptions = [
            transferOption,
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .minimumTransferTime,
                minimumTransferTime: 5
            ),
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .maximumTransferTime,
                maximumTransferTime: 360
            ),
        ]

        model.setMaximumTransfers(0, for: transferOption.id)

        XCTAssertTrue(model.onlyDirect)
        XCTAssertEqual(model.journeyOptions.count, 1)
        XCTAssertEqual(model.journeyOptions[0].id, transferOption.id)
        XCTAssertEqual(model.journeyOptions[0].kind, .transfers)
        XCTAssertEqual(model.journeyOptions[0].transferConstraint, .maximumTransfers)
        XCTAssertEqual(model.journeyOptions[0].maximumTransfers, 0)

        model.setOnlyDirect(false)
        XCTAssertEqual(model.journeyOptions[0].kind, .via)
        model.setJourneyOptionKind(.transfers, for: transferOption.id)
        XCTAssertEqual(model.journeyOptions[0].maximumTransfers, 3)

        model.addJourneyOption(after: transferOption.id)
        let minimumTimeID = model.journeyOptions[1].id
        model.setJourneyOptionKind(.transfers, for: minimumTimeID)
        XCTAssertEqual(model.journeyOptions[1].transferConstraint, .minimumTransferTime)
        XCTAssertEqual(model.journeyOptions[1].minimumTransferTime, 5)

        model.addJourneyOption(after: minimumTimeID)
        let maximumTimeID = model.journeyOptions[2].id
        model.setJourneyOptionKind(.transfers, for: maximumTimeID)
        XCTAssertEqual(model.journeyOptions[2].transferConstraint, .maximumTransferTime)
        XCTAssertEqual(model.journeyOptions[2].maximumTransferTime, 360)
    }

    func testJourneyOptionValuePlaceholderDiffersFromViaConditionName() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))

        XCTAssertEqual(czech.localizedString(forKey: "Via place", value: nil, table: nil), "Místo přes")
        XCTAssertEqual(english.localizedString(forKey: "Via place", value: nil, table: nil), "Via place")
        XCTAssertEqual(
            czech.localizedString(forKey: "Direct connections only", value: nil, table: nil),
            "Pouze přímá spojení"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Direct connections only", value: nil, table: nil),
            "Direct connections only"
        )
    }

    func testAdditionalJourneyOptionsUseLocalizedIDOSDurationsAndLabels() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))

        XCTAssertEqual(
            czech.localizedString(forKey: "Maximum number", value: nil, table: nil),
            "Nejvyšší počet"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Minimum time", value: nil, table: nil),
            "Nejnižší čas"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Maximum time", value: nil, table: nil),
            "Nejvyšší čas"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Maximum number", value: nil, table: nil),
            "Maximum number"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Minimum time", value: nil, table: nil),
            "Minimum time"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Maximum time", value: nil, table: nil),
            "Maximum time"
        )
        XCTAssertEqual(
            JourneyTransferConstraint.localizedCatalogTitles,
            [
                AppLocalization.string("Maximum number"),
                AppLocalization.string("Minimum time"),
                AppLocalization.string("Maximum time")
            ]
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Maximum transfer time", value: nil, table: nil),
            "Nejvyšší čas na přestup"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Minimum transfer time", value: nil, table: nil),
            "Nejnižší čas na přestup"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Maximum distance to walk", value: nil, table: nil),
            "Nejdelší"
        )
        XCTAssertEqual(
            czech.localizedString(
                forKey: "Maximum distance to walk, if there is Urban Public Transport available",
                value: nil,
                table: nil
            ),
            "Nejdelší (MHD)"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Walking distances", value: nil, table: nil),
            "Přesuny"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Walking distances", value: nil, table: nil),
            "Walking distances"
        )
        XCTAssertEqual(
            JourneyWalkingConstraint.localizedCatalogTitles,
            [
                AppLocalization.string("Maximum distance to walk"),
                AppLocalization.string(
                    "Maximum distance to walk, if there is Urban Public Transport available"
                ),
                AppLocalization.string("On foot between stops"),
                AppLocalization.string("Between stops of the same name")
            ]
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "On foot between stops", value: nil, table: nil),
            "Pěší"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Between stops of the same name", value: nil, table: nil),
            "Podle jména"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Also at the beginning/end of journey", value: nil, table: nil),
            "i na začátku/konci"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Only during transfers", value: nil, table: nil),
            "jen při přestupu"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Between any stops", value: nil, table: nil),
            "mezi libovolnými"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Only stops of the same name", value: nil, table: nil),
            "jen stejného jména"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Only during transfers", value: nil, table: nil),
            "only during transfers"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Transfers", value: nil, table: nil),
            "Přestupy"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Additional parameters", value: nil, table: nil),
            "Další možnosti"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Only connections", value: nil, table: nil),
            "Omezit na"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Only connections", value: nil, table: nil),
            "Only connections"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Prefer", value: nil, table: nil),
            "Upřednostňovat"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Prefer", value: nil, table: nil),
            "Prefer"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Busy routes", value: nil, table: nil),
            "Frekventované trasy"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Trains instead of buses", value: nil, table: nil),
            "Vlaky před autobusy"
        )
        XCTAssertEqual(
            czech.localizedString(
                forKey: "Wheelchair accessible connections only",
                value: nil,
                table: nil
            ),
            "Bezbariérové"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Low-floor lines only", value: nil, table: nil),
            "Nízkopodlažní"
        )
        XCTAssertEqual(
            czech.localizedString(
                forKey: "Wheelchair accessible connections (trains)",
                value: nil,
                table: nil
            ),
            "Pro vozíčkáře (vlaky)"
        )
        XCTAssertEqual(
            czech.localizedString(
                forKey: "Connections for passengers with children (trains)",
                value: nil,
                table: nil
            ),
            "Pro děti (vlaky)"
        )
        XCTAssertEqual(
            czech.localizedString(
                forKey: "Connections for passengers with bicycles (trains + buses)",
                value: nil,
                table: nil
            ),
            "Pro cyklisty (vlaky, autobusy)"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "With beds/couchettes", value: nil, table: nil),
            "S lůžky/lehátky"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Without beds/couchettes", value: nil, table: nil),
            "Bez lůžek/lehátek"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "With beds/couchettes", value: nil, table: nil),
            "With beds/couchettes"
        )
        XCTAssertEqual(
            english.localizedString(forKey: "Without beds/couchettes", value: nil, table: nil),
            "Without beds/couchettes"
        )
        XCTAssertEqual(czech.localizedString(forKey: "Yes", value: nil, table: nil), "Ano")
        XCTAssertEqual(czech.localizedString(forKey: "No", value: nil, table: nil), "Ne")
        XCTAssertEqual(
            czech.localizedString(forKey: "Means of transport", value: nil, table: nil),
            "Dopravní prostředek"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Only transport mode", value: nil, table: nil),
            "pouze"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Exclude transport mode", value: nil, table: nil),
            "vynechat"
        )
        XCTAssertEqual(
            TransitConnectionTransportModeGroup.allCases.map(\.localizedTitle),
            [
                AppLocalization.string("Trains"),
                AppLocalization.string("General"),
                AppLocalization.string("Buses"),
                AppLocalization.string("City transport"),
            ]
        )
        XCTAssertEqual(
            TransitConnectionTransportModeFilterOperation.localizedCatalogTitles,
            [
                AppLocalization.string("Only transport mode"),
                AppLocalization.string("Exclude transport mode"),
            ]
        )
        XCTAssertEqual(
            czech.localizedString(
                forKey: "Highest quality train (SC, ICE, …)",
                value: nil,
                table: nil
            ),
            "vlak nejvyšší kvality (SC, ICE, …)"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Local bus", value: nil, table: nil),
            "místní autobus"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "General", value: nil, table: nil),
            "Obecné"
        )
        XCTAssertEqual(
            czech.localizedString(forKey: "Cableway", value: nil, table: nil),
            "lanová dráha"
        )
        XCTAssertEqual(
            TransitConnectionTransportMode.localizedCatalogTitles.count,
            TransitConnectionTransportMode.allCases.count +
                TransitConnectionTransportModeGroup.allCases.count
        )
        XCTAssertEqual(
            JourneyOptionKind.allCases.filter { $0.group == nil },
            [.via, .transportMode]
        )
        XCTAssertEqual(
            JourneyOptionKind.allCases.filter { $0.group == .transfers },
            [.transfers, .walkingDistances]
        )
        XCTAssertEqual(
            JourneyOptionKind.allCases.filter { $0.group == .additionalParameters },
            [.onlyConnections, .preference, .carriers, .lines]
        )
        XCTAssertEqual(
            Set(JourneyOptionKind.allCases.flatMap(\.transitConnectionOptions)).union([.onlyDirect]),
            Set(TransitConnectionOption.allCases)
        )
        XCTAssertEqual(JourneyDurationChoice(minutes: -1).localizedTitle(bundle: czech), "Standardní")
        XCTAssertEqual(JourneyDurationChoice(minutes: 0).localizedTitle(bundle: czech), "0 minut")
        XCTAssertEqual(JourneyDurationChoice(minutes: 1).localizedTitle(bundle: czech), "1 minuta")
        XCTAssertEqual(JourneyDurationChoice(minutes: 2).localizedTitle(bundle: czech), "2 minuty")
        XCTAssertEqual(JourneyDurationChoice(minutes: 5).localizedTitle(bundle: czech), "5 minut")
        XCTAssertEqual(JourneyDurationChoice(minutes: 5).localizedTitle(bundle: english), "5 min")
        XCTAssertEqual(JourneyDurationChoice(minutes: 60).localizedTitle(bundle: czech), "1 hodina")
        XCTAssertEqual(JourneyDurationChoice(minutes: 120).localizedTitle(bundle: czech), "2 hodiny")
        XCTAssertEqual(JourneyDurationChoice(minutes: 300).localizedTitle(bundle: czech), "5 hodin")
        XCTAssertEqual(JourneyDurationChoice(minutes: 120).localizedTitle(bundle: english), "2 hr")
        XCTAssertEqual(
            JourneyDurationChoice.minimumTransferTimes.map(\.minutes),
            [-1, 0, 1, 2, 3, 4, 5, 10, 20, 30, 60]
        )
        XCTAssertEqual(
            JourneyDurationChoice.maximumTransferTimes.map(\.minutes),
            [10, 20, 30, 45, 60, 120, 240, 360, 480, 720, 1_080]
        )
        XCTAssertEqual(
            JourneyDurationChoice.maximumWalkingTimes.map(\.minutes),
            [0, 5, 10, 20, 30, 45, 60]
        )
    }

    func testJourneyOptionPickerUsesFullStableCatalogWidthWhenOnlyUngroupedViaIsAvailable() throws {
        let picker = JourneyOptionKindPicker(
            selection: .constant(.via),
            availableKinds: [.via]
        )
        let hostingView = NSHostingView(rootView: picker.fixedSize(horizontal: true, vertical: false))
        hostingView.frame = NSRect(x: 0, y: 0, width: 1_000, height: 30)

        hostingView.layoutSubtreeIfNeeded()

        let popupButton = try XCTUnwrap(
            ([hostingView] + hostingView.allDescendantViews)
            .compactMap { $0 as? StableWidthPopUpButton }
            .first
        )
        let catalogWidth = popupButton.intrinsicContentSize.width
        let nativeCatalogButton = NSPopUpButton(frame: .zero, pullsDown: false)
        nativeCatalogButton.controlSize = .regular
        nativeCatalogButton.addItems(withTitles: JourneyOptionKind.localizedCatalogTitles)

        XCTAssertEqual(popupButton.sizingTitles, JourneyOptionKind.localizedCatalogTitles)
        XCTAssertEqual(
            popupButton.itemArray.filter { $0.representedObject == nil }.map(\.title),
            []
        )
        XCTAssertEqual(popupButton.itemArray.filter(\.isSeparatorItem).count, 0)
        XCTAssertFalse(popupButton.itemArray[0].isSectionHeader)
        XCTAssertEqual(popupButton.selectedItem?.representedObject as? String, JourneyOptionKind.via.rawValue)
        XCTAssertEqual(
            catalogWidth,
            nativeCatalogButton.intrinsicContentSize.width,
            accuracy: 0.5
        )
        XCTAssertEqual(popupButton.frame.width, catalogWidth, accuracy: 0.5)

        popupButton.sizingTitles = [JourneyOptionKind.via.localizedTitle]
        XCTAssertGreaterThan(catalogWidth, popupButton.intrinsicContentSize.width)
    }

    func testJourneyOptionPickerGroupsExistingAndNewConditions() throws {
        var selection = JourneyOptionKind.preference
        let picker = JourneyOptionKindPicker(
            selection: Binding(
                get: { selection },
                set: { selection = $0 }
            ),
            availableKinds: JourneyOptionKind.allCases
        )
        let hostingView = NSHostingView(rootView: picker)
        hostingView.frame = NSRect(x: 0, y: 0, width: 1_000, height: 30)
        hostingView.layoutSubtreeIfNeeded()

        let popupButton = try XCTUnwrap(
            ([hostingView] + hostingView.allDescendantViews)
                .compactMap { $0 as? StableWidthPopUpButton }
                .first
        )
        let headings = popupButton.itemArray.filter {
            !$0.isSeparatorItem && $0.representedObject == nil
        }
        let representedKinds = popupButton.itemArray.compactMap { item in
            (item.representedObject as? String).flatMap(JourneyOptionKind.init(rawValue:))
        }

        XCTAssertEqual(
            headings.map(\.title),
            JourneyOptionGroup.allCases.map(\.localizedTitle)
        )
        if #available(macOS 14.0, *) {
            XCTAssertTrue(headings.allSatisfy(\.isSectionHeader))
        } else {
            XCTAssertTrue(headings.allSatisfy { !$0.isEnabled })
            XCTAssertTrue(headings.allSatisfy { $0.attributedTitle != nil })
        }
        XCTAssertEqual(popupButton.itemArray.filter(\.isSeparatorItem).count, 2)
        XCTAssertEqual(representedKinds, JourneyOptionKind.allCases)
        XCTAssertEqual(
            popupButton.itemArray.first?.representedObject as? String,
            JourneyOptionKind.via.rawValue
        )
        XCTAssertEqual(
            popupButton.itemArray[1].representedObject as? String,
            JourneyOptionKind.transportMode.rawValue
        )
        XCTAssertTrue(popupButton.itemArray[2].isSeparatorItem)
        XCTAssertEqual(popupButton.itemArray[3].title, JourneyOptionGroup.transfers.localizedTitle)
        XCTAssertEqual(
            popupButton.selectedItem?.representedObject as? String,
            JourneyOptionKind.preference.rawValue
        )

        let transfersItem = try XCTUnwrap(popupButton.itemArray.first {
            $0.representedObject as? String == JourneyOptionKind.transfers.rawValue
        })
        popupButton.select(transfersItem)
        popupButton.sendAction(popupButton.action, to: popupButton.target)

        XCTAssertEqual(selection, .transfers)
    }

    func testTransportModePickerUsesFourInertCatalogGroupsAndEveryMode() throws {
        var selection = TransitConnectionTransportMode.cityBus
        let picker = JourneyTransportModePicker(
            selection: Binding(
                get: { selection },
                set: { selection = $0 }
            ),
            availableModes: TransitConnectionTransportMode.allCases
        )
        let hostingView = NSHostingView(rootView: picker)
        hostingView.frame = NSRect(x: 0, y: 0, width: 1_000, height: 30)
        hostingView.layoutSubtreeIfNeeded()

        let popupButton = try XCTUnwrap(
            ([hostingView] + hostingView.allDescendantViews)
                .compactMap { $0 as? StableWidthPopUpButton }
                .first
        )
        let headings = popupButton.itemArray.filter {
            !$0.isSeparatorItem && $0.representedObject == nil
        }
        let representedModes = popupButton.itemArray.compactMap { item in
            (item.representedObject as? String).flatMap(
                TransitConnectionTransportMode.init(rawValue:)
            )
        }

        XCTAssertEqual(
            headings.map(\.title),
            TransitConnectionTransportModeGroup.allCases.map(\.localizedTitle)
        )
        if #available(macOS 14.0, *) {
            XCTAssertTrue(headings.allSatisfy(\.isSectionHeader))
        } else {
            XCTAssertTrue(headings.allSatisfy { !$0.isEnabled })
        }
        XCTAssertEqual(popupButton.itemArray.filter(\.isSeparatorItem).count, 3)
        XCTAssertEqual(representedModes, TransitConnectionTransportMode.allCases)
        XCTAssertEqual(
            popupButton.selectedItem?.representedObject as? String,
            TransitConnectionTransportMode.cityBus.rawValue
        )
        XCTAssertEqual(
            popupButton.sizingTitles,
            TransitConnectionTransportMode.localizedCatalogTitles
        )

        let cablewayItem = try XCTUnwrap(popupButton.itemArray.first {
            $0.representedObject as? String == TransitConnectionTransportMode.cityCableway.rawValue
        })
        popupButton.select(cablewayItem)
        popupButton.sendAction(popupButton.action, to: popupButton.target)

        XCTAssertEqual(selection, .cityCableway)
    }

    func testDirectOnlyRequestSetsZeroTransfersAndOmitsTransferTimes() async {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client, calendarImporter: RecordingCalendarImporter())
        model.from = "Praha"
        model.to = "Brno"
        let transferOption = JourneyOptionEntry(
            kind: .transfers,
            transferConstraint: .maximumTransfers,
            maximumTransfers: 2
        )
        model.journeyOptions = [
            transferOption,
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .minimumTransferTime,
                minimumTransferTime: 5
            ),
            JourneyOptionEntry(
                kind: .transfers,
                transferConstraint: .maximumTransferTime,
                maximumTransferTime: 360
            ),
            JourneyOptionEntry(
                kind: .walkingDistances,
                walkingConstraint: .maximumWalkingTime,
                maximumWalkingTime: 45
            ),
        ]
        model.setMaximumTransfers(0, for: transferOption.id)

        XCTAssertEqual(model.transferLimitLabel, AppLocalization.string("Direct only"))

        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertEqual(request?.onlyDirect, true)
        XCTAssertEqual(request?.maxTransfers, 0)
        XCTAssertNil(request?.minimumTransferTime)
        XCTAssertNil(request?.maximumTransferTime)
        XCTAssertEqual(request?.maximumWalkingTime, 45)
    }

    func testTransferLimitUsesLocaleAwarePluralForms() throws {
        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        let english = try XCTUnwrap(localizationBundle(languageCode: "en"))

        XCTAssertEqual(AppLocalization.locale(for: czech).identifier, "cs")
        XCTAssertEqual(AppLocalization.locale(for: english).identifier, "en")
        XCTAssertEqual(AppLocalization.pluralLocale(for: czech).identifier, "cs")
        XCTAssertEqual(AppLocalization.pluralLocale(for: english).identifier, "en")
        XCTAssertEqual(AppLocalization.plural("Up to %lld transfers", count: 1, bundle: czech), "Nejvýše 1 přestup")
        XCTAssertEqual(AppLocalization.plural("Up to %lld transfers", count: 2, bundle: czech), "Nejvýše 2 přestupy")
        XCTAssertEqual(AppLocalization.plural("Up to %lld transfers", count: 4, bundle: czech), "Nejvýše 4 přestupy")
        XCTAssertEqual(AppLocalization.plural("Up to %lld transfers", count: 5, bundle: czech), "Nejvýše 5 přestupů")
        XCTAssertEqual(AppLocalization.plural("Up to %lld transfers", count: 1, bundle: english), "Up to 1 transfer")
        XCTAssertEqual(AppLocalization.plural("Up to %lld transfers", count: 2, bundle: english), "Up to 2 transfers")
    }

    func testConnectionSearchRejectsMissingEndpointWithoutCallingIDOS() async {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client, calendarImporter: RecordingCalendarImporter())
        model.from = "Praha"

        await model.search()

        XCTAssertNotNil(model.errorMessage)
        let request = await client.lastConnectionRequest
        XCTAssertNil(request)
    }

    func testConnectionSearchRejectsMatchingFreeTextEndpointsWithoutCallingIDOS() async {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client, calendarImporter: RecordingCalendarImporter())
        model.from = "  Frenštát pod Radhoštěm,,u škol  "
        model.to = "frenštát pod radhoštěm,,u škol"

        XCTAssertEqual(
            model.endpointValidationMessage,
            AppLocalization.string("Choose a different departure or arrival place.")
        )
        XCTAssertFalse(model.canSearch)

        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertNil(request)
        XCTAssertTrue(model.connections.isEmpty)
        XCTAssertEqual(
            model.errorMessage,
            AppLocalization.string("Choose a different departure or arrival place.")
        )
        XCTAssertFalse(model.showsRefreshActionForError)
    }

    func testConnectionSearchRejectsTheSameExactSelectedPlace() async {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client, calendarImporter: RecordingCalendarImporter())
        let stop = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(
                text: "Frenštát pod Radhoštěm,,u škol",
                listID: "100003",
                itemID: "5457076"
            ),
            kind: .bus
        )
        model.from = stop.text
        model.fromSelection = stop
        model.to = stop.text
        model.toSelection = stop

        XCTAssertEqual(
            model.endpointValidationMessage,
            AppLocalization.string("Choose a different departure or arrival place.")
        )
        XCTAssertFalse(model.canSearch)

        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertNil(request)
        XCTAssertEqual(
            model.errorMessage,
            AppLocalization.string("Choose a different departure or arrival place.")
        )
        XCTAssertFalse(model.showsRefreshActionForError)
    }

    func testConnectionSearchAllowsDifferentExactPlacesWithTheSameVisibleName() async {
        let client = MockIDOSClient()
        let model = ConnectionsViewModel(client: client, calendarImporter: RecordingCalendarImporter())
        let municipality = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(text: "Ostrava", listID: "1", itemID: "10278"),
            kind: .municipality
        )
        let station = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(text: "Ostrava", listID: "100003", itemID: "10288"),
            kind: .train
        )
        model.from = municipality.text
        model.fromSelection = municipality
        model.to = station.text
        model.toSelection = station

        XCTAssertNil(model.endpointValidationMessage)
        XCTAssertTrue(model.canSearch)

        await model.search()

        let request = await client.lastConnectionRequest
        XCTAssertEqual(request?.fromSelection, municipality.idosSelection)
        XCTAssertEqual(request?.toSelection, station.idosSelection)
        XCTAssertNil(model.errorMessage)
    }

    func testDepartureSearchBuildsStationBoardRequestAndLimitsResults() async {
        let client = MockIDOSClient()
        let model = DeparturesViewModel(client: client)
        model.station = "Ostrava-Svinov"
        let stationSelection = PlaceFieldSelection(
            idosSelection: IDOSPlaceSelection(
                text: "Ostrava-Svinov",
                listID: "100003",
                itemID: "10288"
            ),
            kind: .train
        )
        model.stationSelection = stationSelection
        model.isArrival = true

        await model.search()

        let request = await client.lastDeparturesRequest
        XCTAssertEqual(request?.station, "Ostrava-Svinov")
        XCTAssertEqual(request?.stationSelection, stationSelection.idosSelection)
        XCTAssertNil(request?.date)
        XCTAssertNil(request?.time)
        XCTAssertEqual(request?.serviceDate, TransitRequestFormatting.serviceDate(from: model.date))
        XCTAssertEqual(request?.serviceTime, TransitRequestFormatting.serviceTime(from: model.time))
        XCTAssertEqual(request?.isArrival, true)
        let searchLanguage = await client.lastDepartureSearchLanguage
        XCTAssertEqual(searchLanguage, AppLanguagePreference.transitLanguage)
        XCTAssertEqual(model.departures.count, 20)
    }

    func testUntouchedDepartureDateAndTimeStayCurrentUntilSearchOrEditing() async {
        let client = MockIDOSClient()
        let model = DeparturesViewModel(client: client)
        let firstNow = serviceDate(2026, 8, 1).addingTimeInterval(21 * 60 * 60)
        let nextMorning = serviceDate(2026, 8, 2).addingTimeInterval(10 * 60 * 60)

        model.refreshCurrentDateAndTime(now: firstNow)
        model.refreshCurrentDateAndTime(now: nextMorning)

        XCTAssertEqual(model.date, nextMorning)
        XCTAssertEqual(model.time, nextMorning)
        XCTAssertTrue(model.usesCurrentDateAndTime)

        model.station = "Ostrava-Svinov"
        await model.search()
        model.refreshCurrentDateAndTime(now: serviceDate(2026, 8, 3))

        XCTAssertEqual(model.date, nextMorning)
        XCTAssertEqual(model.time, nextMorning)
        XCTAssertFalse(model.usesCurrentDateAndTime)

        let editedModel = DeparturesViewModel(client: MockIDOSClient())
        editedModel.refreshCurrentDateAndTime(now: firstNow)
        editedModel.date = nextMorning
        editedModel.refreshCurrentDateAndTime(now: serviceDate(2026, 8, 3))

        XCTAssertEqual(editedModel.date, nextMorning)
        XCTAssertEqual(editedModel.time, firstNow)
        XCTAssertFalse(editedModel.usesCurrentDateAndTime)

        editedModel.selectCurrentDateAndTime(now: nextMorning)

        XCTAssertEqual(editedModel.date, nextMorning)
        XCTAssertEqual(editedModel.time, nextMorning)
        XCTAssertTrue(editedModel.usesCurrentDateAndTime)
    }

    func testConnectionPagingPrependsAndAppendsUniqueResults() async {
        let client = MockIDOSClient()
        await client.configureConnectionPages(
            earlier: [
                connection(id: "connection-0", timetableIdentifier: "vlaky"),
                connection(id: "connection-1", timetableIdentifier: "vlaky"),
            ],
            later: [
                connection(id: "connection-1", timetableIdentifier: "vlaky"),
                connection(id: "connection-2", timetableIdentifier: "vlaky"),
            ]
        )
        let model = ConnectionsViewModel(client: client)
        model.from = "Praha"
        model.to = "Brno"

        await model.search()
        await model.loadMore(.earlier)
        await model.loadMore(.later)

        XCTAssertEqual(model.connections.map(\.id), ["connection-0", "connection-1", "connection-2"])
        let directions = await client.connectionPageDirections
        XCTAssertEqual(directions, [.earlier, .later])
    }

    func testConnectionBatchUsesTheSelectionOrAllLoadedResultsInOrder() async throws {
        let client = MockIDOSClient()
        await client.configureConnectionPages(
            earlier: [connection(id: "connection-0", timetableIdentifier: "vlaky")],
            later: [connection(id: "connection-2", timetableIdentifier: "vlaky")]
        )
        let model = ConnectionsViewModel(client: client)
        model.from = "Praha"
        model.to = "Brno"

        XCTAssertNil(model.connectionBatch)
        await model.search()
        let firstResultID = try XCTUnwrap(model.connections.first?.appIdentity)
        XCTAssertEqual(model.connectionBatch?.isSelection, false)
        XCTAssertEqual(model.connectionBatch?.connections.map(\.id), ["connection-1"])

        model.setConnectionSelected(true, id: firstResultID)
        await model.loadMore(.earlier)
        await model.loadMore(.later)
        XCTAssertEqual(model.connectionBatch?.isSelection, true)
        XCTAssertEqual(model.connectionBatch?.connections.map(\.id), ["connection-1"])

        let earlierResultID = try XCTUnwrap(model.connections.first?.appIdentity)
        model.setConnectionSelected(true, id: earlierResultID)
        XCTAssertEqual(model.connectionBatch?.connections.map(\.id), ["connection-0", "connection-1"])
        model.setConnectionSelected(false, id: firstResultID)
        XCTAssertEqual(model.connectionBatch?.connections.map(\.id), ["connection-0"])

        model.setConnectionSelected(false, id: earlierResultID)
        XCTAssertEqual(model.connectionBatch?.isSelection, false)
        XCTAssertEqual(model.connectionBatch?.connections.map(\.id), ["connection-0", "connection-1", "connection-2"])

        model.setConnectionSelected(true, id: earlierResultID)
        await model.search()
        XCTAssertTrue(model.selectedConnectionIDs.isEmpty)
        XCTAssertEqual(model.connectionBatch?.isSelection, false)
        XCTAssertEqual(model.connectionBatch?.connections.map(\.id), ["connection-1"])
    }

    func testConnectionRefreshRecoversAnExpiredPagingSession() async {
        let client = MockIDOSClient()
        await client.configureConnectionPages(
            earlier: [connection(id: "connection-0")],
            later: []
        )
        let model = ConnectionsViewModel(client: client)
        model.from = "Praha"
        model.to = "Brno"

        await model.search()
        await client.expireConnectionPagingSession()
        await model.loadMore(.earlier)

        XCTAssertEqual(model.connections.map(\.id), ["connection-1"])
        XCTAssertNotNil(model.errorMessage)

        model.from = "Ostrava"
        await model.refresh()

        XCTAssertNil(model.errorMessage)
        let searchCount = await client.connectionSearchCount
        let refreshedRequest = await client.lastConnectionRequest
        XCTAssertEqual(searchCount, 2)
        XCTAssertEqual(refreshedRequest?.from, "Praha")
        XCTAssertEqual(model.from, "Ostrava")
        XCTAssertTrue(model.canLoadEarlier)

        await model.loadMore(.earlier)

        XCTAssertEqual(model.connections.map(\.id), ["connection-0", "connection-1"])
    }

    func testStationBoardAndTimetableRefreshUseTheirSubmittedRequests() async {
        let client = MockIDOSClient()
        let departures = DeparturesViewModel(client: client)
        XCTAssertFalse(departures.canRefresh)
        departures.station = "Praha hl.n."
        await departures.search()
        departures.station = "Brno hl.n."
        departures.isArrival = true
        await departures.refresh()

        let boardRequests = await client.departureRequests
        XCTAssertEqual(boardRequests.map(\.station), ["Praha hl.n.", "Praha hl.n."])
        XCTAssertEqual(boardRequests.map(\.isArrival), [false, false])
        XCTAssertEqual(departures.station, "Brno hl.n.")

        let timetable = StationTimetablesViewModel(client: client)
        XCTAssertFalse(timetable.canRefresh)
        timetable.selectTimetable(slug: "pid")
        timetable.selectLineSuggestion(IDOSSuggestion(text: "Bus 154", from: "Strašnická", to: "Sídliště Libuš"))
        timetable.wholeWeek = true
        await timetable.search()
        timetable.wholeWeek = false
        timetable.date = .distantFuture
        await timetable.refresh()

        let timetableRequest = await client.lastStationTimetableRequest
        XCTAssertEqual(timetableRequest?.wholeWeek, true)
        XCTAssertEqual(timetableRequest?.serviceDate, timetable.submittedRequest?.serviceDate)
        XCTAssertFalse(timetable.wholeWeek)
        XCTAssertEqual(timetable.result?.selectedStop?.name, "Strašnická")
    }

    func testDeparturePagingPrependsAndAppendsUniqueResults() async {
        let client = MockIDOSClient()
        await client.configureDeparturePages(
            earlier: [
                departure(id: "departure-0", timetableIdentifier: "vlaky"),
                departure(id: "departure-1", timetableIdentifier: "vlaky"),
            ],
            later: [
                departure(id: "departure-20", timetableIdentifier: "vlaky"),
                departure(id: "departure-21", timetableIdentifier: "vlaky"),
            ]
        )
        let model = DeparturesViewModel(client: client)
        model.station = "Ostrava-Svinov"

        await model.search()
        await model.loadMore(.earlier)
        await model.loadMore(.later)

        XCTAssertEqual(model.departures.first?.id, "departure-0")
        XCTAssertEqual(model.departures.last?.id, "departure-21")
        XCTAssertEqual(Set(model.departures.map(\.id)).count, model.departures.count)
        let directions = await client.departurePageDirections
        XCTAssertEqual(directions, [.earlier, .later])
    }

    func testCalendarImportUsesCalendarReturnedByIDOS() async {
        let client = MockIDOSClient()
        let importer = RecordingCalendarImporter()
        let saver = RecordingCalendarSaver()
        let model = ConnectionsViewModel(
            client: client,
            calendarImporter: importer,
            calendarSaver: saver
        )
        let connection = IDOSConnection(
            id: "connection-1",
            departureTime: "12:00",
            departureStation: "Praha",
            arrivalTime: "14:30",
            arrivalStation: "Brno",
            duration: "2 h 30 min",
            legs: []
        )

        await model.performCalendarAction(.addToCalendar, for: connection)

        XCTAssertEqual(importer.calendarText, "BEGIN:VCALENDAR\nEND:VCALENDAR")
        XCTAssertNil(saver.calendarText)
        let language = await client.lastConnectionCalendarLanguage
        XCTAssertEqual(language, AppLanguagePreference.idosLanguage)
        XCTAssertNil(model.processingCalendarConnectionID)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.actionError)
    }

    func testConnectionCalendarNetworkFailureBecomesVisibleActionError() async {
        let client = MockIDOSClient()
        let detail = "The network connection was lost."
        await client.configureConnectionCalendarFailure(detail: detail)
        let model = ConnectionsViewModel(client: client)
        let connection = IDOSConnection(
            id: "connection-calendar-failure",
            departureTime: "12:00",
            departureStation: "Praha",
            arrivalTime: "14:30",
            arrivalStation: "Brno",
            duration: "2 h 30 min",
            legs: []
        )

        await model.performCalendarAction(.addToCalendar, for: connection)

        XCTAssertEqual(model.actionError?.title, CalendarExportAction.addToCalendar.localizedTitle)
        XCTAssertEqual(
            model.actionError?.message,
            AppErrorPresentation.message(for: IDOSError.networkUnavailable(detail))
        )
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.processingCalendarConnectionID)

        model.dismissActionError()

        XCTAssertNil(model.actionError)
    }

    func testConnectionCalendarDownloadSavesICSWithoutOpeningCalendarApp() async {
        let client = MockIDOSClient()
        let importer = RecordingCalendarImporter()
        let saver = RecordingCalendarSaver()
        let model = ConnectionsViewModel(
            client: client,
            calendarImporter: importer,
            calendarSaver: saver
        )
        let connection = IDOSConnection(
            id: "connection-calendar-download",
            departureTime: "12:00",
            departureStation: "Praha / centrum",
            arrivalTime: "14:30",
            arrivalStation: "Brno: hlavní",
            duration: "2 h 30 min",
            legs: []
        )

        await model.performCalendarAction(.download, for: connection)

        XCTAssertNil(importer.calendarText)
        XCTAssertEqual(saver.calendarText, "BEGIN:VCALENDAR\nEND:VCALENDAR")
        XCTAssertTrue(saver.suggestedFileName?.contains("Praha") == true)
        XCTAssertTrue(saver.suggestedFileName?.contains("Brno") == true)
        XCTAssertTrue(saver.suggestedFileName?.hasSuffix(".ics") == true)
        XCTAssertFalse(saver.suggestedFileName?.contains("/") == true)
        XCTAssertFalse(saver.suggestedFileName?.contains(":") == true)
        XCTAssertNil(model.processingCalendarConnectionID)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.actionError)
    }

    func testServiceCalendarImportUsesCalendarReturnedByIDOS() async {
        let client = MockIDOSClient()
        let importer = RecordingCalendarImporter()
        let saver = RecordingCalendarSaver()
        let model = ServiceDetailViewModel(
            id: "service-1",
            client: client,
            calendarImporter: importer,
            calendarSaver: saver
        )

        await model.performCalendarAction(.addToCalendar)

        XCTAssertEqual(importer.calendarText, "BEGIN:VCALENDAR\nEND:VCALENDAR")
        XCTAssertNil(saver.calendarText)
        let serviceID = await client.lastCalendarServiceID
        let language = await client.lastServiceCalendarLanguage
        XCTAssertEqual(serviceID, "service-1")
        XCTAssertEqual(language, AppLanguagePreference.idosLanguage)
        let requestCount = await client.serviceDetailRequestCount
        XCTAssertEqual(requestCount, 1)
        XCTAssertFalse(model.isProcessingCalendar)
        XCTAssertNil(model.actionError)
    }

    func testServiceCalendarReportsFailureWhileLazilyLoadingContextMenuAction() async {
        let client = MockIDOSClient()
        let detail = "The Internet connection appears to be offline."
        await client.configureServiceDetailFailure(detail: detail)
        let model = ServiceDetailViewModel(id: "service-calendar-failure", client: client)

        await model.performCalendarAction(.addToCalendar)

        XCTAssertEqual(model.actionError?.title, CalendarExportAction.addToCalendar.localizedTitle)
        XCTAssertEqual(
            model.actionError?.message,
            AppErrorPresentation.message(for: IDOSError.networkUnavailable(detail))
        )
        XCTAssertFalse(model.isProcessingCalendar)

        model.dismissActionError()

        XCTAssertNil(model.actionError)
    }

    func testServiceCalendarDownloadSavesICSWithoutOpeningCalendarApp() async {
        let client = MockIDOSClient()
        let importer = RecordingCalendarImporter()
        let saver = RecordingCalendarSaver()
        let model = ServiceDetailViewModel(
            id: "service-1",
            client: client,
            calendarImporter: importer,
            calendarSaver: saver
        )

        await model.performCalendarAction(.download)

        XCTAssertNil(importer.calendarText)
        XCTAssertEqual(saver.calendarText, "BEGIN:VCALENDAR\nEND:VCALENDAR")
        XCTAssertTrue(saver.suggestedFileName?.contains("Ostrava-Svinov") == true)
        XCTAssertTrue(saver.suggestedFileName?.hasSuffix(".ics") == true)
        let serviceID = await client.lastCalendarServiceID
        XCTAssertEqual(serviceID, "service-1")
        XCTAssertFalse(model.isProcessingCalendar)
        XCTAssertNil(model.actionError)
    }

    func testServiceDetailLoadsExactOperatingDaysAndTimetableValidityForInformationCalendars() async {
        let client = MockIDOSClient()
        let model = ServiceDetailViewModel(id: "service-1", client: client)

        await model.load()

        XCTAssertEqual(model.timetableValidity?.validFrom, idosServiceDate(2025, 12, 14))
        XCTAssertEqual(model.timetableValidity?.validThrough, idosServiceDate(2026, 12, 12))
        XCTAssertEqual(
            model.serviceDateLimits?.status(on: idosServiceDate(2026, 8, 27)),
            .runs
        )
        let language = await client.lastServiceDateLimitsLanguage
        XCTAssertEqual(language, AppLanguagePreference.idosLanguage)
    }

    func testServicePDFPrintsDocumentReturnedByIDOS() async {
        let client = MockIDOSClient()
        let printer = RecordingPDFPrinter()
        let exporter = RecordingPDFExporter()
        let model = ServiceDetailViewModel(
            id: "service-1",
            client: client,
            pdfPrinter: printer,
            pdfExporter: exporter
        )

        await model.performPDFAction(.print)

        XCTAssertEqual(printer.pdfData, Data("%PDF-1.4\nKaštan".utf8))
        XCTAssertTrue(printer.suggestedFileName?.contains("Ostrava-Svinov") == true)
        XCTAssertTrue(printer.suggestedFileName?.hasSuffix(".pdf") == true)
        XCTAssertNil(exporter.pdfData)
        let serviceID = await client.lastPDFServiceID
        let language = await client.lastServicePDFLanguage
        XCTAssertEqual(serviceID, "service-1")
        XCTAssertEqual(language, AppLanguagePreference.idosLanguage)
        XCTAssertFalse(model.isProcessingPDF)
        XCTAssertNil(model.actionError)
    }

    func testServicePDFDownloadSavesWithoutPrinting() async {
        let client = MockIDOSClient()
        let printer = RecordingPDFPrinter()
        let exporter = RecordingPDFExporter()
        let model = ServiceDetailViewModel(
            id: "service-1",
            client: client,
            pdfPrinter: printer,
            pdfExporter: exporter
        )

        await model.performPDFAction(.download)

        XCTAssertNil(printer.pdfData)
        XCTAssertEqual(exporter.pdfData, Data("%PDF-1.4\nKaštan".utf8))
        XCTAssertTrue(exporter.suggestedFileName?.contains("Ostrava-Svinov") == true)
        XCTAssertTrue(exporter.suggestedFileName?.hasSuffix(".pdf") == true)
        XCTAssertFalse(model.isProcessingPDF)
        XCTAssertNil(model.actionError)
    }

    func testConnectionPDFPrintsDocumentReturnedByIDOS() async {
        let client = MockIDOSClient()
        let printer = RecordingPDFPrinter()
        let exporter = RecordingPDFExporter()
        let model = ConnectionsViewModel(
            client: client,
            pdfPrinter: printer,
            pdfExporter: exporter
        )
        let connection = IDOSConnection(
            id: "connection-1",
            departureTime: "12:00",
            departureStation: "Praha / centrum",
            arrivalTime: "14:30",
            arrivalStation: "Brno: hlavní",
            duration: "2 h 30 min",
            legs: []
        )

        await model.performPDFAction(.print, for: connection)

        XCTAssertEqual(printer.pdfData, Data("%PDF-1.4\nKaštan".utf8))
        XCTAssertTrue(printer.suggestedFileName?.hasSuffix(".pdf") == true)
        XCTAssertNil(exporter.pdfData)
        let exportedLanguage = await client.lastPDFLanguage
        XCTAssertEqual(exportedLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.processingPDFConnectionID)
    }

    func testConnectionPDFDownloadUsesRouteFileNameWithoutPrinting() async {
        let client = MockIDOSClient()
        let printer = RecordingPDFPrinter()
        let exporter = RecordingPDFExporter()
        let model = ConnectionsViewModel(
            client: client,
            pdfPrinter: printer,
            pdfExporter: exporter
        )
        let connection = IDOSConnection(
            id: "connection-1",
            departureTime: "12:00",
            departureStation: "Praha / centrum",
            arrivalTime: "14:30",
            arrivalStation: "Brno: hlavní",
            duration: "2 h 30 min",
            legs: []
        )

        await model.performPDFAction(.download, for: connection)

        XCTAssertNil(printer.pdfData)
        XCTAssertEqual(exporter.pdfData, Data("%PDF-1.4\nKaštan".utf8))
        XCTAssertTrue(exporter.suggestedFileName?.contains("Praha") == true)
        XCTAssertTrue(exporter.suggestedFileName?.contains("Brno") == true)
        XCTAssertTrue(exporter.suggestedFileName?.hasSuffix(".pdf") == true)
        XCTAssertFalse(exporter.suggestedFileName?.contains("/") == true)
        XCTAssertFalse(exporter.suggestedFileName?.contains(":") == true)
        XCTAssertFalse(exporter.suggestedFileName?.hasSuffix("..pdf") == true)
        let exportedLanguage = await client.lastPDFLanguage
        XCTAssertEqual(exportedLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertNil(model.errorMessage)
        XCTAssertNil(model.processingPDFConnectionID)
    }

    func testPlaceSuggestionsAreDebouncedAndUseSelectedTimetable() async throws {
        let client = MockIDOSClient()
        let model = PlaceSuggestionsModel(client: client, scope: .places)
        let timetable = try IDOSTimetable.resolve("pid")

        model.update(query: "Pr", timetable: timetable)
        model.update(query: "Praha", timetable: timetable)
        try await Task.sleep(nanoseconds: 350_000_000)

        XCTAssertEqual(model.suggestions.map(\.text), ["Praha hl.n."])
        let query = await client.lastSuggestionQuery
        XCTAssertEqual(query?.prefix, "Praha")
        XCTAssertEqual(query?.timetableSlug, "pid")
    }

    func testPlaceSuggestionsDoNotStartWithoutTheAdvertisedCapability() {
        struct LimitedSource: TransitDataSource {
            let descriptor = TransitDataSourceDescriptor(
                id: "limited",
                displayName: "Limited Transit",
                capabilities: [.connections]
            )
        }

        let model = PlaceSuggestionsModel(client: LimitedSource(), scope: .places)
        model.update(
            query: "Market",
            timetable: TransitTimetable(
                dataSourceID: "limited",
                identifier: "network",
                displayName: "Network"
            )
        )

        XCTAssertFalse(model.isLoading)
        XCTAssertTrue(model.suggestions.isEmpty)
    }

    func testPlaceSuggestionVisibilityRefiltersTheLastResponseWithoutAnotherRequest() async throws {
        let client = MockIDOSClient()
        await client.configureSuggestions([
            IDOSSuggestion(text: "Praha", description: "municipality, district Praha"),
            IDOSSuggestion(text: "Smíchov/Praha", description: "borough, district Praha"),
            IDOSSuggestion(text: "Praha 1", description: "address, district Praha"),
            IDOSSuggestion(text: "Praha hl.n.", description: "station, district Praha, trains"),
        ])
        let model = PlaceSuggestionsModel(client: client, scope: .places)

        model.update(query: "Praha", timetable: .defaultTimetable)
        try await Task.sleep(nanoseconds: 350_000_000)
        model.updateVisibility(PlaceSuggestionVisibility(mode: .only, selectedTypes: [.station]))

        XCTAssertEqual(model.suggestions.map(\.text), ["Praha hl.n."])
        let query = await client.lastSuggestionQuery
        let requestCount = await client.suggestionRequestCount
        XCTAssertEqual(query?.limit, 30)
        XCTAssertEqual(requestCount, 1)
    }

    func testStationTimetableSuggestionsUseSelectedODISMunicipality() async throws {
        let client = MockIDOSClient()
        let odis = try IDOSTimetable.resolve("odis")
        let municipality = try XCTUnwrap(
            IDOSStationTimetableMunicipality.resolve("Frýdek-Místek", timetable: odis)
        )
        let lines = PlaceSuggestionsModel(client: client, scope: .stationTimetableLines)
        let stops = PlaceSuggestionsModel(client: client, scope: .stationTimetableStops)

        lines.update(query: "301", timetable: odis, municipality: municipality)
        stops.update(
            query: "Ře",
            timetable: odis,
            line: "Bus 301",
            municipality: municipality
        )
        try await Task.sleep(nanoseconds: 350_000_000)

        let lineMunicipality = await client.lastStationTimetableLineMunicipality
        let stopMunicipality = await client.lastStationTimetableStopMunicipality
        XCTAssertEqual(lineMunicipality, municipality)
        XCTAssertEqual(stopMunicipality, municipality)
    }

    func testStationTimetableSearchUsesSelectedLineDirectionAndWeekMode() async {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.selectTimetable(slug: "pid")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        model.wholeWeek = true

        await model.search()

        let request = await client.lastStationTimetableRequest
        let language = await client.lastStationTimetableLanguage
        XCTAssertEqual(request?.timetable.slug, "pid")
        XCTAssertEqual(request?.line, "Bus 154")
        XCTAssertEqual(request?.from, "Strašnická")
        XCTAssertEqual(request?.to, "Sídliště Libuš")
        XCTAssertEqual(request?.wholeWeek, true)
        XCTAssertNil(request?.date)
        XCTAssertEqual(request?.serviceDate, TransitRequestFormatting.serviceDate(from: model.date))
        XCTAssertEqual(language, AppLanguagePreference.transitLanguage)
        XCTAssertEqual(model.result?.selectedStop?.name, "Strašnická")
        XCTAssertNil(model.errorMessage)
    }

    func testStationTimetableHeadersBuildSearchesFromTheirVisibleRoutes() async throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        let serviceDate = TransitDate(year: 2026, month: 9, day: 11)
        let currentTime = TransitTime(hour: 14, minute: 37)
        model.date = try XCTUnwrap(TransitRequestFormatting.displayDateAndTime(
            serviceDate: serviceDate,
            serviceTime: TransitTime(hour: 12, minute: 0)
        ))
        let now = try XCTUnwrap(TransitRequestFormatting.displayDateAndTime(
            serviceDate: serviceDate,
            serviceTime: currentTime
        ))
        model.selectTimetable(slug: "pid")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))

        let submittedDeparture = try XCTUnwrap(model.submittedHeaderDepartureSearch(now: now))
        let submittedArrival = try XCTUnwrap(model.submittedHeaderDepartureSearch(
            now: now,
            isArrival: true
        ))
        let submittedConnection = try XCTUnwrap(model.submittedHeaderConnectionSearch(now: now))
        XCTAssertEqual(submittedDeparture.timetable.slug, "pid")
        XCTAssertEqual(submittedDeparture.station, "Strašnická")
        XCTAssertEqual(submittedDeparture.serviceDate, serviceDate)
        XCTAssertEqual(submittedDeparture.serviceTime, currentTime)
        XCTAssertFalse(submittedDeparture.isArrival)
        XCTAssertEqual(submittedArrival.timetable.slug, "pid")
        XCTAssertEqual(submittedArrival.station, "Sídliště Libuš")
        XCTAssertEqual(submittedArrival.serviceDate, serviceDate)
        XCTAssertEqual(submittedArrival.serviceTime, currentTime)
        XCTAssertTrue(submittedArrival.isArrival)
        XCTAssertEqual(submittedConnection.timetable.slug, "pid")
        XCTAssertEqual(submittedConnection.from, "Strašnická")
        XCTAssertEqual(submittedConnection.to, "Sídliště Libuš")
        XCTAssertEqual(submittedConnection.serviceDate, serviceDate)
        XCTAssertEqual(submittedConnection.serviceTime, currentTime)

        await model.search()
        let result = try XCTUnwrap(model.result)
        model.from = "Edited origin"
        model.to = "Edited destination"

        let resultDeparture = try XCTUnwrap(model.resultHeaderDepartureSearch(for: result, now: now))
        let resultArrival = try XCTUnwrap(model.resultHeaderDepartureSearch(
            for: result,
            now: now,
            isArrival: true
        ))
        let resultConnection = try XCTUnwrap(model.resultHeaderConnectionSearch(for: result, now: now))
        XCTAssertEqual(resultDeparture.station, result.fromStop)
        XCTAssertEqual(resultDeparture.serviceDate, serviceDate)
        XCTAssertEqual(resultDeparture.serviceTime, currentTime)
        XCTAssertFalse(resultDeparture.isArrival)
        XCTAssertEqual(resultArrival.station, result.toStop)
        XCTAssertEqual(resultArrival.serviceDate, serviceDate)
        XCTAssertEqual(resultArrival.serviceTime, currentTime)
        XCTAssertTrue(resultArrival.isArrival)
        XCTAssertEqual(resultConnection.from, result.fromStop)
        XCTAssertEqual(resultConnection.to, result.toStop)
        XCTAssertEqual(resultConnection.serviceDate, serviceDate)
        XCTAssertEqual(resultConnection.serviceTime, currentTime)
    }

    func testStationTimetableStopsBuildSearchesFromTheirProviderMatchedRoutes() async throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        let serviceDate = TransitDate(year: 2026, month: 9, day: 11)
        let currentTime = TransitTime(hour: 16, minute: 24)
        model.date = try XCTUnwrap(TransitRequestFormatting.displayDateAndTime(
            serviceDate: serviceDate,
            serviceTime: TransitTime(hour: 12, minute: 0)
        ))
        let now = try XCTUnwrap(TransitRequestFormatting.displayDateAndTime(
            serviceDate: serviceDate,
            serviceTime: currentTime
        ))
        model.selectTimetable(slug: "pid")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        await model.search()

        let result = try XCTUnwrap(model.result)
        let intermediateIndex = try XCTUnwrap(
            result.stops.indices.dropFirst().dropLast().first
        )
        let terminalIndex = try XCTUnwrap(result.stops.indices.last)
        model.from = "Edited origin"
        model.to = "Edited destination"

        let departure = try XCTUnwrap(model.departureSearch(
            forStopAt: intermediateIndex,
            now: now
        ))
        let arrival = try XCTUnwrap(model.departureSearch(
            forStopAt: intermediateIndex,
            now: now,
            isArrival: true
        ))
        let connection = try XCTUnwrap(model.connectionSearch(
            forStopAt: intermediateIndex,
            now: now
        ))
        let reverseConnection = try XCTUnwrap(model.connectionSearch(
            forStopAt: terminalIndex,
            now: now
        ))

        XCTAssertEqual(departure.timetable.slug, "pid")
        XCTAssertEqual(departure.station, result.stops[intermediateIndex].name)
        XCTAssertEqual(departure.serviceDate, serviceDate)
        XCTAssertEqual(departure.serviceTime, currentTime)
        XCTAssertFalse(departure.isArrival)
        XCTAssertEqual(arrival.station, result.stops[intermediateIndex].name)
        XCTAssertEqual(arrival.serviceDate, serviceDate)
        XCTAssertEqual(arrival.serviceTime, currentTime)
        XCTAssertTrue(arrival.isArrival)
        XCTAssertEqual(connection.from, result.stops[intermediateIndex].name)
        XCTAssertEqual(connection.to, result.toStop)
        XCTAssertEqual(connection.serviceDate, serviceDate)
        XCTAssertEqual(connection.serviceTime, currentTime)
        XCTAssertEqual(reverseConnection.from, result.stops[terminalIndex].name)
        XCTAssertEqual(reverseConnection.to, result.fromStop)
        XCTAssertNil(model.departureSearch(forStopAt: -1, now: now))
        XCTAssertNil(model.departureSearch(
            forStopAt: -1,
            now: now,
            isArrival: true
        ))
        XCTAssertNil(model.connectionSearch(forStopAt: result.stops.endIndex, now: now))
    }

    func testConnectionSummaryPreparesAStationTimetableWithoutStartingAnIncompleteSearch() async throws {
        let client = MockIDOSClient()
        let workspace = AppDataSourceWorkspace(client: client)
        let stationTimetables = workspace.stationTimetablesModel
        stationTimetables.line = "Old line"
        stationTimetables.from = "Old origin"
        stationTimetables.to = "Old destination"
        stationTimetables.wholeWeek = true
        await stationTimetables.search()
        XCTAssertNotNil(stationTimetables.result)
        let previousRequest = await client.lastStationTimetableRequest

        let timetable = try IDOSTimetable.resolve("frydekmistek")
        let selectedDate = serviceDate(2026, 9, 11)
        workspace.connectionsModel.timetable = timetable
        workspace.connectionsModel.from = "Frýdek,Na Veselé"
        workspace.connectionsModel.to = "Místek,Ostravská"
        workspace.connectionsModel.date = selectedDate

        let newWindowSelection = try XCTUnwrap(
            workspace.stationTimetableSelectionForConnectionSearch()
        )
        XCTAssertEqual(newWindowSelection.timetable, timetable)
        XCTAssertNil(newWindowSelection.municipality)
        XCTAssertTrue(newWindowSelection.line.isEmpty)
        XCTAssertEqual(newWindowSelection.from, "Frýdek,Na Veselé")
        XCTAssertEqual(newWindowSelection.to, "Místek,Ostravská")
        XCTAssertEqual(
            newWindowSelection.serviceDate,
            TransitDate(year: 2026, month: 9, day: 11)
        )
        XCTAssertFalse(newWindowSelection.wholeWeek)

        let independentWorkspace = AppDataSourceWorkspace(
            client: client,
            initialStationTimetableSelection: newWindowSelection
        )
        XCTAssertEqual(independentWorkspace.selection, .stationTimetables)
        XCTAssertFalse(independentWorkspace.stationTimetablesModel.startsWithInitialSelection)
        XCTAssertTrue(independentWorkspace.stationTimetablesModel.startsWithLineFocus)
        XCTAssertFalse(independentWorkspace.stationTimetablesModel.isSearchFormCollapsed)
        XCTAssertEqual(independentWorkspace.stationTimetablesModel.timetable, timetable)
        XCTAssertTrue(independentWorkspace.stationTimetablesModel.line.isEmpty)
        XCTAssertEqual(
            independentWorkspace.stationTimetablesModel.from,
            "Frýdek,Na Veselé"
        )
        XCTAssertEqual(independentWorkspace.stationTimetablesModel.to, "Místek,Ostravská")

        await independentWorkspace.stationTimetablesModel.loadInitialSelectionIfNeeded()
        let requestAfterOpeningIndependentWorkspace = await client.lastStationTimetableRequest
        XCTAssertEqual(requestAfterOpeningIndependentWorkspace, previousRequest)

        XCTAssertTrue(workspace.showStationTimetableForConnectionSearch())

        XCTAssertEqual(workspace.selection, .stationTimetables)
        XCTAssertEqual(stationTimetables.timetable, timetable)
        XCTAssertNil(stationTimetables.municipality)
        XCTAssertTrue(stationTimetables.line.isEmpty)
        XCTAssertEqual(stationTimetables.from, "Frýdek,Na Veselé")
        XCTAssertEqual(stationTimetables.to, "Místek,Ostravská")
        XCTAssertEqual(
            TransitRequestFormatting.serviceDate(from: stationTimetables.date),
            TransitDate(year: 2026, month: 9, day: 11)
        )
        XCTAssertFalse(stationTimetables.wholeWeek)
        XCTAssertFalse(stationTimetables.canSearch)
        XCTAssertTrue(stationTimetables.startsWithLineFocus)
        XCTAssertNil(stationTimetables.result)
        XCTAssertNil(stationTimetables.errorMessage)
        let requestAfterTransition = await client.lastStationTimetableRequest
        XCTAssertEqual(requestAfterTransition, previousRequest)
    }

    func testConnectionSearchHeaderStateSurvivesSwitchingSearchModes() {
        let workspace = AppDataSourceWorkspace(client: MockIDOSClient())

        workspace.connectionsModel.collapseSearchForm()
        workspace.selection = .departures
        workspace.selection = .connections

        XCTAssertTrue(workspace.connectionsModel.isSearchFormCollapsed)

        workspace.connectionsModel.revealSearchForm()
        workspace.selection = .stationTimetables
        workspace.selection = .connections

        XCTAssertFalse(workspace.connectionsModel.isSearchFormCollapsed)
    }

    func testStationTimetableSearchHeaderStateSurvivesSwitchingSearchModes() {
        let workspace = AppDataSourceWorkspace(client: MockIDOSClient())
        workspace.selection = .stationTimetables

        workspace.stationTimetablesModel.collapseSearchForm()
        workspace.selection = .connections
        workspace.selection = .stationTimetables

        XCTAssertTrue(workspace.stationTimetablesModel.isSearchFormCollapsed)

        workspace.stationTimetablesModel.revealSearchForm()
        workspace.selection = .departures
        workspace.selection = .stationTimetables

        XCTAssertFalse(workspace.stationTimetablesModel.isSearchFormCollapsed)
    }

    func testStationTimetableResultSectionSurvivesSwitchingSearchModes() {
        let workspace = AppDataSourceWorkspace(client: MockIDOSClient())
        workspace.selection = .stationTimetables

        XCTAssertEqual(workspace.stationTimetablesModel.selectedResultSection, .stops)
        workspace.stationTimetablesModel.selectedResultSection = .timetable
        workspace.selection = .connections
        workspace.selection = .stationTimetables

        XCTAssertEqual(workspace.stationTimetablesModel.selectedResultSection, .timetable)
    }

    func testDepartureSearchHeaderStateSurvivesSwitchingSearchModes() {
        let workspace = AppDataSourceWorkspace(client: MockIDOSClient())
        workspace.selection = .departures

        workspace.departuresModel.collapseSearchForm()
        workspace.selection = .stationTimetables
        workspace.selection = .departures

        XCTAssertTrue(workspace.departuresModel.isSearchFormCollapsed)

        workspace.departuresModel.revealSearchForm()
        workspace.selection = .connections
        workspace.selection = .departures

        XCTAssertFalse(workspace.departuresModel.isSearchFormCollapsed)
    }

    func testConnectionAndServiceStationTimetableTransfersUseMatchedResultValues() async throws {
        let client = MockIDOSClient()
        let timetable = try IDOSTimetable.resolve("frydekmistek")
        let connectionDate = TransitDate(year: 2026, month: 9, day: 11)
        let serviceDate = TransitDate(year: 2026, month: 9, day: 12)
        let leg = TransitConnectionLeg(
            name: "Bus 980",
            id: "frydekmistek:0-980-12.09.2026 00:13:00",
            transportMode: .bus,
            departureDate: serviceDate,
            departureTime: "00:13",
            fromStation: "Frýdek-Místek,Místek,Anenská",
            arrivalTime: "00:31",
            toStation: "Ostrava,Hrabůvka,Benzina"
        )
        let connection = TransitConnection(
            timetableIdentifier: timetable.identifier,
            id: "overnight-connection",
            departureDate: connectionDate,
            departureTime: "23:53",
            departureStation: "Frýdek,Na Veselé (spárovaná)",
            arrivalTime: "00:31",
            arrivalStation: "Ostrava,Hrabůvka,Benzina (spárovaná)",
            duration: "38 min",
            legs: [leg]
        )
        let fallbackDate = TransitDate(year: 2026, month: 9, day: 10)

        let connectionSelection = try XCTUnwrap(
            StationTimetableSelectionFactory.connection(
                connection,
                timetable: timetable,
                fallbackServiceDate: fallbackDate,
                client: client
            )
        )
        XCTAssertTrue(connectionSelection.line.isEmpty)
        XCTAssertEqual(connectionSelection.from, connection.departureStation)
        XCTAssertEqual(connectionSelection.to, connection.arrivalStation)
        XCTAssertEqual(connectionSelection.serviceDate, connectionDate)

        let serviceSelection = try XCTUnwrap(
            StationTimetableSelectionFactory.service(
                leg,
                in: connection,
                timetable: timetable,
                fallbackServiceDate: fallbackDate,
                client: client
            )
        )
        XCTAssertEqual(serviceSelection.line, "Bus 980")
        XCTAssertEqual(serviceSelection.from, leg.fromStation)
        XCTAssertEqual(serviceSelection.to, leg.toStation)
        XCTAssertEqual(serviceSelection.serviceDate, serviceDate)

        let independentWorkspace = AppDataSourceWorkspace(
            client: client,
            initialStationTimetableSelection: serviceSelection
        )
        XCTAssertEqual(independentWorkspace.selection, .stationTimetables)
        XCTAssertTrue(independentWorkspace.stationTimetablesModel.startsWithInitialSelection)
        XCTAssertFalse(independentWorkspace.stationTimetablesModel.startsWithLineFocus)
        XCTAssertTrue(independentWorkspace.stationTimetablesModel.isSearchFormCollapsed)

        await independentWorkspace.stationTimetablesModel.loadInitialSelectionIfNeeded()

        let capturedRequest = await client.lastStationTimetableRequest
        let request = try XCTUnwrap(capturedRequest)
        XCTAssertEqual(request.line, "Bus 980")
        XCTAssertEqual(request.from, leg.fromStation)
        XCTAssertEqual(request.to, leg.toStation)
        XCTAssertEqual(request.serviceDate, serviceDate)
        XCTAssertNotNil(independentWorkspace.stationTimetablesModel.result)
        XCTAssertTrue(independentWorkspace.stationTimetablesModel.isSearchFormCollapsed)
    }

    func testConnectionStationBoardTransfersUseTheExactEndpointInstantAndMode() async throws {
        let client = MockIDOSClient()
        let timetable = try IDOSTimetable.resolve("frydekmistek")
        let submittedDate = TransitDate(year: 2026, month: 9, day: 10)
        let connectionDate = TransitDate(year: 2026, month: 9, day: 11)
        let serviceDate = TransitDate(year: 2026, month: 9, day: 12)
        let leg = TransitConnectionLeg(
            name: "Bus 980",
            id: "frydekmistek:0-980-12.09.2026 00:13:00",
            transportMode: .bus,
            departureDate: serviceDate,
            departureTime: "00:13",
            fromStation: "Frýdek-Místek,Místek,Anenská",
            arrivalTime: "00:31",
            toStation: "Ostrava,Hrabůvka,Benzina"
        )
        let connection = TransitConnection(
            timetableIdentifier: timetable.identifier,
            id: "overnight-departures",
            departureDate: connectionDate,
            departureTime: "23:53",
            departureStation: "Frýdek,Na Veselé (spárovaná)",
            arrivalTime: "00:31",
            arrivalStation: "Ostrava,Hrabůvka,Benzina (spárovaná)",
            duration: "38 min",
            legs: [leg]
        )

        let searchSelection = try XCTUnwrap(
            DepartureSearchSelectionFactory.search(
                timetable: timetable,
                station: "  Frýdek-Místek  ",
                serviceDate: submittedDate,
                serviceTime: TransitTime(hour: 22, minute: 45),
                client: client
            )
        )
        XCTAssertEqual(searchSelection.station, "Frýdek-Místek")
        XCTAssertEqual(searchSelection.serviceDate, submittedDate)
        XCTAssertEqual(searchSelection.serviceTime, TransitTime(hour: 22, minute: 45))
        XCTAssertFalse(searchSelection.isArrival)

        let searchArrivalSelection = try XCTUnwrap(
            DepartureSearchSelectionFactory.search(
                timetable: timetable,
                station: "  Ostrava  ",
                serviceDate: submittedDate,
                serviceTime: TransitTime(hour: 22, minute: 45),
                isArrival: true,
                client: client
            )
        )
        XCTAssertEqual(searchArrivalSelection.station, "Ostrava")
        XCTAssertTrue(searchArrivalSelection.isArrival)

        let connectionSelection = try XCTUnwrap(
            DepartureSearchSelectionFactory.connection(
                connection,
                timetable: timetable,
                fallbackServiceDate: submittedDate,
                client: client
            )
        )
        XCTAssertEqual(connectionSelection.station, connection.departureStation)
        XCTAssertEqual(connectionSelection.serviceDate, connectionDate)
        XCTAssertEqual(connectionSelection.serviceTime, TransitTime(hour: 23, minute: 53))
        XCTAssertFalse(connectionSelection.isArrival)

        let connectionArrivalSelection = try XCTUnwrap(
            DepartureSearchSelectionFactory.connection(
                connection,
                timetable: timetable,
                fallbackServiceDate: submittedDate,
                isArrival: true,
                client: client
            )
        )
        XCTAssertEqual(connectionArrivalSelection.station, connection.arrivalStation)
        XCTAssertEqual(connectionArrivalSelection.serviceDate, serviceDate)
        XCTAssertEqual(connectionArrivalSelection.serviceTime, TransitTime(hour: 0, minute: 31))
        XCTAssertTrue(connectionArrivalSelection.isArrival)

        let serviceSelection = try XCTUnwrap(
            DepartureSearchSelectionFactory.service(
                leg,
                in: connection,
                timetable: timetable,
                fallbackServiceDate: submittedDate,
                client: client
            )
        )
        XCTAssertEqual(serviceSelection.station, leg.fromStation)
        XCTAssertEqual(serviceSelection.serviceDate, serviceDate)
        XCTAssertEqual(serviceSelection.serviceTime, TransitTime(hour: 0, minute: 13))
        XCTAssertFalse(serviceSelection.isArrival)

        let serviceArrivalSelection = try XCTUnwrap(
            DepartureSearchSelectionFactory.service(
                leg,
                in: connection,
                timetable: timetable,
                fallbackServiceDate: submittedDate,
                isArrival: true,
                client: client
            )
        )
        XCTAssertEqual(serviceArrivalSelection.station, leg.toStation)
        XCTAssertEqual(serviceArrivalSelection.serviceDate, serviceDate)
        XCTAssertEqual(serviceArrivalSelection.serviceTime, TransitTime(hour: 0, minute: 31))
        XCTAssertTrue(serviceArrivalSelection.isArrival)

        let sceneValue = MainWindowSceneValue(
            dataSourceID: .idos,
            initialDepartureSelection: serviceSelection
        )
        XCTAssertEqual(
            try JSONDecoder().decode(
                MainWindowSceneValue.self,
                from: JSONEncoder().encode(sceneValue)
            ),
            sceneValue
        )

        let arrivalSceneValue = MainWindowSceneValue(
            dataSourceID: .idos,
            initialDepartureSelection: serviceArrivalSelection
        )
        XCTAssertEqual(
            try JSONDecoder().decode(
                MainWindowSceneValue.self,
                from: JSONEncoder().encode(arrivalSceneValue)
            ),
            arrivalSceneValue
        )

        let independentWorkspace = AppDataSourceWorkspace(
            client: client,
            initialDepartureSelection: serviceSelection
        )
        XCTAssertEqual(independentWorkspace.selection, .departures)
        XCTAssertTrue(independentWorkspace.departuresModel.startsWithInitialSelection)
        XCTAssertTrue(independentWorkspace.departuresModel.isSearchFormCollapsed)

        await independentWorkspace.departuresModel.loadInitialSelectionIfNeeded(visibility: .defaultValue)

        let capturedRequest = await client.lastDeparturesRequest
        let request = try XCTUnwrap(capturedRequest)
        XCTAssertEqual(request.timetable, timetable)
        XCTAssertEqual(request.station, leg.fromStation)
        XCTAssertEqual(request.serviceDate, serviceDate)
        XCTAssertEqual(request.serviceTime, TransitTime(hour: 0, minute: 13))
        XCTAssertFalse(request.isArrival)
        XCTAssertFalse(independentWorkspace.departuresModel.startsWithInitialSelection)
        XCTAssertFalse(independentWorkspace.departuresModel.departures.isEmpty)
        XCTAssertTrue(independentWorkspace.departuresModel.isSearchFormCollapsed)

        let arrivalWorkspace = AppDataSourceWorkspace(
            client: client,
            initialDepartureSelection: serviceArrivalSelection
        )
        XCTAssertTrue(arrivalWorkspace.departuresModel.isArrival)
        await arrivalWorkspace.departuresModel.loadInitialSelectionIfNeeded(visibility: .defaultValue)

        let capturedArrivalRequest = await client.lastDeparturesRequest
        let arrivalRequest = try XCTUnwrap(capturedArrivalRequest)
        XCTAssertEqual(arrivalRequest.station, leg.toStation)
        XCTAssertEqual(arrivalRequest.serviceDate, serviceDate)
        XCTAssertEqual(arrivalRequest.serviceTime, TransitTime(hour: 0, minute: 31))
        XCTAssertTrue(arrivalRequest.isArrival)
    }

    func testLegacyDepartureSearchSelectionDefaultsToDepartures() throws {
        let selection = DepartureSearchSelection(
            timetable: .defaultTimetable,
            station: "Praha hl.n.",
            serviceDate: TransitDate(year: 2026, month: 9, day: 13),
            serviceTime: TransitTime(hour: 17, minute: 30),
            isArrival: true
        )
        let encoded = try JSONEncoder().encode(selection)
        var legacyObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        )
        legacyObject.removeValue(forKey: "isArrival")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)

        let decoded = try JSONDecoder().decode(DepartureSearchSelection.self, from: legacyData)

        XCTAssertFalse(decoded.isArrival)
    }

    func testDepartureBoardHeadersAndRowsBuildTransfersFromTheirVisibleValues() throws {
        let client = MockIDOSClient()
        let model = DeparturesViewModel(client: client)
        let timetable = try IDOSTimetable.resolve("pid")
        let submittedDate = TransitDate(year: 2026, month: 9, day: 11)
        let rowDate = TransitDate(year: 2026, month: 9, day: 12)
        let submittedInstant = try XCTUnwrap(TransitRequestFormatting.displayDateAndTime(
            serviceDate: submittedDate,
            serviceTime: TransitTime(hour: 23, minute: 45)
        ))
        model.timetable = timetable
        model.station = "  Strašnická  "
        model.date = submittedInstant
        model.time = submittedInstant

        let headerDepartures = try XCTUnwrap(model.submittedHeaderDepartureSearch())
        let headerArrivals = try XCTUnwrap(
            model.submittedHeaderDepartureSearch(isArrival: true)
        )
        let departureHeaderTimetable = try XCTUnwrap(
            model.submittedHeaderStationTimetableSelection()
        )
        XCTAssertEqual(headerDepartures.station, "Strašnická")
        XCTAssertEqual(headerDepartures.serviceDate, submittedDate)
        XCTAssertEqual(headerDepartures.serviceTime, TransitTime(hour: 23, minute: 45))
        XCTAssertFalse(headerDepartures.isArrival)
        XCTAssertEqual(headerArrivals.station, "Strašnická")
        XCTAssertEqual(headerArrivals.serviceDate, submittedDate)
        XCTAssertEqual(headerArrivals.serviceTime, TransitTime(hour: 23, minute: 45))
        XCTAssertTrue(headerArrivals.isArrival)
        XCTAssertTrue(departureHeaderTimetable.line.isEmpty)
        XCTAssertEqual(departureHeaderTimetable.from, "Strašnická")
        XCTAssertTrue(departureHeaderTimetable.to.isEmpty)
        XCTAssertEqual(departureHeaderTimetable.serviceDate, submittedDate)

        let departure = TransitDeparture(
            timetableIdentifier: timetable.identifier,
            id: "opaque-provider-service",
            serviceDate: rowDate,
            stationName: "Strašnická (spárovaná)",
            time: "00:13",
            lineName: "Bus 154",
            destination: "Sídliště Libuš"
        )
        let rowDepartures = try XCTUnwrap(model.departureSearch(for: departure))
        let rowArrivals = try XCTUnwrap(
            model.departureSearch(for: departure, isArrival: true)
        )
        let departureRowTimetable = try XCTUnwrap(
            model.stationTimetableSelection(for: departure)
        )
        XCTAssertEqual(rowDepartures.station, "Strašnická (spárovaná)")
        XCTAssertEqual(rowDepartures.serviceDate, rowDate)
        XCTAssertEqual(rowDepartures.serviceTime, TransitTime(hour: 0, minute: 13))
        XCTAssertFalse(rowDepartures.isArrival)
        XCTAssertEqual(rowArrivals.station, "Strašnická (spárovaná)")
        XCTAssertEqual(rowArrivals.serviceDate, rowDate)
        XCTAssertEqual(rowArrivals.serviceTime, TransitTime(hour: 0, minute: 13))
        XCTAssertTrue(rowArrivals.isArrival)
        XCTAssertEqual(departureRowTimetable.line, "Bus 154")
        XCTAssertEqual(departureRowTimetable.from, "Strašnická (spárovaná)")
        XCTAssertEqual(departureRowTimetable.to, "Sídliště Libuš")
        XCTAssertEqual(departureRowTimetable.serviceDate, rowDate)

        model.isArrival = true
        let arrivalHeaderTimetable = try XCTUnwrap(
            model.submittedHeaderStationTimetableSelection()
        )
        let arrivalRowTimetable = try XCTUnwrap(
            model.stationTimetableSelection(for: departure)
        )
        XCTAssertEqual(arrivalHeaderTimetable.from, "Strašnická")
        XCTAssertTrue(arrivalHeaderTimetable.to.isEmpty)
        XCTAssertEqual(arrivalRowTimetable.from, "Strašnická (spárovaná)")
        XCTAssertEqual(arrivalRowTimetable.to, "Sídliště Libuš")
    }

    func testConnectionSummaryDoesNotOfferAnUnsupportedStationTimetableCatalog() {
        let workspace = AppDataSourceWorkspace(client: MockIDOSClient())
        workspace.connectionsModel.timetable = .defaultTimetable
        workspace.stationTimetablesModel.line = "Existing line"

        XCTAssertFalse(workspace.showStationTimetableForConnectionSearch())
        XCTAssertNil(workspace.stationTimetableSelectionForConnectionSearch())
        XCTAssertEqual(workspace.selection, .connections)
        XCTAssertEqual(workspace.stationTimetablesModel.line, "Existing line")
    }

    func testStationTimetableMinuteResolvesAndOpensTheMatchingService() async throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.date = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 31
        )))
        model.selectTimetable(slug: "pid")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        await client.configureDepartureResponses([
            "31.8.2026": [
                IDOSDeparture(
                    timetableIdentifier: "pid",
                    id: "pid:0-54986-31.08.2026 05:13:00",
                    stationName: "Strašnická",
                    time: "5:13",
                    lineName: "Bus 154",
                    destination: "Sídliště Libuš"
                ),
            ],
        ])

        await model.search()
        let result = try XCTUnwrap(model.result)
        let departure = try XCTUnwrap(StationTimetableDepartureReference(
            scheduleIndex: 0,
            schedule: result.schedules[0],
            hourIndex: 0,
            departureIndex: 0
        ))
        let selection = await model.serviceSelection(for: departure)
        let request = await client.lastDeparturesRequest

        XCTAssertEqual(
            selection?.id,
            AppTransitValueIdentity(
                dataSourceID: .idos,
                timetableIdentifier: "pid",
                valueIdentifier: "pid:0-54986-31.08.2026 05:13:00"
            )
        )
        XCTAssertEqual(
            selection?.highlight,
            ServiceRouteHighlight(fromStop: "Strašnická", toStop: "Sídliště Libuš")
        )
        XCTAssertEqual(request?.timetable.slug, "pid")
        XCTAssertEqual(request?.station, "Strašnická")
        XCTAssertNil(request?.date)
        XCTAssertNil(request?.time)
        XCTAssertEqual(request?.serviceDate, TransitDate(year: 2026, month: 8, day: 31))
        XCTAssertEqual(request?.serviceTime, TransitTime(hour: 5, minute: 13))
        let departureSearchLanguage = await client.lastDepartureSearchLanguage
        XCTAssertEqual(departureSearchLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertNil(model.resolvingDeparture)
        XCTAssertNil(model.errorMessage)
    }

    func testStationTimetableMinuteTransfersItsResolvedPageIntoDepartures() async throws {
        let client = MockIDOSClient()
        let stationTimetableModel = StationTimetablesViewModel(client: client)
        stationTimetableModel.date = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 31
        )))
        stationTimetableModel.selectTimetable(slug: "pid")
        stationTimetableModel.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        let matchingDeparture = IDOSDeparture(
            timetableIdentifier: "pid",
            id: "pid:0-54986-31.08.2026 05:13:00",
            stationName: "Strašnická",
            time: "5:13",
            lineName: "Bus 154",
            destination: "Sídliště Libuš"
        )
        await client.configureDepartureResponses([
            "31.8.2026": [matchingDeparture],
        ])

        await stationTimetableModel.search()
        let result = try XCTUnwrap(stationTimetableModel.result)
        let departure = try XCTUnwrap(StationTimetableDepartureReference(
            scheduleIndex: 0,
            schedule: result.schedules[0],
            hourIndex: 0,
            departureIndex: 0
        ))
        let resolvedSearch = await stationTimetableModel.departureSearch(for: departure)
        let search = try XCTUnwrap(resolvedSearch)
        let resolvedArrivalSelection = await stationTimetableModel.arrivalSearch(for: departure)
        let arrivalSelection = try XCTUnwrap(resolvedArrivalSelection)
        let departuresModel = DeparturesViewModel(client: client)
        departuresModel.isArrival = true
        departuresModel.present(search)

        let transferStore = ResolvedDepartureSearchTransferStore()
        let transferID = transferStore.store(search)
        let independentWorkspace = AppDataSourceWorkspace(
            client: client,
            initialDepartureSearch: transferStore.search(for: transferID)
        )

        XCTAssertEqual(independentWorkspace.selection, .departures)
        XCTAssertEqual(independentWorkspace.departuresModel.departures, [matchingDeparture])
        XCTAssertEqual(arrivalSelection.timetable.slug, "pid")
        XCTAssertEqual(arrivalSelection.station, "Strašnická")
        XCTAssertEqual(arrivalSelection.serviceDate, TransitDate(year: 2026, month: 8, day: 31))
        XCTAssertEqual(arrivalSelection.serviceTime, TransitTime(hour: 5, minute: 13))
        XCTAssertTrue(arrivalSelection.isArrival)
        XCTAssertEqual(departuresModel.timetable.slug, "pid")
        XCTAssertEqual(departuresModel.station, "Strašnická")
        XCTAssertNil(departuresModel.stationSelection)
        XCTAssertEqual(
            TransitRequestFormatting.serviceDate(from: departuresModel.date),
            TransitDate(year: 2026, month: 8, day: 31)
        )
        XCTAssertEqual(TransitRequestFormatting.displayTime(from: departuresModel.time), "5:13")
        XCTAssertFalse(departuresModel.isArrival)
        XCTAssertFalse(departuresModel.usesCurrentDateAndTime)
        XCTAssertTrue(departuresModel.isSearchFormCollapsed)
        XCTAssertEqual(departuresModel.departures, [matchingDeparture])
        XCTAssertNil(departuresModel.errorMessage)
        XCTAssertTrue(independentWorkspace.departuresModel.isSearchFormCollapsed)
        let requests = await client.departureRequests
        XCTAssertEqual(requests.count, 2)
        XCTAssertTrue(requests.allSatisfy { $0 == search.request })

        transferStore.discard(transferID)
        XCTAssertNil(transferStore.search(for: transferID))
    }

    func testStationTimetableMinuteStartsAConnectionSearchFromItsMatchedRun() async throws {
        let client = MockIDOSClient()
        let stationTimetableModel = StationTimetablesViewModel(client: client)
        stationTimetableModel.date = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 31
        )))
        stationTimetableModel.selectTimetable(slug: "pid")
        stationTimetableModel.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        await client.configureDepartureResponses([
            "31.8.2026": [
                IDOSDeparture(
                    timetableIdentifier: "pid",
                    id: "pid:0-54986-31.08.2026 05:13:00",
                    stationName: "Strašnická",
                    time: "5:13",
                    lineName: "Bus 154",
                    destination: "Sídliště Libuš"
                ),
            ],
        ])

        await stationTimetableModel.search()
        let result = try XCTUnwrap(stationTimetableModel.result)
        let departure = try XCTUnwrap(StationTimetableDepartureReference(
            scheduleIndex: 0,
            schedule: result.schedules[0],
            hourIndex: 0,
            departureIndex: 0
        ))
        let resolvedSelection = await stationTimetableModel.connectionSearch(for: departure)
        let selection = try XCTUnwrap(resolvedSelection)

        XCTAssertEqual(selection.timetable.identifier, "pid")
        XCTAssertEqual(selection.from, "Strašnická")
        XCTAssertEqual(selection.to, "Sídliště Libuš")
        XCTAssertEqual(selection.serviceDate, TransitDate(year: 2026, month: 8, day: 31))
        XCTAssertEqual(selection.serviceTime, TransitTime(hour: 5, minute: 13))

        let sceneValue = MainWindowSceneValue(
            dataSourceID: .idos,
            initialConnectionSelection: selection
        )
        XCTAssertEqual(
            try JSONDecoder().decode(
                MainWindowSceneValue.self,
                from: JSONEncoder().encode(sceneValue)
            ),
            sceneValue
        )

        let independentWorkspace = AppDataSourceWorkspace(
            client: client,
            initialConnectionSelection: selection
        )
        XCTAssertEqual(independentWorkspace.selection, .connections)
        XCTAssertTrue(independentWorkspace.connectionsModel.startsWithInitialSelection)
        XCTAssertTrue(independentWorkspace.connectionsModel.isSearchFormCollapsed)

        await independentWorkspace.connectionsModel.loadInitialSelectionIfNeeded(visibility: .defaultValue)

        let request = await client.lastConnectionRequest
        XCTAssertEqual(request?.timetable.identifier, "pid")
        XCTAssertEqual(request?.from, "Strašnická")
        XCTAssertEqual(request?.to, "Sídliště Libuš")
        XCTAssertEqual(request?.serviceDate, selection.serviceDate)
        XCTAssertEqual(request?.serviceTime, selection.serviceTime)
        XCTAssertFalse(request?.isArrival ?? true)
        XCTAssertFalse(independentWorkspace.connectionsModel.startsWithInitialSelection)
        XCTAssertFalse(independentWorkspace.connectionsModel.usesCurrentDateAndTime)
        XCTAssertTrue(independentWorkspace.connectionsModel.hasCompletedSearch)
        XCTAssertNil(independentWorkspace.connectionsModel.errorMessage)
    }

    func testWholeWeekMinuteUsesTheProvidersConcreteOccurrence() async throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.date = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2026,
            month: 8,
            day: 31
        )))
        model.wholeWeek = true
        model.selectTimetable(slug: "pid")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        await client.configureDepartureResponses([
            "4.9.2026": [
                IDOSDeparture(
                    timetableIdentifier: "pid",
                    id: "pid:0-54986-04.09.2026 05:13:00",
                    time: "5:13",
                    lineName: "Bus 154",
                    destination: "Sídliště Libuš"
                ),
            ],
        ], wholeWeekDepartureDate: TransitDate(year: 2026, month: 9, day: 4))

        await model.search()
        let result = try XCTUnwrap(model.result)
        let departure = try XCTUnwrap(StationTimetableDepartureReference(
            scheduleIndex: 0,
            schedule: result.schedules[0],
            hourIndex: 0,
            departureIndex: 0
        ))
        let selection = await model.serviceSelection(for: departure)
        let requests = await client.departureRequests

        XCTAssertEqual(
            selection?.id,
            AppTransitValueIdentity(
                dataSourceID: .idos,
                timetableIdentifier: "pid",
                valueIdentifier: "pid:0-54986-04.09.2026 05:13:00"
            )
        )
        XCTAssertEqual(requests.map(\.serviceDate), [TransitDate(year: 2026, month: 9, day: 4)])
        XCTAssertNil(model.errorMessage)
    }

    func testUnavailableStationTimetableMinuteLeavesTheResultAndShowsGuidance() async throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.selectTimetable(slug: "pid")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        await client.configureDepartureResponses([:])

        await model.search()
        let result = try XCTUnwrap(model.result)
        let departure = try XCTUnwrap(StationTimetableDepartureReference(
            scheduleIndex: 0,
            schedule: result.schedules[0],
            hourIndex: 0,
            departureIndex: 0
        ))

        let selection = await model.serviceSelection(for: departure)

        XCTAssertNil(selection)
        XCTAssertEqual(
            model.errorMessage,
            AppLocalization.string(
                "%@ could not identify this station-timetable departure.",
                "IDOS"
            )
        )
        XCTAssertEqual(model.result, result)
        XCTAssertNil(model.resolvingDeparture)
    }

    func testStationTimetableResolutionUsesTheProviderWithoutInterpretingItsDisplayValue() async throws {
        let client = SymbolicStationTimetableSource()
        let model = StationTimetablesViewModel(client: client)
        model.date = serviceDate(2026, 8, 31)
        model.line = "Harbor loop"
        model.from = "Market"
        model.to = "Pier"
        await model.search()

        let result = try XCTUnwrap(model.result)
        let reference = try XCTUnwrap(StationTimetableDepartureReference(
            scheduleIndex: 0,
            schedule: result.schedules[0],
            hourIndex: 0,
            departureIndex: 0
        ))
        let resolvedSearch = await model.departureSearch(for: reference)
        let search = try XCTUnwrap(resolvedSearch)

        XCTAssertEqual(reference.value, "quarter past")
        XCTAssertEqual(search.page.departures.first?.id, "symbolic:quarter-past")
        XCTAssertEqual(search.request.serviceTime, TransitTime(hour: 8, minute: 15))
        XCTAssertNotEqual(
            try XCTUnwrap(client.serviceTimeZone).identifier,
            TimeZone.current.identifier
        )
        let departures = DeparturesViewModel(client: client)
        departures.present(search)
        XCTAssertEqual(
            TransitRequestFormatting.serviceDate(from: departures.date),
            TransitDate(year: 2026, month: 8, day: 31)
        )
        XCTAssertEqual(
            TransitRequestFormatting.serviceTime(from: departures.time),
            TransitTime(hour: 8, minute: 15)
        )
        XCTAssertNil(model.errorMessage)
    }

    func testTransitRequestFormattingKeepsGregorianValuesInTheDeviceTimeZone() throws {
        let timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let serviceDate = TransitDate(year: 2026, month: 8, day: 31)
        let serviceTime = TransitTime(hour: 8, minute: 15)
        let value = try XCTUnwrap(TransitRequestFormatting.displayDateAndTime(
            serviceDate: serviceDate,
            serviceTime: serviceTime,
            timeZone: timeZone
        ))
        var buddhistCalendar = Calendar(identifier: .buddhist)
        buddhistCalendar.timeZone = timeZone

        XCTAssertNotEqual(
            buddhistCalendar.component(.year, from: value),
            serviceDate.year
        )
        XCTAssertEqual(
            TransitRequestFormatting.serviceDate(from: value, timeZone: timeZone),
            serviceDate
        )
        XCTAssertEqual(
            TransitRequestFormatting.serviceTime(from: value, timeZone: timeZone),
            serviceTime
        )
    }

    func testStationTimetableMunicipalitySelectionClearsAndScopesTheRoute() async throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.selectTimetable(slug: "odis")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Tram 1",
            from: "Dubina",
            to: "Hlučínská"
        ))
        let municipality = try XCTUnwrap(
            model.municipalities.first { $0.name == "Frýdek-Místek" }
        )

        model.selectMunicipality(municipality)

        XCTAssertEqual(model.municipality, municipality)
        XCTAssertTrue(model.line.isEmpty)
        XCTAssertTrue(model.from.isEmpty)
        XCTAssertTrue(model.to.isEmpty)
        XCTAssertNil(model.result)

        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 301",
            from: "Řepiště,,U kříže",
            to: "Místek,Riviéra"
        ))
        await model.search()

        let request = await client.lastStationTimetableRequest
        XCTAssertEqual(request?.municipality, municipality)
        XCTAssertEqual(model.result?.municipality, municipality)
    }

    func testStationTimetableStopSelectionStartsAtThatStop() async {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.selectTimetable(slug: "pid")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        await model.search()

        await model.selectStop(at: 1)

        let request = await client.lastStationTimetableRequest
        XCTAssertEqual(model.from, "Na Hroudě")
        XCTAssertEqual(request?.from, "Na Hroudě")
        XCTAssertEqual(request?.to, "Sídliště Libuš")
        XCTAssertEqual(model.result?.selectedStop?.name, "Na Hroudě")
    }

    func testStationTimetableStopsBuildIndependentMainWindowQueries() async throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.date = serviceDate(2026, 9, 11)
        model.wholeWeek = true
        model.selectTimetable(slug: "pid")
        model.selectLineSuggestion(IDOSSuggestion(
            text: "Bus 154",
            from: "Strašnická",
            to: "Sídliště Libuš"
        ))
        await model.search()

        model.line = "Unsubmitted line"
        model.from = "Unsubmitted origin"
        model.to = "Unsubmitted destination"
        model.date = serviceDate(2030, 1, 2)
        model.wholeWeek = false

        let selectedStop = try XCTUnwrap(model.newWindowSelection(forStopAt: 0))
        let intermediateStop = try XCTUnwrap(model.newWindowSelection(forStopAt: 1))
        let terminalStop = try XCTUnwrap(model.newWindowSelection(forStopAt: 2))

        XCTAssertEqual(selectedStop.from, "Strašnická")
        XCTAssertEqual(selectedStop.to, "Sídliště Libuš")
        XCTAssertEqual(intermediateStop.from, "Na Hroudě")
        XCTAssertEqual(intermediateStop.to, "Sídliště Libuš")
        XCTAssertEqual(terminalStop.from, "Sídliště Libuš")
        XCTAssertEqual(terminalStop.to, "Strašnická")
        XCTAssertEqual(intermediateStop.line, "Bus 154")
        XCTAssertEqual(intermediateStop.serviceDate, TransitDate(year: 2026, month: 9, day: 11))
        XCTAssertTrue(intermediateStop.wholeWeek)
        XCTAssertEqual(
            try JSONDecoder().decode(
                StationTimetableSelection.self,
                from: JSONEncoder().encode(intermediateStop)
            ),
            intermediateStop
        )

        let workspace = AppDataSourceWorkspace(
            client: client,
            initialStationTimetableSelection: intermediateStop
        )
        XCTAssertEqual(workspace.selection, .stationTimetables)
        XCTAssertTrue(workspace.stationTimetablesModel.startsWithInitialSelection)

        await workspace.stationTimetablesModel.loadInitialSelectionIfNeeded()

        let request = await client.lastStationTimetableRequest
        XCTAssertFalse(workspace.stationTimetablesModel.startsWithInitialSelection)
        XCTAssertEqual(request?.line, "Bus 154")
        XCTAssertEqual(request?.from, "Na Hroudě")
        XCTAssertEqual(request?.to, "Sídliště Libuš")
        XCTAssertEqual(request?.serviceDate, TransitDate(year: 2026, month: 9, day: 11))
        XCTAssertEqual(request?.wholeWeek, true)
        XCTAssertEqual(workspace.stationTimetablesModel.result?.selectedStop?.name, "Na Hroudě")
    }

    func testRenderedStationTimetableStopsRegisterCommandClickTargets() async throws {
        let client = MockIDOSClient()
        let model = StationTimetablesViewModel(client: client)
        model.line = "Bus 154"
        model.from = "Strašnická"
        model.to = "Sídliště Libuš"
        await model.search()
        let result = try XCTUnwrap(model.result)
        let hostingView = NSHostingView(rootView: StationTimetablesView(
            model: model,
            client: client,
            showsItemDetails: false,
            showsStopNoteText: false
        ))
        hostingView.frame = NSRect(x: 0, y: 0, width: 1_000, height: 900)
        let window = NSWindow(
            contentRect: hostingView.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }

        hostingView.layoutSubtreeIfNeeded()

        let commandClickTargets = hostingView.allDescendantViews
            .compactMap { $0 as? ModifierClickCaptureView }
            .filter { $0.requiredModifierFlags.contains(.command) }
        XCTAssertEqual(commandClickTargets.count, result.stops.count)
        XCTAssertTrue(commandClickTargets.allSatisfy { $0.bounds.width > 0 && $0.bounds.height > 0 })
    }

    func testLocalizedErrorPresentationPreservesNetworkDetail() {
        let message = AppErrorPresentation.message(
            for: IDOSError.networkUnavailable("The connection was reset.")
        )

        XCTAssertTrue(message.contains(AppLocalization.string("The connection was reset.")))
        XCTAssertTrue(AppLocalization.string("Connection %lld", 3).contains("3"))
    }

    func testConnectionEmailLoadsIDOSDraftAndSendsNormalizedRecipients() async {
        let client = MockIDOSClient()
        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        let model = ConnectionEmailViewModel(
            connection: connection(id: "connection-email"),
            timetable: timetable,
            client: client
        )

        await model.load()

        let expectedAttribution = AppLocalization.string(
            "using the Kaštan app %@",
            ConnectionEmailMessage.projectWebsite.absoluteString
        )
        let expectedMessage = "Prepared by IDOS at https://idos.cz \(expectedAttribution)"
        XCTAssertEqual(model.message, expectedMessage)
        XCTAssertEqual(model.draft?.attachmentFileNames, ["connection.pdf", "connection.ics"])
        XCTAssertFalse(model.canSend)
        model.recipient = " alice@example.com; bob@example.org "
        XCTAssertTrue(model.canSend)

        await model.send()

        let recipient = await client.lastEmailRecipient
        let message = await client.lastEmailMessage
        let sentTimetable = await client.lastEmailTimetable
        let language = await client.lastEmailLanguage
        XCTAssertEqual(recipient, "alice@example.com, bob@example.org")
        XCTAssertEqual(message, expectedMessage)
        XCTAssertEqual(sentTimetable, timetable)
        XCTAssertEqual(language, AppLanguagePreference.idosLanguage)
        XCTAssertEqual(model.sentRecipient, recipient)
        XCTAssertFalse(model.canSend)
    }

    func testOptionEmailPreparesMailDraftWithGeneratedAttachmentsWithoutSending() async throws {
        let client = MockIDOSClient()
        let composer = RecordingConnectionEmailMailComposer()
        let timetable = IDOSTimetable(slug: "vlaky", displayName: "Trains")
        let model = ConnectionsViewModel(
            client: client,
            emailMailComposer: composer
        )
        model.timetable = timetable
        let connection = connection(
            id: "connection-mail-draft",
            timetableIdentifier: timetable.identifier
        )

        await model.composeEmailInMail(for: connection)

        let draft = try XCTUnwrap(composer.draft)
        XCTAssertEqual(draft.subject, "Connection detail")
        XCTAssertEqual(
            draft.message,
            ConnectionEmailMessage.localizedCreditingKastan(
                in: "Prepared by IDOS at https://idos.cz"
            )
        )
        XCTAssertTrue(draft.htmlMessage.hasPrefix("<!doctype html>"))
        XCTAssertTrue(draft.htmlMessage.contains("Prepared by IDOS at https://idos.cz"))
        XCTAssertTrue(draft.htmlMessage.contains("<table class=\"route-summary\">"))
        XCTAssertTrue(draft.htmlMessage.contains("connection-mail-draft") == false)
        XCTAssertTrue(draft.htmlMessage.contains("Praha hl.n."))
        XCTAssertTrue(draft.htmlMessage.contains("Brno hl.n."))
        let richMessage = try draft.attributedMessage()
        XCTAssertTrue(richMessage.string.contains("Prepared by IDOS at https://idos.cz"))
        XCTAssertTrue(richMessage.string.contains(AppLocalization.string("Connections")))
        XCTAssertTrue(richMessage.string.contains("Praha hl.n."))
        XCTAssertTrue(richMessage.string.contains("Brno hl.n."))
        var fontFamilies: Set<String> = []
        var fontSizes: Set<CGFloat> = []
        richMessage.enumerateAttribute(
            .font,
            in: NSRange(location: 0, length: richMessage.length)
        ) { value, _, _ in
            guard let font = value as? NSFont else { return }
            fontFamilies.insert(font.familyName ?? font.fontName)
            fontSizes.insert(font.pointSize)
        }
        let systemFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        XCTAssertEqual(fontFamilies, Set([systemFont.familyName ?? systemFont.fontName]))
        XCTAssertGreaterThan(fontSizes.count, 1, "Mail typography should retain its visual hierarchy")
        XCTAssertEqual(draft.attachments.map(\.fileName), ["connection.pdf", "connection.ics"])
        XCTAssertEqual(
            String(data: draft.attachments[0].data, encoding: .utf8),
            "%PDF-1.4\nKaštan"
        )
        XCTAssertEqual(
            String(data: draft.attachments[1].data, encoding: .utf8),
            "BEGIN:VCALENDAR\nEND:VCALENDAR"
        )
        let emailTimetable = await client.lastEmailTimetable
        let emailLanguage = await client.lastEmailLanguage
        let pdfLanguage = await client.lastPDFLanguage
        let calendarLanguage = await client.lastConnectionCalendarLanguage
        let recipient = await client.lastEmailRecipient
        XCTAssertEqual(emailTimetable, timetable)
        XCTAssertEqual(emailLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertEqual(pdfLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertEqual(calendarLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertNil(recipient)
        XCTAssertNil(model.processingEmailConnectionID)
        XCTAssertNil(model.errorMessage)
    }

    func testConnectionEmailRejectsInvalidAddressesAndOversizedInput() async {
        let model = ConnectionEmailViewModel(
            connection: connection(id: "connection-email-validation"),
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            client: MockIDOSClient()
        )
        await model.load()

        model.recipient = "not-an-email"
        XCTAssertTrue(model.recipientHasInvalidAddress)
        XCTAssertFalse(model.canSend)

        model.recipient = String(repeating: "a", count: ConnectionEmailViewModel.maximumRecipientLength + 1)
        XCTAssertTrue(model.recipientIsTooLong)
        XCTAssertFalse(model.canSend)

        model.recipient = "passenger@example.com"
        model.message = String(repeating: "x", count: ConnectionEmailViewModel.maximumMessageLength + 1)
        XCTAssertTrue(model.messageIsTooLong)
        XCTAssertFalse(model.canSend)

        model.message = String(repeating: "😀", count: ConnectionEmailViewModel.maximumMessageLength / 2 + 1)
        XCTAssertTrue(model.messageIsTooLong)
        XCTAssertFalse(model.canSend)
    }

    func testConnectionEmailAttachmentsOpenGeneratedPDFAndCalendarWithoutSending() async {
        let client = MockIDOSClient()
        let opener = RecordingConnectionEmailAttachmentOpener()
        let saver = RecordingConnectionEmailAttachmentSaver()
        let model = ConnectionEmailViewModel(
            connection: connection(id: "connection-email-attachments"),
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            client: client,
            attachmentOpener: opener,
            attachmentSaver: saver
        )
        await model.load()

        await model.performAttachmentAction(named: "connection.pdf", action: .open)
        await model.performAttachmentAction(named: "connection.ics", action: .open)

        XCTAssertEqual(opener.attachments.map(\.fileName), ["connection.pdf", "connection.ics"])
        XCTAssertTrue(saver.attachments.isEmpty)
        XCTAssertEqual(String(data: opener.attachments[0].data, encoding: .utf8), "%PDF-1.4\nKaštan")
        XCTAssertEqual(
            String(data: opener.attachments[1].data, encoding: .utf8),
            "BEGIN:VCALENDAR\nEND:VCALENDAR"
        )
        let pdfLanguage = await client.lastPDFLanguage
        let calendarLanguage = await client.lastConnectionCalendarLanguage
        let recipient = await client.lastEmailRecipient
        XCTAssertEqual(pdfLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertEqual(calendarLanguage, AppLanguagePreference.idosLanguage)
        XCTAssertNil(recipient)
        XCTAssertNil(model.processingAttachmentFileName)
        XCTAssertNil(model.errorMessage)
    }

    func testOptionChangesConnectionEmailAttachmentOpeningToDownload() throws {
        XCTAssertEqual(ConnectionEmailAttachmentAction.preferred(for: []), .open)
        XCTAssertEqual(ConnectionEmailAttachmentAction.preferred(for: [.command]), .open)
        XCTAssertEqual(ConnectionEmailAttachmentAction.preferred(for: [.option]), .download)
        XCTAssertEqual(
            ConnectionEmailAttachmentAction.preferred(for: [.option, .shift]),
            .download
        )
        XCTAssertEqual(ConnectionEmailAttachmentAction.open.systemImage, "arrow.up.right")
        XCTAssertEqual(ConnectionEmailAttachmentAction.download.systemImage, "arrow.down.to.line")

        let czech = try XCTUnwrap(localizationBundle(languageCode: "cs"))
        XCTAssertEqual(
            czech.localizedString(forKey: "Download attachment %@", value: nil, table: nil),
            "Stáhnout přílohu %@"
        )
    }

    func testConnectionEmailAttachmentsDownloadToSelectedDestinationWithoutOpeningOrSending() async {
        let client = MockIDOSClient()
        let opener = RecordingConnectionEmailAttachmentOpener()
        let saver = RecordingConnectionEmailAttachmentSaver()
        let model = ConnectionEmailViewModel(
            connection: connection(id: "connection-email-downloads"),
            timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
            client: client,
            attachmentOpener: opener,
            attachmentSaver: saver
        )
        await model.load()

        await model.performAttachmentAction(named: "connection.pdf", action: .download)
        await model.performAttachmentAction(named: "connection.ics", action: .download)

        XCTAssertTrue(opener.attachments.isEmpty)
        XCTAssertEqual(saver.attachments.map(\.fileName), ["connection.pdf", "connection.ics"])
        XCTAssertEqual(String(data: saver.attachments[0].data, encoding: .utf8), "%PDF-1.4\nKaštan")
        XCTAssertEqual(
            String(data: saver.attachments[1].data, encoding: .utf8),
            "BEGIN:VCALENDAR\nEND:VCALENDAR"
        )
        let recipient = await client.lastEmailRecipient
        XCTAssertNil(recipient)
        XCTAssertNil(model.processingAttachmentFileName)
        XCTAssertNil(model.errorMessage)
    }

    func testConnectionEmailAttachmentFileNameCannotEscapeItsTemporaryDirectory() {
        XCTAssertEqual(
            ConnectionEmailAttachmentFileName.safeValue("../private/Connection: Prague – Brno.pdf"),
            "Connection- Prague – Brno.pdf"
        )
        XCTAssertEqual(ConnectionEmailAttachmentFileName.safeValue(".."), "attachment")
    }
}

private func connection(
    id: String,
    duration: String = "2 h 30 min",
    timetableIdentifier: String = IDOSTimetable.defaultTimetable.identifier
) -> IDOSConnection {
    IDOSConnection(
        timetableIdentifier: timetableIdentifier,
        id: id,
        departureTime: "12:00",
        departureStation: "Praha hl.n.",
        arrivalTime: "14:30",
        arrivalStation: "Brno hl.n.",
        duration: duration,
        legs: []
    )
}

/// Sends a native one-click sequence to the rendered summary button.
@MainActor
private func connectionCardOpenCount(
    atHeightFraction fraction: CGFloat,
    modifierFlags: NSEvent.ModifierFlags = [],
    showsConnectionBadges: Bool
) throws -> Int {
    var openCount = 0
    let card = ConnectionCard(
        number: 1,
        connection: connection(id: "connection-summary-click"),
        timetable: IDOSTimetable(slug: "vlaky", displayName: "Trains"),
        client: MockIDOSClient(),
        isShortest: false,
        showsConnectionBadges: showsConnectionBadges,
        showsItemDetails: false,
        showsServiceInformationText: false,
        showsStopNoteText: false,
        isPerformingAction: false,
        timeFrameCoordinateSpace: nil,
        openConnection: { openCount += 1 },
        openService: { _ in },
        performEmailAction: { _ in },
        performCalendarAction: { _ in },
        performPDFAction: { _ in },
        fallbackServiceDate: nil,
        openStationTimetable: nil,
        openDepartures: nil
    )
    let hostingView = NSHostingView(
        rootView: card.frame(width: 700, height: 140, alignment: .topLeading)
    )
    hostingView.frame = NSRect(x: 0, y: 0, width: 700, height: 140)
    let window = NSWindow(
        contentRect: hostingView.frame,
        styleMask: .borderless,
        backing: .buffered,
        defer: false
    )
    window.contentView = hostingView
    window.makeKeyAndOrderFront(nil)
    hostingView.layoutSubtreeIfNeeded()
    defer { window.orderOut(nil) }

    let previewTarget = try XCTUnwrap(hostingView.allDescendantViews.first {
        $0 is ForceClickPreviewAttachmentView
    })
    let location = previewTarget.convert(
        NSPoint(x: previewTarget.bounds.midX, y: previewTarget.bounds.height * fraction),
        to: nil
    )
    let clickTypes: [NSEvent.EventType] = [.leftMouseDown, .leftMouseUp]
    for eventType in clickTypes {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: eventType,
            location: location,
            modifierFlags: modifierFlags,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: eventType == .leftMouseDown ? 1 : 0
        ))
        window.sendEvent(event)
    }

    return openCount
}

private func departure(
    id: String,
    timetableIdentifier: String = IDOSTimetable.defaultTimetable.identifier
) -> IDOSDeparture {
    IDOSDeparture(
        timetableIdentifier: timetableIdentifier,
        id: id,
        time: "16:00",
        lineName: "S2",
        destination: "Opava"
    )
}

@MainActor
private func forceClickPreviewAttachmentCount(in view: NSView) -> Int {
    (view is ForceClickPreviewAttachmentView ? 1 : 0) +
        view.subviews.reduce(0) { $0 + forceClickPreviewAttachmentCount(in: $1) }
}

@MainActor
private struct PresentedServicePreviewTestHost: View {
    let selection: ServiceSelection
    let client: any IDOSClienting
    @State private var isPreviewPresented = false

    var body: some View {
        Text("Preview anchor")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .forceClickPreview(
                size: ResultPreviewLayout.serviceSize,
                isPresented: $isPreviewPresented
            ) {
                ServiceDetailView(
                    selection: selection,
                    client: client,
                    showsItemDetails: false,
                    showsStopNoteText: false,
                    presentation: .preview
                )
            }
            .onAppear {
                isPreviewPresented = true
            }
    }
}

@MainActor
private final class ServiceDetailWindowSelectionTestModel: ObservableObject {
    @Published var selection: ServiceSelection

    init(selection: ServiceSelection) {
        self.selection = selection
    }
}

@MainActor
private struct ServiceDetailWindowSelectionTestHost: View {
    @ObservedObject var selectionModel: ServiceDetailWindowSelectionTestModel
    let client: any IDOSClienting

    var body: some View {
        ServiceDetailWindowContent(
            selection: selectionModel.selection,
            client: client,
            showsItemDetails: false,
            showsStopNoteText: false
        )
    }
}

@MainActor
private func waitForServiceDetailRequests(
    _ count: Int,
    from client: MockIDOSClient
) async -> Bool {
    for _ in 0..<100 {
        if (await client.serviceDetailRequestIDs).count >= count {
            return true
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@MainActor
private func waitForServicePreviewScrollView(
    in sourceWindow: NSWindow
) async -> NSScrollView? {
    for _ in 0..<100 {
        let previewContentViews = (sourceWindow.childWindows ?? [])
            .compactMap(\.contentView)
        let scrollViews = previewContentViews
            .flatMap { [$0] + $0.allDescendantViews }
            .compactMap { $0 as? NSScrollView }
            .filter { $0.frame.width >= ResultPreviewLayout.serviceSize.width - 20 }
            .filter { scrollView in
                (scrollView.documentView?.frame.height ?? 0) > scrollView.documentVisibleRect.height
            }
        if let scrollView = scrollViews.first {
            return scrollView
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return nil
}

@MainActor
private func waitForServicePreviewInitialScroll(in scrollView: NSScrollView) async -> Bool {
    for _ in 0..<100 {
        if scrollView.documentVisibleRect.minY > 100 {
            return true
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@MainActor
private func stableDocumentHeight(in scrollView: NSScrollView) async -> CGFloat? {
    var previousHeight: CGFloat?
    var stableSamples = 0
    for _ in 0..<100 {
        guard let height = scrollView.documentView?.frame.height else { return nil }
        if let previousHeight, abs(previousHeight - height) <= 0.5 {
            stableSamples += 1
            if stableSamples >= 4 {
                return height
            }
        } else {
            stableSamples = 0
        }
        previousHeight = height
        try? await Task.sleep(for: .milliseconds(10))
    }
    return previousHeight
}

private func localizationBundle(languageCode: String) -> Bundle? {
    guard let url = Bundle.main.url(forResource: languageCode, withExtension: "lproj") else {
        return nil
    }
    return Bundle(url: url)
}

/// Finds visibly rendered pixels inside one horizontal slice of an offscreen SwiftUI view.
private func inkBounds(
    in bitmap: NSBitmapImageRep,
    xRange: Range<Int>,
    maximumBrightness: CGFloat
) -> CGRect? {
    var minimumX = bitmap.pixelsWide
    var minimumY = bitmap.pixelsHigh
    var maximumX = -1
    var maximumY = -1
    let lowerX = max(xRange.lowerBound, 0)
    let upperX = min(xRange.upperBound, bitmap.pixelsWide)

    for y in 0..<bitmap.pixelsHigh {
        for x in lowerX..<upperX {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                continue
            }
            let brightness = (color.redComponent + color.greenComponent + color.blueComponent) / 3
            guard color.alphaComponent > 0.1, brightness <= maximumBrightness else {
                continue
            }
            minimumX = min(minimumX, x)
            minimumY = min(minimumY, y)
            maximumX = max(maximumX, x)
            maximumY = max(maximumY, y)
        }
    }

    guard maximumX >= minimumX, maximumY >= minimumY else { return nil }
    return CGRect(
        x: minimumX,
        y: minimumY,
        width: maximumX - minimumX + 1,
        height: maximumY - minimumY + 1
    )
}

@MainActor
private final class RecordingCalendarImporter: CalendarImporting {
    private(set) var calendarText: String?

    func open(calendarText: String) throws {
        self.calendarText = calendarText
    }
}

@MainActor
private final class RecordingCalendarSaver: CalendarSaving {
    private(set) var calendarText: String?
    private(set) var suggestedFileName: String?

    func save(calendarText: String, suggestedFileName: String) throws {
        self.calendarText = calendarText
        self.suggestedFileName = suggestedFileName
    }
}

@MainActor
private final class RecordingPDFPrinter: PDFPrinting {
    private(set) var pdfData: Data?
    private(set) var suggestedFileName: String?

    func print(pdfData: Data, suggestedFileName: String) throws {
        self.pdfData = pdfData
        self.suggestedFileName = suggestedFileName
    }
}

@MainActor
private final class RecordingPDFExporter: PDFExporting {
    private(set) var pdfData: Data?
    private(set) var suggestedFileName: String?

    func save(pdfData: Data, suggestedFileName: String) async throws {
        self.pdfData = pdfData
        self.suggestedFileName = suggestedFileName
    }
}

@MainActor
private final class RecordingConnectionEmailMailComposer: ConnectionEmailMailComposing {
    private(set) var draft: ConnectionEmailMailDraft?

    func compose(_ draft: ConnectionEmailMailDraft) throws {
        self.draft = draft
    }
}

@MainActor
private final class RecordingConnectionEmailAttachmentOpener: ConnectionEmailAttachmentOpening {
    struct Attachment {
        let data: Data
        let fileName: String
    }

    private(set) var attachments: [Attachment] = []

    func open(data: Data, fileName: String) throws {
        attachments.append(Attachment(data: data, fileName: fileName))
    }
}

@MainActor
private final class RecordingConnectionEmailAttachmentSaver: ConnectionEmailAttachmentSaving {
    struct Attachment {
        let data: Data
        let fileName: String
    }

    private(set) var attachments: [Attachment] = []

    func save(data: Data, fileName: String) throws {
        attachments.append(Attachment(data: data, fileName: fileName))
    }
}

@MainActor
private final class StubCurrentLocationProvider: CurrentLocationProviding {
    let result: Result<CurrentLocationCoordinate, CurrentLocationError>
    private(set) var requestCount = 0

    init(result: Result<CurrentLocationCoordinate, CurrentLocationError>) {
        self.result = result
    }

    func currentLocation() async throws -> CurrentLocationCoordinate {
        requestCount += 1
        return try result.get()
    }

    func cancelCurrentLocation() {}
}

@MainActor
private final class PendingCurrentLocationProvider: CurrentLocationProviding {
    let onStart: () -> Void
    private var continuation: CheckedContinuation<CurrentLocationCoordinate, Error>?
    private(set) var cancellationCount = 0

    init(onStart: @escaping () -> Void) {
        self.onStart = onStart
    }

    func currentLocation() async throws -> CurrentLocationCoordinate {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            onStart()
        }
    }

    func cancelCurrentLocation() {
        cancellationCount += 1
    }

    func finish(_ coordinate: CurrentLocationCoordinate) {
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(returning: coordinate)
    }
}

/// Supplies compact provider registries for per-window source-selection and capability tests.
private struct AppSourceSelectionTestSource: TransitDataSource {
    let descriptor: TransitDataSourceDescriptor
    let timetables: [TransitTimetable]
    let defaultTimetable: TransitTimetable
    let connectionRequestRecorder: AppConnectionRequestRecorder?

    init(
        id: TransitDataSourceID,
        name: String,
        timetableIdentifier: String,
        capabilities: Set<TransitDataSourceCapability>,
        connectionOptions: Set<TransitConnectionOption> = [],
        connectionRequestRecorder: AppConnectionRequestRecorder? = nil
    ) {
        descriptor = TransitDataSourceDescriptor(
            id: id,
            displayName: name,
            capabilities: capabilities,
            connectionOptions: connectionOptions
        )
        let timetable = TransitTimetable(
            dataSourceID: id,
            identifier: timetableIdentifier,
            displayName: "\(name) timetable"
        )
        timetables = [timetable]
        defaultTimetable = timetable
        self.connectionRequestRecorder = connectionRequestRecorder
    }

    func findConnections(request: TransitConnectionRequest) async throws -> [TransitConnection] {
        await connectionRequestRecorder?.record(request)
        return []
    }
}

/// Captures provider-neutral requests so capability tests can distinguish supported controls from active values.
private actor AppConnectionRequestRecorder {
    private var requests: [TransitConnectionRequest] = []

    var lastRequest: TransitConnectionRequest? {
        requests.last
    }

    func record(_ request: TransitConnectionRequest) {
        requests.append(request)
    }
}

/// Exercises app routing with a provider whose timetable values are not IDOS-formatted minutes.
private struct SymbolicStationTimetableSource: TransitDataSource {
    static let sourceID: TransitDataSourceID = "symbolic"
    static let timetable = TransitTimetable(
        dataSourceID: sourceID,
        identifier: "harbor",
        displayName: "Harbor Transit"
    )

    let descriptor = TransitDataSourceDescriptor(
        id: sourceID,
        displayName: "Symbolic Transit",
        capabilities: [
            .timetables,
            .stationTimetables,
            .departures,
            .stationTimetableDepartureResolution,
        ]
    )

    private static let providerTimeZone: TimeZone = {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        if tokyo.identifier != TimeZone.current.identifier {
            return tokyo
        }
        return TimeZone(identifier: "America/Los_Angeles")!
    }()

    var defaultTimetable: TransitTimetable { Self.timetable }
    var serviceTimeZone: TimeZone? { Self.providerTimeZone }

    func findStationTimetable(
        request: TransitStationTimetableRequest,
        language: TransitLanguage
    ) async throws -> TransitStationTimetable {
        TransitStationTimetable(
            timetable: Self.timetable,
            lineName: request.line,
            fromStop: request.from,
            toStop: request.to,
            stops: [TransitStationTimetableStop(name: request.from, isSelected: true)],
            schedules: [TransitStationTimetableSchedule(
                label: "market days",
                hours: [TransitStationTimetableHour(
                    hour: "morning",
                    departures: ["quarter past"]
                )]
            )]
        )
    }

    func resolveStationTimetableDeparture(
        request: TransitStationTimetableDepartureResolutionRequest,
        language: TransitLanguage
    ) async throws -> TransitStationTimetableDepartureResolution? {
        let value = request.stationTimetable.schedules[request.scheduleIndex]
            .hours[request.hourIndex].departures[request.departureIndex]
        guard value == "quarter past" else { return nil }
        let serviceTime = TransitTime(hour: 8, minute: 15)
        let departure = TransitDeparture(
            dataSourceID: Self.sourceID,
            timetableIdentifier: Self.timetable.identifier,
            id: "symbolic:quarter-past",
            time: value,
            lineName: "Harbor loop",
            destination: "Pier"
        )
        let departureRequest = TransitDeparturesRequest(
            timetable: Self.timetable,
            station: "Market",
            serviceDate: request.serviceDate,
            serviceTime: serviceTime
        )
        return TransitStationTimetableDepartureResolution(
            departure: departure,
            request: departureRequest,
            page: TransitDeparturePage(
                departures: [departure],
                dataSourceID: Self.sourceID
            ),
            serviceDate: request.serviceDate,
            serviceTime: serviceTime
        )
    }
}

private actor MockIDOSClient: IDOSClienting {
    nonisolated let descriptor = TransitDataSourceDescriptor.idos
    var lastConnectionRequest: IDOSConnectionRequest?
    var lastDeparturesRequest: IDOSDeparturesRequest?
    var departureRequests: [IDOSDeparturesRequest] = []
    var lastSuggestionQuery: SuggestionQuery?
    var lastConnectionSearchLanguage: IDOSLanguage?
    var lastDepartureSearchLanguage: IDOSLanguage?
    var lastPDFLanguage: IDOSLanguage?
    var lastConnectionCalendarLanguage: IDOSLanguage?
    var lastCalendarServiceID: String?
    var lastServiceCalendarLanguage: IDOSLanguage?
    var lastServiceDateLimitsLanguage: IDOSLanguage?
    var lastPDFServiceID: String?
    var lastServicePDFLanguage: IDOSLanguage?
    var lastStationTimetableRequest: IDOSStationTimetableRequest?
    var lastStationTimetableLanguage: IDOSLanguage?
    var lastStationTimetableLineMunicipality: IDOSStationTimetableMunicipality?
    var lastStationTimetableStopMunicipality: IDOSStationTimetableMunicipality?
    var lastEmailRecipient: String?
    var lastEmailMessage: String?
    var lastEmailTimetable: IDOSTimetable?
    var lastEmailLanguage: IDOSLanguage?
    var connectionPageDirections: [IDOSPageDirection] = []
    var departurePageDirections: [IDOSPageDirection] = []
    var connectionSearchCount = 0
    var suggestionRequestCount = 0
    var serviceDetailRequestCount = 0
    var serviceDetailRequestIDs: [String] = []
    var serviceDetailRequestTimetables: [IDOSTimetable] = []
    private var serviceShareURL: String?
    private var configuredServiceDetail: IDOSServiceDetail?
    private var connectionPages: [IDOSPageDirection: [IDOSConnection]] = [:]
    private var departurePages: [IDOSPageDirection: [IDOSDeparture]] = [:]
    private var connectionPagingSessionExpired = false
    private var configuredSuggestions: [IDOSSuggestion]?
    private var departureResponsesByDate: [String: [IDOSDeparture]]?
    private var wholeWeekDepartureDate: TransitDate?
    private var connectionCalendarFailureDetail: String?
    private var serviceDetailFailureDetail: String?

    func configureSuggestions(_ suggestions: [IDOSSuggestion]) {
        configuredSuggestions = suggestions
    }

    func configureDepartureResponses(
        _ responses: [String: [IDOSDeparture]],
        wholeWeekDepartureDate: TransitDate? = nil
    ) {
        departureResponsesByDate = responses
        self.wholeWeekDepartureDate = wholeWeekDepartureDate
    }

    func configureConnectionPages(
        earlier: [IDOSConnection],
        later: [IDOSConnection]
    ) {
        connectionPages = [.earlier: earlier, .later: later]
    }

    func configureDeparturePages(
        earlier: [IDOSDeparture],
        later: [IDOSDeparture]
    ) {
        departurePages = [.earlier: earlier, .later: later]
    }

    func expireConnectionPagingSession() {
        connectionPagingSessionExpired = true
    }

    func configureServiceShareURL(_ value: String?) {
        serviceShareURL = value
    }

    func configureServiceDetail(_ service: IDOSServiceDetail) {
        configuredServiceDetail = service
    }

    func configureConnectionCalendarFailure(detail: String) {
        connectionCalendarFailureDetail = detail
    }

    func configureServiceDetailFailure(detail: String) {
        serviceDetailFailureDetail = detail
    }

    func suggest(prefix: String, limit: Int, timetable: IDOSTimetable) async throws -> [IDOSSuggestion] {
        suggestionRequestCount += 1
        lastSuggestionQuery = SuggestionQuery(
            prefix: prefix,
            timetableSlug: timetable.slug,
            limit: limit
        )
        return configuredSuggestions ?? [IDOSSuggestion(text: "Praha hl.n.")]
    }

    func searchStations(prefix: String, limit: Int, timetable: IDOSTimetable) async throws -> [IDOSSuggestion] {
        configuredSuggestions ?? [IDOSSuggestion(text: "Ostrava-Svinov")]
    }

    func searchStationTimetableLines(
        prefix: String,
        limit: Int,
        timetable: IDOSTimetable
    ) async throws -> [IDOSSuggestion] {
        [IDOSSuggestion(text: "Bus 154", from: "Strašnická", to: "Sídliště Libuš")]
    }

    func searchStationTimetableLines(
        prefix: String,
        limit: Int,
        timetable: IDOSTimetable,
        municipality: IDOSStationTimetableMunicipality?
    ) async throws -> [IDOSSuggestion] {
        lastStationTimetableLineMunicipality = municipality
        return [IDOSSuggestion(text: "Bus 301", from: "Řepiště,,U kříže", to: "Místek,Riviéra")]
    }

    func searchStationTimetableStops(
        prefix: String,
        line: String,
        limit: Int,
        timetable: IDOSTimetable
    ) async throws -> [IDOSSuggestion] {
        [IDOSSuggestion(text: "Strašnická")]
    }

    func searchStationTimetableStops(
        prefix: String,
        line: String,
        limit: Int,
        timetable: IDOSTimetable,
        municipality: IDOSStationTimetableMunicipality?
    ) async throws -> [IDOSSuggestion] {
        lastStationTimetableStopMunicipality = municipality
        return [IDOSSuggestion(text: "Řepiště,,U kříže")]
    }

    func findStationTimetable(
        request: IDOSStationTimetableRequest,
        language: IDOSLanguage
    ) async throws -> IDOSStationTimetable {
        lastStationTimetableRequest = request
        lastStationTimetableLanguage = language
        return IDOSStationTimetable(
            timetable: request.timetable,
            municipality: request.municipality,
            lineName: request.line,
            transportMode: .bus,
            fromStop: request.from,
            toStop: request.to,
            stops: [
                IDOSStationTimetableStop(name: request.from, minuteOffset: 0, platform: "1", isSelected: true),
                IDOSStationTimetableStop(name: "Na Hroudě", minuteOffset: 1, platform: "2"),
                IDOSStationTimetableStop(name: request.to, minuteOffset: 42, platform: "4"),
            ],
            schedules: [
                IDOSStationTimetableSchedule(
                    label: "Friday",
                    hours: [IDOSStationTimetableHour(hour: "5", departures: ["13", "35A"])]
                )
            ],
            explanations: ["A: runs only to stop Háje"],
            notes: ["valid from 1.7.2026"]
        )
    }

    func resolveStationTimetableDeparture(
        request: TransitStationTimetableDepartureResolutionRequest,
        language: TransitLanguage
    ) async throws -> TransitStationTimetableDepartureResolution? {
        // The fixture resolves the first displayed minute of Bus 154 through the provider contract.
        guard request.scheduleIndex == 0, request.hourIndex == 0, request.departureIndex == 0,
              let selectedStop = request.stationTimetable.selectedStop
        else {
            return nil
        }
        let serviceDate = request.wholeWeek ? wholeWeekDepartureDate ?? request.serviceDate : request.serviceDate
        let serviceTime = TransitTime(hour: 5, minute: 13)
        let departureRequest = TransitDeparturesRequest(
            timetable: request.stationTimetable.timetable,
            station: selectedStop.name,
            serviceDate: serviceDate,
            serviceTime: serviceTime,
            isArrival: false
        )
        let page = try await findDeparturesPage(request: departureRequest, language: language)
        guard let departure = page.departures.first else {
            return nil
        }
        return TransitStationTimetableDepartureResolution(
            departure: departure,
            request: departureRequest,
            page: page,
            serviceDate: serviceDate,
            serviceTime: serviceTime
        )
    }

    func timetableValidity(
        for timetable: IDOSTimetable,
        language: IDOSLanguage
    ) async throws -> IDOSTimetableValidity {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Prague")!
        return IDOSTimetableValidity(
            validFrom: calendar.date(from: DateComponents(year: 2025, month: 12, day: 14))!,
            validThrough: calendar.date(from: DateComponents(year: 2026, month: 12, day: 12))!
        )
    }

    func serviceDateLimits(
        for service: IDOSServiceDetail,
        language: IDOSLanguage
    ) async throws -> IDOSServiceDateLimits {
        lastServiceDateLimitsLanguage = language
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Prague")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 8, day: 27))!
        return IDOSServiceDateLimits(
            referenceDate: date,
            days: [.init(date: date, status: .runs)]
        )
    }

    func findConnections(request: IDOSConnectionRequest) async throws -> [IDOSConnection] {
        connectionSearchCount += 1
        connectionPagingSessionExpired = false
        lastConnectionRequest = request
        return [
            IDOSConnection(
                dataSourceID: request.timetable.dataSourceID,
                timetableIdentifier: request.timetable.identifier,
                id: "connection-1",
                departureTime: "12:00",
                departureStation: "Praha hl.n.",
                arrivalTime: "14:30",
                arrivalStation: "Brno hl.n.",
                duration: "2 h 30 min",
                legs: []
            ),
        ]
    }

    func findConnectionsPage(request: IDOSConnectionRequest) async throws -> IDOSConnectionPage {
        IDOSConnectionPage(
            connections: try await findConnections(request: request),
            canLoadEarlier: connectionPages[.earlier] != nil,
            canLoadLater: connectionPages[.later] != nil
        )
    }

    func findConnectionsPage(
        request: IDOSConnectionRequest,
        language: IDOSLanguage
    ) async throws -> IDOSConnectionPage {
        lastConnectionSearchLanguage = language
        return try await findConnectionsPage(request: request)
    }

    func findConnectionsPage(
        from page: IDOSConnectionPage,
        direction: IDOSPageDirection
    ) async throws -> IDOSConnectionPage {
        connectionPageDirections.append(direction)
        if connectionPagingSessionExpired {
            throw IDOSError.invalidResponse
        }
        return IDOSConnectionPage(
            connections: connectionPages[direction] ?? [],
            canLoadEarlier: connectionPages[.earlier] != nil,
            canLoadLater: connectionPages[.later] != nil
        )
    }

    func connectionCalendar(for connection: IDOSConnection, timetable: IDOSTimetable) async throws -> String {
        if let connectionCalendarFailureDetail {
            throw IDOSError.networkUnavailable(connectionCalendarFailureDetail)
        }
        return "BEGIN:VCALENDAR\nEND:VCALENDAR"
    }

    func connectionEmailDraft(
        for connection: IDOSConnection,
        timetable: IDOSTimetable,
        language: IDOSLanguage
    ) async throws -> IDOSConnectionEmailDraft {
        lastEmailTimetable = timetable
        lastEmailLanguage = language
        return IDOSConnectionEmailDraft(
            message: "Prepared by IDOS at https://idos.cz",
            description: "Connection detail",
            attachmentFileNames: ["connection.pdf", "connection.ics"]
        )
    }

    func sendConnectionByEmail(
        _ connection: IDOSConnection,
        to recipient: String,
        message: String,
        timetable: IDOSTimetable,
        language: IDOSLanguage
    ) async throws {
        lastEmailRecipient = recipient
        lastEmailMessage = message
        lastEmailTimetable = timetable
        lastEmailLanguage = language
    }

    func connectionCalendar(
        for connection: IDOSConnection,
        timetable: IDOSTimetable,
        language: IDOSLanguage
    ) async throws -> String {
        lastConnectionCalendarLanguage = language
        if let connectionCalendarFailureDetail {
            throw IDOSError.networkUnavailable(connectionCalendarFailureDetail)
        }
        return "BEGIN:VCALENDAR\nEND:VCALENDAR"
    }

    func serviceCalendar(for service: IDOSServiceDetail) async throws -> String {
        lastCalendarServiceID = service.id
        return "BEGIN:VCALENDAR\nEND:VCALENDAR"
    }

    func serviceCalendar(for service: IDOSServiceDetail, language: IDOSLanguage) async throws -> String {
        lastCalendarServiceID = service.id
        lastServiceCalendarLanguage = language
        return "BEGIN:VCALENDAR\nEND:VCALENDAR"
    }

    func servicePDF(for service: IDOSServiceDetail, language: IDOSLanguage) async throws -> Data {
        lastPDFServiceID = service.id
        lastServicePDFLanguage = language
        return Data("%PDF-1.4\nKaštan".utf8)
    }

    func connectionPDF(
        for connection: IDOSConnection,
        timetable: IDOSTimetable,
        language: IDOSLanguage
    ) async throws -> Data {
        lastPDFLanguage = language
        return Data("%PDF-1.4\nKaštan".utf8)
    }

    func findDepartures(request: IDOSDeparturesRequest) async throws -> [IDOSDeparture] {
        lastDeparturesRequest = request
        departureRequests.append(request)
        if let departureResponsesByDate {
            let date = request.date ?? request.serviceDate.map {
                "\($0.day).\($0.month).\($0.year)"
            } ?? ""
            return departureResponsesByDate[date] ?? []
        }
        return (1...25).map { index in
            IDOSDeparture(
                dataSourceID: request.timetable.dataSourceID,
                timetableIdentifier: request.timetable.identifier,
                id: "departure-\(index)",
                time: "16:\(String(format: "%02d", index))",
                lineName: "S2",
                destination: "Opava"
            )
        }
    }

    func findDeparturesPage(request: IDOSDeparturesRequest) async throws -> IDOSDeparturePage {
        IDOSDeparturePage(
            departures: Array(try await findDepartures(request: request).prefix(20)),
            canLoadEarlier: departurePages[.earlier] != nil,
            canLoadLater: departurePages[.later] != nil
        )
    }

    func findDeparturesPage(
        request: IDOSDeparturesRequest,
        language: IDOSLanguage
    ) async throws -> IDOSDeparturePage {
        lastDepartureSearchLanguage = language
        return try await findDeparturesPage(request: request)
    }

    func findDeparturesPage(
        from page: IDOSDeparturePage,
        direction: IDOSPageDirection
    ) async throws -> IDOSDeparturePage {
        departurePageDirections.append(direction)
        return IDOSDeparturePage(
            departures: departurePages[direction] ?? [],
            canLoadEarlier: departurePages[.earlier] != nil,
            canLoadLater: departurePages[.later] != nil
        )
    }

    func serviceDetail(id: String, timetable: IDOSTimetable) async throws -> IDOSServiceDetail {
        serviceDetailRequestCount += 1
        serviceDetailRequestIDs.append(id)
        serviceDetailRequestTimetables.append(timetable)
        if let serviceDetailFailureDetail {
            throw IDOSError.networkUnavailable(serviceDetailFailureDetail)
        }
        if let configuredServiceDetail {
            return configuredServiceDetail
        }
        return IDOSServiceDetail(
            id: id,
            timetable: timetable,
            name: "S2",
            stops: [IDOSServiceStop(name: "Ostrava-Svinov")],
            shareURL: serviceShareURL
        )
    }
}

private struct SuggestionQuery: Sendable {
    let prefix: String
    let timetableSlug: String
    let limit: Int
}

/// Measures SwiftUI search controls and rows that may have no corresponding AppKit view.
private struct SearchSupplementLayoutProbe: NSViewRepresentable {
    let name: String

    func makeNSView(context: Context) -> SearchSupplementLayoutProbeView {
        SearchSupplementLayoutProbeView(name: name)
    }

    func updateNSView(_ nsView: SearchSupplementLayoutProbeView, context: Context) {}
}

private final class SearchSupplementLayoutProbeView: NSView {
    let name: String

    init(name: String) {
        self.name = name
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }
}

private extension NSView {
    var allDescendantViews: [NSView] {
        subviews + subviews.flatMap(\.allDescendantViews)
    }

    func frameOfSearchTimetableControl(_ control: SearchTimetableControlBounds.Control) throws -> NSRect {
        let probe = try XCTUnwrap(
            allDescendantViews.compactMap { $0 as? SearchSupplementLayoutProbeView }.first {
                $0.name == control.rawValue
            },
            "Missing layout bounds for timetable \(control.rawValue)"
        )
        XCTAssertFalse(probe.bounds.isEmpty)
        return convert(probe.bounds, from: probe)
    }
}

private extension View {
    /// Projects the SwiftUI bounds into the same coordinate space as the AppKit test controls.
    func measuringSearchTimetableControls() -> some View {
        overlayPreferenceValue(SearchTimetableControlBounds.self) { anchors in
            GeometryReader { geometry in
                ForEach(SearchTimetableControlBounds.Control.allCases, id: \.self) { control in
                    if let anchor = anchors[control] {
                        let frame = geometry[anchor]
                        SearchSupplementLayoutProbe(name: control.rawValue)
                            .frame(width: frame.width, height: frame.height)
                            .position(x: frame.midX, y: frame.midY)
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}
