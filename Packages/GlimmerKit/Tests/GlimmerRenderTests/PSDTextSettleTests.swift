import CoreGraphics
import Foundation
@testable import GlimmerCore
@testable import GlimmerRender
import PSDTestSupport
import Testing

/// A type layer becomes editable text, and where Glimmer's text looks different from the file's own pixels of it,
/// those pixels stay beside it as a hidden layer (`PSDAppearance.settleFilePixels`, 2026-11-26).
@Suite struct PSDTextSettleTests {
    typealias W = PSDTestWriter
    static let width = 200, height = 80

    static func tySh(font: String = "Helvetica") -> Data {
        let engine = W.engineData(text: "Hi\r", runs: [(3, 0, 40, (0, 0, 0), "")], fonts: [font])
        return W.typeTool("Hi\r", engine: engine, transform: [1, 0, 0, 1, 20, 55])
    }

    /// The file, its layer's pixels given as straight RGBA bytes over the whole canvas.
    static func file(_ rgba: [UInt8], font: String = "Helvetica") -> Data {
        let n = width * height
        func plane(_ c: Int) -> [UInt16] { (0..<n).map { UInt16(rgba[$0 * 4 + c]) } }
        var w = W()
        w.width = width; w.height = height
        var layer = W.Layer(name: "Title", rect: PSDFile.Rect(top: 0, left: 0, bottom: height, right: width),
                            planes: [(0, plane(0)), (1, plane(1)), (2, plane(2)), (-1, plane(3))])
        layer.extraBlocks = [("TySh", tySh(font: font))]
        w.layers = [layer]
        w.composite = [[UInt16](repeating: 255, count: n), [UInt16](repeating: 255, count: n), [UInt16](repeating: 255, count: n)]
        return w.data()
    }

    /// Glimmer's own picture of the imported text, as straight RGBA, shifted `dx` pixels to the right.
    static func glimmersPixels(shiftedBy dx: Int = 0) throws -> [UInt8] {
        let (state, _) = try PSDImport.document(from: file([UInt8](repeating: 0, count: width * height * 4)))
        let image = try ImageExporter.flattenedSRGB(state, context: try context())
        var premultiplied = [UInt8](repeating: 0, count: width * height * 4)
        premultiplied.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var out = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width where x - dx >= 0 && x - dx < width {
                let s = (y * width + x - dx) * 4, d = (y * width + x) * 4
                let a = premultiplied[s + 3]
                for c in 0..<3 { out[d + c] = a == 0 ? 0 : UInt8(min(255, Int(premultiplied[s + c]) * 255 / Int(a))) }
                out[d + 3] = a
            }
        }
        return out
    }

    static func settled(_ data: Data) throws -> (state: DocumentState, report: PSDImportReport) {
        var (state, report, pixels) = try PSDImport.documentWithFilePixels(from: data)
        PSDAppearance.settleFilePixels(&state, report: &report, filePixels: pixels, context: try context()) { "\($0) (as in the file)" }
        return (state, report)
    }

    @Test func textThatLooksTheSameKeepsNoSecondLayer() throws {
        let (state, report) = try Self.settled(Self.file(try Self.glimmersPixels()))
        #expect(state.layers.map(\.name) == ["Title"] && state.layers[0].content.kindName == "text")
        #expect(!report.notes.contains { $0.kind == .textKeptAsInFile })
    }

    @Test func textThatLooksDifferentKeepsTheFilesPixelsHiddenUnderIt() throws {
        let (state, report) = try Self.settled(Self.file(try Self.glimmersPixels(shiftedBy: 4)))
        #expect(state.layers.map(\.name) == ["Title (as in the file)", "Title"])
        #expect(!state.layers[0].isVisible && state.layers[0].content.kindName == "raster" && state.layers[1].content.kindName == "text")
        let note = try #require(report.notes.first { $0.kind == .textKeptAsInFile })
        #expect(note.layer == "Title" && note.detail?.hasSuffix(" %") == true, "\(note)")
        #expect(state.importReport?.notes.contains { $0.kind == .textKeptAsInFile } == true)
    }

    @Test func aMissingFontKeepsTheFilesPixels() throws {
        let (state, report) = try Self.settled(Self.file(try Self.glimmersPixels(), font: "NoSuchFont-Regular"))
        #expect(state.layers.map(\.name) == ["Title (as in the file)", "Title"])
        #expect(report.notes.contains { $0.kind == .textKeptAsInFile && $0.detail == "" })
        #expect(report.notes.contains { $0.kind == .textFontMissing })
    }

    /// The threshold is between what the same text gives and what text 2 px off gives (see `textThreshold`).
    @Test func theThresholdSitsBetweenTheSameAndTwoPixelsOff() throws {
        func share(_ dx: Int) throws -> Double {
            let data = Self.file(try Self.glimmersPixels(shiftedBy: dx))
            var (state, report, pixels) = try PSDImport.documentWithFilePixels(from: data)
            // Measured with a threshold of 0, so every layer is kept and its share is in the note.
            PSDAppearance.settleFilePixels(&state, report: &report, filePixels: pixels, context: try context(), threshold: 0) { $0 }
            // No note: nothing differed at all.
            guard let detail = report.notes.first(where: { $0.kind == .textKeptAsInFile })?.detail else { return 0 }
            return (Double(detail.dropLast(2)) ?? 0) / 100
        }
        let same = try share(0), off = try share(2)
        print("text compared with itself: \(same); 2 px off: \(off)")
        #expect(same < PSDAppearance.textThreshold && off > PSDAppearance.textThreshold)
    }
}
