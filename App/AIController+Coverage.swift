import AppKit
import GlimmerAI
import GlimmerCore

/// Steps that give an agent what the window has and the operations lacked (the coverage audit, 2026-11-25;
/// AgentCoverageTests): Expand and Contract, a channel as a selection, an adjustment's settings, a pattern fill,
/// and a text layer's words.
extension AIController {
    /// The step's `target` layer (id or name), or the active one.
    private func targetLayer(_ step: AgentStep) throws -> Layer {
        let s = session
        let id: UUID
        if let key = step.string("target")?.trimmingCharacters(in: .whitespaces), !key.isEmpty {
            id = try refusing { try CanvasSteps.target(key, in: s.state.allLayers.map { (id: $0.id, name: $0.name) }) }
        } else {
            guard let active = s.state.activeLayerID else { throw StepError("There's no active layer.", reason: "unknown_layer") }
            id = active
        }
        guard let layer = s.state.layer(id: id) else { throw StepError("There's no such layer.", reason: "unknown_layer") }
        return layer
    }

    func performGrowSelection(_ step: AgentStep) throws {
        guard session.state.selection != nil else { throw StepError("There's no selection to change.", reason: "no_selection") }
        guard let radius = step.number("radius"), radius > 0, radius <= 1000 else {
            throw StepError("radius must be more than 0 and at most 1000 pixels.", reason: "out_of_range")
        }
        session.modifySelection(step.op == "expand_selection" ? .growSelection : .shrinkSelection, radius: radius)
    }

    func performLoadChannel(_ step: AgentStep) throws {
        let channels = ["rgb", "red", "green", "blue", "alpha"]
        guard let index = channels.firstIndex(of: step.string("channel") ?? "") else {
            throw StepError("channel must be one of \(channels.joined(separator: ", ")).", reason: "out_of_range")
        }
        session.loadChannelAsSelection(index)
    }

    func performUpdateAdjustment(_ step: AgentStep) throws {
        let layer = try targetLayer(step)
        guard case .adjustment(var adjustment) = layer.content else {
            throw StepError("“\(layer.name)” isn't an adjustment layer.", reason: "not_adjustment")
        }
        guard adjustment.kind.rawValue == step.string("type") else {
            throw StepError("“\(layer.name)” is a \(adjustment.kind.rawValue) adjustment, not \(step.string("type") ?? "none").", reason: "wrong_type")
        }
        let patch = Self.adjustment(adjustment.kind, step.object("params"))
        adjustment.numbers.merge(patch.numbers) { $1 }
        adjustment.flags.merge(patch.flags) { $1 }
        adjustment.colors.merge(patch.colors) { $1 }
        let id = layer.id, title = adjustment.kind.title
        session.edit(stepName("Change \(String(localized: String.LocalizationValue(title)))", english: "Change \(title)")) {
            $0.updateLayer(id) { $0.content = .adjustment(adjustment) }
        }
    }

    func performFillPattern(_ step: AgentStep) throws {
        guard let kind = PatternKind(rawValue: step.string("pattern") ?? "") else {
            throw StepError("pattern must be one of \(PatternKind.allCases.map(\.rawValue).joined(separator: ", ")).", reason: "out_of_range")
        }
        let scale = step.number("scale")
        if let scale, !(4...512).contains(scale) { throw StepError("scale must be 4…512 pixels.", reason: "out_of_range") }
        func color(_ key: String) throws -> SRGBColor? {
            guard let text = step.string(key) else { return nil }
            guard let c = parseHexColor(text) else { throw StepError("\(key) must be #RRGGBB.", reason: "invalid_color") }
            return c
        }
        session.fillWithPattern(kind: kind, scale: scale, foreground: try color("color"), background: try color("background"))
    }

    func performSetText(_ step: AgentStep) throws {
        let layer = try targetLayer(step)
        guard case .text(var text) = layer.content else { throw StepError("“\(layer.name)” isn't a text layer.", reason: "not_text") }
        guard let words = step.string("text"), !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw StepError("text must not be empty.", reason: "empty_text")
        }
        text.string = words
        text.styles = nil
        let id = layer.id
        let name = String(String(words.split(separator: "\n").first ?? "Text").prefix(32))   // as the window names it
        session.edit(stepName("Edit Text")) { $0.updateLayer(id) { $0.content = .text(text); $0.name = name } }
    }
}
