import Foundation
@testable import GlimmerAI
import Testing

/// While the Assistant checks a plan's result, the plan has already changed the picture: neither the row nor Stop may say
/// that nothing was changed, as they did while the check was shown as "Planning…" (2026-11-30).
@Suite struct AssistantWorkTests {
    @Test func theCheckSaysThePlansChangesStay() {
        #expect(AssistantWork.checking.label != AssistantWork.planning.label)
        for text in [AssistantWork.checking.stopHelp, AssistantWork.checking.stopped] {
            #expect(!text.localizedCaseInsensitiveContains("nothing"), "\(text)")
            #expect(text.contains("⌘Z"), "says how to undo: \(text)")
        }
        #expect(AssistantWork.planning.stopped.contains("Nothing was changed"))
    }

    @Test func everyTextIsTranslated() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../../App/Localizable.xcstrings").standardized
        let root = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        for work in AssistantWork.allCases {
            for key in [work.label, work.stopHelp, work.stopped] {
                let sv = ((((strings[key] as? [String: Any])?["localizations"] as? [String: Any])?["sv"] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
                #expect(sv != nil, "no Swedish for \(key)")
            }
        }
    }
}
