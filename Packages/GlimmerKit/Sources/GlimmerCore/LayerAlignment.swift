import Foundation

/// Layer › Align (Photoshop's Align to Selection, or to the canvas when nothing is selected): how far a layer's content
/// moves so that one of its edges, or its middle, lines up with the target's.
public enum LayerAlignment: String, CaseIterable, Sendable {
    case left, center, right, top, middle, bottom

    /// The menu's name (Photoshop's Layer › Align, said in full so it stands alone in ⌘K).
    public var title: String {
        switch self {
        case .left: "Align Left Edges"
        case .center: "Align Horizontal Centers"
        case .right: "Align Right Edges"
        case .top: "Align Top Edges"
        case .middle: "Align Vertical Centers"
        case .bottom: "Align Bottom Edges"
        }
    }

    /// The move, in whole pixels, that lines `content` up with `target`. A middle that falls between two pixels rounds
    /// towards the top left, as Photoshop's does.
    public func offset(content: PixelRect, to target: PixelRect) -> SIMD2<Int> {
        func mid(_ start: Int, _ length: Int, _ tStart: Int, _ tLength: Int) -> Int {
            Int((Double(tStart) + Double(tLength - length) / 2).rounded(.down)) - start
        }
        switch self {
        case .left: return SIMD2(target.x - content.x, 0)
        case .center: return SIMD2(mid(content.x, content.width, target.x, target.width), 0)
        case .right: return SIMD2(target.maxX - content.maxX, 0)
        case .top: return SIMD2(0, target.y - content.y)
        case .middle: return SIMD2(0, mid(content.y, content.height, target.y, target.height))
        case .bottom: return SIMD2(0, target.maxY - content.maxY)
        }
    }
}
