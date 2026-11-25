import AppKit
import GlimmerAI
import GlimmerCore
import GlimmerRender
import simd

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

    func performMatchColor(_ step: AgentStep) throws {
        let s = session
        let key = (step.string("reference") ?? "").trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { throw StepError("reference must name another open document.", reason: "unknown_document") }
        let byName = AgentRegistry.shared.sessions.filter { $0.documentName.caseInsensitiveCompare(key) == .orderedSame }
        guard let other = AgentRegistry.shared.session(key) ?? (byName.count == 1 ? byName.first : nil) else {
            throw StepError(byName.count > 1 ? "Two open documents are called “\(key)”: use the id." : "No open document is “\(key)”. GET /api/v1/documents lists them.",
                            reason: "unknown_document")
        }
        guard other !== s else { throw StepError("reference is this document. Name another open document.", reason: "same_document") }
        let strength = step.number("strength") ?? 1
        guard (0...1).contains(strength) else { throw StepError("strength must be 0…1.", reason: "out_of_range") }
        guard let layer = s.activeLayer, layer.isRaster || { if case .smart = layer.content { true } else { false } }() else {
            throw StepError("The active layer has no pixels to match: select a pixel layer first.", reason: "not_pixels")
        }
        let reference: CGImage
        do { reference = try ImageExporter.flattenedSRGB(other.state, context: metal) } catch { throw StepError(PersonMessage.text(for: error)) }
        matchColor(layer, reference: RGBAImage(reference), strength: strength)
    }

    func performAddFillLayer(_ step: AgentStep) throws {
        let s = session
        func color(_ key: String) throws -> SRGBColor? {
            guard let text = step.string(key) else { return nil }
            guard let c = parseHexColor(text) else { throw StepError("\(key) must be #RRGGBB.", reason: "invalid_color") }
            return c
        }
        let first = try color("color") ?? s.foreground, second = try color("color2") ?? s.background
        let type = step.string("type") ?? ""
        let only: [String: [String]] = ["solid": ["color"], "gradient": ["color", "color2", "style", "x1", "y1", "x2", "y2"], "pattern": ["color", "color2", "pattern", "scale"]]
        guard let allowed = only[type] else { throw StepError("type must be solid, gradient or pattern.", reason: "out_of_range") }
        // A setting of another kind of fill would be ignored: refused by name instead (SIBLINGS.md §3).
        if let stray = step.params.keys.sorted().first(where: { !(allowed + ["type", "name", "rationale"]).contains($0) }) {
            throw StepError("\(stray) is not a setting of a \(type) fill. It takes: \(allowed.joined(separator: ", ")).", reason: "unknown_parameter")
        }
        let fill: Fill
        switch type {
        case "solid":
            fill = .solid(first)
        case "gradient":
            let w = Double(s.state.width), h = Double(s.state.height)
            let style = GradientStyle(rawValue: step.string("style") ?? "linear")
            guard let style else { throw StepError("style must be linear or radial.", reason: "out_of_range") }
            let start = SIMD2(step.number("x1") ?? (style == .radial ? w / 2 : 0), step.number("y1") ?? h / 2)
            let end = SIMD2(step.number("x2") ?? w, step.number("y2") ?? h / 2)
            guard simd_distance(start, end) >= 1 else { throw StepError("The gradient's start and end are the same point.", reason: "out_of_range") }
            fill = .gradient(GradientFill(stops: [GradientStop(0, first), GradientStop(1, second)], style: style, start: start, end: end))
        default:
            let kind = PatternKind(rawValue: step.string("pattern") ?? "checkerboard")
            guard let kind else { throw StepError("pattern must be one of \(PatternKind.allCases.map(\.rawValue).joined(separator: ", ")).", reason: "out_of_range") }
            let scale = step.number("scale") ?? 32
            guard (4...512).contains(scale) else { throw StepError("scale must be 4…512 pixels.", reason: "out_of_range") }
            fill = .pattern(PatternFill(kind: kind, scale: scale, foreground: first, background: second))
        }
        let name = step.string("name").flatMap { $0.isEmpty ? nil : $0 } ?? layerName(fill.title)
        s.addLayer(Layer(name: name, content: .fill(fill)), actionName: stepName("New Fill Layer"))
    }

    func performAddShape(_ step: AgentStep) throws {
        let s = session
        guard let kind = EditorSession.ShapeKind(rawValue: step.string("shape") ?? "") else {
            throw StepError("shape must be one of \(EditorSession.ShapeKind.allCases.map(\.rawValue).joined(separator: ", ")).", reason: "out_of_range")
        }
        guard let x = step.number("x"), let y = step.number("y"), let w = step.number("width"), let h = step.number("height"),
              [x, y, w, h].allSatisfy({ $0.isFinite && abs($0) <= 100_000 }) else {
            throw StepError("x, y, width and height are needed, in document pixels.", reason: "missing_parameter")
        }
        if kind != .line, w <= 0 || h <= 0 { throw StepError("width and height must be more than 0.", reason: "out_of_range") }
        if kind != .roundedRectangle, step.params["cornerRadius"] != nil { throw StepError("cornerRadius is only for roundedRectangle.", reason: "unknown_parameter") }
        if kind != .line, step.params["lineWidth"] != nil { throw StepError("lineWidth is only for line.", reason: "unknown_parameter") }
        func color(_ key: String) throws -> SRGBColor? {
            guard let text = step.string(key) else { return nil }
            guard let c = parseHexColor(text) else { throw StepError("\(key) must be #RRGGBB.", reason: "invalid_color") }
            return c
        }
        let strokeWidth = step.number("strokeWidth") ?? 0
        guard strokeWidth == 0 || (1...200).contains(strokeWidth) else { throw StepError("strokeWidth must be 1…200.", reason: "out_of_range") }
        if step.params["strokeColor"] != nil, strokeWidth == 0 { throw StepError("strokeColor needs strokeWidth.", reason: "missing_parameter") }
        guard var layer = EditorSession.shapeLayer(kind, from: SIMD2(x, y), to: SIMD2(x + w, y + h),
                                                   cornerRadius: max(0, step.number("cornerRadius") ?? 16), lineWidth: max(1, step.number("lineWidth") ?? 4),
                                                   color: try color("color") ?? s.foreground, strokeColor: try color("strokeColor") ?? .black,
                                                   strokeWidth: strokeWidth) else {
            throw StepError("The shape is smaller than a pixel.", reason: "out_of_range")
        }
        if let name = step.string("name"), !name.isEmpty { layer.name = name }
        s.edit(stepName("New \(String(localized: String.LocalizationValue(kind.title)))", english: "New \(kind.title)")) { $0.insertLayerAboveActive(layer) }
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
