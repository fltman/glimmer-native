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

    func performSelectLayerPixels(_ step: AgentStep) throws {
        let layer = try targetLayer(step)
        guard !layer.isAdjustment else {
            throw StepError("\(layer.name) is an adjustment layer: it has no pixels of its own to select.", reason: "wrong_type")
        }
        let modes: [String: Selection.Operation] = ["replace": .replace, "add": .add, "subtract": .subtract]
        guard let op = modes[step.string("mode") ?? "replace"] else {
            throw StepError("mode must be replace, add or subtract.", reason: "out_of_range")
        }
        guard session.loadLayerPixels(layer.id, op) else { throw StepError("\(layer.name)'s pixels couldn't be read.") }
    }

    func performStrokeSelection(_ step: AgentStep) throws {
        let s = session
        guard s.state.selection != nil else { throw StepError("There's no selection to stroke.", reason: "no_selection") }
        guard s.activeLayer?.isRaster == true else { throw StepError("Stroke paints on a pixel layer; the active layer isn't one.", reason: "wrong_type") }
        guard let width = step.number("width"), (1...250).contains(width) else {
            throw StepError("width must be 1…250 pixels.", reason: "out_of_range")
        }
        var color = s.foreground
        if let text = step.string("color") {
            guard let c = parseHexColor(text) else { throw StepError("color must be #RRGGBB.", reason: "invalid_color") }
            color = c
        }
        guard let position = StrokeEffect.Position(rawValue: step.string("position") ?? "center") else {
            throw StepError("position must be inside, center or outside.", reason: "out_of_range")
        }
        try s.strokeSelection(width: width, color: color, position: position)
    }

    func performLockTransparency(_ step: AgentStep) throws {
        let layer = try targetLayer(step)
        guard layer.isRaster else { throw StepError("\(layer.name) isn't a pixel layer; Lock Transparent Pixels works on pixel layers.", reason: "wrong_type") }
        let locked = step.params["locked"]?.bool ?? true
        session.edit(stepName(locked ? "Lock Transparent Pixels" : "Unlock Transparent Pixels")) { $0.updateLayer(layer.id) { $0.lockTransparency = locked } }
        stepInfo = ["layer": layer.id.uuidString, "lockTransparency": locked]
    }

    func performAlignLayer(_ step: AgentStep) throws {
        let layer = try targetLayer(step)
        guard let alignment = LayerAlignment(rawValue: step.string("align") ?? "") else {
            throw StepError("align must be one of \(LayerAlignment.allCases.map(\.rawValue).joined(separator: ", ")).", reason: "out_of_range")
        }
        guard let offset = session.alignLayer(layer.id, alignment) else { throw StepError("\(layer.name) has no content to align.", reason: "empty_layer") }
        var info: [String: Any] = ["layer": layer.id.uuidString, "moved": [offset.x, offset.y]]
        if let after = session.state.layer(id: layer.id) { info.merge(AgentRouter.boundsInfo(after, canvas: session.state.bounds)) { _, new in new } }
        stepInfo = info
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
        // Masked by the selection when there is one, as add_adjustment is; the selection stays for the steps after it.
        let layer = Layer(name: name, content: .fill(fill))
        var masked = false
        s.edit(stepName("New Fill Layer")) { masked = $0.insertLayerMaskedBySelection(layer, keepSelection: true) }
        stepInfo = ["layer": layer.id.uuidString, "masked": masked]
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

    func performLensBlur(_ step: AgentStep) throws {
        var p = DocumentEffects.LensBlurParameters()
        func value(_ key: String, _ range: ClosedRange<Double>) throws -> Double? {
            guard let v = step.number(key) else { return nil }
            guard range.contains(v) else { throw StepError("\(key) must be \(range.lowerBound.formatted())…\(range.upperBound.formatted()).", reason: "out_of_range") }
            return v
        }
        p.focus = try value("focus", 0...1) ?? p.focus
        p.focusRange = try value("focusRange", 0...0.6) ?? p.focusRange
        p.amount = try value("blur", 0.2...6).map { $0 / 100 } ?? p.amount
        p.bokeh = try value("bokeh", 0...1) ?? p.bokeh
        if depthCache?.key != documentKey(session.state) {
            let missing = ModelStore.shared.missing([.depth])
            if !missing.isEmpty {
                // Never downloaded here. In the window the Assistant's step asks the person; from the API it is only reported.
                if !runningAPISteps { modelRequest = ModelDownloadRequest(models: missing, retry: nil) }
                throw ModelMissingError(missing)
            }
        }
        lensBlur(p)
    }

    /// Expand, Relight, Remove Reflections and Harmonize for an agent: the panel's own paid jobs. The API has already
    /// refused the request without allowPaid, a key or a known price (or its consent); a plan in the window asks first.
    func performPaidLook(_ step: AgentStep) throws {
        let s = session
        switch step.op {
        case "expand_canvas":
            let side = { (k: String) in Int((step.number(k) ?? 0).rounded()) }
            let margins = AIPipelines.Margins(top: side("top"), right: side("right"), bottom: side("bottom"), left: side("left"))
            guard !margins.isEmpty else { throw StepError("Give at least one side to add pixels to (top, right, bottom or left).", reason: "missing_parameter") }
            expand(margins: margins, prompt: step.string("prompt") ?? "")
        case "relight":
            guard let direction = AIPipelines.LightDirection(rawValue: step.string("direction") ?? "") else {
                throw StepError("direction must be one of \(AIPipelines.LightDirection.allCases.map(\.rawValue).joined(separator: ", ")).", reason: "out_of_range")
            }
            var color = SRGBColor(1, 0.9, 0.75)
            if let text = step.string("color") {
                guard let c = parseHexColor(text) else { throw StepError("color must be #RRGGBB.", reason: "invalid_color") }
                color = c
            }
            relight(direction: direction, color: color, intensity: step.number("intensity") ?? 0.6, environment: step.string("environment") ?? "")
        case "remove_reflections":
            removeReflections(strength: step.number("strength") ?? 0.7)
        default:  // harmonize
            if step.string("target") != nil { s.setActiveLayer(try targetLayer(step).id) }
            guard let layer = s.activeLayer, !layer.isAdjustment, !layer.isGroup else {
                throw StepError("Harmonize needs a pixel layer to fit in: name it with target or select it first.", reason: "not_pixels")
            }
            guard s.state.path(of: layer.id).map({ $0[0] > 0 }) ?? false else {
                throw StepError("“\(layer.name)” has nothing below it to match.", reason: "nothing_below")
            }
            harmonize(strength: step.number("strength") ?? 0.6)
        }
    }

    /// Copy Text in Image for an agent: the words in the step's info, not on the person's clipboard.
    func performReadText() async throws {
        let snapshot = session.state
        let metal = try metal
        let lines = try await imageWork { try ImageText.lines(in: try ImageExporter.flattenedSRGB(snapshot, context: metal)) }
        stepInfo = ["text": ImageText.plainText(lines),
                    "lines": lines.map { ["text": $0.string, "x": Int($0.box.minX.rounded()), "y": Int($0.box.minY.rounded()),
                                          "width": Int($0.box.width.rounded()), "height": Int($0.box.height.rounded()),
                                          "confidence": ($0.confidence * 100).rounded() / 100] as [String: Any] }]
    }

    // MARK: Paths (the Paths panel and the Pen tool)

    /// The step's `path` (id or name), or the chosen path, or the only one.
    private func targetPath(_ step: AgentStep) throws -> VectorPath {
        let paths = session.state.paths
        if let key = step.string("path")?.trimmingCharacters(in: .whitespaces), !key.isEmpty {
            if let p = paths.first(where: { $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame }) { return p }
            let named = paths.filter { $0.name.caseInsensitiveCompare(key) == .orderedSame }
            if named.count == 1 { return named[0] }
            throw StepError(named.isEmpty ? "No path is called “\(key)”." : "Two paths are called “\(key)”: use the id.", reason: "unknown_path")
        }
        if let id = session.activePathID, let p = paths.first(where: { $0.id == id }) { return p }
        if paths.count == 1 { return paths[0] }
        throw StepError(paths.isEmpty ? "The document has no paths." : "Name the path: the document has \(paths.count).", reason: "unknown_path")
    }

    private func pixelLayerForPath() throws {
        guard session.activeLayer?.isRaster == true else {
            throw StepError("The active layer has no pixels to paint on: select a pixel layer or add one with new_layer.", reason: "not_pixels")
        }
    }

    func performPathStep(_ step: AgentStep) throws {
        let s = session
        func color(_ key: String) throws -> SRGBColor? {
            guard let text = step.string(key) else { return nil }
            guard let c = parseHexColor(text) else { throw StepError("\(key) must be #RRGGBB.", reason: "invalid_color") }
            return c
        }
        switch step.op {
        case "add_path":
            guard case .array(let list)? = step.params["points"] else { throw StepError("points must be a list of [x, y].", reason: "missing_parameter") }
            let points = list.compactMap { v -> SIMD2<Double>? in
                guard case .array(let xy) = v, xy.count == 2, let x = xy[0].number, let y = xy[1].number, x.isFinite, y.isFinite, abs(x) <= 100_000, abs(y) <= 100_000 else { return nil }
                return SIMD2(x, y)
            }
            guard points.count == list.count, points.count >= 2 else { throw StepError("points needs two or more [x, y] pairs.", reason: "out_of_range") }
            let name = step.string("name").flatMap { $0.isEmpty ? nil : $0 } ?? "Path \(s.state.paths.count + 1)"
            let path = VectorPath(name: name, subpaths: [Subpath(anchors: points.map { PathAnchor($0) }, isClosed: step.params["closed"]?.bool ?? false)])
            s.edit(stepName("New Path")) { $0.paths.append(path) }
            s.activePathID = path.id
            stepInfo = ["path": path.id.uuidString, "name": name]
        case "fill_path":
            let path = try targetPath(step)
            try pixelLayerForPath()
            s.fillPath(path.id, color: try color("color"))
        case "stroke_path":
            let path = try targetPath(step)
            try pixelLayerForPath()
            let width = step.number("width")
            if let width, !(1...500).contains(width) { throw StepError("width must be 1…500 pixels.", reason: "out_of_range") }
            s.strokePath(path.id, color: try color("color"), size: width)
        case "path_to_selection":
            s.makeSelection(fromPath: try targetPath(step).id)
        case "rename_path":
            let path = try targetPath(step)
            guard let name = step.string("name")?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { throw StepError("name must not be empty.", reason: "missing_parameter") }
            s.renamePath(path.id, to: name)
        case "delete_path":
            s.deletePath(try targetPath(step).id)
        default:  // type_on_path
            let path = try targetPath(step)
            guard let words = step.string("text"), !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw StepError("text must not be empty.", reason: "empty_text")
            }
            guard let line = path.polygons().first, line.count > 1 else { throw StepError("The path is too short to set text on.", reason: "out_of_range") }
            let size = step.number("size") ?? s.textDefaults.size
            guard (1...2000).contains(size) else { throw StepError("size must be 1…2000 pixels.", reason: "out_of_range") }
            var text = TextLayer(string: words, fontName: step.string("fontName") ?? s.textDefaults.fontName, size: size, color: try color("color") ?? s.foreground,
                                 alignment: s.textDefaults.alignment, origin: line[0] - SIMD2(0, size * 0.9))
            text.onPath = line
            text.onPathID = path.id
            let name = String(String(words.split(separator: "\n").first ?? "Text").prefix(32))
            s.edit(stepName("New Text Layer")) { $0.insertLayerAboveActive(Layer(name: name, content: .text(text))) }
        }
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
