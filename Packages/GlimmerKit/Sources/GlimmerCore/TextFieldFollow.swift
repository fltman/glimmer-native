/// What a text field's binding must take from the field, or nothing (COMFORT 83; the app's `AXValueFollower` asks).
///
/// Voice Control and dictation set a text field's AXValue. A SwiftUI `TextField` on macOS then shows the text while its
/// binding keeps the old value, because the set goes to the field's cell and never through the field editor, the only
/// path that tells the binding. The follower looks at the field after such a change and hands its text on; this decides,
/// on strings alone, whether there is anything to hand on.
public struct TextFieldFollow: Equatable, Sendable {
    /// What the field showed at the last look.
    public private(set) var lastSeen: String

    public init(_ shown: String = "") { lastSeen = shown }

    /// The field shows `shown` and the binding holds `bound`. Only a change of the field's own is taken: it shows
    /// something other than at the last look, and other than the binding. A new text in the binding that the field
    /// doesn't show yet is the app's, and is left alone.
    public mutating func adopt(shown: String, bound: String) -> String? {
        defer { lastSeen = shown }
        guard shown != lastSeen, shown != bound else { return nil }
        return shown
    }
}
