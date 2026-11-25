import Foundation

/// A file name made from text in the document (its name, a layer's, a batch suffix), safe to write
/// (COMFORT.md, from Flimmer: a document named ".utkast" became a hidden file). One helper for every export.
public enum SafeFileName {
    /// The longest name kept, in characters, before the extension.
    public static let maxLength = 120

    /// `text` without path separators (/ \ :), line breaks and other control characters, without a leading
    /// dot (or leading and trailing spaces), in NFC, at most `maxLength` characters; `fallback` when nothing is left.
    public static func make(_ text: String, fallback: String) -> String {
        var s = text.precomposedStringWithCanonicalMapping
        s = String(s.unicodeScalars.filter { scalar in
            !"/\\:".unicodeScalars.contains(scalar) && !CharacterSet.controlCharacters.contains(scalar)
                && !CharacterSet.newlines.contains(scalar)
        }.map(Character.init))
        s = s.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst(); s = s.trimmingCharacters(in: .whitespaces) }
        if s.count > maxLength { s = String(s.prefix(maxLength)).trimmingCharacters(in: .whitespaces) }
        return s.isEmpty ? fallback : s
    }
}
