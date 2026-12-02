/// Stable identifier for a user-facing command.
///
/// One registry drives the menu bar, the ⌘K palette, the omnibar, keyboard
/// shortcuts and (later) the AI agent's tool list.
public struct CommandID: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
}

public enum CommandCategory: String, Sendable, CaseIterable {
    case file, edit, view, image, layer, select, filter, ai
}

public struct KeyShortcut: Hashable, Sendable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1 << 0)
        public static let shift = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let control = Modifiers(rawValue: 1 << 3)
    }

    public var key: Character
    public var modifiers: Modifiers

    public init(_ key: Character, _ modifiers: Modifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }
}

public struct CommandDescriptor: Identifiable, Sendable {
    public let id: CommandID
    public let title: String
    public let category: CommandCategory
    public let shortcut: KeyShortcut?
    /// Extra search terms for the palette.
    public let keywords: [String]
    /// Provided by the system (e.g. Undo in the Edit menu); not added to our menus.
    public let isSystemProvided: Bool

    public init(
        _ id: CommandID,
        _ title: String,
        category: CommandCategory,
        shortcut: KeyShortcut? = nil,
        keywords: [String] = [],
        isSystemProvided: Bool = false
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.shortcut = shortcut
        self.keywords = keywords
        self.isSystemProvided = isSystemProvided
    }
}

extension CommandID {
    public static let undo: CommandID = "edit.undo"
    public static let redo: CommandID = "edit.redo"

    public static let zoomIn: CommandID = "view.zoomIn"
    public static let zoomOut: CommandID = "view.zoomOut"
    public static let fitToWindow: CommandID = "view.fit"
    public static let actualSize: CommandID = "view.actualSize"
    public static let rotateViewLeft: CommandID = "view.rotateLeft"
    public static let rotateViewRight: CommandID = "view.rotateRight"
    public static let resetViewRotation: CommandID = "view.resetRotation"
    public static let toggleLayersPanel: CommandID = "view.toggleLayers"

    public static let placeImage: CommandID = "file.placeImage"
    public static let export: CommandID = "file.export"

    public static let newLayer: CommandID = "layer.new"
    public static let duplicateLayer: CommandID = "layer.duplicate"
    public static let deleteLayer: CommandID = "layer.delete"
    public static let bringLayerForward: CommandID = "layer.forward"
    public static let sendLayerBackward: CommandID = "layer.backward"
    public static let bringLayerToFront: CommandID = "layer.front"
    public static let sendLayerToBack: CommandID = "layer.back"
    public static let newGroup: CommandID = "layer.newGroup"
    public static let groupLayers: CommandID = "layer.group"
    public static let ungroupLayers: CommandID = "layer.ungroup"
    public static let toggleLockTransparency: CommandID = "layer.lockTransparency"
    public static let toggleClipping: CommandID = "layer.clip"
    public static let addMaskRevealAll: CommandID = "layer.mask.revealAll"
    public static let addMaskHideAll: CommandID = "layer.mask.hideAll"
    public static let toggleMask: CommandID = "layer.mask.toggle"
    public static let deleteMask: CommandID = "layer.mask.delete"
    public static let editMask: CommandID = "layer.mask.edit"
    public static let convertToSmartObject: CommandID = "layer.smart.convert"
    public static let rasterizeLayer: CommandID = "layer.rasterize"
    public static let mergeDown: CommandID = "layer.mergeDown"
    public static let mergeVisible: CommandID = "layer.mergeVisible"
    public static let flattenImage: CommandID = "layer.flatten"
    public static let layerStyle: CommandID = "layer.style"
    public static let toggleGammaBlending: CommandID = "image.gammaBlending"

