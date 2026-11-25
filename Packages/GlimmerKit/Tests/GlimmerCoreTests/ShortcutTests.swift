import Testing
@testable import GlimmerCore

/// Shortcuts never clash with the system's, nor with each other (SIBLINGS.md, "Komfort": ⌃⌘F was both
/// Repeat Last Filter and the system's Enter Full Screen until 2026-11-25).
@Suite struct ShortcutTests {
    typealias M = KeyShortcut.Modifiers

    /// macOS's own shortcuts, which an app's menu must not take for something else: window and app
    /// management, Full Screen, screenshots, input sources, Spotlight, Emoji & Symbols, Look Up, lock and log out.
    static let reserved: [(KeyShortcut, String)] = [
        (KeyShortcut("f", [.command, .control]), "Enter Full Screen"),
        (KeyShortcut("q"), "Quit"),
        (KeyShortcut("h"), "Hide"),
        (KeyShortcut("h", [.command, .option]), "Hide Others"),
        (KeyShortcut("m"), "Minimize"),
        (KeyShortcut("m", [.command, .option]), "Minimize All"),
        (KeyShortcut("`"), "Cycle Windows"),
        (KeyShortcut(","), "Settings"),
        (KeyShortcut("?", [.command, .shift]), "Help search"),
        (KeyShortcut("/", [.command, .shift]), "Help search"),
        (KeyShortcut("3", [.command, .shift]), "Screenshot"),
        (KeyShortcut("4", [.command, .shift]), "Screenshot of a part"),
        (KeyShortcut("5", [.command, .shift]), "Screenshot tools"),
        (KeyShortcut("6", [.command, .shift]), "Touch Bar screenshot"),
        (KeyShortcut("q", [.command, .shift]), "Log Out"),
        (KeyShortcut("q", [.command, .shift, .option]), "Log Out at once"),
        (KeyShortcut("q", [.command, .control]), "Lock Screen"),
        (KeyShortcut(" "), "Spotlight"),
        (KeyShortcut(" ", [.command, .option]), "Finder search"),
        (KeyShortcut(" ", [.command, .control]), "Emoji & Symbols"),
        (KeyShortcut(" ", .control), "Input source"),
        (KeyShortcut("d", [.command, .control]), "Look Up"),
        (KeyShortcut("d", [.command, .option]), "Show/Hide Dock"),
        (KeyShortcut("\u{1B}", [.command, .option]), "Force Quit"),
        (KeyShortcut("\t"), "App Switcher"),
    ]

    static func same(_ a: KeyShortcut, _ b: KeyShortcut) -> Bool {
        a.key.lowercased() == b.key.lowercased() && a.modifiers == b.modifiers
    }

    @Test func noCommandTakesASystemShortcut() {
        for d in CommandRegistry.standard.descriptors {
            guard let s = d.shortcut else { continue }
            for (r, meaning) in Self.reserved where Self.same(s, r) {
                // Settings… is the system's own item; anything else on a reserved shortcut is a clash.
                Issue.record("\(d.title) uses the system's shortcut for \(meaning)")
            }
        }
    }

    @Test func noTwoCommandsShareAShortcut() {
        var seen: [String: String] = [:]
        for d in CommandRegistry.standard.descriptors {
            guard let s = d.shortcut else { continue }
            let key = "\(s.key.lowercased())-\(s.modifiers.rawValue)"
            if let other = seen[key] { Issue.record("\(d.title) and \(other) share a shortcut") }
            seen[key] = d.title
        }
    }

    /// The Mac's Find conventions: Find Next, Find Previous, Use Selection for Find, Jump to Selection.
    /// Glimmer has no Find, and uses these keys as Photoshop does (Group Layer, Ungroup, Merge Down, New
    /// Layer via Copy), which its users expect. The day it gets a Find command, these keys must be Find's.
    static let findConventions: [(KeyShortcut, String)] = [
        (KeyShortcut("g"), "Find Next"),
        (KeyShortcut("g", [.command, .shift]), "Find Previous"),
        (KeyShortcut("e"), "Use Selection for Find"),
        (KeyShortcut("j"), "Jump to Selection"),
    ]

    @Test func findKeysAreFindsWhenThereIsAFind() {
        // A text Find (Edit › Find…), not a command that happens to start with the word ("Find Distractions…").
        let findTitles: Set<String> = ["Find…", "Find", "Find Next", "Find Previous", "Use Selection for Find", "Jump to Selection"]
        guard CommandRegistry.standard.descriptors.contains(where: { findTitles.contains($0.title) }) else { return }
        for d in CommandRegistry.standard.descriptors where !findTitles.contains(d.title) {
            guard let s = d.shortcut else { continue }
            for (r, meaning) in Self.findConventions where Self.same(s, r) {
                Issue.record("\(d.title) uses \(meaning)'s shortcut, and Glimmer now has a Find")
            }
        }
    }

    @Test func repeatLastFilterIsOptionCommandF() throws {
        let d = try #require(CommandRegistry.standard.descriptor(for: .repeatFilter))
        #expect(d.shortcut.map { Self.same($0, KeyShortcut("f", [.command, .option])) } == true)
    }
}
