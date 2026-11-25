import Foundation
@testable import GlimmerRender
import Testing

/// Nothing Glimmer shows flashes more than three times a second (WCAG 2.3.1; SIBLINGS.md 9d56b54). A flash is a
/// pair of opposite changes, so a pixel may change at most six times in any one second. The marching ants are the
/// only thing that blinks by itself; the glow breathes once in four seconds and everything else follows the person.
@Suite struct FlashRateTests {
    static let shader = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Sources/GlimmerRender/Shaders/Composite.metal")

    /// The ants shader's dash at screen pixel p and time t (seconds), as Composite.metal computes it from the time
    /// CanvasRenderer passes (seconds × antStepsPerSecond).
    static func dash(_ p: SIMD2<Double>, _ seconds: Double) -> Bool {
        let t = Double(Float((seconds * CanvasRenderer.antStepsPerSecond).truncatingRemainder(dividingBy: 1000)))
        return fmod(floor((p.x + p.y) / 5.0 + t), 2.0) > 0.5
    }

    @Test func theShaderTakesTheTimeInStepsAsTheRendererGivesIt() throws {
        let source = try String(contentsOf: Self.shader, encoding: .utf8)
        // The formula this test samples, with no speed of its own in the shader.
        #expect(source.contains("float dash = fmod(floor((p.x + p.y) / 5.0 + time), 2.0);"), "the ants' formula changed: update this test")
    }

    @Test func noPixelOfTheMarchingAntsFlashesMoreThanThreeTimesASecond() {
        // Sampled at 1 kHz for 20 s (also across the wrap of the time at 1000 steps), at pixels along a diagonal.
        let rate = 1000.0
        var worst = 0
        for start in [0.0, 1000 / CanvasRenderer.antStepsPerSecond - 10] {
            for k in 0..<12 {
                let p = SIMD2(Double(k) * 1.7, Double(k) * 0.9)
                var changes: [Double] = []
                var last = Self.dash(p, start)
                for i in 1...Int(20 * rate) {
                    let t = start + Double(i) / rate
                    let now = Self.dash(p, t)
                    if now != last { changes.append(t) }
                    last = now
                }
                // The most changes in any window of one second.
                var j = 0
                for i in changes.indices {
                    while changes[i] - changes[j] >= 1 { j += 1 }
                    worst = max(worst, i - j + 1)
                }
            }
        }
        #expect(worst <= 6, "a pixel changed \(worst) times in one second: \(Double(worst) / 2) flashes")
        #expect(worst >= 2, "the ants still march")
    }
}
