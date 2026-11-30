import Foundation
@testable import GlimmerRender
import Testing

/// The PSD export writes sRGB codes from a table of the linear values where the code steps up, instead of pow for
/// each channel of each pixel (a 14-layer 8K document's export took 14 s in Release, most of it there). The codes must
/// be the transfer function's own, value for value: at every step, either side of it, and anywhere between.
@Suite struct PSDExportCodeTests {
    typealias P = PSDExport.Pixels

    @Test(arguments: [255, 65_535]) func theSearchGivesTheTransferFunctionsCodes(top: Int) {
        let table = top == 255 ? P.table8 : P.table16
        let steps = table.steps
        #expect(steps.count == top)
        steps.withUnsafeBufferPointer { s in table.start.withUnsafeBufferPointer { start in
            func same(_ v: Double) -> Bool { P.code(v, s, start) == P.reference(v, top: Double(top)) }
            // At each step and the values just either side of it.
            var wrong: [Double] = []
            for v in steps where !(same(v) && same(v.nextDown) && same(v.nextUp)) { wrong.append(v) }
            #expect(wrong.isEmpty, "\(wrong.count) steps disagree, the first at \(wrong.first ?? 0)")
            // Values between, out of range too (a channel over its alpha, a negative from a filter).
            var generator = SystemRandomNumberGenerator()
            let samples = (0..<1_000_000).map { _ in Double.random(in: -0.1...1.1, using: &generator) }
            #expect(samples.allSatisfy(same))
            #expect(same(0) && same(1) && same(-1) && same(2) && same(0.0031308) && same(0.0031308.nextUp) && same(1e30))
            // Each bucket's lower edge, and just below it.
            for b in 0..<table.start.count {
                let edge = Double(b) / Double(table.start.count)
                if !(same(edge) && same(edge.nextDown)) { wrong.append(edge) }
            }
            #expect(wrong.isEmpty, "bucket edges disagree, the first at \(wrong.first ?? 0)")
        } }
    }
}
