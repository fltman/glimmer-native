import Foundation
import Testing
@testable import GlimmerCore
import PSDTestSupport

/// A gradient fill layer ('GdFl') comes in as Glimmer's gradient fill (2026-11-27), laid out as the coordinator approved:
/// on the shape's outline or the canvas, centred, the half-length the box's extent along the angle times the scale.
/// Files built byte by byte (PSDTestWriter); not yet met: a gradient fill written by Photoshop.
@Suite struct PSDGradientTests {
    typealias W = PSDTestWriter
    static let violet = (location: 0, red: 41.0, green: 10.0, blue: 89.0, midpoint: 50)
    static let orange = (location: 4096, red: 255.0, green: 124.0, blue: 0.0, midpoint: 50)

    static func imported(_ blocks: [(String, Data)], width: Int = 100, height: Int = 60) throws -> (layers: [Layer], report: PSDImportReport) {
        var w = W()
        w.width = width; w.height = height
        var layer = W.Layer(name: "Gradient Fill 1", rect: PSDFile.Rect(top: 0, left: 0, bottom: 0, right: 0))
        layer.extraBlocks = blocks
        w.layers = [layer]
        w.composite = Array(repeating: Array(repeating: 0, count: width * height), count: 3)
        let (state, report) = try PSDImport.document(from: w.data(), limits: PSDImportTests.limits)
        return (state.layers, report)
    }

    static func gradient(_ layers: [Layer]) throws -> GradientFill {
        let layer = try #require(layers.first)
        guard case .fill(.gradient(let g)) = layer.content else { throw Failure("not a gradient fill: \(layer.content.kindName)") }
        return g
    }
    struct Failure: Error, CustomStringConvertible { let description: String; init(_ d: String) { description = d } }

    static func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool { abs(a.x - b.x) < 1e-6 && abs(a.y - b.y) < 1e-6 }

    @Test func aLinearGradientAt30DegreesSpansTheCanvasAlongItsAngle() throws {
        let (layers, report) = try Self.imported([("GdFl", W.gradientFill(colors: [Self.violet, Self.orange], angle: 30))])
        let g = try Self.gradient(layers)
        // 100 × 60: the extent along 30° is 100·cos 30° + 60·sin 30°, half of it either side of the centre (50, 30).
        let a = 30 * Double.pi / 180, half = (100 * cos(a) + 60 * sin(a)) / 2, dir = SIMD2(cos(a), -sin(a))
        #expect(g.style == .linear && !g.reverse)
        #expect(Self.near(g.start, SIMD2(50, 30) - dir * half) && Self.near(g.end, SIMD2(50, 30) + dir * half), "\(g.start) \(g.end)")
        #expect(g.stops == [GradientStop(0, SRGBColor(41 / 255, 10 / 255, 89 / 255)), GradientStop(1, SRGBColor(1, 124 / 255, 0))])
        #expect(report.notes.isEmpty, "\(report.notes)")
    }

    @Test func aRadialGradientRunsFromTheCentreOut() throws {
        let (layers, report) = try Self.imported([("GdFl", W.gradientFill(colors: [Self.violet, Self.orange], type: "Rdl ", angle: 90))])
        let g = try Self.gradient(layers)
        // At 90° the extent is the height, 60: a radius of 30, upwards.
        #expect(g.style == .radial && Self.near(g.start, SIMD2(50, 30)) && Self.near(g.end, SIMD2(50, 0)), "\(g.start) \(g.end)")
        #expect(report.notes.isEmpty)
    }

    @Test func reverseScaleAndOffsetAreKept() throws {
        let block = W.gradientFill(colors: [Self.violet, Self.orange], angle: 0, scale: 50, reverse: true, offset: (10, -20))
        let g = try Self.gradient(try Self.imported([("GdFl", block)]).layers)
        // The centre moves by 10 % of the width and −20 % of the height; at 0° the half-length is half the width, halved.
        #expect(g.reverse && Self.near(g.start, SIMD2(60 - 25, 18)) && Self.near(g.end, SIMD2(60 + 25, 18)), "\(g.start) \(g.end)")
    }

