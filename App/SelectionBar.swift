import GlimmerCore
import SwiftUI

/// A small bar that follows the selection: describe what to put there, remove
/// what's in it, or adjust the selection, without a trip to the menus.
struct SelectionBar: View {
    @Bindable var session: EditorSession
    /// Read so the bar follows the picture service chosen in Settings at once (its key follows through KeyChanges).
    @AppStorage(AIController.imageProviderKey) private var imageChoice = "openrouter"
    let viewSize: CGSize

    /// Kept by the AI controller: it survives Deselect and comes back with the next selection, and
    /// it isn't cleared while the paid question is still open (COMFORT.md 57).
    private var prompt: String {
        get { session.ai.drafts["selection.prompt", default: ""] }
        nonmutating set { session.ai.drafts["selection.prompt"] = newValue }
    }
    @FocusState private var promptFocused: Bool

    static let showKey = "canvas.showSelectionBar"

    /// The selection's bounds in view coordinates (nil when there's nothing to show).
    private var anchor: CGRect? {
        guard let selection = session.state.selection, let b = selection.bounds(in: session.state.bounds) else { return nil }
        let t = session.canvas.transform
        let corners = [SIMD2(Double(b.x), Double(b.y)), SIMD2(Double(b.maxX), Double(b.y)),
                       SIMD2(Double(b.x), Double(b.maxY)), SIMD2(Double(b.maxX), Double(b.maxY))].map(t.viewPoint(fromDocument:))
        let xs = corners.map(\.x), ys = corners.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }

    private var isHidden: Bool {
        session.transformSession != nil || session.cropSession != nil || session.liquify != nil
            || session.filterDialog != nil || session.isPaletteOpen || session.editingText != nil
    }

    var body: some View {
        if !isHidden, let rect = anchor {
            let width = 430.0, height = 40.0
            // Below the selection when there's room, otherwise above, otherwise inside its bottom edge.
            let below = rect.maxY + 12 + height / 2
            let above = rect.minY - 12 - height / 2
            let y = below + height / 2 < viewSize.height - 56 ? below : (above - height / 2 > 56 ? above : viewSize.height - 56 - height)
            let x = min(max(rect.midX, width / 2 + 12), max(viewSize.width - width / 2 - 12, width / 2 + 12))
            bar
                .frame(width: width, height: height)
                .panelSurface(cornerRadius: 10)
                .position(x: x, y: y)
                .transition(.opacity)
        }
    }

    /// Generating and removing go to the picture service chosen in Settings, so they need its key, not OpenRouter's
    /// (there is no route on this Mac for them; Heal is the free one beside them).
    private var hasPictureKey: Bool { _ = imageChoice; return AIController.hasImageKey }

    private var bar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(.secondary)
            TextField("Describe what to add here…", text: Binding(get: { prompt }, set: { prompt = $0 }))
                .followsAccessibilityValue(Binding(get: { prompt }, set: { prompt = $0 }))
                .accessibilityLabel("Generative Fill prompt")
                .textFieldStyle(.plain)
                .focused($promptFocused)
                .onSubmit(generate)
                .disabled(!hasPictureKey)
            if !prompt.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Generate", action: generate).buttonStyle(.borderedProminent).controlSize(.small)
                    .needsUnknownPriceTick()
                    .help(AIController.unknownPriceAgreed ? "Fill the selection from the prompt" : "The price is not known in advance. Tick that you know in Settings › AI.")
            } else {
                Button("Remove", systemImage: "eraser") {
                    session.ai.fill(mode: .remove, prompt: "", reference: nil)
                }
                .help(!hasPictureKey ? Text("Add your \(AIController.imageProvider.name) key in Settings › AI")
                      : AIController.unknownPriceAgreed ? Text("Remove what's inside the selection") : Text("The price is not known in advance. Tick that you know in Settings › AI."))
                .disabled(!hasPictureKey)
                .needsUnknownPriceTick()
                #if GLIMMER_HEAL
                Button("Heal", systemImage: "bandage") { session.perform(.healSelection) }
                    .help("Fill the selection from what surrounds it (on this Mac, free)")
                #endif
                Divider().frame(height: 18)
                Button("Invert", systemImage: "circle.righthalf.filled") { session.perform(.invertSelection) }
                    .help(commandHelp("Select Inverse", .invertSelection))
                Button("Feather", systemImage: "circle.dotted") { session.perform(.featherSelection) }
                    .help("Feather the selection")
                Button("Deselect", systemImage: "xmark") { session.perform(.deselect) }
                    .help("Deselect (⌘D)")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
    }

    private func generate() {
        let text = prompt.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        session.ai.fill(mode: .fill, prompt: text, reference: nil)
        // Cleared once the job has started; while the paid question asks, the text stays (Cancel keeps it).
        if session.ai.paidQuestion == nil { prompt = "" }
        promptFocused = false
    }
}