    public static let selectAll: CommandID = "select.all"
    public static let deselect: CommandID = "select.none"
    public static let reselect: CommandID = "select.reselect"
    public static let invertSelection: CommandID = "select.invert"
    public static let selectSubject: CommandID = "select.subject"
    public static let featherSelection: CommandID = "select.feather"
    public static let growSelection: CommandID = "select.grow"
    public static let shrinkSelection: CommandID = "select.shrink"
    public static let borderSelection: CommandID = "select.border"
    public static let smoothSelection: CommandID = "select.smooth"
    public static let copy: CommandID = "edit.copy"
    public static let cut: CommandID = "edit.cut"
    /// The system's Edit › Paste, for context menus (the menu bar keeps the system's own item).
    public static let paste: CommandID = "edit.paste"
    public static let layerViaCopy: CommandID = "layer.viaCopy"
    public static let layerViaCut: CommandID = "layer.viaCut"
    public static let selectLayerPixels: CommandID = "select.layerPixels"
    public static let flipLayerHorizontal: CommandID = "layer.flipHorizontal"
    public static let flipLayerVertical: CommandID = "layer.flipVertical"
    public static let trimTransparentEdges: CommandID = "image.trimTransparent"
    public static let strokeSelection: CommandID = "edit.strokeSelection"
    public static let pasteInto: CommandID = "edit.pasteInto"
    public static let duplicateDocument: CommandID = "image.duplicate"
    public static let clearPixels: CommandID = "edit.clear"
    /// Heal Selection (only in builds with GLIMMER_HEAL; Config/Features.xcconfig).
    public static let healSelection: CommandID = "edit.heal"
    public static let freeTransform: CommandID = "edit.transform"
    // A mode's commands in the menu bar, not only on the options bar's buttons and keys (COMFORT.md 36).
    // No menu shortcut: Return, Esc, X, D, [ and ] belong to the canvas, where text fields can't lose them.
    public static let applyTransform: CommandID = "edit.transform.apply"
    public static let cancelTransform: CommandID = "edit.transform.cancel"
    public static let applyCrop: CommandID = "image.crop.apply"
    public static let cancelCrop: CommandID = "image.crop.cancel"
    public static let swapColors: CommandID = "color.swap"
    public static let defaultColors: CommandID = "color.default"
    public static let brushSmaller: CommandID = "brush.smaller"
    public static let brushLarger: CommandID = "brush.larger"
    public static let crop: CommandID = "image.crop"
    public static let imageSize: CommandID = "image.size"
    public static let canvasSize: CommandID = "image.canvasSize"
    public static let flipHorizontal: CommandID = "image.flipHorizontal"
    public static let flipVertical: CommandID = "image.flipVertical"
    public static let rotateRight: CommandID = "image.rotateRight"
    public static let rotateArbitrary: CommandID = "image.rotateArbitrary"
    public static let rotateLeft: CommandID = "image.rotateLeft"
    public static let rotate180: CommandID = "image.rotate180"
    public static let autoEnhance: CommandID = "image.autoEnhance"
    public static let autoStraighten: CommandID = "image.autoStraighten"
    public static let suggestCrop: CommandID = "image.suggestCrop"
    public static let batchProcess: CommandID = "file.batch"
    public static let autoColor: CommandID = "image.autoColor"
    public static let selectPeople: CommandID = "select.people"
    public static let copyImageText: CommandID = "edit.copyImageText"
    public static let textToLayers: CommandID = "layer.textToLayers"
    public static let exportForWeb: CommandID = "file.exportForWeb"
    public static let selectSky: CommandID = "select.sky"
    public static let straightenDocument: CommandID = "image.straightenDocument"
    public static let toggleRulers: CommandID = "view.rulers"
    public static let toggleGrid: CommandID = "view.grid"
    public static let toggleSnap: CommandID = "view.snap"
    public static let clearGuides: CommandID = "view.clearGuides"

    public static let aiGenerate: CommandID = "ai.generate"
    public static let aiEditImage: CommandID = "ai.edit"
    public static let aiGenerativeFill: CommandID = "ai.fill"
    public static let aiRemoveObject: CommandID = "ai.remove"
    public static let aiExpand: CommandID = "ai.expand"
    public static let aiRemoveBackground: CommandID = "ai.cutout"
    public static let aiColorMatch: CommandID = "ai.colorMatch"
    public static let showAssistant: CommandID = "ai.assistant"
    public static let aiRelight: CommandID = "ai.relight"
    public static let aiReflections: CommandID = "ai.reflections"
    public static let aiHarmonize: CommandID = "ai.harmonize"
    public static let aiUpscale: CommandID = "ai.upscale"
    public static let aiDistractions: CommandID = "ai.distractions"
    public static let aiPresets: CommandID = "ai.presets"
    public static let aiLensBlur: CommandID = "ai.lensBlur"

