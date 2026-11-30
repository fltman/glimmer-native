import Foundation
import Testing

/// The app's own texts point to menus ("or Select › Subject"), in English and Swedish. Each text that names a menu
/// bar's menu and an item after it must name an item that is in that menu: the kept copy of the menus
/// (Config/menus-en.txt, read from the app by scripts/test-accessibility.sh), and for Swedish the same menus through the
/// catalogue's Swedish titles. (COMFORT row 78, after Jämmer found a dozen texts naming a menu as it used to be.)
@Suite struct MenuPathTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../../..").standardized

    @Test func everyMenuPathInTheCatalogueNamesAnItemOfThatMenu() throws {
        let menus = try String(contentsOf: Self.repo.appending(path: "Config/menus-en.txt"), encoding: .utf8)
            .split(separator: "\n").map { String($0.split(separator: "\t").first ?? "").trimmingCharacters(in: .whitespaces) }
            .filter { $0.contains(" › ") }
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.repo.appending(path: "App/Localizable.xcstrings"))) as? [String: Any]
        let strings = catalog?["strings"] as? [String: [String: Any]] ?? [:]
        func value(_ entry: [String: Any], _ lang: String) -> String? {
            ((entry["localizations"] as? [String: Any])?[lang] as? [String: Any]).flatMap { ($0["stringUnit"] as? [String: Any])?["value"] as? String }
        }
        // Glimmer's keys are its English texts (a few entries carry an English value of their own).
        func english(_ key: String, _ entry: [String: Any]) -> String { value(entry, "en") ?? key }
        // Items macOS supplies and names itself: their Swedish titles are the system's, not in the catalogue.
        var swedish: [String: String] = ["Settings…": "Inställningar…"]
        for key in strings.keys.sorted() {
            guard let e = strings[key], let sv = value(e, "sv") else { continue }
            let en = english(key, e)
            if en.count < 60, swedish[en] == nil { swedish[en] = sv }
        }
        // Each menu and the items directly in it, without the ellipsis that says an item asks first.
        var items: [String: Set<String>] = ["en": [], "sv": []]
        var tops: [String: Set<String>] = ["en": [], "sv": []]
        for path in menus {
            let parts = path.components(separatedBy: " › ")
            guard parts.count >= 2 else { continue }
            for (lang, tr) in [("en", { (s: String) in s }), ("sv", { (s: String) in swedish[s] ?? s })] {
                tops[lang]!.insert(tr(parts[0]))
                items[lang]!.insert(tr(parts[0]) + " › " + tr(parts[1]).replacingOccurrences(of: "…", with: ""))
            }
        }
        #expect(items["en"]!.contains("Select › Subject") && items["sv"]!.contains { $0.hasPrefix(swedish["Select"] ?? "?") },
                "the menus were read")
        var checked = 0
        for (key, entry) in strings {
            for lang in ["en", "sv"] {
                guard let text = lang == "en" ? english(key, entry) : value(entry, lang), text.contains(" › ") else { continue }
                for top in tops[lang]! {
                    var rest = text[...]
                    while let r = rest.range(of: top + " › ") {
                        // A menu's title as a word of its own, at the start of a path ("System Settings › General" is not
                        // the app's Settings, and "Glimmer › Settings › Models" is checked from Glimmer, not Settings).
                        let before = r.lowerBound == text.startIndex ? nil : text[text.index(before: r.lowerBound)]
                        let deeper = text[..<r.lowerBound].hasSuffix("› ")
                        if !deeper, before == nil || !(before!.isLetter || before! == "-") {
                            checked += 1
                            let after = String(text[r.lowerBound...])
                            #expect(items[lang]!.contains { after.hasPrefix($0) },
                                    "\(key.prefix(50)) (\(lang)): \"\(after.prefix(60))\" names no item of the \(top) menu")
                        }
                        rest = text[r.upperBound...]
                    }
                }
            }
        }
        #expect(checked > 5, "the texts' menu paths were found (\(checked))")
    }
}
