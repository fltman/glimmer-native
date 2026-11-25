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
}
