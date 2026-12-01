import Foundation

/// macOS's own keys, which Glimmer's menus leave alone (the-apps COMFORT.md, from Flimmer's K2a, 706a66d), and the
/// few Glimmer keeps for the commands its field has always given them, as named, declared exceptions (the
/// coordinator's decision, 2026-11-27). While text is being typed those are off, and the key goes to the text as
/// macOS intends (`textAction`). Keys that only a view takes (space, Delete, the arrows) are never a menu's key.
public enum ReservedKeys {
    /// The keys macOS gives a meaning of its own, with that meaning.
    public static let macOS: [KeyShortcut: String] = [
        KeyShortcut("g"): "Find Next",
        KeyShortcut("g", [.command, .shift]): "Find Previous",
        KeyShortcut("e"): "Use Selection for Find",
        KeyShortcut("j"): "Jump to Selection",
        KeyShortcut("d", [.command, .option]): "Show or Hide the Dock",
        KeyShortcut("v", [.command, .option, .shift]): "Paste and Match Style",
    ]

    /// The reserved keys Glimmer's menus keep, each for the command the field's programs use it for. Nothing else may
    /// be added here: the test names each entry.
    public static let keptByGlimmer: [(key: KeyShortcut, command: CommandID, reason: String)] = [
        (KeyShortcut("j"), .layerViaCopy, "Photoshop, Affinity Photo and Pixelmator use it for New Layer via Copy"),
        (KeyShortcut("g"), .groupLayers, "Photoshop, Affinity Photo and Pixelmator use it for Group Layers"),
        (KeyShortcut("g", [.command, .shift]), .ungroupLayers, "Photoshop, Affinity Photo and Pixelmator use it for Ungroup"),
        (KeyShortcut("e"), .mergeDown, "Photoshop, Affinity Photo and Pixelmator use it for Merge Down"),
        (KeyShortcut("v", [.command, .option, .shift]), .pasteInto, "Photoshop's Paste Into"),
    ]

    /// What a kept key does in text, as macOS intends: the action sent to the text being typed in, and the tag its
    /// sender carries (`NSFindPanelAction`: 2 next, 3 previous, 7 use the selection). Nil for every other command.
    public static func textAction(for id: CommandID) -> (selector: String, tag: Int)? {
        switch id {
        case .groupLayers: ("performFindPanelAction:", 2)
        case .ungroupLayers: ("performFindPanelAction:", 3)
        case .mergeDown: ("performFindPanelAction:", 7)
        case .layerViaCopy: ("centerSelectionInVisibleArea:", 0)
        case .pasteInto: ("pasteAsPlainText:", 0)   // Paste and Match Style
        default: nil
        }
    }

    /// Keys only a view takes: space, Delete and Forward Delete, the arrows, Return, Tab and Escape (as AppKit's key
    /// equivalents spell them).
    public static let viewKeys: Set<Character> = [" ", "\u{8}", "\u{7F}", "\u{F728}", "\u{F700}", "\u{F701}", "\u{F702}", "\u{F703}", "\r", "\t", "\u{1B}"]
}
