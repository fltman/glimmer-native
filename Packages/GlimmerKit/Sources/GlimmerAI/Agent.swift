import Foundation
import GlimmerCore

/// A JSON value as the planner emits it (params are passed through loosely).
public enum JSONValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { self = .null }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .object(let o): try c.encode(o)
        case .array(let a): try c.encode(a)
        case .null: try c.encodeNil()
        }
    }

    public var string: String? { if case .string(let s) = self { s } else { nil } }
    public var number: Double? {
        switch self {
        case .number(let n): n
        case .string(let s): Double(s)
        case .bool(let b): b ? 1 : 0
        default: nil
        }
    }
    public var object: [String: JSONValue]? { if case .object(let o) = self { o } else { nil } }

    /// Foundation form (for JSONSerialization round trips).
    public var any: Any {
        switch self {
        case .string(let s): s
        case .number(let n): n
        case .bool(let b): b
        case .object(let o): o.mapValues(\.any)
        case .array(let a): a.map(\.any)
        case .null: NSNull()
        }
    }
}

public struct AgentParam: Sendable {
    public let name: String
    public let type: String
    public let description: String
    public let options: [String]?
    /// The numbers a number parameter takes, published as minimum and maximum and checked before anything
    /// else about the step (a missing model, a price): the caller can mend its request first.
    public let range: ClosedRange<Double>?

    public init(_ name: String, _ type: String, _ description: String, options: [String]? = nil, range: ClosedRange<Double>? = nil) {
        self.name = name
        self.type = type
        self.description = description
        self.options = options
        self.range = range
    }
}

/// One operation the planner may use. The system prompt is generated from this
/// list, so the model and the executor can't drift apart.
public struct AgentOp: Sendable {
    public let name: String
    public let description: String
    public let params: [AgentParam]
    /// Runs an AI job (costs money, takes a while).
    public let isAIJob: Bool
    /// Through the API, a request with this step always runs as a job (202), like every paid step.
    public var startsJob: Bool { isAIJob }

    public init(_ name: String, _ description: String, _ params: [AgentParam] = [], aiJob: Bool = false) {
        self.name = name
        self.description = description
        self.params = params
        self.isAIJob = aiJob
    }
}

public struct AgentStep: Codable, Hashable, Sendable, Identifiable {
    public var id = UUID()
    public var op: String
    public var params: [String: JSONValue]
    public var rationale: String?

    enum CodingKeys: String, CodingKey { case op, params, rationale }

    public init(op: String, params: [String: JSONValue] = [:], rationale: String? = nil) {
        self.op = op
        self.params = params
        self.rationale = rationale
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        op = (try? c.decode(String.self, forKey: .op)) ?? ""
        params = (try? c.decode([String: JSONValue].self, forKey: .params)) ?? [:]
        rationale = try? c.decode(String.self, forKey: .rationale)
    }

    public func string(_ key: String) -> String? { params[key]?.string }
    public func number(_ key: String) -> Double? { params[key]?.number }
    public func object(_ key: String) -> [String: JSONValue] { params[key]?.object ?? [:] }
}

public struct AgentPlan: Sendable, Equatable {
    public var steps: [AgentStep]
    public var message: String?
    /// Ops the model invented (dropped).
    public var droppedOps: [String] = []
    /// How many steps got a missing kind from the request's own words (`PlanCheck.completed`).
    public var filledFromRequest = 0
    /// Figures the model stated that nobody gave it; their sentences were taken out (`AssistantNumbers`).
    public var removedFigures: [String] = []
    /// The answer as the model wrote it, kept when the figures check took something out of it (shown in the test of a model, not to a person).
    public var messageAsWritten: String?
    /// What is wrong with steps that carry a parameter their operation doesn't have
    /// (`StepParameters`, and a sibling's closed schema): a plan with one is not run at all.
    public var strayParameters: [String] = []
    /// The same for a person: what was asked for a setting it doesn't have, and the setting's name (the first such step).
    public var straySubject: String?
    public var strayName: String?

    public init(steps: [AgentStep], message: String? = nil, droppedOps: [String] = []) {
        self.steps = steps
        self.message = message
        self.droppedOps = droppedOps
    }

    public var usesAI: Bool { steps.contains { AgentPlanner.op(named: $0.op)?.isAIJob == true } }
}

/// A plan kept for reuse: runs again without the planner (and without cost, unless it has AI steps).
public struct SavedAction: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var steps: [AgentStep]

    public init(name: String, steps: [AgentStep]) {
        self.name = name
        self.steps = steps
    }

    static let key = "assistant.savedActions"

    public static func load(_ defaults: UserDefaults = .standard) -> [SavedAction] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SavedAction].self, from: data)) ?? []
    }

    public static func store(_ actions: [SavedAction], _ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(actions), forKey: key)
    }
}

/// What the planner knows about the open document.
public struct AgentContext: Sendable {
    public var width: Int
    public var height: Int
    public var layerCount: Int
    public var hasSelection: Bool
    public var activeLayerKind: String
    public var activeLayerName: String

    public init(width: Int, height: Int, layerCount: Int, hasSelection: Bool, activeLayerKind: String, activeLayerName: String) {
        self.width = width
        self.height = height
        self.layerCount = layerCount
        self.hasSelection = hasSelection
        self.activeLayerKind = activeLayerKind
        self.activeLayerName = activeLayerName
    }
}

public enum AgentPlanner {
    /// Command ids the agent may run directly (no file dialogs or destructive app-level actions).
    public static let runnableCommands: [CommandDescriptor] = CommandRegistry.standard.descriptors.filter { d in
        [.layer, .select, .image, .view].contains(d.category) && d.id.adjustmentKind == nil && !d.isSystemProvided
            && ![CommandID.layerStyle, .newSolidFill, .newGradientFill, .newPatternFill,
                 .featherSelection, .growSelection, .shrinkSelection, .crop, .imageSize, .canvasSize, .freeTransform,
                 .developRaw].contains(d.id)   // (opens a sheet for a person; developing through the API is not designed yet)
    }

    private static func number(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.2g", v)
    }

    /// "brightness_contrast: brightness (-1…1, 0), contrast (-1…1, 0); …" from the schema.
    static let adjustmentReference: String = AdjustmentKind.allCases.compactMap { kind -> String? in
        var keys = kind.sliders.map { "\($0.key) (\(number($0.range.lowerBound))…\(number($0.range.upperBound)), \(number($0.defaultValue)))" }
        keys += kind.toggles.map { "\($0.key) (true/false)" }
        keys += kind.colors.map { "\($0.key) (#RRGGBB)" }
        return keys.isEmpty ? nil : "\(kind.rawValue): " + keys.joined(separator: ", ")
    }.joined(separator: "; ")

    static let filterReference: String = FilterKind.allCases.map { kind in
        let keys = kind.fields.map { f in
            f.isToggle ? "\(f.key) (0/1)" : "\(f.key) (\(number(f.range.lowerBound))…\(number(f.range.upperBound)), \(number(f.defaultValue)))"
        }
        return "\(kind.rawValue): " + (keys.isEmpty ? "no settings" : keys.joined(separator: ", "))
    }.joined(separator: "; ")

