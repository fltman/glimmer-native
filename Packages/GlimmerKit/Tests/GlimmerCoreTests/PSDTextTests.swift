import Foundation
import Testing
@testable import GlimmerCore
import PSDTestSupport

/// A Photoshop type layer comes in as Glimmer's own editable text (`PSDText`), and what doesn't fit is in the report.
/// Every file is built byte by byte (PSDTestWriter): nothing fetched.
@Suite struct PSDTextTests {
    typealias W = PSDTestWriter

    /// One type layer over a 200 × 80 canvas, its pixels (made up) covering it all.
    static func file(_ tySh: Data) -> Data {
        var w = W()
        w.width = 200; w.height = 80
        let n = 200 * 80
        var layer = W.Layer(name: "Title", rect: PSDFile.Rect(top: 0, left: 0, bottom: 80, right: 200),
                            planes: [(0, [UInt16](repeating: 0, count: n)), (1, [UInt16](repeating: 0, count: n)), (2, [UInt16](repeating: 0, count: n)),
                                     (-1, (0..<n).map { $0 % 7 == 0 ? 255 : 0 })])
        layer.extraBlocks = [("TySh", tySh)]
        w.layers = [layer]
        w.channels = 3
        w.composite = [[UInt16](repeating: 255, count: n), [UInt16](repeating: 255, count: n), [UInt16](repeating: 255, count: n)]
        return w.data()
    }

    static func imported(_ data: Data) throws -> (layer: Layer, text: TextLayer?, report: PSDImportReport, pixels: [UUID: PSDImport.FilePixels]) {
        let (state, report, pixels) = try PSDImport.documentWithFilePixels(from: data, limits: PSDImportTests.limits)
        let layer = try #require(state.layers.first { $0.name == "Title" })
        if case .text(let t) = layer.content { return (layer, t, report, pixels) }
        return (layer, nil, report, pixels)
    }

    static func runs(_ list: [(Int, Int, Double, (Double, Double, Double))], extra: String = "") -> [(length: Int, font: Int, size: Double, color: (Double, Double, Double), extra: String)] {
        list.map { (length: $0.0, font: $0.1, size: $0.2, color: $0.3, extra: extra) }
    }

    @Test func pointTextComesInEditableWithItsStyle() throws {
        let engine = W.engineData(text: "Sale\r", runs: Self.runs([(5, 0, 24, (1, 0, 0))]), fonts: ["Helvetica"], justification: 2)
        let (layer, text, report, pixels) = try Self.imported(Self.file(W.typeTool("Sale\r", engine: engine, transform: [2, 0, 0, 2, 100, 50])))
        let t = try #require(text, "a text layer")
        #expect(t.string == "Sale" && t.fontName == "Helvetica" && t.size == 48 && t.color == SRGBColor(1, 0, 0))
        #expect(t.alignment == .center && t.boxWidth == nil && t.transform == nil)
        // The first baseline at the anchor (100, 50), centred on it.
        let width = Double(t.layoutSize.width) - 2
        #expect(abs(t.origin.x - (100 - width / 2)) < 0.01)
        #expect(abs(t.origin.y + PSDText.firstBaseline(t) - 50) < 0.01)
        #expect(layer.formerText == nil && pixels[layer.id] != nil, "the file's pixels go to the app")
        #expect(!report.notes.contains { $0.layer == "Title" }, "\(report.notes)")
    }

    @Test func boxTextRunsAndARotation() throws {
        let words = "Big small\r"
        let engine = W.engineData(text: words, runs: Self.runs([(4, 0, 30, (0, 0, 0)), (6, 1, 12, (0, 0, 1))]), fonts: ["Helvetica", "Helvetica-Bold"],
                                  box: [0, 0, 150, 60])
        let r = 30.0 * .pi / 180
        let (_, text, _, _) = try Self.imported(Self.file(W.typeTool(words, engine: engine, transform: [cos(r), sin(r), -sin(r), cos(r), 20, 10])))
        let t = try #require(text)
        #expect(abs(t.origin.x - 20) < 1e-9 && abs(t.origin.y - 10) < 1e-9 && abs((t.boxWidth ?? 0) - 150) < 1e-9)
        let styles = try #require(t.styles)
        #expect(styles.count == 1 && styles[0].location == 4 && styles[0].length == 5)
        #expect(styles[0].fontName == "Helvetica-Bold" && styles[0].size == 12 && styles[0].color == SRGBColor(0, 0, 1))
        let m = try #require(t.transform)
        #expect(abs(m.a - cos(r)) < 1e-9 && abs(m.b - sin(r)) < 1e-9)
        let anchor = m.apply(SIMD2(20, 10))
        #expect(abs(anchor.x - 20) < 1e-9 && abs(anchor.y - 10) < 1e-9, "rotated about its anchor")
    }

    @Test func whatGlimmerDoesNotHaveIsInTheReport() throws {
        let engine = W.engineData(text: "Up\r", runs: Self.runs([(3, 0, 20, (0, 0, 0))], extra: "/FauxBold true"), fonts: ["NoSuchFont-Regular"], justification: 4)
        let (_, text, report, pixels) = try Self.imported(Self.file(W.typeTool("Up\r", engine: engine, orientation: "Vrtc", warp: "warpFish", warpValue: 30)))
        let t = try #require(text)
        #expect(t.fontName == "NoSuchFont-Regular" && t.alignment == .left)
        let notKept = try #require(report.notes.first { $0.kind == .textNotKept })
        #expect(notKept.detail == "faux bold, justified alignment, vertical text, a warp Glimmer doesn't have")
        #expect(report.notes.first { $0.kind == .textFontMissing }?.detail == "NoSuchFont-Regular")
        #expect(pixels.values.first?.missingFont == "NoSuchFont-Regular")
    }

    @Test func aWarpGlimmerHasComesWithIt() throws {
        let engine = W.engineData(text: "Arc\r", runs: Self.runs([(4, 0, 20, (0, 0, 0))]), fonts: ["Helvetica"])
        let (_, text, _, _) = try Self.imported(Self.file(W.typeTool("Arc\r", engine: engine, warp: "warpArc", warpValue: 50)))
        #expect(text?.warp == TextWarp(style: .arc, bend: 0.5))
    }

    /// Without EngineData (the block as older tests write it), or with EngineData that doesn't parse, the layer stays
    /// pixels, as before, with the "was text" note.
    @Test func unreadableTextStaysPixels() throws {
        for (name, block) in [("no EngineData", W.typeTool("Plain words")),
                              ("EngineData cut short", W.typeTool("Cut\r", engine: Data("<< /EngineDict << /Editor".utf8)))] {
            let (layer, text, report, pixels) = try Self.imported(Self.file(block))
            #expect(text == nil && pixels.isEmpty, "\(name)")
            if case .raster = layer.content {} else { Issue.record("\(name): pixels") }
            #expect(report.notes.contains { $0.kind == .wasText && $0.layer == "Title" }, "\(name)")
        }
    }
}
