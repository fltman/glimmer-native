import Foundation

/// A step's name as it stands after "Undo"/"Redo" in the Edit menu. In Swedish, as in Apple's own Swedish, the name
/// continues the sentence in lowercase ("Ångra nytt textlager", not "Ångra Nytt textlager"); English keeps title
/// case. An abbreviation ("AI-redigering", "RAW") or a name (Glimmer, Jämmer, Photoshop …) keeps its capital.
/// The History panel lists the names as they are.
public enum UndoName {
    static let names: Set<String> = ["Glimmer", "Flimmer", "Jämmer", "Drömmer", "OpenRouter", "Photoshop", "Real-ESRGAN", "Lanczos", "Gaussian"]

    public static func forMenu(_ name: String, language: String) -> String {
        guard language.hasPrefix("sv") else { return name }
        // Word by word, leaving what stands in quotation marks (a layer's own name) as it is.
        var out = "", word = "", quoted = false
        func flush() {
            defer { word = "" }
            guard let first = word.first, first.isUppercase, !names.contains(word.prefix { $0.isLetter || $0 == "-" }.description) else { out += word; return }
            if let second = word.dropFirst().first, second.isUppercase { out += word; return }   // an abbreviation: AI, RAW
            out += first.lowercased() + word.dropFirst()
        }
        for c in name {
            if "“”\"«»".contains(c) { flush(); quoted.toggle(); out.append(c); continue }
            if quoted { out.append(c); continue }
            if c.isWhitespace || c == "/" || c == "(" { flush(); out.append(c) } else { word.append(c) }
        }
        flush()
        return out
    }

    /// The language the app's own words are shown in now.
    public static var appLanguage: String { Bundle.main.preferredLocalizations.first ?? "en" }
}