    public static let ops: [AgentOp] = [
        AgentOp("add_adjustment", "Add a non-destructive adjustment layer above the active layer (contrast, hue, black & white, curves …).", [
            AgentParam("type", "string", "Which adjustment.", options: AdjustmentKind.allCases.map(\.rawValue)),
            AgentParam("params", "object", "Settings by key; omitted keys keep their default, {} is neutral. Keys (range, default) per type — " + adjustmentReference + ". Moderate values look natural: exposure is in stops (±0.3–1), most −1…1 sliders are strong beyond ±0.4. For a color cast use color_balance (positive B = bluer, positive R = redder) or photo_filter."),
        ]),
        AgentOp("update_adjustment", "Change the settings of an adjustment layer that is already there, like its Properties panel. Only the keys given change. One undo step.", [
            AgentParam("target", "string", "Optional. The adjustment layer's id or name; default the active layer."),
            AgentParam("type", "string", "The layer's adjustment type, as GET document reports it (refused when the layer is another kind).", options: AdjustmentKind.allCases.map(\.rawValue)),
            AgentParam("params", "object", "Settings by key, as for add_adjustment."),
        ]),
        AgentOp("apply_filter", "Apply a destructive pixel filter to the active pixel layer (inside the selection if there is one).", [
            AgentParam("type", "string", "Which filter.", options: FilterKind.allCases.map(\.rawValue)),
            AgentParam("params", "object", "Settings by key; {} uses the defaults. Keys (range, default) per type — " + filterReference + "."),
        ]),
        AgentOp("add_layer_effect", "Add or update a layer style on the active layer. Only the keys you give change. Keys: dropShadow and innerShadow take color (#RRGGBB), opacity (0…1), angle (degrees), distance (px), size (px, the blur), spread (0…1); outerGlow takes color, opacity, size (px), spread (0…1); stroke takes color, opacity, width (px), position (outside, inside or center); colorOverlay takes color, opacity. All take blendMode (a blend mode id) and enabled (false turns the effect off). A new effect starts from: shadows black, opacity 0.75, angle 120, distance 10, size 10; glow pale yellow, opacity 0.75, size 10; stroke red, width 3, outside; overlay red, opacity 1.", [
            AgentParam("type", "string", "Which effect.", options: ["dropShadow", "innerShadow", "outerGlow", "stroke", "colorOverlay"]),
            AgentParam("params", "object", "Patch, e.g. {\"distance\": 8, \"opacity\": 0.5, \"size\": 12} for dropShadow, {\"width\": 4, \"color\": \"#ffffff\"} for stroke, or {}."),
        ]),
        AgentOp("apply_preset", "Apply a finished photo look (adjustment group plus grain/vignette).", [
            AgentParam("name", "string", "Preset name.", options: Preset.all.map(\.name)),
        ]),
        AgentOp("add_text", "Add a one-line text layer above the active layer (it doesn't wrap: a long text at a big size runs past the canvas, so check the bounds in the step's info and lower size if needed). Place it with position, or exactly with x and y; move it later with transform_layer (moveX, moveY). The step's info gives the new layer's id and bounds.", [
            AgentParam("text", "string", "The text."),
            AgentParam("color", "string", "#RRGGBB color (optional, default the foreground color)."),
            AgentParam("size", "number", "Font size in pixels, 1…2000 (optional; default ~8% of the image height).", range: 1...2000),
            AgentParam("bold", "boolean", "Optional. true for bold text."),
            AgentParam("fontName", "string", "Optional. PostScript font name, e.g. Georgia-Bold (default Helvetica Neue)."),
            AgentParam("position", "string", "Optional. Centered horizontally; top and bottom leave 8 % of the image height to the edge; center is the default.", options: ["top", "center", "bottom"]),
            AgentParam("x", "number", "Optional. Left edge of the text in document pixels (instead of position)."),
            AgentParam("y", "number", "Optional. Top edge of the text in document pixels (instead of position)."),
        ]),
        AgentOp("image_edit_composite", "Edit the WHOLE visible image with a natural-language instruction (content-aware: \"make it snowy\", \"change the car to red\"). The result lands as a new layer.", [
            AgentParam("instruction", "string", "The change to make."),
        ], aiJob: true),
        AgentOp("generate_layer", "Generate a new image from a text prompt as a new layer.", [
            AgentParam("prompt", "string", "What to generate."),
        ], aiJob: true),
        AgentOp("match_color", "Give the active pixel layer the colors and tones of another open document, like Match Color… in the AI panel (on-device, free). The result is a new layer above, named “… (matched)”; the original stays. Runs as a short job.", [
            AgentParam("reference", "string", "The other open document's id (GET /api/v1/documents) or name. Not this document."),
            AgentParam("strength", "number", "Optional. 0…1, how far to go (default 1).", range: 0...1),
        ]),
        AgentOp("lens_blur", "Blur the image by depth, as a camera lens would (on-device, free), like Lens Blur in the AI panel: what is at the focus distance stays sharp, the rest blurs more the further it is from it. The result is a new layer above. Needs the Depth Anything model: without it the step is refused with reason model_missing and the model's id (see GET /api/v1/requirements). Runs as a short job.", [
            AgentParam("focus", "number", "Optional. What stays sharp: 0 far … 1 near (default 0.8, the near subject).", range: 0...1),
            AgentParam("focusRange", "number", "Optional. How deep the sharp zone is, 0…0.6 (default 0.1).", range: 0...0.6),
            AgentParam("blur", "number", "Optional. The strongest blur, in percent of the longer side, 0.2…6 (default 2).", range: 0.2...6),
            AgentParam("bokeh", "number", "Optional. How much bright spots bloom into discs, 0…1 (default 0.4).", range: 0...1),
        ]),
        AgentOp("read_text", "Read the text in the visible image (Live Text, on-device, free), like Edit › Copy Text in Image, but the words come back in the step's info instead of on the clipboard: {text, lines: [{text, x, y, width, height, confidence}]}, top to bottom, boxes in document pixels. Changes nothing."),
        AgentOp("auto_enhance", "Automatic tone and color correction (on-device, free, instant) as editable adjustment layers. A good first step for \"fix\", \"improve\" or \"make it look better\" before any creative changes."),
        AgentOp("auto_color", "Neutralize a color cast (on-device, free) with a Color Balance layer. For \"too yellow/blue/green\", \"fix the white balance\"."),
        AgentOp("select_sky", "Select the sky (on-device, free). Use before replacing or adjusting the sky."),
        AgentOp("select_people", "Select every person in the image (on-device, free, more precise than select_subject for people)."),
        AgentOp("remove_background", "Cut the main subject out of the active layer onto transparency (adds a mask; on-device, free). Works on a pixel layer or a smart object, such as an image just added with add_image."),
        AgentOp("select_subject", "Select the main subject (on-device, free)."),
        AgentOp("inpaint_selection", "Regenerate or erase the SELECTED region. Requires a selection.", [
            AgentParam("prompt", "string", "What to fill the selection with (may be empty for remove)."),
            AgentParam("mode", "string", "fill replaces with the prompt; remove erases an object.", options: ["fill", "remove"]),
        ], aiJob: true),
        AgentOp("expand_canvas", "Make the canvas larger and let the picture service paint what lies beyond the edges, like Expand in the AI panel (paid). Every layer moves with the canvas; the painted picture lands as a new layer on top. One undo step.", [
            AgentParam("top", "number", "Optional. Pixels added above, 0…4096 (default 0).", range: 0...4096),
            AgentParam("right", "number", "Optional. Pixels added on the right, 0…4096.", range: 0...4096),
            AgentParam("bottom", "number", "Optional. Pixels added below, 0…4096.", range: 0...4096),
            AgentParam("left", "number", "Optional. Pixels added on the left, 0…4096.", range: 0...4096),
            AgentParam("prompt", "string", "Optional. What the new room should show; empty continues the picture."),
        ], aiJob: true),
        AgentOp("relight", "Light the picture again from another direction, like Relight in the AI panel (paid). The result is a new layer above.", [
            AgentParam("direction", "string", "Where the light comes from.", options: ["left", "right", "top", "bottom", "front", "behind"]),
            AgentParam("color", "string", "Optional. #RRGGBB of the light (default a warm white, #FFE6BF)."),
            AgentParam("intensity", "number", "Optional. 0…1 (default 0.6).", range: 0...1),
            AgentParam("environment", "string", "Optional. The surroundings to light it as, e.g. a neon-lit street."),
        ], aiJob: true),
        AgentOp("remove_reflections", "Take reflections and glare off glass and water, like Remove Reflections in the AI panel (paid); inside the selection if there is one. The result is a new layer above.", [
            AgentParam("strength", "number", "Optional. 0…1 (default 0.7).", range: 0...1),
        ], aiJob: true),
        AgentOp("harmonize", "Re-grade a layer that was pasted in so its light and color match what is below it, like Harmonize Layer in the AI panel (paid). The original layer is hidden and the harmonized one added above it. One undo step.", [
            AgentParam("target", "string", "Optional. The layer's id or name; default the active layer. Not an adjustment layer."),
            AgentParam("strength", "number", "Optional. 0…1 (default 0.6).", range: 0...1),
        ], aiJob: true),
        AgentOp("upscale", "Upscale the whole image.", [
            AgentParam("scale", "number", "2 or 4 (on-device Real-ESRGAN, free).", range: 2...4),
        ], ),
        AgentOp("fill", "Fill the selection (or the whole active layer) with a color.", [
            AgentParam("color", "string", "#RRGGBB or #RRGGBBAA."),
        ]),
        AgentOp("fill_pattern", "Fill the selection (or the whole active pixel layer) with a pattern, like Edit › Fill with Pattern. One undo step.", [
            AgentParam("pattern", "string", "Which pattern.", options: PatternKind.allCases.map(\.rawValue)),
            AgentParam("scale", "number", "Optional. Size of one repeat in pixels, 4…512 (default 32).", range: 4...512),
            AgentParam("color", "string", "Optional. #RRGGBB for the pattern's marks; default the foreground color."),
            AgentParam("background", "string", "Optional. #RRGGBB between the marks; default the background color."),
        ]),
        AgentOp("set_foreground", "Set the foreground (paint) color.", [
            AgentParam("color", "string", "#RRGGBB."),
        ]),
        AgentOp("set_background", "Set the background color (a gradient's end and a pattern's background by default; what Swap Colors exchanges with the foreground).", [
            AgentParam("color", "string", "#RRGGBB."),
        ]),
        AgentOp("clear_selection", "Erase the pixels inside the selection on the active pixel layer, like ⌫ on the canvas, leaving them transparent. Needs a selection. One undo step."),
        AgentOp("select_all", "Select the whole canvas."),
        AgentOp("deselect", "Clear the selection."),
        AgentOp("invert_selection", "Invert the selection."),
        AgentOp("feather_selection", "Soften the selection edge.", [AgentParam("radius", "number", "Pixels, more than 0, at most 1000.", range: 0.01...1000)]),
        AgentOp("expand_selection", "Grow the selection outward, like Select › Expand…. One undo step.", [AgentParam("radius", "number", "Pixels, more than 0, at most 1000.", range: 0.01...1000)]),
        AgentOp("contract_selection", "Shrink the selection inward, like Select › Contract…. One undo step.", [AgentParam("radius", "number", "Pixels, more than 0, at most 1000.", range: 0.01...1000)]),
        AgentOp("border_selection", "Make the selection a ring along its edge, like Select › Border…: the ring is `width` pixels wide, centered on the edge. One undo step.", [AgentParam("width", "number", "Pixels, 1…1000.", range: 1...1000)]),
        AgentOp("smooth_selection", "Round off the selection, like Select › Smooth…: notches, holes and specks narrower than the radius go, and corners round. One undo step.", [AgentParam("radius", "number", "Pixels, 1…500.", range: 1...500)]),
        AgentOp("load_channel", "Select by a channel of the visible image, like Load as Selection in the Channels panel: brighter pixels are more selected (alpha: the opaque ones). Replaces the selection. One undo step.", [
            AgentParam("channel", "string", "Which channel.", options: ["rgb", "red", "green", "blue", "alpha"]),
        ]),
        AgentOp("select_layer_pixels", "Select a layer's pixels, like ⌘-click on its thumbnail in the Layers panel: what is opaque in it is selected, and a text, shape or fill layer is read as it shows. The active layer stays. One undo step.", [
            AgentParam("target", "string", "Optional. The layer's id or name; default the active layer. A name two layers share is refused: use the id."),
            AgentParam("mode", "string", "Optional. replace (default), add to the selection, or subtract from it.", options: ["replace", "add", "subtract"]),
        ]),
        AgentOp("align_layer", "Line a layer up with the selection, or the canvas when nothing is selected, like Layer › Align: its left, right, top or bottom edge, or its middle across (center) or down (middle). A move; one undo step.", [
            AgentParam("align", "string", "Which edge or middle.", options: LayerAlignment.allCases.map(\.rawValue)),
            AgentParam("target", "string", "Optional. The layer's id or name; default the active layer. A name two layers share is refused: use the id."),
        ]),
        AgentOp("rotate_canvas", "Turn the whole image by an angle about its center, like Image › Rotate by Angle…: the canvas grows to hold it, every layer, mask and path turns, text becomes pixels; new canvas is transparent, or the background color when the image has no transparency. One undo step.", [
            AgentParam("degrees", "number", "Clockwise when positive, -359.99…359.99.", range: -359.99...359.99),
        ]),
        AgentOp("select_layer", "Make a layer the active one, so the following steps act on it. New layers become active by themselves.", [
            AgentParam("name", "string", "The layer's name (not case-sensitive; the topmost match wins) or its id."),
        ]),
        AgentOp("add_fill_layer", "Add a fill layer above the active layer, like Layer › New Fill Layer (Solid Color, Gradient, Pattern) or a drag of the Gradient tool: it fills the canvas, stays editable and can be masked. One undo step.", [
            AgentParam("type", "string", "Which fill.", options: ["solid", "gradient", "pattern"]),
            AgentParam("color", "string", "Optional. #RRGGBB: the solid color, the gradient's start, or the pattern's marks (default the foreground color)."),
            AgentParam("color2", "string", "Optional. #RRGGBB: the gradient's end or the pattern's background (default the background color)."),
            AgentParam("style", "string", "Optional, gradient. linear (default) or radial.", options: GradientStyle.allCases.map(\.rawValue)),
            AgentParam("x1", "number", "Optional, gradient. Where it starts, in document pixels (default: the left edge, middle height; for radial the center)."),
            AgentParam("y1", "number", "Optional, gradient."),
            AgentParam("x2", "number", "Optional, gradient. Where it ends (default: the right edge, middle height)."),
            AgentParam("y2", "number", "Optional, gradient."),
            AgentParam("pattern", "string", "Optional, pattern. Which pattern (default checkerboard).", options: PatternKind.allCases.map(\.rawValue)),
            AgentParam("scale", "number", "Optional, pattern. Size of one repeat in pixels, 4…512 (default 32).", range: 4...512),
            AgentParam("name", "string", "Optional. The layer's name."),
        ]),
        AgentOp("add_shape", "Draw a shape as a new layer, like a drag of the Shape tool: a solid color layer with the shape as its vector mask, so it stays recolorable, scalable and editable with the pen. The box is from (x, y) with width and height; a line goes from (x, y) to (x + width, y + height). One undo step.", [
            AgentParam("shape", "string", "Which shape.", options: ["rectangle", "roundedRectangle", "ellipse", "line"]),
            AgentParam("x", "number", "Left edge (or the line's start), document pixels."),
            AgentParam("y", "number", "Top edge (or the line's start)."),
            AgentParam("width", "number", "Width (for a line: how far right it goes; may be negative)."),
            AgentParam("height", "number", "Height (for a line: how far down it goes; may be negative)."),
            AgentParam("color", "string", "Optional. #RRGGBB fill (default the foreground color)."),
            AgentParam("cornerRadius", "number", "Optional, roundedRectangle. Pixels, 0…10000 (default 16).", range: 0...10000),
            AgentParam("lineWidth", "number", "Optional, line. Pixels, 1…1000 (default 4).", range: 1...1000),
            AgentParam("strokeColor", "string", "Optional. #RRGGBB outline, as an editable stroke style; needs strokeWidth."),
            AgentParam("strokeWidth", "number", "Optional. Outline width in pixels, 1…200 (default none; 0 is none).", range: 0...200),
            AgentParam("name", "string", "Optional. The layer's name."),
        ]),
        AgentOp("add_path", "Make a vector path from points, as the Pen tool does with clicks (straight segments). It appears in the Paths panel and becomes the chosen path. One undo step. The step's info gives its id.", [
            AgentParam("points", "points", "Two or more [x, y] points in document pixels, in order."),
            AgentParam("closed", "boolean", "Optional. Join the last point to the first (default false)."),
            AgentParam("name", "string", "Optional. The path's name (default Path 1, Path 2 …)."),
        ]),
        AgentOp("fill_path", "Fill the inside of a path with a color on the active pixel layer, like Fill in the Paths panel. One undo step.", [
            AgentParam("path", "string", "Optional. The path's id or name (GET document lists them under paths); default the chosen path, or the only one."),
            AgentParam("color", "string", "Optional. #RRGGBB (default the foreground color)."),
        ]),
        AgentOp("stroke_path", "Paint along a path with the brush on the active pixel layer, like Stroke in the Paths panel. One undo step.", [
            AgentParam("path", "string", "Optional. The path's id or name (GET document lists them under paths); default the chosen path, or the only one."),
            AgentParam("color", "string", "Optional. #RRGGBB (default the foreground color)."),
            AgentParam("width", "number", "Optional. Brush size in pixels, 1…500 (default the brush's).", range: 1...500),
        ]),
        AgentOp("stroke_selection", "Paint a line along the selection's edge on the active pixel layer, like Edit › Stroke…. The selection stays. One undo step.", [
            AgentParam("width", "number", "The line's width in pixels, 1…250.", range: 1...250),
            AgentParam("color", "string", "Optional. #RRGGBB (default the foreground color)."),
            AgentParam("position", "string", "Optional. inside, center (default) or outside the selection's edge.", options: ["inside", "center", "outside"]),
        ]),
        AgentOp("path_to_selection", "Load a path as the selection, like Selection in the Paths panel. Replaces the selection. One undo step.", [AgentParam("path", "string", "Optional. The path's id or name (GET document lists them under paths); default the chosen path, or the only one.")]),
        AgentOp("rename_path", "Rename a path. One undo step.", [AgentParam("path", "string", "Optional. The path's id or name (GET document lists them under paths); default the chosen path, or the only one."), AgentParam("name", "string", "The new name.")]),
        AgentOp("delete_path", "Delete a path. Text set on it keeps its shape. One undo step.", [AgentParam("path", "string", "Optional. The path's id or name (GET document lists them under paths); default the chosen path, or the only one.")]),
        AgentOp("type_on_path", "Add a text layer whose words follow a path, like Type on Path in the Paths panel. It stays editable text. One undo step.", [
            AgentParam("path", "string", "Optional. The path's id or name (GET document lists them under paths); default the chosen path, or the only one."),
            AgentParam("text", "string", "The words. Not empty."),
            AgentParam("size", "number", "Optional. Font size in pixels, 1…2000 (default the Type tool's).", range: 1...2000),
            AgentParam("color", "string", "Optional. #RRGGBB (default the foreground color)."),
            AgentParam("fontName", "string", "Optional. PostScript font name (default the Type tool's)."),
        ]),
        AgentOp("new_layer", "Add an empty pixel layer.", [AgentParam("name", "string", "Optional layer name.")]),
        AgentOp("transform_layer", "Move, scale, rotate, skew or distort a layer or a group, like Free Transform. To only move a layer, give moveX and/or moveY. The step's info gives the layer's bounds afterwards. Text stays editable for scale, rotation and skew; corners (distort or perspective) would turn text into pixels and are refused unless allowRasterize is true. One undo step.", [
            AgentParam("target", "string", "Optional. The layer's or group's name or id; default the active layer."),
            AgentParam("scaleX", "number", "Optional. Width in percent of the current size (default 100); twice 50 makes it 25 %, a smart object too."),
            AgentParam("scaleY", "number", "Optional. Height in percent of the current size (default 100); twice 50 makes it 25 %, a smart object too."),
            AgentParam("degrees", "number", "Optional. Rotation about the center, clockwise, added to the rotation the layer has."),
            AgentParam("moveX", "number", "Optional. Move right by this many document pixels (negative: left)."),
            AgentParam("moveY", "number", "Optional. Move down by this many document pixels (negative: up)."),
            AgentParam("skewX", "number", "Optional. Horizontal skew in degrees."),
            AgentParam("skewY", "number", "Optional. Vertical skew in degrees."),
            AgentParam("corners", "points", "Optional. Four corners in document pixels, top-left, top-right, bottom-right, bottom-left, for distort or perspective (replaces move, scale, rotation and skew). They say where the corners of the layer's bounds (as GET document reports them) end up."),
            AgentParam("allowRasterize", "boolean", "Optional. Let corners turn text layers into pixels (default false)."),
        ]),
        AgentOp("set_text", "Replace the words of a text layer, keeping its font, size, color and place. Words styled on their own (style_text) lose that style; style them again afterwards. Stays editable text; one undo step.", [
            AgentParam("target", "string", "Optional. The text layer's id or name; default the active layer."),
            AgentParam("text", "string", "The new text. Not empty."),
        ]),
        AgentOp("style_text", "Give words in a text layer their own font, boldness, size or color (the rest of the text keeps its style). Find the words with match (preferred), or give from and length in characters; with neither, the whole text is styled. Stays editable text; one undo step. The step's info says which ranges changed.", [
            AgentParam("target", "string", "Optional. The text layer's name or id; default the active layer."),
            AgentParam("match", "string", "Optional. The word or phrase to style (exact text, or ignoring case if the exact text isn't there). Preferred over from/length."),
            AgentParam("occurrence", "string", "Optional. Which matches to style (default all).", options: ["all", "first"]),
            AgentParam("from", "number", "Optional, instead of match. Start, in characters from 0. Characters are grapheme clusters: 👍🏽 or å counts as 1."),
            AgentParam("length", "number", "Optional, with from. How many characters (grapheme clusters)."),
            AgentParam("fontName", "string", "Optional. PostScript font name, e.g. HelveticaNeue-Bold."),
            AgentParam("bold", "boolean", "Optional. true for the bold member of each word's font family, false for the regular one."),
            AgentParam("size", "number", "Optional. Font size in document pixels."),
            AgentParam("color", "string", "Optional. #RRGGBB."),
        ]),
        AgentOp("crop", "Crop the canvas for every layer, like the Crop tool. Give exactly one of: a rectangle (x, y, width, height), toSelection, or aspect. A rectangle partly outside the canvas is clipped to it; the step's info says which box was used. One undo step.", [
            AgentParam("x", "number", "Optional. Left edge of the box in document pixels (default 0)."),
            AgentParam("y", "number", "Optional. Top edge of the box in document pixels (default 0)."),
            AgentParam("width", "number", "Optional, with a rectangle. Width of the box in pixels."),
            AgentParam("height", "number", "Optional, with a rectangle. Height of the box in pixels."),
            AgentParam("toSelection", "boolean", "Optional, instead of a rectangle. true crops to the bounds of the selection."),
            AgentParam("aspect", "string", "Optional, instead of a rectangle. W:H, like 16:9 or 1:1: the largest centered box of that shape."),
            AgentParam("deletePixels", "boolean", "Optional. true throws away what is outside the box; false (default) keeps it outside the canvas."),
        ]),
        AgentOp("resize_image", "Resample the whole image to a new size, like Image › Image Size: every layer, mask, path and guide is scaled. Give width or height alone to keep the proportions; give both for exactly that size (the proportions may change); or give scale. Text and smart objects stay editable. One undo step.", [
            AgentParam("width", "number", "Optional. New width in pixels."),
            AgentParam("height", "number", "Optional. New height in pixels."),
            AgentParam("scale", "number", "Optional, instead of width and height. 0.5 halves both sides, 2 doubles them."),
        ]),
        AgentOp("resize_canvas", "Give the image more room, or less, without scaling it, like Image › Canvas Size. Give width and/or height (one alone keeps the other side), or aspect. New room is transparent unless fill is given; what a smaller canvas cuts off is kept outside it. The step's info says which box was used. One undo step.", [
            AgentParam("width", "number", "Optional. New canvas width in pixels."),
            AgentParam("height", "number", "Optional. New canvas height in pixels."),
            AgentParam("aspect", "string", "Optional, instead of width and height. W:H, like 16:9: the smallest canvas of that shape that holds the whole image."),
            AgentParam("anchor", "string", "Optional. Where the image stays (default center); new room goes on the other sides.", options: CanvasSteps.anchorNames),
            AgentParam("fill", "string", "Optional. #RRGGBB: adds a color fill layer at the bottom so the new room isn't transparent. Ignored when no room is added."),
        ]),
        AgentOp("select_rect", "Select a rectangle or an ellipse. A box partly outside the canvas is clipped to it.", [
            AgentParam("x", "number", "Left edge in document pixels."),
            AgentParam("y", "number", "Top edge in document pixels."),
            AgentParam("width", "number", "Width in pixels."),
            AgentParam("height", "number", "Height in pixels."),
            AgentParam("shape", "string", "Optional. rect (default) or ellipse (inscribed in the box).", options: ["rect", "ellipse"]),
            AgentParam("mode", "string", "Optional. How it combines with the selection there is (default replace).", options: ["replace", "add", "subtract", "intersect"]),
            AgentParam("feather", "number", "Optional. Soften the edge by this many pixels."),
        ]),
        AgentOp("set_layer", "Change a layer's opacity, blend mode, visibility or name. One undo step.", [
            AgentParam("target", "string", "Optional. The layer's id or name; default the active layer. A name two layers share is refused: use the id."),
            AgentParam("opacity", "number", "Optional. 0…1, as GET document reports it.", range: 0...1),
            AgentParam("blendMode", "string", "Optional. The blend mode id, as GET document reports it (pass-through for groups only).", options: BlendMode.allCases.map(\.rawValue)),
            AgentParam("visible", "boolean", "Optional. Show or hide the layer."),
            AgentParam("name", "string", "Optional. The new name."),
        ]),
        AgentOp("lock_transparency", "Lock or unlock a pixel layer's transparent pixels, like Layer › Lock Transparent Pixels: while locked, painting, fills, filters, AI edits and steps change only the pixels that are there; moving and transforming still work. One undo step.", [
            AgentParam("target", "string", "Optional. The layer's id or name; default the active layer. A name two layers share is refused: use the id."),
            AgentParam("locked", "boolean", "Optional. true (default) to lock, false to unlock."),
        ]),
        AgentOp("add_waveform", "Draw the waveform of the sound open in Jämmer (the series' audio editor, a separate app) as a new shape layer, for a cover or poster. It stays a vector shape the user can recolor, move and style.", [
            AgentParam("style", "string", "Optional. bars (default) or wave (one outline).", options: SiblingWaveform.Style.allCases.map(\.rawValue)),
            AgentParam("bars", "number", "Optional. How many bars, 16–400 (default 64).", range: 16...400),
            AgentParam("color", "string", "Optional. #RRGGBB; default the foreground color."),
            AgentParam("height", "number", "Optional. Share of the canvas height, 0.05–1 (default 0.3).", range: 0.05...1),
            AgentParam("width", "number", "Optional. Share of the canvas width, 0.1–1 (default 0.8).", range: 0.1...1),
            AgentParam("position", "string", "Optional. center (default), top or bottom.", options: ["center", "top", "bottom"]),
            AgentParam("document", "string", "Optional. The Jämmer document id or name; default the one in front."),
        ]),
        AgentOp("run_command", "Run an editor menu command.", [
            AgentParam("id", "string", "Command id.", options: runnableCommands.map(\.id.rawValue)),
        ]),
    ] + optionalOps

