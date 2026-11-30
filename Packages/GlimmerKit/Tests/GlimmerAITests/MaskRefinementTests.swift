import Foundation
import Testing
@testable import GlimmerAI

/// A coarse model mask is put onto the photo's own edge (MaskRefinement): the steps around tree tops seen in
/// Select Sky on 2026-11-30 came from stretching SAM's 256² mask about ten times.
@Suite struct MaskRefinementTests {
    /// A bright "sky" above a slanted dark "ridge", 512², and the truth: 1 above the ridge, 0 below.
    static let side = 512
    static func ridge(_ x: Int) -> Double { 200 + Double(x) * 0.23 }
    static let photo: GrayImage = {
        var v = [Float](repeating: 0, count: side * side)
        for y in 0..<side { for x in 0..<side { v[y * side + x] = Double(y) < ridge(x) ? 225 : 40 } }
        return GrayImage(width: side, height: side, values: v)
    }()
    static func truth(_ x: Int, _ y: Int) -> Float { Double(y) < ridge(x) ? 1 : 0 }
    /// What a model 16 times coarser gives: each of its pixels sky or not, from the truth at its middle.
    static let coarse: GrayImage = {
        let n = side / 16
        var v = [Float](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n { v[y * n + x] = truth(x * 16 + 8, y * 16 + 8) * 255 } }
        return GrayImage(width: n, height: n, values: v)
    }()

    /// Pixels wrong by more than half 3+ px from the edge (a step), and by more than a fifth 4+ px out (a pale rim).
    static func error(_ mask: GrayImage) -> (steps: Int, rim: Int) {
        var steps = 0, rim = 0
        for y in 0..<side { for x in 0..<side {
            let e = abs(mask.values[y * side + x] / 255 - truth(x, y)), d = abs(Double(y) - ridge(x))
            if e > 0.5, d >= 3 { steps += 1 }
            if e > 0.2, d >= 4 { rim += 1 }
        } }
        return (steps, rim)
    }

    @Test func aCoarseMaskFollowsThePhotosEdge() {
        let stretched = Self.coarse.resized(width: Self.side, height: Self.side)
        let refined = MaskRefinement.refine(Self.coarse, guide: .init(Self.photo), width: Self.side, height: Self.side)
        let before = Self.error(stretched), after = Self.error(refined)
        #expect(before.steps > 500 && before.rim > 1000, "the stretched mask should show the steps: \(before)")
        #expect(after.steps == 0 && after.rim < 20, "stretched \(before), refined \(after)")
    }

    @Test func theAnswerHasTheAskedSizeAndStaysInRange() {
        let out = MaskRefinement.refine(Self.coarse, guide: .init(Self.photo), width: 700, height: 300)
        #expect(out.width == 700 && out.height == 300)
        #expect(out.values.allSatisfy { (0...255).contains($0) })
    }

    @Test func theBoxMeanRepeatsTheEdge() {
        let ones = [Float](repeating: 1, count: 9 * 7)
        #expect(MaskRefinement.box(ones, 9, 7, 3).allSatisfy { abs($0 - 1) < 1e-5 })
        var spike = [Float](repeating: 0, count: 25); spike[12] = 9
        #expect(abs(MaskRefinement.box(spike, 5, 5, 1)[12] - 1) < 1e-5)
        #expect(abs(MaskRefinement.box(spike, 5, 5, 1)[0]) < 1e-5)
    }
}
