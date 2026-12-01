import AppKit
import SwiftUI

/// Selects the native presentation that can reliably replace an Option-modified action for its location.
enum OptionAlternateButtonPlacement: Equatable {
    case menu
    case toolbar
    case popover

    /// Menus preserve both native items; visible controls redraw one monitored button.
    var usesNativeAlternateWhenAvailable: Bool {
        self == .menu
    }

    /// A visible button keeps the wider of both labels so neighboring content remains stationary.
    var reservesAlternateLabelWidth: Bool {
        self != .menu
    }
}

/// Keeps a live toolbar action as wide as either presentation without fixed pixel sizing.
struct OptionAlternateButtonLabel<Action, Label: View>: View {
    let primaryAction: Action
    let alternateAction: Action
    let presentedAction: Action
    let reservesAlternateWidth: Bool
    let label: (Action) -> Label

    @ViewBuilder
    var body: some View {
        if reservesAlternateWidth {
            ZStack {
                label(primaryAction)
                    .hidden()
                    .accessibilityHidden(true)
                label(alternateAction)
                    .hidden()
                    .accessibilityHidden(true)
                label(presentedAction)
            }
        } else {
            label(presentedAction)
        }
    }
}

/// Presents one primary action and replaces it with documented Option and Option-Shift alternatives.
struct OptionAlternateButton<Action, Label: View>: View {
    @State private var modifierFlags = NSEvent.modifierFlags.intersection(
        .deviceIndependentFlagsMask
    )
    let placement: OptionAlternateButtonPlacement
    let primaryAction: Action
    let alternateAction: Action
    let shiftAlternateAction: Action?
    let primaryShortcut: KeyboardShortcut?
    let title: (Action) -> LocalizedStringKey
    let isEnabled: (Action) -> Bool
    let perform: (Action) -> Void
    let label: (Action) -> Label

    init(
        placement: OptionAlternateButtonPlacement,
        primaryAction: Action,
        alternateAction: Action,
        shiftAlternateAction: Action? = nil,
        primaryShortcut: KeyboardShortcut? = nil,
        title: @escaping (Action) -> LocalizedStringKey,
        isEnabled: @escaping (Action) -> Bool = { _ in true },
        perform: @escaping (Action) -> Void,
        @ViewBuilder label: @escaping (Action) -> Label
    ) {
        self.placement = placement
        self.primaryAction = primaryAction
        self.alternateAction = alternateAction
        self.shiftAlternateAction = shiftAlternateAction
        self.primaryShortcut = primaryShortcut
        self.title = title
        self.isEnabled = isEnabled
        self.perform = perform
        self.label = label
    }

    @ViewBuilder
    var body: some View {
        if #available(macOS 15.0, *), placement.usesNativeAlternateWhenAvailable {
            if let shiftAlternateAction {
                button(for: primaryAction, shortcut: primaryShortcut)
                    .modifierKeyAlternate(.option) {
                        button(for: alternateAction)
                    }
                    .modifierKeyAlternate([.option, .shift]) {
                        button(for: shiftAlternateAction)
                    }
            } else {
                button(for: primaryAction, shortcut: primaryShortcut)
                    .modifierKeyAlternate(.option) {
                        button(for: alternateAction)
                    }
            }
        } else {
            monitoredButton(for: preferredAction(for: modifierFlags))
                .background {
                    ModifierStateMonitor(value: $modifierFlags) { modifierFlags in
                        modifierFlags.intersection(.deviceIndependentFlagsMask)
                    }
                    .frame(width: 0, height: 0)
                }
        }
    }

    private func button(for action: Action, shortcut: KeyboardShortcut? = nil) -> some View {
        Button {
            perform(action)
        } label: {
            presentedLabel(for: action)
        }
        .accessibilityLabel(title(action))
        .help(title(action))
        .disabled(!isEnabled(action))
        .keyboardShortcut(shortcut)
    }

    /// Resolves modifiers again on activation so the action remains correct between live presentation updates.
    private func monitoredButton(for presentedAction: Action) -> some View {
        Button {
            let eventFlags = NSApp.currentEvent?.modifierFlags ?? []
            perform(preferredAction(for: NSEvent.modifierFlags.union(eventFlags)))
        } label: {
            presentedLabel(for: presentedAction)
        }
        .accessibilityLabel(title(presentedAction))
        .help(title(presentedAction))
        .disabled(!isEnabled(presentedAction))
        .keyboardShortcut(modifierFlags.contains(.option) ? nil : primaryShortcut)
    }

    /// Chooses the deeper alternate only when both Option and Shift are held.
    private func preferredAction(for modifierFlags: NSEvent.ModifierFlags) -> Action {
        guard modifierFlags.contains(.option) else { return primaryAction }
        if modifierFlags.contains(.shift), let shiftAlternateAction {
            return shiftAlternateAction
        }
        return alternateAction
    }

    private func presentedLabel(for action: Action) -> some View {
        OptionAlternateButtonLabel(
            primaryAction: primaryAction,
            alternateAction: alternateAction,
            presentedAction: action,
            reservesAlternateWidth: placement.reservesAlternateLabelWidth,
            label: label
        )
    }
}
