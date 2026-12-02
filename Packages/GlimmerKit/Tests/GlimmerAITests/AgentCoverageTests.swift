import Foundation
import GlimmerCore
import Testing
@testable import GlimmerAI

/// An agent has the same command of Glimmer as a person (the coordinator's audit, 2026-11-25, after Anders found
/// Jämmer's agent short of its own app): every command in the window is reachable through the agent API, or has a
/// written reason why not. A new command with neither fails here.
@Suite struct AgentCoverageTests {
    /// Commands an agent reaches through a dedicated operation or route rather than `run_command`.
    static let byOperation: [String: String] = [
        "file.placeImage": "POST /documents/{id}/layers (add_image)",
        "file.export": "POST /documents/{id}/export",
        "file.exportPNG": "POST /documents/{id}/export",
        "file.exportForWeb": "POST /documents/{id}/export (format, quality, maxBytes)",
        "file.new": "POST /documents (blank)",
        "file.open": "POST /documents",
        "edit.undo": "POST /documents/{id}/undo",
        "edit.redo": "POST /documents/{id}/redo",
        "layer.style": "add_layer_effect",
        "select.feather": "feather_selection",
        "select.grow": "expand_selection",
        "select.shrink": "contract_selection",
        "select.border": "border_selection",
        "image.rotateArbitrary": "rotate_canvas",
        "select.smooth": "smooth_selection",
        "edit.fillPattern": "fill_pattern",
        "edit.strokeSelection": "stroke_selection",
        "file.importReport": "GET /documents/{id} (importReport)",
        "edit.fillForeground": "fill",
        "edit.fillBackground": "fill",
        "edit.clear": "clear_selection",
        "color.swap": "set_foreground and set_background",
        "color.default": "set_foreground and set_background",
        "filter.repeat": "apply_filter (the same filter again)",
        "edit.transform": "transform_layer",
        "image.crop": "crop",
        "image.canvasSize": "resize_canvas",
        "image.size": "resize_image",
        "layer.developRaw": "develop_raw",
        "edit.heal": "heal_selection",
        "ai.generate": "generate_layer",
        "ai.edit": "image_edit_composite",
        "ai.fill": "inpaint_selection",
        "ai.remove": "inpaint_selection",
        "ai.cutout": "remove_background",
        "ai.upscale": "upscale",
        "ai.presets": "apply_preset",
        "ai.expand": "expand_canvas",
        "ai.relight": "relight",
        "ai.reflections": "remove_reflections",
        "ai.harmonize": "harmonize",
        "ai.colorMatch": "match_color",
        "ai.lensBlur": "lens_blur",
        "edit.copyImageText": "read_text (the words in the step's info, not on the clipboard)",
        "layer.fill.solid": "add_fill_layer",
        "layer.fill.gradient": "add_fill_layer",
        "layer.fill.pattern": "add_fill_layer",
        "file.exportWebProject": "POST /documents/{id}/export (format aips)",
    ]

    /// Commands deliberately left out, with the reason, in the words of SIBLINGS.md's accepted reasons.
    static let notForAgents: [String: String] = [
        "edit.copy": "writes the person's clipboard; GET /documents/{id}/image returns the picture instead",
        "edit.cut": "writes the person's clipboard; GET /documents/{id}/image returns the picture, clear_selection erases",
        "edit.paste": "reads the person's clipboard; POST /documents/{id}/layers (add_image) takes the image instead",
        "edit.pasteInto": "reads the person's clipboard; add_image, then run_command layer.mask.revealAll with the selection (Reveal Selection), does it instead",
        "brush.smaller": "a gesture that means something only with a pointer (the brush)",
        "brush.larger": "a gesture that means something only with a pointer (the brush)",
        "filter.liquify": "a gesture that means something only with a pointer",
        "file.batch": "needs files or folders the person picks in a panel; an agent opens each document itself",
        "ai.assistant": "only shows a view (the assistant is itself the agent's counterpart)",
        "ai.distractions": "a paid text request whose answer is a list for the person",
    ]

    /// Commands with no way in yet and no reason: the gaps the audit found. This list only shrinks.
    static let knownGaps: Set<String> = [
    ]

    /// Controls in the panels that are not commands of the registry, and the operation that does each.
    static let panelControls: [String: String] = [
        "Properties panel: an adjustment layer's settings": "update_adjustment",
        "Channels panel: Load as Selection": "load_channel",
        "Text editor on the canvas: the words": "set_text",
        "Layers panel: opacity, blend mode, visibility, name": "set_layer",
        "Layers panel: choosing a layer": "select_layer",
        "Gradient tool: a gradient across the canvas": "add_fill_layer",
        "Shape tool: a shape layer": "add_shape",
        "Pen tool: a path": "add_path",
        "Paths panel: Fill": "fill_path",
        "Paths panel: Stroke": "stroke_path",
        "Paths panel: Selection": "path_to_selection",
        "Paths panel: rename": "rename_path",
        "Paths panel: Delete": "delete_path",
        "Paths panel: Type on Path": "type_on_path",
        "Edit › Copy Text in Image's words": "read_text",
    ]

    /// Panel controls and tools with no operation yet: the audit's gaps outside the registry. This list only shrinks.
    static let knownPanelGaps: Set<String> = [
    ]

    @Test func panelControlsHaveTheirOperations() {
        let operations = Set(AgentPlanner.ops.map(\.name))
        for (control, op) in Self.panelControls { #expect(operations.contains(op), "\(control): \(op) is not an operation") }
        #expect(Self.knownPanelGaps.isDisjoint(with: Self.panelControls.keys), "a control is both done and a gap")
    }

    @Test func everyWindowCommandIsReachableByAnAgentOrSaysWhyNot() {
        let runnable = Set(AgentPlanner.runnableCommands.map(\.id.rawValue))
        let operations = Set(AgentPlanner.ops.map(\.name))
        var missing: [String] = []
        for d in CommandRegistry.standard.descriptors {
            let id = d.id.rawValue
            if runnable.contains(id) || d.id.adjustmentKind != nil || d.id.filterKind != nil { continue }
            if Self.byOperation[id] != nil || Self.notForAgents[id] != nil || Self.knownGaps.contains(id) { continue }
            missing.append("\(id) (\(d.title))")
        }
        #expect(missing.isEmpty, "commands an agent can't reach and no reason given: \(missing)")
        // The tables name real operations and real commands, and no command sits in two of them.
        let ids = Set(CommandRegistry.standard.descriptors.map(\.id.rawValue))
        for (id, way) in Self.byOperation {
            #expect(ids.contains(id), "\(id) is not a command any more")
            if let op = way.split(separator: " ").first, !way.hasPrefix("POST"), !way.hasPrefix("GET") { #expect(operations.contains(String(op)), "\(way) is not an operation") }
        }
        for id in Array(Self.notForAgents.keys) + Array(Self.knownGaps) { #expect(ids.contains(id), "\(id) is not a command any more") }
        #expect(Set(Self.byOperation.keys).isDisjoint(with: Self.notForAgents.keys) && Self.knownGaps.isDisjoint(with: Self.byOperation.keys)
                && Self.knownGaps.isDisjoint(with: Self.notForAgents.keys))
        // A gap that is now runnable (or has its operation) must leave the list.
        for id in Self.knownGaps { #expect(!runnable.contains(id), "\(id) is runnable now: take it off Self.knownGaps") }
        // Adjustments and filters go through their own operations.
        #expect(operations.isSuperset(of: ["add_adjustment", "apply_filter"]))
    }
}