    /// Operations of features a release can be built without (Config/Features.xcconfig).
    private static var optionalOps: [AgentOp] {
        var list: [AgentOp] = []
        #if GLIMMER_RAW
        list.append(AgentOp("develop_raw", "Develop a RAW layer again from its camera file with other settings (on-device, free): brighter or darker, warmer or cooler, lifted shadows. Only for a layer that was opened from a RAW file (its `raw` in the document's layers); for any other layer use add_adjustment. Only the values given change. One undo step. Refused with the allowed range when a value is outside it, and by name for a control the file doesn't have: `GET /documents/{id}/layers/{layer}/raw/info` says what the file allows and what the settings are now.", [
            AgentParam("target", "string", "Optional. The RAW layer's id or name (default: the active layer)."),
            AgentParam("exposure", "number", "Optional. Stops added to the file's own exposure, -5…5; 1 is twice as bright.", range: -5...5),
            AgentParam("temperature", "number", "Optional. White balance in kelvin, 2000…50000. A higher number makes the picture warmer (more yellow), a lower one cooler (more blue).", range: 2000...50000),
            AgentParam("tint", "number", "Optional. -150…150; negative is greener, positive more magenta.", range: -150...150),
            AgentParam("shadows", "number", "Optional. 0…2; 1 leaves the shadows as they are, more lifts them.", range: 0...2),
            AgentParam("contrast", "number", "Optional. 0…1, where the file has the control.", range: 0...1),
            AgentParam("sharpness", "number", "Optional. 0…1, where the file has the control.", range: 0...1),
            AgentParam("luminanceNoise", "number", "Optional. Noise reduction, 0…1, where the file has the control.", range: 0...1),
            AgentParam("colorNoise", "number", "Optional. Color noise reduction, 0…1, where the file has the control.", range: 0...1),
            AgentParam("highlightRecovery", "boolean", "Optional. Recover detail in blown highlights (on by default), where the file has the switch."),
            AgentParam("lensCorrection", "boolean", "Optional. Use the lens correction stored in the file, where there is one. It reshapes the whole picture a little, not only the corners."),
            AgentParam("asShot", "boolean", "Optional. true first goes back to the camera's white balance and the standard values; other values given in the same step are then applied."),
            AgentParam("replaceChanges", "boolean", "Optional. A layer that was painted on or filtered after it was developed is refused (replaces_changes) unless this is true: developing again replaces those changes."),
        ]))
        #endif
        #if GLIMMER_HEAL
        list.append(AgentOp("heal_selection", "Fill the SELECTED area from what surrounds it, to take out a blemish, a wire or a small object (on-device, free, no model). Requires a selection. Copies existing image, so it suits areas up to about 120 px across on texture or even surfaces; larger areas are refused with reason area_too_large unless allowLarge is true. The step's info gives the method used, the pixels filled, the area's width at its thickest and the layer. One undo step; the selection stays.", [
            AgentParam("method", "string", "Optional. auto (default) picks; smooth suits thin lines and even areas; texture copies patches of the surroundings.", options: ["auto", "smooth", "texture"]),
            AgentParam("expand", "number", "Optional. Pixels the selection is grown by first, 0–50 (default 3), so the object's edge and halo go with it.", range: 0...50),
            AgentParam("sampleAllLayers", "boolean", "Optional. true (default): reads what is visible and puts the fill in a new layer named Heal above the active layer. false: reads and changes the active pixel layer itself."),
            AgentParam("allowLarge", "boolean", "Optional. true fills an area over about 120 px across anyway; the result may smear or repeat (info.quality is then may_repeat)."),
        ]))
        #endif
        return list
    }

