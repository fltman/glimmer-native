import Foundation

/// A file name made from text in the document (its name, a layer's, a batch suffix), safe to write
/// (COMFORT.md, from Flimmer: a document named ".utkast" became a hidden file). One helper for every export.
public enum SafeFileName {
    /// The longest name kept, in characters, before the extension.
    public static let maxLength = 120
    /// And at most this many bytes in UTF-8 (COMFORT.md, 2026-11-25): APFS takes 255 bytes per name, 120 emoji are
    /// 480, and the extension the caller adds needs room. Cut between whole characters.
    public static let maxBytes = 240
    /// The bidi overrides, embeddings and isolates, which can make a name read backwards (… "gpj.exe").
    /// Only these and Cc are removed: CharacterSet.controlCharacters also takes the zero-width joiner, which
    /// splits an emoji family into its people (from Drömmer, 2026-11-25).
    static let bidiControls: Set<UInt32> = Set(0x202A...0x202E).union(0x2066...0x2069)

    /// `text` without path separators (/ \ :), line breaks, control characters (Cc) and bidi overrides, without a leading
    /// dot (or leading and trailing spaces), in NFC, at most `maxLength` characters and `maxBytes` bytes; `fallback`
    /// when nothing is left. The caller adds the extension, so it is never cut.
    public static func make(_ text: String, fallback: String) -> String {
        var s = text.precomposedStringWithCanonicalMapping
        s = String(String.UnicodeScalarView(s.unicodeScalars.filter { scalar in
            !"/\\:".unicodeScalars.contains(scalar) && scalar.properties.generalCategory != .control
                && !CharacterSet.newlines.contains(scalar) && !bidiControls.contains(scalar.value)
        }))
        s = s.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst(); s = s.trimmingCharacters(in: .whitespaces) }
        if s.count > maxLength { s = String(s.prefix(maxLength)).trimmingCharacters(in: .whitespaces) }
        while s.utf8.count > maxBytes { s.removeLast() }   // removes a whole character (grapheme cluster), never half of one
        s = s.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? fallback : s
    }
}
