import CoreGraphics
import Foundation
import GlimmerCore
import Metal
@testable import GlimmerRender
import Testing

/// `ImageExporter.previewSRGB` (autosave's Finder and QuickLook previews, the Navigator) composites the way a
/// zoomed-out canvas does, instead of flattening the whole document at full size first (2026-11-26). It must look
/// like the full-size flatten scaled down, and its memory must not grow with the document beyond the small tiles.
@Suite struct PreviewTests {
    @Test func levelLeavesAtLeastTheSizeAsked() {
        #expect(ImageExporter.previewLevel(longSide: 8000, maxSide: 1600) == 2)   // 2000 px, then CG to 1600
        #expect(ImageExporter.previewLevel(longSide: 4000, maxSide: 1600) == 1)
        #expect(ImageExporter.previewLevel(longSide: 3200, maxSide: 1600) == 1)
        #expect(ImageExporter.previewLevel(longSide: 3199, maxSide: 1600) == 0)
        #expect(ImageExporter.previewLevel(longSide: 1000, maxSide: 1600) == 0)
        #expect(ImageExporter.previewLevel(longSide: 100_000, maxSide: 100) == 5, "never past the compositor's last level")
    }

    static func rgba(_ image: CGImage, width: Int, height: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height * 4)
        out.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return out
    }

    /// The full-size composite averaged over `factor`×`factor` blocks in linear light, then encoded as 8-bit sRGB:
    /// what mip levels are, done on the CPU. (Core Graphics scales in sRGB, which makes fine detail darker; that
    /// difference is not one the preview should be measured by.) The documents here are opaque.
    static func boxReference(_ state: DocumentState, factor: Int, _ ctx: MetalContext) throws -> [UInt8] {
        let (buffer, bytesPerRow, rect) = try DocumentCompositor(context: ctx).renderPixels(state)
        let w = rect.width / factor, h = rect.height / factor, stride = bytesPerRow / 2
        let p = buffer.contents().bindMemory(to: Float16.self, capacity: buffer.length / 2)
        func encode(_ c: Float) -> UInt8 {
            let c = min(max(c, 0), 1)
            let v = c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
            return UInt8((v * 255).rounded())
        }
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                var sum = SIMD4<Float>(repeating: 0)
                for dy in 0..<factor {
                    for dx in 0..<factor {
                        let k = (y * factor + dy) * stride + (x * factor + dx) * 4
                        sum += SIMD4(Float(p[k]), Float(p[k + 1]), Float(p[k + 2]), Float(p[k + 3]))
                    }
                }
                let m = sum / Float(factor * factor)
                let o = (y * w + x) * 4
                for c in 0..<3 { out[o + c] = encode(m.w > 0 ? m[c] / m.w : 0) }
                out[o + 3] = UInt8((min(max(m.w, 0), 1) * 255).rounded())
            }
        }
        return out
    }

    /// The preview at 512 px (detail level 2 for 2048 px, no step on the CPU) against the full-size composite
    /// box-averaged 4×4 in linear light.
    static func expectLikeFull(_ layers: [Layer], _ what: String) throws {
        let ctx = try context()
        let state = DocumentState(width: 2048, height: 1536, layers: layers)
        let preview = try ImageExporter.previewSRGB(state, maxSide: 512, context: ctx)
        #expect(preview.width == 512 && preview.height == 384, "\(what): size")
        let a = Self.rgba(preview, width: 512, height: 384), b = try Self.boxReference(state, factor: 4, ctx)
        var total = 0, worst = 0
        for i in a.indices { let d = abs(Int(a[i]) - Int(b[i])); total += d; worst = max(worst, d) }
        let mean = Double(total) / Double(a.count)
        #expect(mean < 1, "\(what): mean difference \(mean) of 255")
        #expect(worst <= 3, "\(what): largest difference \(worst) of 255 (Float16 sums and 8-bit rounding only)")
    }

    @Test func looksLikeTheFullFlattenScaledDown() throws {
        try Self.expectLikeFull([
            Layer(name: "Gradient", content: .fill(.gradient(GradientFill(start: SIMD2(0, 0), end: SIMD2(2048, 1536))))),
            solidLayer(SIMD4(0.8, 0.1, 0.1, 1), size: 1000, opacity: 0.5),
            Layer(name: "Dots", opacity: 0.3, content: .fill(.pattern(PatternFill(kind: .dots, scale: 64)))),
        ], "fills")
    }

    /// Effects sized in pixels. A reduced level is only how a tile is kept: every tile is composited at full detail
    /// (blurs, strokes, shadows, glows, noise and pattern scale in document pixels) and then mipped down, as on the
    /// zoomed-out canvas, so no layer needs to fall back to level 0. One of each kind, at the same tolerance.
    enum Sized: String, CaseIterable { case dropShadow, stroke, outerGlow, gaussianBlur, noise, finePattern, noisePattern }

    @Test(arguments: Sized.allCases)
    func pixelSizedEffectsLookTheSame(_ kind: Sized) throws {
        let background = Layer(name: "White", content: .fill(.solid(SRGBColor(1, 1, 1))))
        var shape = solidLayer(SIMD4(0.1, 0.3, 0.8, 1), size: 900)
        var effects = LayerEffects()
        switch kind {
        case .dropShadow:
            var e = ShadowEffect(); e.distance = 24; e.size = 12; effects.dropShadow = e
        case .stroke:
            var e = StrokeEffect(); e.width = 6; effects.stroke = e
        case .outerGlow:
            var e = GlowEffect(); e.size = 16; e.color = SRGBColor(1, 0.6, 0); effects.outerGlow = e
        case .gaussianBlur, .noise:
            let source = TileGrid.solid(SIMD4(0.1, 0.3, 0.8, 1), covering: PixelRect(x: 0, y: 0, width: 900, height: 900))
            var smart = SmartObject(source: source, width: 900, height: 900, transform: GlimmerCore.AffineTransform(tx: 300, ty: 200))
            smart.filters = [SmartFilter(kind == .noise ? FilterSettings(.addNoise, ["amount": 0.3]) : FilterSettings(.gaussianBlur, ["radius": 6]))]
            shape = Layer(name: "Smart", content: .smart(smart))
        case .finePattern:
            shape = Layer(name: "Fine", content: .fill(.pattern(PatternFill(kind: .checkerboard, scale: 4))))
        case .noisePattern:
            shape = Layer(name: "Noise", content: .fill(.pattern(PatternFill(kind: .noise, scale: 4))))
        }
        shape.effects = effects
        try Self.expectLikeFull([background, shape], kind.rawValue)
    }

    @Test func keepsTheSizeOfAnOddDocument() throws {
        let ctx = try context()
        let state = DocumentState(width: 1001, height: 333, layers: [solidLayer(SIMD4(0, 0.5, 1, 1), size: 1001)])
        let preview = try ImageExporter.previewSRGB(state, maxSide: 400, context: ctx)   // level 1: 501×167, then CG
        #expect(preview.width == 400 && preview.height == 133)
        let small = try ImageExporter.previewSRGB(state, maxSide: 2000, context: ctx)
        #expect(small.width == 1001 && small.height == 333, "no larger than the document")
    }

    /// Full-size composite tiles are made for one batch and then reused, whatever the document's size, and only the
    /// reduced tiles are kept.
    @Test func fullSizeTilesDoNotGrowWithTheDocument() throws {
        let ctx = try context()
        func run(_ side: Int) throws -> (full: Int, levels: Set<Int>) {
            let compositor = try DocumentCompositor(context: ctx)
            let state = DocumentState(width: side, height: side, layers: [
                Layer(name: "Fill", content: .fill(.pattern(PatternFill(kind: .checkerboard, scale: 32)))),
            ])
            _ = try ImageExporter.previewSRGB(state, maxSide: side / 8, using: compositor)
            return (compositor.fullTexturesMade, Set(compositor.cachedLevels))
        }
        let small = try run(2048), large = try run(4096)   // 64 tiles in one batch; 256 tiles in four
        #expect(small.full == large.full, "full-size tiles grew with the document: \(small.full) → \(large.full)")
        #expect(large.full <= 64)
        #expect(small.levels == [3] && large.levels == [3], "only reduced tiles are kept")
    }

    /// Autosave's 1600 px preview of 4000×3000, the old full flatten then a scale against previewSRGB (run with
    /// GLIMMER_BENCH=1; prints, asserts nothing).
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_BENCH"] != nil))
    func benchmarkPreview() throws {
        let ctx = try context()
        var shadowed = Layer(name: "Pattern", content: .fill(.pattern(PatternFill(kind: .dots, scale: 48))))
        var shadow = ShadowEffect(); shadow.distance = 20; shadow.size = 10
        shadowed.effects.dropShadow = shadow
        let state = DocumentState(width: 4000, height: 3000, layers: [
            Layer(name: "White", content: .fill(.solid(SRGBColor(1, 1, 1)))), shadowed,
        ])
        func ms(_ run: () throws -> CGImage) rethrows -> Double {
            let t0 = ContinuousClock.now
            _ = try run()
            let d = ContinuousClock.now - t0
            return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
        }
        _ = try ImageExporter.previewSRGB(state, maxSide: 200, context: ctx)   // warm up
        for round in 1...3 {
            let old = try ms { try ImageExporter.resized(try ImageExporter.flattenedSRGB(state, context: ctx), maxSide: 1600) }
            let new = try ms { try ImageExporter.previewSRGB(state, maxSide: 1600, context: ctx) }
            print("preview 4000×3000 → 1600 round \(round): flatten \(String(format: "%.1f", old)) ms, previewSRGB \(String(format: "%.1f", new)) ms")
        }
    }
}
