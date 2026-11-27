import CoreGraphics
import Foundation
import ImageIO
@testable import GlimmerCore
@testable import GlimmerRender
import PSDTestSupport
import Testing

/// A smart object whose placed file is inside the document comes in as Glimmer's smart object, placed at its corners
/// (2026-11-27). A placed file the document only links to is never opened. Files built byte by byte (PSDTestWriter),
/// the placed pictures made here; not yet met: a smart object written by Photoshop.
@Suite struct PSDSmartObjectTests {
    typealias W = PSDTestWriter
    static let width = 20, height = 10
    static let placedID = "0d3c4f2e-5a8b-4c1d-9e6f-7a2b3c4d5e6f"
    static let limits = PSDFile.Limits(maxCanvasPixels: 1_000_000, maxDecodedBytes: 4_000_000)

    /// A 4 × 2 PNG: red on the left half, blue on the right.
    static func png(width: Int = 4, height: Int = 2) -> Data {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1); ctx.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        let out = NSMutableData()
        let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        CGImageDestinationFinalize(dest)
        return out as Data
    }

    /// Placed at 2…10 × 1…5: twice its size.
    static let corners: [Double] = [2, 1, 10, 1, 10, 5, 2, 5]

    /// A file with one smart object layer whose pixels are `pixels` (straight RGBA over the canvas, black by default),
    /// and the linked-layer block `entries`.
    static func file(entries: [Data], placed: Data, extra: [(String, Data)] = [], pixels: [UInt8]? = nil) -> Data {
        let n = width * height
        let rgba = pixels ?? [UInt8](repeating: 0, count: n * 4).enumerated().map { $0.offset % 4 == 3 ? 255 : 0 }
        func plane(_ c: Int) -> [UInt16] { (0..<n).map { UInt16(rgba[$0 * 4 + c]) } }
        var w = W()
        w.width = width; w.height = height
        var layer = W.Layer(name: "Placed", rect: PSDFile.Rect(top: 0, left: 0, bottom: height, right: width),
                            planes: [(0, plane(0)), (1, plane(1)), (2, plane(2)), (-1, plane(3))])
        layer.extraBlocks = (placed.isEmpty ? [] : [("SoLd", placed)]) + extra
        w.layers = [layer]
        if !entries.isEmpty { w.globalBlocks = [("lnk2", entries.reduce(Data(), +))] }
        w.composite = [[UInt16](repeating: 255, count: n), [UInt16](repeating: 255, count: n), [UInt16](repeating: 255, count: n)]
        return w.data()
    }

    static func imported(_ data: Data) throws -> (layer: Layer, report: PSDImportReport, pixels: [UUID: PSDImport.FilePixels]) {
        let (state, report, pixels) = try PSDImport.documentWithFilePixels(from: data, limits: limits)
        return (try #require(state.layers.first), report, pixels)
    }

    @Test func anEmbeddedPictureBecomesASmartObjectAtItsCorners() throws {
        let data = Self.file(entries: [W.linkedEntry(kind: "liFD", id: Self.placedID, data: Self.png())],
                             placed: W.placedLayer(placedID: Self.placedID, corners: Self.corners))
        let (layer, report, pixels) = try Self.imported(data)
        guard case .smart(let s) = layer.content else { Issue.record("not a smart object: \(layer.content.kindName)"); return }
        #expect(s.width == 4 && s.height == 2)
        let t = s.transform
        #expect(abs(t.a - 2) < 1e-9 && abs(t.d - 2) < 1e-9 && abs(t.b) < 1e-9 && abs(t.c) < 1e-9 && abs(t.tx - 2) < 1e-9 && abs(t.ty - 1) < 1e-9 && t.isAffine, "\(t)")
        #expect(report.notes.isEmpty, "\(report.notes)")
        #expect(pixels[layer.id] != nil, "the file's pixels go to the app beside it")
    }

    @Test func aPerspectiveQuadIsKept() throws {
        let quad: [Double] = [2, 1, 10, 2, 10, 4, 2, 5]
        let data = Self.file(entries: [W.linkedEntry(kind: "liFD", id: Self.placedID, data: Self.png())],
                             placed: W.placedLayer(placedID: Self.placedID, corners: quad, key: "nonAffineTransform"))
        guard case .smart(let s) = try Self.imported(data).layer.content else { Issue.record("not a smart object"); return }
        #expect(!s.transform.isAffine)
    }

    @Test func smartFiltersAndAWarpAreSaid() throws {
        let data = Self.file(entries: [W.linkedEntry(kind: "liFD", id: Self.placedID, data: Self.png())],
                             placed: W.placedLayer(placedID: Self.placedID, corners: Self.corners, filters: true, warp: "warpArc"))
        let (layer, report, _) = try Self.imported(data)
        if case .smart = layer.content {} else { Issue.record("not a smart object") }
        #expect(report.notes.map(\.kind) == [.smartObjectNotAllKept] && report.notes.first?.detail == "smart filters, warp")
    }

    /// The older 'PlLd' beside 'SoLd', with a custom warp: an even 4 × 4 mesh over 0…512, or one with a point moved.
    static func olderPlaced(bent: Bool) -> Data {
        var xs: [Double] = [], ys: [Double] = []
        for row in 0..<4 { for column in 0..<4 { xs.append(Double(column) * 512 / 3); ys.append(Double(row) * 512 / 3) } }
        if bent { ys[1] = 140 }
        func floats(_ v: [Double]) -> Data { var d = Data("#Pxl".utf8) + W.be32(UInt32(v.count)); for x in v { d.append(W.double(x)) }; return d }
        let array = W.be32(1) + W.unicode("") + W.id("rationalPoint") + W.be32(2)
            + W.id("Hrzn") + Data("UnFl".utf8) + floats(xs) + W.id("Vrtc") + Data("UnFl".utf8) + floats(ys)
        let bounds = W.descriptor("classFloatRect", [("Top ", "doub", W.double(0)), ("Left", "doub", W.double(0)), ("Btom", "doub", W.double(512)), ("Rght", "doub", W.double(512))])
        let warp = W.descriptor("warp", [("warpStyle", "enum", W.id("warpStyle") + W.id("warpCustom")), ("warpValue", "doub", W.double(0)),
                                         ("bounds", "Objc", bounds), ("customEnvelopeWarp", "Objc", W.descriptor("customEnvelopeWarp", [("meshPoints", "ObAr", array)]))])
        var d = Data("plcL".utf8) + W.be32(3) + Data([UInt8(placedID.utf8.count)]) + Data(placedID.utf8)
        d += W.be32(1) + W.be32(1) + W.be32(16) + W.be32(2)
        for v in corners { d += W.double(v) }
        return d + W.be32(0) + W.be32(16) + warp
    }

    /// Photoshop keeps a split warp in 'PlLd' while 'SoLd' says none (a sample, 2026-11-27): that is a warp too.
    @Test func aWarpOnlyInTheOlderBlockIsSaid() throws {
        let entries = [W.linkedEntry(kind: "liFD", id: Self.placedID, data: Self.png())]
        let placed = W.placedLayer(placedID: Self.placedID, corners: Self.corners)
        let (_, bentReport, _) = try Self.imported(Self.file(entries: entries, placed: placed, extra: [("PlLd", Self.olderPlaced(bent: true))]))
        #expect(bentReport.notes.map(\.kind) == [.smartObjectNotAllKept] && bentReport.notes.first?.detail == "warp", "\(bentReport.notes)")
        let (_, evenReport, _) = try Self.imported(Self.file(entries: entries, placed: placed, extra: [("PlLd", Self.olderPlaced(bent: false))]))
        #expect(evenReport.notes.isEmpty, "\(evenReport.notes)")
    }

    @Test func aLinkedFileIsNeverOpenedAndTheLayerStaysPixels() throws {
        for kind in ["liFE", "liFA"] {
            let data = Self.file(entries: [W.linkedEntry(kind: kind, id: Self.placedID, path: "/Volumes/Elsewhere/placed.png")],
                                 placed: W.placedLayer(placedID: Self.placedID, corners: Self.corners))
            let (layer, report, pixels) = try Self.imported(data)
            #expect(layer.content.kindName == "raster" && pixels.isEmpty, "\(kind)")
            #expect(report.notes.map(\.kind) == [.smartObjectLinked], "\(kind): \(report.notes)")
        }
        // 'SoLE' is the block of a linked smart object: the same, even with the file's bytes beside it.
        let linked = Self.file(entries: [W.linkedEntry(kind: "liFD", id: Self.placedID, data: Self.png())],
                               placed: Data(), extra: [("SoLE", W.placedLayer(placedID: Self.placedID, corners: Self.corners))])
        let (layer, report, _) = try Self.imported(linked)
        #expect(layer.content.kindName == "raster" && report.notes.map(\.kind) == [.smartObjectLinked], "\(report.notes)")
    }

    /// A placed Photoshop document is read by Glimmer itself, as its flattened picture only.
    @Test func aPlacedPhotoshopDocumentIsTakenAsItsFlattenedPicture() throws {
        var inner = W()
        inner.width = 4; inner.height = 2
        inner.composite = [[UInt16](repeating: 0, count: 8), [UInt16](repeating: 128, count: 8), [UInt16](repeating: 255, count: 8)]
        let picture = try #require(PSDSmartObject.picture(inner.data(), maxPixels: 1_000))
        #expect(picture.width == 4 && picture.height == 2 && picture.alphaInfo == .last)
        let data = Self.file(entries: [W.linkedEntry(kind: "liFD", id: Self.placedID, data: inner.data())],
                             placed: W.placedLayer(placedID: Self.placedID, corners: Self.corners))
        let (layer, report, _) = try Self.imported(data)
        if case .smart(let s) = layer.content { #expect(s.width == 4 && s.height == 2) } else { Issue.record("not a smart object") }
        #expect(report.notes.isEmpty, "\(report.notes)")
    }

    @Test func aPlacedFileGlimmerDoesntOpenStaysPixelsAndIsSaid() throws {
        let pdf = Data("%PDF-1.4\n1 0 obj << >> endobj\ntrailer << >>\n%%EOF\n".utf8)
        let data = Self.file(entries: [W.linkedEntry(kind: "liFD", id: Self.placedID, data: pdf)],
                             placed: W.placedLayer(placedID: Self.placedID, corners: Self.corners))
        let (layer, report, _) = try Self.imported(data)
        #expect(layer.content.kindName == "raster" && report.notes.map(\.kind) == [.smartObjectNotOpened], "\(report.notes)")
    }

    @Test func anIdWithNoPlacedFileKeepsTheOldNote() throws {
        let data = Self.file(entries: [], placed: W.placedLayer(placedID: Self.placedID, corners: Self.corners))
        let (layer, report, _) = try Self.imported(data)
        #expect(layer.content.kindName == "raster" && report.notes.map(\.kind) == [.wasSmartObject])
    }

    @Test func whereItLooksDifferentTheFilesPixelsAreKeptHiddenUnderIt() throws {
        let placed = W.placedLayer(placedID: Self.placedID, corners: Self.corners)
        let entries = [W.linkedEntry(kind: "liFD", id: Self.placedID, data: Self.png())]
        func settled(_ pixels: [UInt8]?) throws -> (DocumentState, PSDImportReport) {
            var (state, report, kept) = try PSDImport.documentWithFilePixels(from: Self.file(entries: entries, placed: placed, pixels: pixels))
            PSDAppearance.settleFilePixels(&state, report: &report, filePixels: kept, context: try context()) { "\($0) (as in the file)" }
            return (state, report)
        }
        // Glimmer's own picture of it as the file's pixels: the same, nothing kept beside it.
        let ours = try Self.glimmersPixels(entries: entries, placed: placed)
        let (same, sameReport) = try settled(ours)
        #expect(same.layers.map(\.name) == ["Placed"] && !sameReport.notes.contains { $0.kind == .smartObjectsShownAsInFile })
        if case .smart = same.layers[0].content {} else { Issue.record("the smart object shows") }
        // Black where Glimmer draws red and blue: the file's pixels show, the smart object lies hidden under them.
        let (other, otherReport) = try settled(nil)
        #expect(other.layers.map(\.name) == ["Placed (smart object, differs from the file)", "Placed"])
        if case .smart = other.layers[0].content { #expect(!other.layers[0].isVisible) } else { Issue.record("the smart object is under") }
        #expect(other.layers[1].isVisible && other.layers[1].content.kindName == "raster")
        #expect(otherReport.notes.filter { $0.kind == .smartObjectsShownAsInFile }.map(\.detail) == ["1"])
    }

    /// Glimmer's picture of the imported smart object alone, as straight RGBA.
    static func glimmersPixels(entries: [Data], placed: Data) throws -> [UInt8] {
        let (state, _) = try PSDImport.document(from: file(entries: entries, placed: placed))
        let image = try ImageExporter.flattenedSRGB(state, context: try context())
        var premultiplied = [UInt8](repeating: 0, count: width * height * 4)
        premultiplied.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var out = premultiplied
        for i in stride(from: 0, to: out.count, by: 4) where out[i + 3] > 0 {
            for c in 0..<3 { out[i + c] = UInt8(min(255, Int(premultiplied[i + c]) * 255 / Int(premultiplied[i + 3]))) }
        }
        return out
    }
}