    public static func filter(_ kind: FilterKind) -> CommandID { CommandID(rawValue: "filter.\(kind.rawValue)") }
    public static let liquify: CommandID = "filter.liquify"
    public static let commandPalette: CommandID = "view.palette"
    public static let toggleNavigator: CommandID = "view.navigator"
    public static let toggleClassicLayout: CommandID = "view.classicLayout"
    public static let repeatFilter: CommandID = "filter.repeat"
    public static let hideInterface: CommandID = "view.hideInterface"
    public static let fillForeground: CommandID = "edit.fillForeground"
    public static let fillBackground: CommandID = "edit.fillBackground"
    public static let fillPattern: CommandID = "edit.fillPattern"
    public static let exportWebProject: CommandID = "file.exportWebProject"
    public static let importReport: CommandID = "file.importReport"
    public static let developRaw: CommandID = "layer.developRaw"
    public static let exportPNG: CommandID = "file.exportPNG"
    public static let newDocument: CommandID = "file.new"
    public static let openDocument: CommandID = "file.open"
    public static let showLayers: CommandID = "view.showLayers"
    public static let showPaths: CommandID = "view.showPaths"
    public static let showChannels: CommandID = "view.showChannels"
    public static let showHistory: CommandID = "view.showHistory"

    /// The filter for a `filter(_:)` id.
    public var filterKind: FilterKind? {
        guard rawValue.hasPrefix("filter.") else { return nil }
        return FilterKind(rawValue: String(rawValue.dropFirst("filter.".count)))
    }

    public static func newAdjustment(_ kind: AdjustmentKind) -> CommandID { CommandID(rawValue: "layer.adjustment.\(kind.rawValue)") }
    /// Layer › Align: the active layer to the selection, or the canvas.
    public static func align(_ a: LayerAlignment) -> CommandID { CommandID(rawValue: "layer.align.\(a.rawValue)") }
    /// The alignment for an `align(_:)` id.
    public var alignment: LayerAlignment? {
        guard rawValue.hasPrefix("layer.align.") else { return nil }
        return LayerAlignment(rawValue: String(rawValue.dropFirst("layer.align.".count)))
    }
    public static let newSolidFill: CommandID = "layer.fill.solid"
    public static let newGradientFill: CommandID = "layer.fill.gradient"
    public static let newPatternFill: CommandID = "layer.fill.pattern"

    /// The adjustment kind for a `newAdjustment` id.
    public var adjustmentKind: AdjustmentKind? {
        guard rawValue.hasPrefix("layer.adjustment.") else { return nil }
        return AdjustmentKind(rawValue: String(rawValue.dropFirst("layer.adjustment.".count)))
    }
}

public struct CommandRegistry: Sendable {
    public let descriptors: [CommandDescriptor]

    public init(_ descriptors: [CommandDescriptor]) {
        self.descriptors = descriptors
    }

    public func descriptor(for id: CommandID) -> CommandDescriptor? {
        descriptors.first { $0.id == id }
    }

    public func descriptors(in category: CommandCategory) -> [CommandDescriptor] {
        descriptors.filter { $0.category == category }
    }