    public static func op(named name: String) -> AgentOp? { ops.first { $0.name == name } }

    static let preamble = """
    You are the planning brain of Glimmer, a native macOS photo editor (a modern Photoshop). The user states a goal in natural language; you turn it into an ordered PLAN of editor operations that a deterministic executor runs.

    Only use the operations listed under AVAILABLE OPS. Each step names one op exactly and supplies concrete params. Never invent ops, params or values that are not described.

    Guidelines:
    - Order steps the way an expert retoucher would (select before inpainting; remove the background before adding a drop shadow).
    - Prefer the editor's native, non-destructive ops (add_adjustment, apply_preset, add_layer_effect, apply_filter, selection ops). Use image_edit_composite and generate_layer only for content changes the native ops cannot express: they cost money and take time.
    - inpaint_selection needs a selection. If there is none and the goal needs one, add a step that makes one (select_subject, select_all + invert_selection …) or ask a clarifying question.
    - Colors are #RRGGBB hex strings.
    - When unsure about a param, send {} (or omit it) to get sensible defaults rather than guessing exotic numbers.
    - If the goal is ambiguous, contradictory or impossible with these ops, return an empty "steps" array and put a short clarifying question in "message".
    - If the user is only chatting or asking a question about the editor, answer briefly in "message" with no steps.
    - If asked what something costs or whether it is free, don't assert it: say that prices are the service's and that the model and its price are shown in Settings › AI.
    - Plan only what the request asks for. Don't add auto_enhance, auto_color or any other improvement the user didn't ask for.
    - Never state a number you were not given. Sizes, layer counts and other facts about the document come only from the editor state in the request; never state a price, a cost or how long something takes.
    - Keep each step's "rationale" to one short sentence.

    OUTPUT FORMAT — return ONLY one JSON object, no markdown:
    {"steps": [{"op": "<op name>", "params": {…}, "rationale": "<short>"}], "message": "<short summary of the plan, or a question>"}
    """

