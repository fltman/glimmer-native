import Testing
@testable import GlimmerCore

@Suite struct SafeFileNameTests {
    @Test func cleansWhatAFileNameMustNotHave() {
        #expect(SafeFileName.make(".utkast", fallback: "Untitled") == "utkast")          // not a hidden file
        #expect(SafeFileName.make("a/b:c\\d", fallback: "x") == "abcd")
        #expect(SafeFileName.make("två\nrader\t!", fallback: "x") == "tvårader!")
        #expect(SafeFileName.make("  ...  ", fallback: "Untitled") == "Untitled")
        #expect(SafeFileName.make(String(repeating: "å", count: 300), fallback: "x").count == 120)
        // NFC: "å" written as a + ring becomes the one character.
        #expect(SafeFileName.make("a\u{30A}", fallback: "x") == "\u{E5}")
    }

    /// 120 characters can be 480 bytes; APFS takes 255 per name. The name stays within 240 bytes, cut between whole
    /// characters (an emoji with a skin tone or a flag is never split), and the extension the caller adds still fits.
    @Test func longEmojiNamesStayWithinTheBytesAFileNameMayHave() {
        let face = "👍🏽"   // one character, eight bytes
        let name = SafeFileName.make(String(repeating: face, count: 120), fallback: "Untitled")
        #expect(name.utf8.count <= SafeFileName.maxBytes && name.utf8.count > SafeFileName.maxBytes - 8)
        #expect(name.allSatisfy { String($0) == face }, "only whole characters are kept")
        #expect((name + ".png").utf8.count <= 255)
        let flags = SafeFileName.make(String(repeating: "🇸🇪", count: 100), fallback: "Untitled")
        #expect(flags.utf8.count <= 240 && flags.count == flags.utf8.count / 8 && flags.allSatisfy { $0 == "🇸🇪" })
        // Plain letters are still cut at 120 characters, as before; mixed text by whichever limit comes first.
        #expect(SafeFileName.make(String(repeating: "a", count: 300), fallback: "x").count == 120)
        let mixed = SafeFileName.make(String(repeating: "å", count: 119) + face, fallback: "x")   // 238 + 8 bytes
        #expect(mixed == String(repeating: "å", count: 119))
    }

    /// The zero-width joiner holds an emoji family together and stays; the bidi overrides, which can make a name
    /// read backwards, and the Cc controls go.
    @Test func joinersStayAndBidiOverridesGo() {
        let family = "👨‍👩‍👧"   // three people joined by U+200D: one character
        #expect(SafeFileName.make("Trip \(family)", fallback: "x") == "Trip \(family)")
        #expect(SafeFileName.make("Trip \(family)", fallback: "x").count == 6)
        #expect(SafeFileName.make("photo\u{202E}gpj.exe", fallback: "x") == "photogpj.exe")
        #expect(SafeFileName.make("a\u{2066}b\u{2069}c\u{0007}d", fallback: "x") == "abcd")
        // A long family name is cut between whole families, never inside one.
        let many = SafeFileName.make(String(repeating: family, count: 60), fallback: "x")
        #expect(many.utf8.count <= 240 && many.allSatisfy { String($0) == family })
    }
}
