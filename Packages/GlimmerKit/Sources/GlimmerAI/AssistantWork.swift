import Foundation

/// What the Assistant is busy with while its Stop button shows: planning a request, or checking a plan's result (the
/// model compares before and after, and may adjust once). The check came after the plan had changed the picture, yet it
/// said "Planning…", and Stop said "Nothing was changed": with a slow local model it read as a stuck request that had
/// done nothing (the product film's Assistant clip, 2026-11-30). English keys of the app's string catalogue.
public enum AssistantWork: Sendable, CaseIterable {
    case planning, checking

    public var label: String {
        switch self {
        case .planning: "Planning…"
        case .checking: "Checking the result…"
        }
    }

    /// The Stop button's help.
    public var stopHelp: String {
        switch self {
        case .planning: "Stop planning (Esc). Nothing has been changed yet."
        case .checking: "Stop the check (Esc). What the plan changed stays; ⌘Z undoes it."
        }
    }

    /// What the conversation says after Stop.
    public var stopped: String {
        switch self {
        case .planning: "Stopped. Nothing was changed."
        case .checking: "Stopped the check. What the plan changed stays; ⌘Z undoes it."
        }
    }
}