    @Test func transparencyStopsAreMergedWithTheColourStops() throws {
        let block = W.gradientFill(colors: [Self.violet, Self.orange], opacities: [(0, 100, 50), (2048, 0, 50), (4096, 100, 50)])
        let g = try Self.gradient(try Self.imported([("GdFl", block)]).layers)
        #expect(g.stops.map(\.position) == [0, 0.5, 1] && g.stops.map(\.opacity) == [1, 0, 1])
        let middle = g.stops[1].color
        #expect(abs(middle.r - (41 + 255) / 2 / 255) < 1e-9 && abs(middle.b - 89.0 / 2 / 255) < 1e-9)
    }

    @Test func stylesGlimmerLacksBecomeLinearAndAreSaid() throws {
        for (type, name) in [("Angl", "Angle"), ("Rflc", "Reflected"), ("Dmnd", "Diamond")] {
            let (layers, report) = try Self.imported([("GdFl", W.gradientFill(colors: [Self.violet, Self.orange], type: type))])
            #expect(try Self.gradient(layers).style == .linear)
            #expect(report.notes.map(\.kind) == [.gradientStyleBecameLinear] && report.notes.first?.detail == name && !report.looksTheSame)
        }
    }

    @Test func aMidpointOffHalfwayBendsTheGradientAndIsSaid() throws {
        var bent = Self.orange
        bent.midpoint = 25
        let (layers, report) = try Self.imported([("GdFl", W.gradientFill(colors: [Self.violet, bent]))])
        let g = try Self.gradient(layers)
        #expect(g.stops.map(\.position) == [0, 0.25, 1])
        #expect(abs(g.stops[1].color.g - (10 + 124) / 2 / 255) < 1e-9)
        #expect(report.notes.map(\.kind) == [.gradientDrawnOtherwise] && report.notes.first?.detail == "midpoints")
    }

    @Test func aShapeWithAGradientIsLaidOnItsOutlineUnlessNotAligned() throws {
        let corners = [(x: 0.25, y: 0.25), (x: 0.75, y: 0.25), (x: 0.75, y: 0.75), (x: 0.25, y: 0.75)]
        let (layers, report) = try Self.imported([("GdFl", W.gradientFill(colors: [Self.violet, Self.orange], angle: 0)), ("vmsk", W.vectorMask(corners))])
        let g = try Self.gradient(layers)
        // The outline is 25…75 × 15…45: at 0° the gradient runs across it.
        #expect(Self.near(g.start, SIMD2(25, 30)) && Self.near(g.end, SIMD2(75, 30)), "\(g.start) \(g.end)")
        #expect(layers.first?.vectorMask != nil && report.notes.isEmpty)
        let canvasWide = try Self.gradient(try Self.imported([("GdFl", W.gradientFill(colors: [Self.violet, Self.orange], angle: 0, align: false)),
                                                               ("vmsk", W.vectorMask(corners))]).layers)
        #expect(Self.near(canvasWide.start, SIMD2(0, 30)) && Self.near(canvasWide.end, SIMD2(100, 30)))
    }

    @Test func aNoiseGradientIsLeftOutAndSaidOnce() throws {
        let (layers, report) = try Self.imported([("GdFl", W.gradientFill(colors: [Self.violet, Self.orange], form: "ClNs"))])
        #expect(layers.isEmpty)
        #expect(report.notes.map(\.kind) == [.fillLeftOut] && report.notes.first?.detail == "noise gradient")
    }

    @Test func aGradientThatCantBeReadIsLeftOutAsBefore() throws {
        let (layers, report) = try Self.imported([("GdFl", W.be32(16) + W.descriptor("null", [("Angl", "doub", W.double(90))]))])
        #expect(layers.isEmpty && report.notes.map(\.kind) == [.fillLeftOut] && report.notes.first?.detail == "gradient")
    }
}