    public static func renderOps() -> String {
        ops.map { op in
            let params = op.params.isEmpty ? "    (no params)" : op.params.map { p in
                let opts = p.options.map { " — one of: \($0.joined(separator: ", "))" } ?? ""
                return "    - \(p.name) (\(p.type)): \(p.description)\(opts)"
            }.joined(separator: "\n")
            return "- \(op.name)\(op.isAIJob ? " [AI job]" : ""): \(op.description)\n\(params)"
        }.joined(separator: "\n\n")
    }

    public static func systemPrompt() -> String {
        preamble + "\n\nAVAILABLE OPS:\n" + renderOps()
    }

    public static func userPrompt(goal: String, context: AgentContext, history: [(user: String, reply: String)]) -> String {
        var text = """
        CURRENT EDITOR CONTEXT:
        - canvas: \(context.width)×\(context.height) px
        - layers: \(context.layerCount)
        - active layer: \(context.activeLayerName) (\(context.activeLayerKind))
        - hasSelection: \(context.hasSelection)

        """
        if !history.isEmpty {
            text += "EARLIER IN THIS CONVERSATION:\n"
            for turn in history.suffix(6) {
                text += "- user: \(turn.user)\n  you: \(turn.reply)\n"
            }
            text += "\n"
        }
        text += "USER GOAL:\n\(goal)\n\nReturn the JSON plan now."
        return text
    }

