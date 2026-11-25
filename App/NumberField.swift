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
        TextField(title, text: Binding(
            get: { typed ?? String(value) },
            set: { text in
                typed = text
                if let v = Int(text.trimmingCharacters(in: .whitespaces)) { value = v }
            }))
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                let delta = (press.key == .upArrow ? 1 : -1) * (press.modifiers.contains(.shift) ? 10 * step : step)
                value = min(max(value + delta, range.lowerBound), range.upperBound)
                typed = nil
                return .handled
            }
            .onSubmit { typed = nil }
            .onChange(of: value) { _, v in if Int(typed ?? "") != v { typed = nil } }
    }
}