    public static let standard = CommandRegistry([
        CommandDescriptor(.undo, "Undo", category: .edit,
                          shortcut: KeyShortcut("z"), isSystemProvided: true),
        CommandDescriptor(.paste, "Paste", category: .edit, shortcut: KeyShortcut("v"), isSystemProvided: true),
        CommandDescriptor(.redo, "Redo", category: .edit,
                          shortcut: KeyShortcut("z", [.command, .shift]), isSystemProvided: true),

        CommandDescriptor(.zoomIn, "Zoom In", category: .view,
                          shortcut: KeyShortcut("+"), keywords: ["magnify", "bigger"]),
        CommandDescriptor(.zoomOut, "Zoom Out", category: .view,
                          shortcut: KeyShortcut("-"), keywords: ["smaller"]),
        CommandDescriptor(.fitToWindow, "Fit on Screen", category: .view,
                          shortcut: KeyShortcut("0"), keywords: ["zoom", "fit"]),
        CommandDescriptor(.actualSize, "Actual Pixels (100%)", category: .view,
                          shortcut: KeyShortcut("1"), keywords: ["zoom", "100"]),
        CommandDescriptor(.rotateViewLeft, "Rotate View Left 15°", category: .view,
                          keywords: ["rotate", "canvas"]),
        CommandDescriptor(.rotateViewRight, "Rotate View Right 15°", category: .view,
                          keywords: ["rotate", "canvas"]),
        CommandDescriptor(.resetViewRotation, "Reset View Rotation", category: .view,
                          keywords: ["rotate", "straighten"]),
        CommandDescriptor(.toggleRulers, "Rulers", category: .view, shortcut: KeyShortcut("r"), keywords: ["ruler", "guides"]),
        CommandDescriptor(.toggleGrid, "Grid", category: .view, shortcut: KeyShortcut("'"), keywords: ["grid"]),
        CommandDescriptor(.toggleSnap, "Snap", category: .view, shortcut: KeyShortcut(";", [.command, .shift]), keywords: ["snap"]),
        CommandDescriptor(.clearGuides, "Clear Guides", category: .view, keywords: ["guides", "remove"]),
        CommandDescriptor(.commandPalette, "Command Palette…", category: .view, shortcut: KeyShortcut("k"),
                          keywords: ["search", "omnibar", "find command", "ask"]),
        CommandDescriptor(.toggleClassicLayout, "Classic Layout", category: .view,
                          keywords: ["docked", "panels", "sidebar", "omni"]),
        CommandDescriptor(.showLayers, "Layers Panel", category: .view, keywords: ["show layers", "panel"]),
        CommandDescriptor(.showPaths, "Paths Panel", category: .view, keywords: ["show paths", "pen", "panel"]),
        CommandDescriptor(.showChannels, "Channels Panel", category: .view, keywords: ["show channels", "rgb", "alpha", "panel"]),
        CommandDescriptor(.showHistory, "History Panel", category: .view, keywords: ["show history", "undo", "panel"]),
        CommandDescriptor(.hideInterface, "Hide Interface", category: .view,
                          keywords: ["tab", "full screen", "panels", "chrome", "clean"]),
        CommandDescriptor(.toggleNavigator, "Navigator", category: .view, shortcut: KeyShortcut("n", [.command, .option]),
                          keywords: ["minimap", "overview", "zoom"]),
        CommandDescriptor(.toggleLayersPanel, "Show/Hide Layers", category: .view,
                          shortcut: KeyShortcut("l", [.command, .option]), keywords: ["panel", "inspector"]),

        CommandDescriptor(.placeImage, "Place Image…", category: .file,
                          shortcut: KeyShortcut("p", [.command, .option]), keywords: ["import", "open", "layer"]),
        CommandDescriptor(.export, "Export…", category: .file,
                          shortcut: KeyShortcut("w", [.command, .option, .shift]),
                          keywords: ["png", "jpeg", "heic", "tiff", "save as"]),

        CommandDescriptor(.exportPNG, "Export PNG…", category: .file, keywords: ["png", "save image", "quick export"]),
        CommandDescriptor(.newDocument, "New…", category: .file, shortcut: KeyShortcut("n"),
                          keywords: ["new document", "blank", "create"], isSystemProvided: true),
        CommandDescriptor(.openDocument, "Open…", category: .file, shortcut: KeyShortcut("o"),
                          keywords: ["open image", "open project", "file"], isSystemProvided: true),
        CommandDescriptor(.exportForWeb, "Export for Web…", category: .file,
                          keywords: ["web", "small file", "compress", "file size", "kb", "email", "share", "optimize"]),
        CommandDescriptor(.batchProcess, "Batch Process…", category: .file,
                          keywords: ["batch", "folder", "many images", "bulk", "convert", "droplet", "automate"]),
        CommandDescriptor(.exportWebProject, "Export Web Project (.aips)…", category: .file,
                          keywords: ["aips", "glimmer web", "save project", "browser"]),

        CommandDescriptor(.newLayer, "New Layer", category: .layer,
                          shortcut: KeyShortcut("n", [.command, .shift]), keywords: ["add"]),
        CommandDescriptor(.duplicateLayer, "Duplicate Layer", category: .layer, keywords: ["copy"]),
        CommandDescriptor(.deleteLayer, "Delete Layer", category: .layer, keywords: ["remove"]),
        CommandDescriptor(.bringLayerForward, "Bring Forward", category: .layer,
                          shortcut: KeyShortcut("]"), keywords: ["arrange", "up"]),
        CommandDescriptor(.sendLayerBackward, "Send Backward", category: .layer,
                          shortcut: KeyShortcut("["), keywords: ["arrange", "down"]),
        CommandDescriptor(.bringLayerToFront, "Bring to Front", category: .layer,
                          shortcut: KeyShortcut("]", [.command, .shift]), keywords: ["arrange", "top"]),
        CommandDescriptor(.sendLayerToBack, "Send to Back", category: .layer,
                          shortcut: KeyShortcut("[", [.command, .shift]), keywords: ["arrange", "bottom"]),
        CommandDescriptor(.newGroup, "New Group", category: .layer, keywords: ["folder"]),
        CommandDescriptor(.groupLayers, "Group Layers", category: .layer,
                          shortcut: KeyShortcut("g"), keywords: ["folder"]),
        CommandDescriptor(.ungroupLayers, "Ungroup", category: .layer,
                          shortcut: KeyShortcut("g", [.command, .shift])),
        CommandDescriptor(.toggleLockTransparency, "Lock Transparent Pixels", category: .layer,
                          keywords: ["lock transparency", "preserve transparency", "paint inside", "lock alpha"]),
        CommandDescriptor(.toggleClipping, "Create/Release Clipping Mask", category: .layer,
                          shortcut: KeyShortcut("g", [.command, .option]), keywords: ["clip"]),
        CommandDescriptor(.addMaskRevealAll, "Add Layer Mask (Reveal All)", category: .layer, keywords: ["mask", "reveal selection"]),
        CommandDescriptor(.addMaskHideAll, "Add Layer Mask (Hide All)", category: .layer, keywords: ["mask"]),
        CommandDescriptor(.toggleMask, "Enable/Disable Layer Mask", category: .layer, keywords: ["mask"]),
        CommandDescriptor(.deleteMask, "Delete Layer Mask", category: .layer, keywords: ["mask"]),
        // Painting goes to the mask instead of the pixels: the keyboard way to click the mask thumbnail.
        CommandDescriptor(.editMask, "Edit Layer Mask", category: .layer,
                          shortcut: KeyShortcut("\\"), keywords: ["mask", "target", "paint mask"]),
        CommandDescriptor(.convertToSmartObject, "Convert to Smart Object", category: .layer, keywords: ["smart"]),
        CommandDescriptor(.rasterizeLayer, "Rasterize Layer", category: .layer, keywords: ["flatten", "merge group"]),
        CommandDescriptor(.mergeDown, "Merge Down", category: .layer, shortcut: KeyShortcut("e"), keywords: ["merge", "combine", "below"]),
        CommandDescriptor(.mergeVisible, "Merge Visible", category: .layer, shortcut: KeyShortcut("e", [.command, .shift]),
                          keywords: ["merge", "combine", "visible"]),
        CommandDescriptor(.flattenImage, "Flatten Image", category: .layer, keywords: ["flatten", "merge all", "one layer"]),
        CommandDescriptor(.layerStyle, "Layer Style…", category: .layer,
                          keywords: ["effects", "fx", "shadow", "stroke", "glow", "overlay"]),
        CommandDescriptor(.newSolidFill, "Solid Color…", category: .layer, keywords: ["fill"]),
        CommandDescriptor(.newGradientFill, "Gradient…", category: .layer, keywords: ["fill"]),
        CommandDescriptor(.newPatternFill, "Pattern…", category: .layer, keywords: ["fill"]),
        CommandDescriptor(.selectAll, "All", category: .select, shortcut: KeyShortcut("a"), keywords: ["select all"]),
        CommandDescriptor(.deselect, "Deselect", category: .select, shortcut: KeyShortcut("d"), keywords: ["select none"]),
        CommandDescriptor(.reselect, "Reselect", category: .select, shortcut: KeyShortcut("d", [.command, .shift]),
                          keywords: ["restore selection", "last selection"]),
        CommandDescriptor(.invertSelection, "Inverse", category: .select,
                          shortcut: KeyShortcut("i", [.command, .shift]), keywords: ["invert selection"]),
        CommandDescriptor(.selectSubject, "Subject", category: .select,
                          keywords: ["select subject", "person", "object", "ai"]),
        CommandDescriptor(.selectPeople, "People", category: .select,
                          keywords: ["select people", "person", "persons", "human", "portrait", "figure"]),
        CommandDescriptor(.selectSky, "Sky", category: .select,
                          keywords: ["select sky", "sky replacement", "clouds", "heaven", "himmel"]),
        CommandDescriptor(.featherSelection, "Feather…", category: .select, keywords: ["soften", "blur selection"]),
        CommandDescriptor(.growSelection, "Expand…", category: .select, keywords: ["grow", "dilate"]),
        CommandDescriptor(.shrinkSelection, "Contract…", category: .select, keywords: ["shrink", "erode"]),
        CommandDescriptor(.borderSelection, "Border…", category: .select, keywords: ["ring", "edge of selection", "frame selection", "outline"]),
        CommandDescriptor(.smoothSelection, "Smooth…", category: .select, keywords: ["round", "tidy selection", "clean edges", "remove specks"]),
        CommandDescriptor(.copy, "Copy", category: .edit, shortcut: KeyShortcut("c"), isSystemProvided: true),
        CommandDescriptor(.cut, "Cut", category: .edit, shortcut: KeyShortcut("x"), isSystemProvided: true),
        CommandDescriptor(.clearPixels, "Clear", category: .edit, keywords: ["delete pixels", "erase selection"],
                          isSystemProvided: true),
        CommandDescriptor(.fillForeground, "Fill with Foreground Color", category: .edit,
                          keywords: ["fill selection", "paint bucket", "flood"]),
        CommandDescriptor(.fillBackground, "Fill with Background Color", category: .edit,
                          keywords: ["fill selection"]),
        CommandDescriptor(.fillPattern, "Fill with Pattern", category: .edit,
                          keywords: ["fill selection", "texture", "tile"]),
        CommandDescriptor(.copyImageText, "Copy Text in Image", category: .edit,
                          keywords: ["ocr", "live text", "read text", "extract text", "recognize"]),
        CommandDescriptor(.textToLayers, "Image Text to Layers", category: .layer,
                          keywords: ["ocr", "editable text", "live text", "convert text", "recognize", "replace text"]),
        CommandDescriptor(.layerViaCopy, "New Layer via Copy", category: .layer,
                          shortcut: KeyShortcut("j"), keywords: ["copy selection to layer"]),
        CommandDescriptor(.selectLayerPixels, "Select Layer Pixels", category: .select,
                          keywords: ["load selection", "layer transparency", "select pixels", "outline of layer"]),
        CommandDescriptor(.flipLayerHorizontal, "Flip Layer Horizontal", category: .layer, keywords: ["mirror layer", "flip layer", "transform"]),
        CommandDescriptor(.flipLayerVertical, "Flip Layer Vertical", category: .layer, keywords: ["mirror layer", "flip layer", "upside down", "transform"]),
        CommandDescriptor(.duplicateDocument, "Duplicate Image", category: .image, keywords: ["duplicate document", "copy document", "new window", "try a version"]),
        CommandDescriptor(.pasteInto, "Paste Into", category: .edit, shortcut: KeyShortcut("v", [.command, .option, .shift]),
                          keywords: ["paste into selection", "paste masked", "replace sky", "paste in frame"]),
        CommandDescriptor(.strokeSelection, "Stroke…", category: .edit, keywords: ["outline selection", "border", "frame", "stroke selection"]),
        CommandDescriptor(.trimTransparentEdges, "Trim Transparent Edges", category: .image, keywords: ["trim", "crop to content", "remove empty edges", "transparent pixels"]),
        CommandDescriptor(.layerViaCut, "New Layer via Cut", category: .layer,
                          shortcut: KeyShortcut("j", [.command, .shift]), keywords: ["cut selection to layer", "move selection to layer"]),

        CommandDescriptor(.showAssistant, "Assistant", category: .ai,
                          shortcut: KeyShortcut("k", [.command, .shift]), keywords: ["chat", "ai", "prompt"]),
        CommandDescriptor(.aiGenerate, "Generate Image…", category: .ai, keywords: ["text to image", "create"]),
        CommandDescriptor(.aiEditImage, "Edit Image with Prompt…", category: .ai, keywords: ["describe", "change"]),
        CommandDescriptor(.aiGenerativeFill, "Generative Fill…", category: .ai, keywords: ["inpaint", "replace", "selection"]),
        CommandDescriptor(.aiRemoveObject, "Remove Object", category: .ai,
                          keywords: ["content-aware fill", "erase", "delete", "cleanup"]),
        CommandDescriptor(.aiExpand, "Expand…", category: .ai, keywords: ["outpaint", "extend", "uncrop"]),
        CommandDescriptor(.aiRemoveBackground, "Remove Background", category: .ai,
                          keywords: ["cutout", "mask", "subject"]),
        CommandDescriptor(.aiColorMatch, "Match Color…", category: .ai, keywords: ["grade", "transfer", "reference"]),
        CommandDescriptor(.aiRelight, "Relight…", category: .ai, keywords: ["light", "lighting", "shadow"]),
        CommandDescriptor(.aiReflections, "Remove Reflections…", category: .ai, keywords: ["glare", "glass", "window"]),
        CommandDescriptor(.aiHarmonize, "Harmonize Layer…", category: .ai, keywords: ["blend", "composite", "match lighting"]),
        CommandDescriptor(.aiUpscale, "Upscale…", category: .ai, keywords: ["enlarge", "super resolution", "enhance"]),
        CommandDescriptor(.aiDistractions, "Find Distractions…", category: .ai, keywords: ["cleanup", "clean up", "remove clutter"]),
        CommandDescriptor(.aiPresets, "Presets…", category: .ai, keywords: ["look", "grade", "filter", "style"]),
        CommandDescriptor(.aiLensBlur, "Lens Blur…", category: .ai, keywords: ["depth", "bokeh", "background blur", "portrait"]),

        CommandDescriptor(.freeTransform, "Free Transform", category: .image, shortcut: KeyShortcut("t"),
                          keywords: ["scale", "rotate", "resize layer"]),
        CommandDescriptor(.crop, "Crop", category: .image, keywords: ["trim"]),
        CommandDescriptor(.applyTransform, "Apply Transform", category: .image, keywords: ["commit", "done", "return"]),
        CommandDescriptor(.cancelTransform, "Cancel Transform", category: .image, keywords: ["escape"]),
        CommandDescriptor(.applyCrop, "Apply Crop", category: .image, keywords: ["commit", "done", "return"]),
        CommandDescriptor(.cancelCrop, "Cancel Crop", category: .image, keywords: ["escape"]),
        CommandDescriptor(.swapColors, "Swap Colors", category: .edit, keywords: ["foreground", "background", "x"]),
        CommandDescriptor(.defaultColors, "Default Colors", category: .edit, keywords: ["black", "white", "reset colors", "d"]),
        CommandDescriptor(.brushSmaller, "Decrease Brush Size", category: .edit, keywords: ["smaller brush", "["]),
        CommandDescriptor(.brushLarger, "Increase Brush Size", category: .edit, keywords: ["bigger brush", "larger brush", "]"]),
        CommandDescriptor(.canvasSize, "Canvas Size…", category: .image, shortcut: KeyShortcut("c", [.command, .option]),
                          keywords: ["extend", "border", "margin", "more room", "add space", "resize canvas"]),
        CommandDescriptor(.imageSize, "Image Size…", category: .image, shortcut: KeyShortcut("i", [.command, .option]),
                          keywords: ["resize", "scale image", "dimensions", "pixels", "smaller", "larger", "resample"]),
        CommandDescriptor(.autoEnhance, "Auto Enhance", category: .image, shortcut: KeyShortcut("l", [.command, .shift]),
                          keywords: ["auto tone", "auto color", "auto contrast", "fix", "improve", "magic", "levels"]),
        CommandDescriptor(.autoColor, "Auto Color", category: .image, shortcut: KeyShortcut("b", [.command, .shift]),
                          keywords: ["white balance", "color cast", "neutral", "tint", "temperature", "fix colors", "auto white"]),
        CommandDescriptor(.autoStraighten, "Auto Straighten", category: .image,
                          keywords: ["level", "horizon", "tilt", "crooked", "rotate", "fix"]),
        CommandDescriptor(.straightenDocument, "Straighten Document", category: .image,
                          keywords: ["perspective", "keystone", "scan", "whiteboard", "receipt", "sign", "screen", "deskew"]),
        CommandDescriptor(.suggestCrop, "Suggest Crop", category: .image,
                          keywords: ["smart crop", "auto crop", "frame", "composition", "subject", "reframe"]),
        CommandDescriptor(.flipHorizontal, "Flip Horizontal", category: .image, keywords: ["mirror", "flip canvas", "reverse"]),
        CommandDescriptor(.flipVertical, "Flip Vertical", category: .image, keywords: ["mirror", "flip canvas", "upside down"]),
        CommandDescriptor(.rotateRight, "Rotate 90° Clockwise", category: .image, keywords: ["turn", "rotate image", "right"]),
        CommandDescriptor(.rotateLeft, "Rotate 90° Counterclockwise", category: .image, keywords: ["turn", "rotate image", "left"]),
        CommandDescriptor(.rotateArbitrary, "Rotate by Angle…", category: .image, keywords: ["arbitrary", "rotate canvas", "turn image", "degrees", "tilt"]),
        CommandDescriptor(.rotate180, "Rotate 180°", category: .image, keywords: ["turn", "rotate image", "upside down"]),
        CommandDescriptor(.toggleGammaBlending, "Blend Colors in Gamma Space", category: .image,
                          keywords: ["photoshop", "linear", "color space"]),
        CommandDescriptor(.repeatFilter, "Repeat Last Filter", category: .filter, shortcut: KeyShortcut("f", [.command, .option]),
                          keywords: ["again", "filter"]),
        CommandDescriptor(.liquify, "Liquify…", category: .filter, shortcut: KeyShortcut("x", [.command, .shift]),
                          keywords: ["warp", "push", "bloat", "pucker", "twirl", "reshape"]),
    ] + optionalCommands + LayerAlignment.allCases.map {
        CommandDescriptor(.align($0), $0.title, category: .layer, keywords: ["align", "line up", "center", "distribute"])
    } + AdjustmentKind.allCases.map {
        CommandDescriptor(.newAdjustment($0), $0.title, category: .image, keywords: ["adjustment", "layer"])
    } + FilterKind.allCases.map {
        CommandDescriptor(.filter($0), $0.fields.isEmpty ? $0.title : "\($0.title)…", category: .filter,
                          keywords: ["filter", $0.group.lowercased()])
    })
}

/// Commands of features a release can be built without (Config/Features.xcconfig).
private var optionalCommands: [CommandDescriptor] {
    var list: [CommandDescriptor] = []
    #if GLIMMER_PSD
    list.append(CommandDescriptor(.importReport, "Import Report…", category: .file,
                                  keywords: ["psd", "photoshop", "what was lost", "layers", "import"]))
    #endif
    #if GLIMMER_RAW
    list.append(CommandDescriptor(.developRaw, "Develop…", category: .layer,
                                  keywords: ["raw", "camera", "exposure", "white balance", "develop again", "dng"]))
    #endif
    #if GLIMMER_HEAL
    list.append(CommandDescriptor(.healSelection, "Heal Selection", category: .edit,
                                  keywords: ["remove object", "content-aware fill", "erase", "retouch", "spot", "dust", "wire", "cleanup", "fill from surroundings"]))
    #endif
    return list
}
