import CoreGraphics
import Foundation
import GlimmerAI
import GlimmerCore
@testable import GlimmerRender
import Testing

/// Auto Color and Auto Enhance look at a 1024 px composite (`ImageExporter.previewSRGB`) instead of the full-size
/// flatten (2026-11-26). That is a deliberate change: the small picture is a box downscale in linear light, not
/// Core Graphics' downscale in sRGB. On a natural-looking picture the measurements must stay where they were.
@Suite struct SmallAnalysisTests {
    /// A made-up landscape, 2048 × 1536: a sky from deep to pale blue, a sun, two hills, soft blotches from 20 to
    /// 140 px (no fine pattern), and a warm cast over all of it. Drawn from a fixed seed, so it is the same every run.
    static func landscape() throws -> DocumentState {
        let w = 2048, h = 1536
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
        // CG's origin is at the bottom: the sky is the upper part.
        let sky = CGGradient(colorsSpace: space, colors: [color(0.75, 0.85, 0.95), color(0.15, 0.35, 0.7)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: Double(h) * 0.45), end: CGPoint(x: 0, y: Double(h)), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        let sun = CGGradient(colorsSpace: space, colors: [color(1, 0.97, 0.85), color(1, 0.9, 0.6, 0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(sun, startCenter: CGPoint(x: 1500, y: 1250), startRadius: 0, endCenter: CGPoint(x: 1500, y: 1250), endRadius: 220, options: [])
        for (base, peak, top, bottom) in [(0.55, 0.62, color(0.35, 0.55, 0.25), color(0.2, 0.35, 0.15)),
                                          (0.3, 0.45, color(0.5, 0.4, 0.25), color(0.3, 0.22, 0.12))] {
            let hill = CGMutablePath()
            hill.move(to: CGPoint(x: 0, y: 0))
            hill.addLine(to: CGPoint(x: 0, y: Double(h) * base))
            hill.addCurve(to: CGPoint(x: Double(w), y: Double(h) * base * 0.8),
                          control1: CGPoint(x: Double(w) * 0.3, y: Double(h) * peak), control2: CGPoint(x: Double(w) * 0.7, y: Double(h) * base * 0.6))
            hill.addLine(to: CGPoint(x: Double(w), y: 0))
            hill.closeSubpath()
            ctx.saveGState()
            ctx.addPath(hill); ctx.clip()
            let g = CGGradient(colorsSpace: space, colors: [bottom, top] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: Double(h) * peak), options: [])
            ctx.restoreGState()
        }
        var seed: UInt64 = 0x5EED
        func next() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
        for _ in 0..<600 {
            let r = 10 + next() * 60
            let light = next() < 0.5
            ctx.setFillColor(light ? color(1, 1, 0.9, 0.08 + next() * 0.1) : color(0.05, 0.1, 0.05, 0.08 + next() * 0.12))
            ctx.fillEllipse(in: CGRect(x: next() * Double(w), y: next() * Double(h) * 0.6, width: r * 2, height: r * 1.4))
        }
        ctx.setBlendMode(.multiply)
        ctx.setFillColor(color(1, 0.88, 0.7))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let image = try #require(ctx.makeImage())
        return DocumentState(width: w, height: h, layers: [Layer(name: "Landscape", content: .raster(try ImageImporter.tiles(from: image)))])
    }

    @Test func autoColorAndAutoEnhanceMeasureTheSame() throws {
        let ctx = try context()
        let state = try Self.landscape()
        let full = try ImageExporter.flattenedSRGB(state, context: ctx)   // what they looked at before
        let small = try ImageExporter.previewSRGB(state, maxSide: 1024, context: ctx)
        #expect(small.width == 1024 && small.height == 768)

        // Auto Color: the cast of the neutrals (SmartAnalysis.colorCast), and whether it is corrected.
        let before = try #require(SmartAnalysis.colorCast(full)), after = try #require(SmartAnalysis.colorCast(small))
        for c in 0..<3 { #expect(abs(before[c] - after[c]) <= 0.005, "cast channel \(c): \(before[c]) → \(after[c])") }
        #expect(SmartAnalysis.isNoticeableCast(before, threshold: 0.012) == SmartAnalysis.isNoticeableCast(after, threshold: 0.012))

        // Auto Enhance: the recipe's curve, vibrance and cast.
        let old = SmartAnalysis.enhanceRecipe(for: full), new = SmartAnalysis.enhanceRecipe(for: small)
        for i in 0...20 {
            let t = Double(i) / 20
            let a = CurveMath.evaluate(old.curve, at: t), b = CurveMath.evaluate(new.curve, at: t)
            #expect(abs(a - b) <= 0.02, "curve at \(t): \(a) → \(b)")
        }
        #expect(abs(old.vibrance - new.vibrance) <= 0.03, "vibrance \(old.vibrance) → \(new.vibrance)")
        #expect(old.correctsCast == new.correctsCast && old.isNoticeable == new.isNoticeable)
    }
}
