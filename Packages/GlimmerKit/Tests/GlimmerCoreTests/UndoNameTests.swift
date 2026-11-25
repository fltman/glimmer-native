import GlimmerCore
import Testing

@Suite struct UndoNameTests {
    /// Apple's Swedish: "Ångra nytt textlager". English keeps "Undo New Text Layer".
    @Test func swedishContinuesTheSentenceInLowercase() {
        #expect(UndoName.forMenu("Nytt textlager", language: "sv") == "nytt textlager")
        #expect(UndoName.forMenu("Ändra Ljusstyrka/kontrast", language: "sv") == "ändra ljusstyrka/kontrast")
        #expect(UndoName.forMenu("Lägg till Färgbalans", language: "sv") == "lägg till färgbalans")
        #expect(UndoName.forMenu("New Text Layer", language: "en") == "New Text Layer")
        // Abbreviations and names keep their capital.
        #expect(UndoName.forMenu("AI-redigering", language: "sv") == "AI-redigering")
        #expect(UndoName.forMenu("RAW-framkallning", language: "sv") == "RAW-framkallning")
        #expect(UndoName.forMenu("Jämmer: eko", language: "sv") == "Jämmer: eko")
        #expect(UndoName.forMenu("Lägg till “Moln Kväll” igen", language: "sv") == "lägg till “Moln Kväll” igen", "a layer's own name stays as it is")
        #expect(UndoName.forMenu("Skala upp 2× (Real-ESRGAN)", language: "sv") == "skala upp 2× (Real-ESRGAN)")
        #expect(UndoName.forMenu("", language: "sv") == "")
    }
}
