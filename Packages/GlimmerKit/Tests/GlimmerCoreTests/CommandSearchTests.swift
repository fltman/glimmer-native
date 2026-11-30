import Foundation
import Testing
@testable import GlimmerCore

@Suite struct CommandSearchTests {
    let items: [PaletteItem] = [
        PaletteItem(id: "a", title: "Gaussian Blur…", subtitle: "Filter", keywords: ["soften"], action: .command(.filter(.gaussianBlur))),
        PaletteItem(id: "b", title: "Group Layers", subtitle: "Layer", action: .command(.groupLayers)),
        PaletteItem(id: "c", title: "Hue/Saturation", subtitle: "Adjustment", keywords: ["color"], action: .command(.newAdjustment(.hueSaturation))),
        PaletteItem(id: "d", title: "Brush", subtitle: "Tool", action: .tool("brush")),
    ]

    @Test func subsequenceMatching() {
        #expect(FuzzyMatch.score("gb", "Gaussian Blur") != nil)
        #expect(FuzzyMatch.score("xyz", "Gaussian Blur") == nil)
        #expect(FuzzyMatch.score("blur", "Gaussian Blur")! > FuzzyMatch.score("blur", "Bring Layer Up Right")!)
    }

    @Test func rankingAndKeywords() {
        #expect(CommandSearch.search("gaus", in: items).first?.item.id == "a")
        #expect(CommandSearch.search("hue", in: items).first?.item.id == "c")
        #expect(CommandSearch.search("soften", in: items).first?.item.id == "a")
        #expect(CommandSearch.search("br", in: items).first?.item.id == "d")
        #expect(CommandSearch.search("", in: items).count == 4)
    }

    @Test func assistantRouting() {
        #expect(CommandSearch.looksLikeAssistantRequest("make the sky more dramatic", bestScore: 5))
        #expect(!CommandSearch.looksLikeAssistantRequest("blur", bestScore: 20))
        #expect(CommandSearch.looksLikeAssistantRequest("remove person", bestScore: nil))
    }

    /// The masks of the omnibar's "add layer mask": Reveal All first, as in Photoshop, and the same
    /// order whatever order the items come in.
    let masks: [PaletteItem] = [
        PaletteItem(id: "hide", title: "Add Layer Mask (Hide All)", subtitle: "Layer", keywords: ["mask"], action: .command(.addMaskHideAll)),
        PaletteItem(id: "reveal", title: "Add Layer Mask (Reveal All)", subtitle: "Layer", keywords: ["mask", "reveal selection"],
                    action: .command(.addMaskRevealAll), weight: 0.5),
    ]

    @Test func theUsualOfLookAlikesComesFirst() {
        #expect(CommandSearch.search("add layer mask", in: masks).first?.item.id == "reveal")
        #expect(CommandSearch.search("add layer mask", in: masks.reversed()).first?.item.id == "reveal")
        // The weight only lifts: the name typed in full still wins.
        #expect(CommandSearch.search("hide all", in: masks).first?.item.id == "hide")
        #expect(CommandSearch.search("reveal selection", in: masks.map { $0.id == "reveal" ? $0.titled("Add Layer Mask (Reveal Selection)") : $0 })
            .first?.item.title == "Add Layer Mask (Reveal Selection)")
    }

    @Test func equalMatchesKeepTheGivenOrder() {
        let twins = [
            PaletteItem(id: "x", title: "Mask (Left)", subtitle: "Layer", action: .tool("x")),
            PaletteItem(id: "y", title: "Mask (Wide)", subtitle: "Layer", action: .tool("y")),
        ]
        #expect(CommandSearch.search("mask", in: twins).map(\.item.id) == ["x", "y"])
        #expect(CommandSearch.search("mask", in: twins.reversed()).map(\.item.id) == ["y", "x"])
        for _ in 0..<20 {   // a dictionary inside: its order changes between launches, the answer mustn't
            #expect(CommandSearch.candidates(for: "mask it", in: twins).map(\.id) == ["x", "y"])
        }
    }

    @Test func wordsAsTheyStandInTheNameAreACommand() {
        // "reveal all" used to match its letters scattered ("r" in "layer") and went to the assistant first.
        let best = CommandSearch.search("reveal all", in: masks).first
        #expect(best?.item.id == "reveal")
        #expect(!CommandSearch.looksLikeAssistantRequest("reveal all", bestScore: best?.score))
        #expect(FuzzyMatch.score("reveal all", "Add Layer Mask (Reveal All)")! > FuzzyMatch.score("reveal all", "Add Layer Mask (Hide All)") ?? 0)
    }

    @Test func candidatesComeFromWordsToo() {
        // The whole sentence matches nothing; its words do.
        #expect(CommandSearch.search("please soften the photo a bit", in: items).isEmpty)
        let c = CommandSearch.candidates(for: "please soften the photo a bit", in: items)
        #expect(c.first?.id == "a")
        #expect(CommandSearch.candidates(for: "pick the brush", in: items).contains { $0.id == "d" })
    }

    /// Accents and a slip of the finger don't hide a command (SIBLINGS.md, "Komfort").
    @Test func accentsAndTyposAreForgiven() {
        let swedish = [PaletteItem(id: "o", title: "Öppna…", subtitle: "Arkiv", action: .command(.groupLayers))]
        #expect(CommandSearch.search("oppna", in: swedish).first?.item.id == "o")
        #expect(CommandSearch.search("gausian", in: items).first?.item.id == "a")      // a letter missing
        #expect(CommandSearch.search("gaussain", in: items).first?.item.id == "a")     // two letters swapped
        #expect(CommandSearch.search("brsuh", in: items).first?.item.id == "d")
        #expect(CommandSearch.search("zzzz", in: items).isEmpty)
        #expect(CommandSearch.search("bru", in: items).first?.item.id == "d")         // short queries stay exact
    }
}

@Suite struct CommandUsageTests {
    let items = [
        PaletteItem(id: "sharpen", title: "Sharpen", subtitle: "Filter", action: .command(.filter(.sharpen))),
        PaletteItem(id: "shadow", title: "Shadows", subtitle: "Adjustment", action: .command(.groupLayers)),
    ]

    @Test func frequentlyUsedItemWinsAnEvenMatch() {
        let now = Date()
        let plain = CommandSearch.search("sha", in: items, now: now)
        #expect(plain.first?.item.id == "sharpen")
        var usage: [String: CommandUsage] = [:]
        for _ in 0..<5 { CommandUsage.record("shadow", in: &usage, now: now) }
        let ranked = CommandSearch.search("sha", in: items, usage: usage, now: now)
        #expect(ranked.first?.item.id == "shadow")
    }

    @Test func boostFadesWithoutUse() {
        let now = Date()
        let fresh = CommandUsage(count: 8, last: now)
        let stale = CommandUsage(count: 8, last: now.addingTimeInterval(-60 * 86_400))
        #expect(fresh.boost(now: now) > 2)
        #expect(stale.boost(now: now) < 0.3)
        #expect(CommandUsage().boost(now: now) == 0)
    }

    @Test func boostNeverBeatsAMuchBetterMatch() {
        var usage: [String: CommandUsage] = [:]
        for _ in 0..<100 { CommandUsage.record("shadow", in: &usage) }
        #expect(CommandSearch.search("sharpen", in: items, usage: usage).first?.item.id == "sharpen")
    }

    @Test func tableStaysBounded() {
        var usage: [String: CommandUsage] = [:]
        for i in 0..<30 { CommandUsage.record("id\(i)", in: &usage, limit: 10) }
        #expect(usage.count == 10)
        #expect(usage["id29"] != nil)
    }

}
