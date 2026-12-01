import Foundation
import Testing
@testable import GlimmerCore

/// Glimmer's menus leave macOS's own keys alone, but for five named exceptions, and never take a key only a view takes.
@Suite struct ReservedKeysTests {
    @Test func noCommandTakesAReservedKeyButTheNamedFive() {
        let kept = Dictionary(uniqueKeysWithValues: ReservedKeys.keptByGlimmer.map { ($0.key, $0.command) })
        for command in CommandRegistry.standard.descriptors {
            guard let key = command.shortcut, let meaning = ReservedKeys.macOS[key] else { continue }
            #expect(kept[key] == command.id, "\(command.title) takes macOS's \(meaning) key")
        }
    }

    /// The exceptions are exactly these five, each with its reason: a new one fails here until it is named. ⌥⇧⌘V, the
    /// fifth, is the coordinator's (2026-12-01), for Photoshop's Paste Into.
    @Test func theExceptionsAreExactlyTheNamedFive() {
        let named: [(String, CommandID)] = [("j", .layerViaCopy), ("g", .groupLayers), ("G", .ungroupLayers), ("e", .mergeDown), ("V", .pasteInto)]
        let kept = ReservedKeys.keptByGlimmer.map { ($0.key.modifiers.contains(.shift) ? Character($0.key.key.uppercased()) : $0.key.key, $0.command) }
        #expect(kept.map { "\($0.0) \($0.1.rawValue)" } == named.map { "\($0.0) \($0.1.rawValue)" })
        for entry in ReservedKeys.keptByGlimmer {
            #expect(ReservedKeys.macOS[entry.key] != nil, "\(entry.command.rawValue) is kept though its key isn't reserved")
            #expect(entry.reason.hasPrefix("Photoshop, Affinity Photo and Pixelmator use it for ") || entry.reason == "Photoshop's Paste Into", "\(entry.reason)")
            #expect(CommandRegistry.standard.descriptor(for: entry.command)?.shortcut == entry.key)
        }
    }

    /// While text is typed each kept key does what macOS intends there; no other command is sent on.
    @Test func eachKeptKeyHasItsTextAction() {
        for entry in ReservedKeys.keptByGlimmer { #expect(ReservedKeys.textAction(for: entry.command) != nil, "\(entry.command.rawValue)") }
        let others = CommandRegistry.standard.descriptors.filter { c in !ReservedKeys.keptByGlimmer.contains { $0.command == c.id } }
        #expect(others.allSatisfy { ReservedKeys.textAction(for: $0.id) == nil })
        #expect(ReservedKeys.textAction(for: .mergeDown)! == ("performFindPanelAction:", 7))
        #expect(ReservedKeys.textAction(for: .groupLayers)! == ("performFindPanelAction:", 2))
        #expect(ReservedKeys.textAction(for: .ungroupLayers)! == ("performFindPanelAction:", 3))
        #expect(ReservedKeys.textAction(for: .layerViaCopy)! == ("centerSelectionInVisibleArea:", 0))
    }

    /// ⌥⇧⌘V: on the canvas it is Paste Into (the menu item's key); while text is typed it is the text's Paste and Match
    /// Style, which the item sends on instead of pasting into the selection (AppCommands, the kept keys' routing).
    @Test func optionShiftCommandVIsPasteIntoOnTheCanvasAndPasteAndMatchStyleInText() {
        let key = KeyShortcut("v", [.command, .option, .shift])
        #expect(CommandRegistry.standard.descriptor(for: .pasteInto)?.shortcut == key)
        #expect(CommandRegistry.standard.descriptors.filter { $0.shortcut == key }.map(\.id) == [.pasteInto], "one command has the key")
        #expect(ReservedKeys.macOS[key] == "Paste and Match Style")
        #expect(ReservedKeys.textAction(for: .pasteInto)! == ("pasteAsPlainText:", 0))
    }

    @Test func noMenuKeyIsOneOnlyAViewTakes() {
        for command in CommandRegistry.standard.descriptors {
            guard let key = command.shortcut else { continue }
            #expect(!ReservedKeys.viewKeys.contains(key.key), "\(command.title) takes a key a view takes")
        }
    }
}