    /// Parses the model's reply: tolerates code fences and prose around the JSON,
    /// drops unknown ops and malformed steps instead of failing the plan.
    public static func parsePlan(_ text: String) throws -> AgentPlan {
        guard let json = extractJSONObject(text) else {
            // Plain prose: treat as a chat answer.
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw AgentError.emptyResponse }
            return AgentPlan(steps: [], message: trimmed)
        }
        struct Raw: Decodable {
            var steps: [JSONValue]?
            var message: String?
        }
        let raw = try JSONDecoder().decode(Raw.self, from: Data(json.utf8))
        var steps: [AgentStep] = []
        var dropped: [String] = []
        for value in raw.steps ?? [] {
            guard let data = try? JSONEncoder().encode(value),
                  let step = try? JSONDecoder().decode(AgentStep.self, from: data) else { continue }
            if op(named: step.op) == nil, SiblingApp.split(tool: step.op) == nil {
                dropped.append(step.op)
            } else {
                steps.append(step)
            }
        }
        return AgentPlan(steps: steps, message: raw.message, droppedOps: dropped)
    }

    static func extractJSONObject(_ text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var i = start
        while i < text.endIndex {
            let ch = text[i]
            if inString {
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
            } else if ch == "\"" {
                inString = true
            } else if ch == "{" {
                depth += 1
            } else if ch == "}" {
                depth -= 1
                if depth == 0 { return String(text[start...i]) }
            }
            i = text.index(after: i)
        }
        return nil
    }

    // MARK: Suggestions

    /// An edit the assistant proposes for this particular photo.
    public struct Suggestion: Sendable, Hashable, Identifiable {
        public var id: String { title }
        /// Two or three words for a button.
        public var title: String
        /// The request to send to the planner when it is chosen.
        public var goal: String
    }

    static let suggestionPrompt = """
    You are a photo retoucher looking at a user's image in a photo editor. Propose exactly three different edits that would genuinely improve or creatively transform THIS photo, based on what you see (its light, colors, subject, flaws). Make them distinct: for example one corrective, one mood, one bold.
    The editor can do: tonal and color adjustments, black & white, blur/sharpen/vignette/grain filters, photo looks, text, removing the background, and AI edits of content.
    Return ONLY JSON: {"suggestions": [{"title": "<2-3 words>", "goal": "<one sentence instructing the edit, specific to this photo>"}]}
    Write title and goal in the language with code "%@".
    """

    public static func parseSuggestions(_ text: String) -> [Suggestion] {
        struct Raw: Decodable {
            struct Item: Decodable { var title: String?; var goal: String? }
            var suggestions: [Item]?
        }
        guard let json = extractJSONObject(text), let raw = try? JSONDecoder().decode(Raw.self, from: Data(json.utf8)) else { return [] }
        var seen = Set<String>()
        return (raw.suggestions ?? []).compactMap { item in
            guard let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
                  let goal = item.goal?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty,
                  seen.insert(title).inserted else { return nil }
            // A suggestion's numbers are its proposal ("crop to 4:5"); a price is never the model's to state.
            guard let goal = AssistantNumbers.checked(goal, given: [], pricesOnly: true).text,
                  let title = AssistantNumbers.checked(title, given: [], pricesOnly: true).text else { return nil }
            return Suggestion(title: title, goal: goal)
        }.prefix(3).map { $0 }
    }

    /// Looks at the image (JPEG) and proposes three edits.
    public static func suggestions(image: Data, language: String, model: any TextModel) async throws -> [Suggestion] {
        let response = try await model.reply(system: nil, user: String(format: suggestionPrompt, language),
                                             images: [image], imageType: "image/jpeg", json: true, temperature: 0.7)
        return parseSuggestions(response.text)
    }

    // MARK: Tool calling

    static let toolPreamble = """
    You are the planning brain of Glimmer, a native macOS photo editor (a modern Photoshop). The user states a goal in natural language; you carry it out by calling the editor's tools. Every tool call becomes one step of a plan that a deterministic executor runs in the order you call them.

    Guidelines:
    - Call tools in the order an expert retoucher would (select before inpainting; remove the background before adding a drop shadow).
    - Prefer the editor's native, non-destructive tools (add_adjustment, apply_preset, add_layer_effect, apply_filter, selection tools). Use image_edit_composite and generate_layer only for content changes the native tools cannot express: they cost money and take time.
    - inpaint_selection needs a selection. If there is none and the goal needs one, make one first (select_subject, select_all …) or ask a clarifying question.
    - Colors are #RRGGBB hex strings. When unsure about a setting, pass {} to get sensible defaults rather than guessing exotic numbers.
    - Give each call a one-sentence "rationale".
    - Alongside the calls, reply with one short sentence summarizing the plan, in the user's language.
    - If the goal is ambiguous, contradictory or impossible with these tools, call no tools and ask a short clarifying question.
    - If the user is only chatting or asking about the editor, answer briefly without calling tools.
    - When a picture of the current image is attached, look at it: choose settings that suit this photo (its exposure, colors and subject) rather than generic ones.
    - Tools whose names start with jammer_ or flimmer_ (when present) act in Glimmer's sibling apps Jämmer (audio) and Flimmer (video), which run separately. Use them only when the user asks for something in that app. To bring Jämmer's sound into the image, use add_waveform.
    """

    static let reviewPreamble = """
    You are the quality check of Glimmer, a photo editor. The user asked for an edit and the editor carried out the steps listed. You see the image BEFORE (first picture) and AFTER (second picture).

    Judge whether the result meets what the user asked for.
    - If it does (or is close enough), call no tools and reply with one short sentence saying what was done, in the user's language.
    - If it clearly falls short (too weak, too strong, wrong direction, something asked for is missing), call at most three tools to correct it, building on the current result, and say in one short sentence what you are adjusting. Do not repeat steps that already worked.
    Colors are #RRGGBB. Pass {} for default settings.
    """

    /// The JSON Schema of an op's params. The assistant's tools, the API's operation
    /// list and the guide all use it, so they describe the same thing.
    /// Closed: a name that isn't in `properties` is refused by the app, and the schema says so.
    /// `forModel` leaves the nested settings as a plain object (their keys are in the
    /// description): the per-type schemas are for callers that check before they call, and
    /// would double the list a model is sent.
    public static func paramsSchema(_ op: AgentOp, forModel: Bool = false) -> [String: Any] {
        var properties: [String: Any] = [:]
        var required: [String] = []
        for p in op.params {
            var schema: [String: Any] = ["description": p.description]
            switch p.type {
            case "number": schema["type"] = "number"
            case "object": schema["type"] = "object"
            case "boolean": schema["type"] = "boolean"
            case "points":  // [[x, y], …]
                schema["type"] = "array"
                schema["items"] = ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2]
            default: schema["type"] = "string"
            }
            if let options = p.options { schema["enum"] = options }
            if let range = p.range { schema["minimum"] = range.lowerBound; schema["maximum"] = range.upperBound }
            if p.name == "params", !forModel, let byType = StepParameters.nestedSchemas(op: op.name) {
                // Which settings exist depends on `type`: one closed schema per type.
                schema["x-byType"] = byType
                schema["x-byTypeKey"] = "type"   // which property chooses the sort: said, so a caller need not guess
            }
            properties[p.name] = schema
            if !p.description.localizedCaseInsensitiveContains("optional") { required.append(p.name) }
        }
        properties["rationale"] = StepParameters.rationaleSchema
        return ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
    }

    /// One function tool per op; the schemas are generated from `ops`.
    /// `short`: only the everyday operations (the API's core tier), for small local models.
    /// `rawLayer: false` leaves out `develop_raw`: the assistant is offered it only when the active layer is a RAW layer.
    public static func toolSchemas(short: Bool = false, rawLayer: Bool = true) -> [[String: Any]] {
        ops.filter { (!short || AgentAPI.coreOps.contains($0.name)) && (rawLayer || $0.name != "develop_raw") }.map { op in
            var parameters = paramsSchema(op, forModel: true)
            var properties = parameters["properties"] as? [String: Any] ?? [:]
            properties["rationale"] = ["type": "string", "description": "One short sentence: why this step."]
            parameters["properties"] = properties
            let description = op.isAIJob ? op.description + " (AI job: costs money and takes a while.)" : op.description
            return ["type": "function", "function": ["name": op.name, "description": description, "parameters": parameters]]
        }
    }

    /// The conversation: system prompt, earlier turns, then the goal with the editor's state.
    public static func toolMessages(goal: String, context: AgentContext,
                                    history: [(user: String, reply: String)], image: Data? = nil,
                                    siblingContext: String? = nil) -> [[String: Any]] {
        var messages: [[String: Any]] = [["role": "system", "content": toolPreamble]]
        for turn in history.suffix(8) {
            messages.append(["role": "user", "content": turn.user])
            messages.append(["role": "assistant", "content": turn.reply])
        }
        let state = """
        [Editor state: canvas \(context.width)×\(context.height) px, \(context.layerCount) layers, \
        active layer “\(context.activeLayerName)” (\(context.activeLayerKind)), \
        \(context.hasSelection ? "there is a selection" : "no selection").]
        """
        let text = state + (siblingContext.map { "\n" + $0 } ?? "") + "\n\n" + goal
        if let image {
            messages.append(["role": "user", "content": [["type": "text", "text": text], imagePart(image)]])
        } else {
            messages.append(["role": "user", "content": text])
        }
        return messages
    }

    static func imagePart(_ jpeg: Data) -> [String: Any] {
        ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]]
    }

    /// The quality check after a plan ran: goal, what was done, before and after.
    public static func reviewMessages(goal: String, steps: [AgentStep], before: Data, after: Data) -> [[String: Any]] {
        let done = steps.map { step -> String in
            let params = (try? JSONEncoder().encode(step.params)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return "- \(step.op) \(params)"
        }.joined(separator: "\n")
        let text = "USER REQUEST:\n\(goal)\n\nSTEPS CARRIED OUT:\n\(done)"
        return [["role": "system", "content": reviewPreamble],
                ["role": "user", "content": [["type": "text", "text": text], imagePart(before), imagePart(after)]]]
    }

    /// Tools the quality check may use: the editor's own, never paid AI jobs.
    public static func reviewToolSchemas() -> [[String: Any]] {
        zip(ops, toolSchemas()).filter { !$0.0.isAIJob }.map(\.1)
    }

    /// Asks the model to judge the result; returns corrective steps (possibly none).
    public static func review(goal: String, steps: [AgentStep], before: Data, after: Data,
                              model: any TextModel) async throws -> AgentPlan {
        let response = try await model.callTools(messages: reviewMessages(goal: goal, steps: steps, before: before, after: after),
                                                 tools: reviewToolSchemas(), temperature: 0.2, onText: nil)
        var plan = try plan(from: response)
        plan.steps = Array(plan.steps.filter { op(named: $0.op)?.isAIJob == false }.prefix(3))
        return plan
    }

    /// Turns tool calls into a plan, dropping unknown tools and calls with unreadable arguments.
    /// `extra` are sibling tool names offered with this request.
    public static func plan(from response: TextToolReply, extra: Set<String> = []) throws -> AgentPlan {
        var steps: [AgentStep] = []
        var dropped: [String] = []
        for call in response.toolCalls {
            guard op(named: call.name) != nil || extra.contains(call.name) else {
                dropped.append(call.name)
                continue
            }
            var params = (try? JSONDecoder().decode([String: JSONValue].self, from: Data(call.arguments.utf8))) ?? [:]
            let rationale = params.removeValue(forKey: "rationale")?.string
            // Some models send nested objects as JSON strings.
            for (key, value) in params {
                if case .string(let s) = value, s.hasPrefix("{"),
                   let o = try? JSONDecoder().decode([String: JSONValue].self, from: Data(s.utf8)) {
                    params[key] = .object(o)
                }
            }
            steps.append(AgentStep(op: call.name, params: params, rationale: rationale))
        }
        let text = response.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        if steps.isEmpty, dropped.isEmpty, let text, text.contains("\"steps\"") {
            // A model that ignored the tools and wrote a JSON plan anyway.
            return try parsePlan(text)
        }
        if steps.isEmpty, dropped.isEmpty, text?.isEmpty ?? true { throw AgentError.emptyResponse }
        return AgentPlan(steps: steps, message: text?.isEmpty == false ? text : nil, droppedOps: dropped)
    }

    /// Asks the text model for a plan through tool calling.
    /// `siblings` are the running sibling apps' operations, offered as extra tools, and
    /// `siblingContext` names their open documents.
    public static func plan(goal: String, context: AgentContext, history: [(user: String, reply: String)],
                            image: Data? = nil, siblings: [SiblingOperation] = [], siblingContext: String? = nil,
                            model: any TextModel,
                            onText: (@Sendable (String) -> Void)? = nil) async throws -> (AgentPlan, Double?) {
        let messages = toolMessages(goal: goal, context: context, history: history, image: image, siblingContext: siblingContext)
        let tools = toolSchemas(short: model.prefersShortToolList, rawLayer: context.activeLayerKind == "raw") + (model.prefersShortToolList ? [] : siblings.map(\.toolSchema))
        // The text is checked while it arrives too: the caller never gets a figure nobody gave the model.
        let given = givenFigures(goal: goal, context: context, history: history, siblingContext: siblingContext)
        var checkedText: (@Sendable (String) -> Void)?
        if let onText {
            let also = alsoGivenFigures(goal: goal, context: context)
            checkedText = { @Sendable (text: String) in onText(AssistantNumbers.shownWhileArriving(text, given: given, extra: also)) }
        }
        let response = try await model.callTools(messages: messages, tools: tools, temperature: 0.2, onText: checkedText)
        var plan = try plan(from: response, extra: Set(siblings.map(\.toolName)))
        // A kind the model left out is taken from the request when its words name exactly one (PlanCheck).
        let completed = PlanCheck.completed(plan, request: goal, adjustments: AdjustmentKind.allCases.map(\.rawValue), filters: FilterKind.allCases.map(\.rawValue))
        plan = completed.plan
        plan.filledFromRequest = completed.filled
        // A parameter the operation doesn't have: said in the step, as a kind taken from the request is, and the plan waits.
        for i in plan.steps.indices {
            guard let stray = StepParameters.stray(in: plan.steps[i]) else { continue }
            plan.strayParameters.append(stray.message)
            if plan.straySubject == nil { plan.straySubject = stray.subject; plan.strayName = stray.name }
            plan.steps[i].rationale = [plan.steps[i].rationale, "(\(StepParameters.strayNote): \(stray.name))"].compactMap { $0 }.joined(separator: " ")
        }
        // The same for a step in a sibling app, against the list that app gave when the plan was
        // made: found now, before any step runs, not at step three with another app's document already changed.
        for i in plan.steps.indices {
            guard let op = siblings.first(where: { $0.toolName == plan.steps[i].op }) else { continue }
            var params = plan.steps[i].params
            params.removeValue(forKey: "rationale"); params.removeValue(forKey: "document")
            guard let stray = op.stray(in: params) else {
                // Settings per sort that the other app publishes without naming what chooses the sort: not checked, and said.
                if let place = op.uncheckedTable(for: params) {
                    plan.steps[i].rationale = [plan.steps[i].rationale, "(\(StepParameters.uncheckedNote) \(place))"].compactMap { $0 }.joined(separator: " ")
                }
                continue
            }
            plan.strayParameters.append(SiblingError.strayParameter(op.toolName, stray.name, stray.allowed).errorDescription ?? "")
            if plan.straySubject == nil { plan.straySubject = op.app.displayName; plan.strayName = stray.name }
            plan.steps[i].rationale = [plan.steps[i].rationale, "(\(StepParameters.strayNote): \(stray.name))"].compactMap { $0 }.joined(separator: " ")
        }
        checkFigures(&plan, goal: goal, context: context, history: history, siblingContext: siblingContext)
        return (plan, response.cost)
    }

    /// What Glimmer itself says about the document, in the Assistant's place when the model's
    /// own answer had to be taken out.
    public static func stateSentence(_ context: AgentContext) -> String {
        "The document is \(context.width) × \(context.height) pixels and has \(context.layerCount) \(context.layerCount == 1 ? "layer" : "layers")."
    }

    /// Every text the model was given for this request: the figures in them may be stated.
    static func givenFigures(goal: String, context: AgentContext, history: [(user: String, reply: String)], siblingContext: String?) -> [String] {
        [goal, "\(context.width) \(context.height) \(context.layerCount)", context.activeLayerName, siblingContext ?? ""] + history.suffix(8).map(\.user)
    }

    /// Each operation's own figures (its description and its parameters' are sent with every request), with
    /// the words that name it: its tool name, the stems by which a request names it in English and Swedish
    /// (`PlanCheck.words`), its parameters' names, and for adjustments and filters the kinds' own stems.
    static let operationFigures: [(names: [String], figures: [Double])] = ops.map { op in
        var names = [op.name, op.name.replacingOccurrences(of: "_", with: " ")] + (PlanCheck.words[op.name] ?? [])
        names += op.params.map(\.name).filter { $0.count >= 5 }.map { $0.lowercased() }
        if op.name == "add_adjustment" || op.name == "apply_filter" { names += PlanCheck.kinds.values.flatMap { $0 } + ["adjustment", "justering", "filter"] }
        if op.name == "upscale" { names += ["upscal", "förstor", "skala upp", "enlarge"] }
        let figures = AssistantNumbers.numbers(in: op.description) + op.params.flatMap { AssistantNumbers.numbers(in: $0.description) }
        return (names.map { $0.lowercased() }, figures)
    }

    /// What counts as given besides the request and the editor state: what the app works out from the document's size, and each operation's own figures where it is named.
    static func alsoGivenFigures(goal: String, context: AgentContext) -> AssistantNumbers.Extra {
        var extra = AssistantNumbers.worked(width: context.width, height: context.height, request: goal)
        extra.operations = operationFigures
        return extra
    }

    /// Takes out of the plan's text every sentence with a figure the model was not given
    /// (`AssistantNumbers`). When nothing is left of an answer without steps, Glimmer states
    /// what it knows itself.
    static func checkFigures(_ plan: inout AgentPlan, goal: String, context: AgentContext,
                             history: [(user: String, reply: String)], siblingContext: String?) {
        var given = givenFigures(goal: goal, context: context, history: history, siblingContext: siblingContext)
        for step in plan.steps {
            if let data = try? JSONEncoder().encode(step.params), let text = String(data: data, encoding: .utf8) { given.append(text) }
        }
        let also = alsoGivenFigures(goal: goal, context: context)
        var removed: [String] = []
        if let message = plan.message {
            let result = AssistantNumbers.checked(message, given: given, steps: plan.steps.count, extra: also)
            if !result.removed.isEmpty { plan.messageAsWritten = message }
            plan.message = result.text
            removed += result.removed
        }
        for i in plan.steps.indices {
            guard let rationale = plan.steps[i].rationale else { continue }
            let result = AssistantNumbers.checked(rationale, given: given, steps: plan.steps.count, extra: also)
            plan.steps[i].rationale = result.text
            removed += result.removed
        }
        plan.removedFigures = removed
        if plan.steps.isEmpty, plan.message == nil, !removed.isEmpty { plan.message = stateSentence(context) }
    }
}

public enum AgentError: Error, LocalizedError {
    case emptyResponse

    public var errorDescription: String? {
        switch self {
        case .emptyResponse: "The assistant returned an empty answer."
        }
    }
}

/// `#RRGGBB` / `#RRGGBBAA` → sRGB color (alpha ignored).
public func parseHexColor(_ text: String?) -> SRGBColor? {
    guard var s = text?.trimmingCharacters(in: .whitespaces) else { return nil }
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6 || s.count == 8, let v = UInt64(s.prefix(6), radix: 16) else { return nil }
    return SRGBColor(Double((v >> 16) & 0xff) / 255, Double((v >> 8) & 0xff) / 255, Double(v & 0xff) / 255)
}
