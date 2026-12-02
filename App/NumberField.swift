import SwiftUI

/// A whole-number field that takes effect as you type (a sheet's checks and linked fields follow at once,
/// not only after Return or Tab), and steps with ↑/↓, ten at a time with ⇧ (SIBLINGS.md, "Komfort":
/// number fields take typing and arrow keys and update as you type). What isn't a number yet is kept as
/// typed and leaves the value alone; Return shows the value again.
struct NumberField: View {
    let title: LocalizedStringKey
    @Binding var value: Int
    /// The arrow keys stay within this; typing may go outside, for the sheet to say why it can't be used.
    var range: ClosedRange<Int> = 1...30000
    var step = 1
    @State private var typed: String?

    var body: some View {
        let text = Binding(
            get: { typed ?? String(value) },
            set: { (text: String) in
                typed = text
                if let v = Int(text.trimmingCharacters(in: .whitespaces)) { value = v }
            })
        TextField(title, text: text)
            .followsAccessibilityValue(text)
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                let delta = (press.key == .upArrow ? 1 : -1) * (press.modifiers.contains(.shift) ? 10 * step : step)
                value = min(max(value + delta, range.lowerBound), range.upperBound)
                typed = nil
                return .handled
            }
            .onSubmit { typed = nil }
            .onChange(of: value) { _, v in if Int(typed ?? "") != v { typed = nil } }
            // Its name for VoiceOver also where no label stands beside it (the Layers panel's Opacity): a
            // placeholder alone is not a name (test-accessibility.sh, 2026-11-25).
            .accessibilityLabel(Text(title))
    }
}

/// A number with one decimal that takes effect on Return or when the field is left; Esc drops what was
/// typed and shows the value again, and does nothing else (COMFORT.md 43: it used to cancel the transform).
struct DecimalField: View {
    let title: LocalizedStringKey
    let value: Double
    let set: (Double) -> Void
    @State private var typed: String?
    @FocusState private var focused: Bool

    private var shown: String { value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) }

    var body: some View {
        TextField(title, text: Binding(get: { typed ?? shown }, set: { typed = $0 }))
            .followsAccessibilityValue(Binding(get: { typed ?? shown }, set: { typed = $0 }))
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .focused($focused)
            .onSubmit(apply)
            .onExitCommand { typed = nil }
            .onChange(of: focused) { _, now in if !now { apply() } }
            .accessibilityLabel(Text(title))   // labels hidden: the name for VoiceOver all the same
    }

    private func apply() {
        defer { typed = nil }
        guard let text = typed?.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces),
              let v = Double(text) else { return }
        set(v)
    }
}
