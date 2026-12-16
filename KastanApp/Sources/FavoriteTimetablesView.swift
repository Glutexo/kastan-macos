import Kastan
import SwiftUI

/// Resolves provider labels for a registry-wide timetable catalog without conflating reused identifiers.
struct FavoriteTimetableSourcePresentation {
    let descriptors: [TransitDataSourceDescriptor]

    var showsSourceNames: Bool {
        descriptors.count > 1
    }

    func sourceName(for timetable: TransitTimetable) -> String? {
        guard showsSourceNames else { return nil }
        return descriptors.first { $0.id == timetable.dataSourceID }?.displayName
            ?? timetable.dataSourceID.rawValue
    }
}

/// The Favorites settings pane manages timetable favorites shared by all search windows.
struct FavoriteTimetablesView: View {
    @AppStorage(TimetableFavorites.storageKey) private var serializedTimetableFavorites = "[]"
    @State private var searchText = ""
    @State private var optionIsPressed = NSEvent.modifierFlags.contains(.option)
    let timetables: [TransitTimetable]
    let sourcePresentation: FavoriteTimetableSourcePresentation

    init(
        timetables: [TransitTimetable] = TransitTimetable.known,
        dataSourceDescriptors: [TransitDataSourceDescriptor] = [.idos]
    ) {
        self.timetables = timetables
        sourcePresentation = FavoriteTimetableSourcePresentation(
            descriptors: dataSourceDescriptors
        )
    }

    var body: some View {
        let matches = timetables.timetableSections(matching: searchText)
        VStack(spacing: 0) {
            TimetableSearchField(text: $searchText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            timetableList(matches)
                .overlay {
                    if matches.isEmpty {
                        Text("No matching timetables")
                            .foregroundStyle(.secondary)
                    }
                }
        }
        .background {
            OptionModifierMonitor(isPressed: $optionIsPressed)
                .frame(width: 0, height: 0)
        }
    }

    private func timetableList(_ matches: [AppTimetableSection]) -> some View {
        let currentFavorites = favorites
        return List {
            ForEach(matches) { section in
                Section {
                    ForEach(section.timetables, id: \.appIdentity) { timetable in
                        timetableRow(timetable, isFavorite: currentFavorites.contains(timetable))
                    }
                } header: {
                    Text(section.title)
                }
            }
        }
        .listStyle(.inset)
    }

    private var favorites: TimetableFavorites {
        TimetableFavorites(serialized: serializedTimetableFavorites, catalog: timetables)
    }

    private func timetableRow(_ timetable: TransitTimetable, isFavorite: Bool) -> some View {
        let shortcutHint = TimetableShortcutHint(timetable: timetable, optionIsPressed: optionIsPressed)
        let actionLabel: LocalizedStringKey = isFavorite
            ? "Remove timetable from favorites"
            : "Add timetable to favorites"

        return Button {
            toggle(timetable)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(timetable.appDisplayName)
                    shortcutHint
                    if let sourceName = sourcePresentation.sourceName(for: timetable) {
                        Text(sourceName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .foregroundStyle(isFavorite ? Color.accentColor : Color.secondary)
                    .frame(width: 24, height: 24)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(timetable.appDisplayName))
        .accessibilityValue(Text(shortcutHint.text ?? ""))
        .accessibilityAddTraits(isFavorite ? .isSelected : [])
        .accessibilityHint(Text(actionLabel))
        .help(Text(actionLabel))
    }

    private func toggle(_ timetable: TransitTimetable) {
        var updatedFavorites = favorites
        updatedFavorites.toggle(timetable)
        serializedTimetableFavorites = updatedFavorites.serialized
    }
}
