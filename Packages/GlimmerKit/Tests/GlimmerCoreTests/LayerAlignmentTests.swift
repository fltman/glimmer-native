import Testing
@testable import GlimmerCore

/// Layer › Align: the move for each alignment, to a selection or the canvas.
@Suite struct LayerAlignmentTests {
    let content = PixelRect(x: 30, y: 40, width: 50, height: 20)
    let target = PixelRect(x: 100, y: 100, width: 200, height: 101)

    @Test func eachEdgeAndMiddleLinesUp() {
        func moved(_ a: LayerAlignment) -> PixelRect {
            let o = a.offset(content: content, to: target)
            return PixelRect(x: content.x + o.x, y: content.y + o.y, width: content.width, height: content.height)
        }
        #expect(moved(.left).x == 100 && moved(.left).y == 40)
        #expect(moved(.right).maxX == 300 && moved(.right).y == 40)
        #expect(moved(.center).x == 175, "(200 − 50) / 2 = 75 in from 100")
        #expect(moved(.top).y == 100 && moved(.top).x == 30)
        #expect(moved(.bottom).maxY == 201)
        #expect(moved(.middle).y == 140, "(101 − 20) / 2 = 40.5, rounded down")
    }

    @Test func alreadyAlignedIsNoMove() {
        let box = PixelRect(x: 0, y: 0, width: 10, height: 10)
        for a in LayerAlignment.allCases { #expect(a.offset(content: box, to: box) == .zero, "\(a)") }
    }
}
