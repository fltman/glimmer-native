import Foundation
import Testing
@testable import GlimmerCore
import PSDTestSupport

/// A layer of pixels with a vector mask keeps it: the outline becomes the layer's vector mask (a path) and its mask
/// the path drawn, by the same reader the shapes use (2026-11-26). Files built byte by byte (PSDTestWriter).
@Suite struct PSDVectorMaskTests {
    typealias W = PSDTestWriter
    static let corners = [(x: 0.25, y: 0.25), (x: 0.75, y: 0.25), (x: 0.75, y: 0.75), (x: 0.25, y: 0.75)]

    static func imported(vmsk: Data, painted: Bool = false) throws -> (layer: Layer, report: PSDImportReport) {
        let plane = [UInt16](repeating: 200, count: 64)
        var layer = W.Layer(name: "Photo", rect: PSDFile.Rect(top: 0, left: 0, bottom: 8, right: 8), planes: [(0, plane), (1, plane), (2, plane)])
        layer.extraBlocks = [("vmsk", vmsk)]
        // The painted mask hides the left half (0) and shows the right half (255).
        if painted { layer.mask = (rect: PSDFile.Rect(top: 0, left: 0, bottom: 8, right: 8), color: 0, pixels: (0..<64).map { $0 % 8 < 4 ? 0 : 255 }) }
        var w = W()
        w.width = 8; w.height = 8
        w.layers = [layer]
        w.composite = Array(repeating: Array(repeating: 0, count: 64), count: 3)
        let (state, report) = try PSDImport.document(from: w.data(), limits: PSDImportTests.limits)
        return (try #require(state.layers.first), report)
    }

    static func shown(_ mask: LayerMask?, _ x: Int, _ y: Int) -> Float {
        guard let mask else { return -1 }
        guard let tile = mask.tiles[TileCoord(0, 0)] else { return mask.defaultValue }
        return Float(tile.pixels()[(y * TileGeometry.size + x) * 4 + 3])
    }

    @Test func aPixelLayersOutlineBecomesItsVectorMask() throws {
        let (layer, report) = try Self.imported(vmsk: W.vectorMask(Self.corners))
        if case .raster = layer.content {} else { Issue.record("pixels") }
        let anchors = try #require(layer.vectorMask?.subpaths.first).anchors.map(\.point)
        #expect(anchors == [SIMD2(2, 2), SIMD2(6, 2), SIMD2(6, 6), SIMD2(2, 6)])
        #expect(layer.mask?.isEnabled == true && Self.shown(layer.mask, 4, 4) == 1 && Self.shown(layer.mask, 0, 0) == 0)
        #expect(report.notes.isEmpty, "\(report.notes)")
    }

    @Test func withAPaintedMaskTheTwoBecomeOne() throws {
        let (layer, report) = try Self.imported(vmsk: W.vectorMask(Self.corners), painted: true)
        #expect(report.notes.map(\.kind) == [.masksMerged] && layer.vectorMask == nil)
        #expect(Self.shown(layer.mask, 5, 4) == 1 && Self.shown(layer.mask, 3, 4) == 0 && Self.shown(layer.mask, 7, 7) == 0)
    }

    @Test func switchedOffItStaysSwitchedOff() throws {
        let (layer, report) = try Self.imported(vmsk: W.vectorMask(Self.corners, flags: 4))
        #expect(layer.vectorMask != nil && layer.mask?.isEnabled == false && report.notes.isEmpty)
    }

    @Test func anInvertedOutlineBecomesTheMaskTheOtherWayRound() throws {
        let (layer, report) = try Self.imported(vmsk: W.vectorMask(Self.corners, flags: 1))
        #expect(layer.vectorMask == nil && Self.shown(layer.mask, 4, 4) == 0 && Self.shown(layer.mask, 0, 0) == 1)
        #expect(report.notes.map(\.kind) == [.vectorMaskInverted])
    }

    @Test func anOutlineThatCantBeReadIsSaid() throws {
        let (layer, report) = try Self.imported(vmsk: Data([0, 0, 0, 3]))
        #expect(layer.mask == nil && layer.vectorMask == nil)
        #expect(report.notes.map(\.kind) == [.vectorMaskNotRead])
    }
}
