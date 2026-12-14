import AppKit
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
        let matches = timetables(matching: searchText)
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
    }

    /// Searches only the displayed names, keeping the full catalog available when changing a favorite.
    func timetables(matching query: String) -> [TransitTimetable] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return timetables }
        return timetables.filter {
            $0.appDisplayName.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    private func timetableList(_ matches: [TransitTimetable]) -> some View {
        let currentFavorites = favorites
        return List {
            ForEach(AppTimetableGroup.allCases) { group in
                let groupedTimetables = group.timetables(in: matches)
                if !groupedTimetables.isEmpty {
                    Section {
                        ForEach(groupedTimetables, id: \.appIdentity) { timetable in
                            timetableRow(timetable, isFavorite: currentFavorites.contains(timetable))
                        }
                    } header: {
                        Text(group.title)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var favorites: TimetableFavorites {
        TimetableFavorites(serialized: serializedTimetableFavorites, catalog: timetables)
    }

    private func timetableRow(_ timetable: TransitTimetable, isFavorite: Bool) -> some View {
        let actionLabel: LocalizedStringKey = isFavorite
            ? "Remove timetable from favorites"
            : "Add timetable to favorites"

        return Button {
            toggle(timetable)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(timetable.appDisplayName)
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

/// Keeps the native search field above the scrolling list without adding controls to the Settings toolbar.
private struct TimetableSearchField: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        let prompt = AppLocalization.string("Search timetables by name")
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.sendsSearchStringImmediately = true
        field.target = context.coordinator
        field.action = #selector(Coordinator.search(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        @objc func search(_ sender: NSSearchField) {
            text.wrappedValue = sender.stringValue
        }
    }
}
