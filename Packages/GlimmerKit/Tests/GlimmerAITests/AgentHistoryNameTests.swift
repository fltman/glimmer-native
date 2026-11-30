import Foundation
@testable import GlimmerAI
import GlimmerCore
import Testing

/// A request of agent steps is named in History by what it did and who asked (the product film, 2026-11-30): it used to
/// be "Agent Edit" whatever it was.
@Suite struct AgentHistoryNameTests {
    @Test func theFirstStepAndWhoAsked() {
        #expect(AgentHistoryName.english(titles: ["Add Text"], by: nil) == "Add Text · Agent")
        #expect(AgentHistoryName.english(titles: ["Add Text"], by: "Flimmer") == "Add Text · Flimmer")
        #expect(AgentHistoryName.english(titles: ["Add Text", "Style Text", "Layer Style"], by: nil) == "Add Text and 2 More · Agent")
        #expect(AgentHistoryName.english(titles: [], by: nil) == "Agent Edit · Agent")
    }

    @Test func titlesOfOpsAndCommands() {
        #expect(AgentHistoryName.title(op: "add_text") == "Add Text")
        #expect(AgentHistoryName.title(op: "add_layer_effect") == "Layer Style")
        #expect(AgentHistoryName.title(op: "select_rect") == "Select Rectangle")
        // run_command takes its command's menu name, without the menu's "…"; unknown, the op's own title.
        #expect(AgentHistoryName.title(op: "run_command", command: "Straighten Document") == "Straighten Document")
        #expect(AgentHistoryName.title(op: "run_command", command: "Image Size…") == "Image Size")
        #expect(AgentHistoryName.title(op: "run_command") == "Run Command")
    }

    /// Every title is a key of the app's string catalogue with a Swedish translation, so the History reads in the
    /// window's language: every op's, every command an agent may run, and the words around them.
    @Test func everyTitleIsTranslated() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../../App/Localizable.xcstrings").standardized
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        func swedish(_ key: String) -> String? {
            ((((strings[key] as? [String: Any])?["localizations"] as? [String: Any])?["sv"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
        }
        let titles = AgentPlanner.ops.map { AgentHistoryName.title(op: $0.name) }
            + AgentPlanner.runnableCommands.map { AgentHistoryName.title(op: "run_command", command: $0.title) }
            + ["Agent", "Agent Edit", "%@ and %lld More"]
        let missing = Set(titles.filter { swedish($0) == nil }).sorted()
        #expect(missing.isEmpty, "not in Localizable.xcstrings with a Swedish translation: \(missing)")
    }
}
