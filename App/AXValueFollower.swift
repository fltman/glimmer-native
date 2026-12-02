import AppKit
import GlimmerCore
import SwiftUI

// A TEXT SET THROUGH ACCESSIBILITY REACHES THE FIELD'S BINDING (COMFORT 83, found in Flimmer, its fix 861b7ff).
//
// Voice Control, dictation and other assistive apps write a text field's text by setting its AXValue. A SwiftUI
// `TextField` on macOS is an NSTextField whose cell is the accessibility element; an AX set calls the cell's
// accessibility setter, which sets the cell's string. No field editor is involved, so the field's delegate (SwiftUI's
// coordinator) never gets `controlTextDidChange(_:)`, the one place it writes the binding while text changes. The field
// shows the new text and the binding keeps the old one: New Document made 1920 × 1080 with 777 showing as the height,
// and Image Size's Resize kept the old size (scripts/test-ax-value.sh). Typing works, because keys go through the field
// editor, and so does an AX set while the field is being edited.
//
// `.followsAccessibilityValue($text)` puts a view without size, clicks or accessibility behind the field. It finds the
// field (the editable NSTextField under the same frame) and, while the field isn't being edited, hands on a text the
// field changed by itself the way typing does: it tells the field's delegate `controlTextDidChange(_:)`, and writes the
// binding itself only if the delegate didn't take it. It looks on the next turn of the main queue after the cell's
// string changes (an AX set) or the control's does, so a button pressed straight after already has the text.
// `TextFieldFollow` decides, and never undoes a text the app put into the binding. Every TextField bound to a string has
// it, and so does every SecureField (the key fields: the same fault, seen in Jämmer and Drömmer) and every TextField bound
// to a number through a format (ComfortRulesTests holds the app to all three).

extension View {
    /// The binding follows a text that an assistive app sets as the field's AXValue (see above). Put it on the
    /// `TextField` bound to `text`, in its own modifier chain.
    func followsAccessibilityValue(_ text: Binding<String>) -> some View {
        background(AXValueFollower(text: text))
    }

    /// The same for a `TextField(value:format:)`: the field's text is read and parsed with its own format. Its binding
    /// takes a typed value only when editing ends, so an AX-set text is parsed and written here (the fallback in
    /// `check()`); a text that doesn't parse leaves the value alone, as typing it and pressing Return would.
    func followsAccessibilityValue<F: ParseableFormatStyle>(_ value: Binding<F.FormatInput>, format: F) -> some View
    where F.FormatOutput == String {
        followsAccessibilityValue(Binding(get: { format.format(value.wrappedValue) },
                                          set: { if let parsed = try? format.parseStrategy.parse($0) { value.wrappedValue = parsed } }))
    }
}

struct AXValueFollower: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> AXValueFollowerView {
        let view = AXValueFollowerView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: AXValueFollowerView, context: Context) {
        view.read = { text }
        view.write = { text = $0 }
    }
}

final class AXValueFollowerView: NSView {
    var read: () -> String = { "" }
    var write: (String) -> Void = { _ in }
    private var follow = TextFieldFollow()
    private weak var field: NSTextField?
    private var observations: [NSKeyValueObservation] = []

    /// Lets a key-value observer, which may be called on any thread, queue a look without holding the view.
    private final class Handle: @unchecked Sendable {
        weak var view: AXValueFollowerView?
        init(_ view: AXValueFollowerView) { self.view = view }
        func lookSoon() { DispatchQueue.main.async { MainActor.assumeIsolated { _ = self.view?.check() } } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // Never in the way: no clicks, no accessibility element of its own.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observations = []
        field = nil
        guard window != nil else { return }
        // Found once the field is laid out, so a text set right away is seen as a change.
        Handle(self).lookSoon()
    }

    /// One look: finds the field when it isn't known yet, and hands on its own change, if any. Returns what the
    /// binding was given.
    @discardableResult
    func check() -> String? {
        guard let field = field ?? attach() else { return nil }
        // While the field is edited its editor tells the binding itself (and an input method may be composing):
        // nothing is taken then, and what the binding holds is what was last seen.
        if field.currentEditor() != nil {
            _ = follow.adopt(shown: read(), bound: read())
            return nil
        }
        guard let taken = follow.adopt(shown: field.stringValue, bound: read()) else { return nil }
        // The way typing hands it on: the delegate hears that the field's text changed and reads it from the field.
        // Only if it didn't take it (a field without SwiftUI's delegate) is the binding written here.
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        if read() != taken { write(taken) }
        return taken
    }

    private func attach() -> NSTextField? {
        guard let found = Self.field(under: self) else { return nil }
        field = found
        follow = TextFieldFollow(found.stringValue)
        let handle = Handle(self)
        // Neither is observed asking for values. While a field is edited, -[NSCell stringValue] brings the cell up to
        // date from the field editor by calling its own setter, so an observer that asks for the new value reads
        // stringValue inside its own change and sets it again without end (Flimmer's guest crashed so, a stack
        // overflow when a focused field's text was read). The look is queued, never made inside the change, and it
        // takes nothing while the field is edited.
        observations = [found.observe(\.stringValue, options: []) { _, _ in handle.lookSoon() }]
        if let cell = found.cell {
            observations.append(cell.observe(\.stringValue, options: []) { _, _ in handle.lookSoon() })
        }
        return found
    }

    /// The editable text field under the same frame as `view`: of the nearest ancestor that holds any, the one that
    /// covers most of `view` (not one inside `view`).
    static func field(under view: NSView) -> NSTextField? {
        let frame = view.convert(view.bounds, to: nil)
        var ancestor = view.superview
        while let current = ancestor {
            var best: NSTextField?
            var bestArea: CGFloat = 0
            for field in textFields(in: current) where field.isEditable && !field.isDescendant(of: view) {
                let overlap = field.convert(field.bounds, to: nil).intersection(frame)
                guard !overlap.isNull else { continue }
                let area = overlap.width * overlap.height
                if area > bestArea { best = field; bestArea = area }
            }
            if let best { return best }
            ancestor = current.superview
        }
        return nil
    }

    private static func textFields(in view: NSView) -> [NSTextField] {
        view.subviews.flatMap { sub -> [NSTextField] in
            (sub as? NSTextField).map { [$0] + textFields(in: sub) } ?? textFields(in: sub)
        }
    }
}
