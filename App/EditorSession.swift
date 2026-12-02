import AppKit
import GlimmerAI
import GlimmerCore
import GlimmerRender
import GlimmerTools
import SwiftUI
import simd
import UniformTypeIdentifiers

/// Per-window editing state: the active tool, transient previews, panels and
/// every user command. Owns the document's undo registration.
@MainActor
@Observable
final class EditorSession {
    let document: GlimmerDocument
    let canvas = CanvasController()

    @ObservationIgnored weak var undoManager: UndoManager?

    var tool: ToolID = .move {
        didSet {
            guard oldValue != tool else { return }
            if oldValue == .magicSelect { ai?.resetMagicSelect() }
            if oldValue == .freeTransform { commitTransform() }
            if oldValue == .crop { cropSession = nil }
            if oldValue == .pen { finishPathSegment() }
            if tool == .freeTransform { beginTransform() }
            if tool == .crop { beginCrop() }
        }
    }
    /// Space held: the Hand tool takes over temporarily.
    var temporaryHand = false
    var effectiveTool: ToolID { temporaryHand ? .hand : tool }

    /// Non-undoable preview of an in-progress tool action.
    var overrides = LayerOverrides.none

    enum InspectorTab: String, CaseIterable {
        case layers = "Layers"
        case paths = "Paths"
        case channels = "Channels"
        case history = "History"
        case ai = "AI"
    }

    enum AISection: String {
        case assistant, generate, fill, expand, colorMatch, relight, reflections, harmonize, upscale, cleanup, presets, lensBlur
    }

    var inspectorTab = InspectorTab.layers
    /// The AI panel section to reveal (set by menu commands).
    var aiSection = AISection.assistant
    @ObservationIgnored private(set) var ai: AIController!

    /// The marquee being dragged (document coordinates).
    struct Marquee: Equatable {
        var start: SIMD2<Double>
        var current: SIMD2<Double>
        var ellipse: Bool
        var operation: Selection.Operation
        /// ⌥ while dragging: the press point is the centre.
        var fromCentre = false
        var rect: CGRectLike {
            fromCentre ? CGRectLike(x0: 2 * start.x - current.x, y0: 2 * start.y - current.y, x1: current.x, y1: current.y)
                       : CGRectLike(x0: start.x, y0: start.y, x1: current.x, y1: current.y)
        }
    }
    var marquee: Marquee?

    // MARK: Painting and selection-tool state

    var brush = BrushSettings()
    var foreground = SRGBColor(0, 0, 0)
    var background = SRGBColor(1, 1, 1)
    /// Alpha of the foreground and background colours (the colour wells' opacity).
    var foregroundOpacity = 1.0
    var backgroundOpacity = 1.0
    /// Paint into the active layer's mask instead of its pixels.
    var editingMask = false
    var wandTolerance = 32.0
    var wandContiguous = true
    var sampleAllLayers = true
    var gradientStyle = GradientStyle.linear
    var gradientToTransparent = false
    var gradientReverse = false
    /// Custom stops for the Gradient tool; nil = foreground to background.
    var gradientStops: [GradientStop]?
    /// Feather applied to selections as the marquee, lasso and wand make them (pixels).
    var selectionFeather = 0.0
    /// Tab hides every panel for a clean view of the image.
    var interfaceHidden = false
    /// Lasso being drawn (document points) and whether it's polygonal.
    var lasso: [SIMD2<Double>]?
    var lassoOperation = Selection.Operation.replace
    /// Gradient drag in progress (document points).
    var gradientDrag: (start: SIMD2<Double>, end: SIMD2<Double>)?
    /// Pointer position over the canvas, for the brush cursor (view points).
    var hoverPoint: SIMD2<Double>?
    /// The lines the current drag has snapped to, drawn on the canvas until the drag ends.
    var snapLines: [SnapLine] = []
    struct SnapLine: Equatable { let vertical: Bool; let position: Double }
    var selectionDialog: CommandID?
    /// Image › Rotate by Angle…: its sheet is up.
    var isRotateSheetPresented = false
    /// Edit › Stroke…: its sheet is up.
    var isStrokeSheetPresented = false

    // Phase 6 tools
    var transformSession: TransformSession?
    var cropSession: CropSession?
    var editingText: UUID?
    /// While text is being edited: the style at the caret or the start of the selection, and
    /// whether letters are selected (then the options bar styles only them).
    var textSelectionStyle: TextStyle?
    var textSelectionIsRange = false
    /// The open text editor, which styles the selected words.
    @ObservationIgnored weak var textStyler: (any TextStyler)?
    var textDefaults: (fontName: String, size: Double, alignment: GlimmerCore.TextAlignment) = ("HelveticaNeue-Bold", 96, .left)
    var activePathID: UUID?
    @ObservationIgnored var penDrag: (Int, Int, Int)?
    var penOpen = false
    var shapeKind = ShapeKind.rectangle
    var shapeLineWidth = 8.0
    /// Crop throws away pixels outside the new canvas (as in the web app and Photoshop).
    static let cropDeletesKey = "crop.deletePixels"
    var cropDeletesPixels = UserDefaults.standard.object(forKey: EditorSession.cropDeletesKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(cropDeletesPixels, forKey: Self.cropDeletesKey) }
    }
    var shapeCornerRadius = 32.0
    var shapeStrokeWidth = 0.0
    /// Fill of new shapes; nil follows the foreground colour.
    var shapeFillColor: SRGBColor?
    var shapeStrokeColor = SRGBColor(0, 0, 0)
    @ObservationIgnored var originalShapeState: DocumentState?
    var shapeDrag: (start: SIMD2<Double>, end: SIMD2<Double>)?
    var guideDrag: (id: UUID?, axis: Guide.Axis, position: Double)?

    // Phase 7: filters, retouching, liquify, channels
    var filterDialog: FilterSettings?
    var lastFilter: FilterSettings?
    /// The selection Deselect took away, for Select › Reselect (⇧⌘D).
    var lastSelection: Selection?
    /// The layer shown alone by ⌥-click on its eye, and every layer's visibility before.
    @ObservationIgnored var soloVisibility: (layerID: UUID, before: [UUID: Bool])?
    var isPreviewingFilter = false
    @ObservationIgnored var filterEngineCache: FilterEngine?
    @ObservationIgnored var filterPreviewTask: Task<Void, Never>?
    /// While previewing a smart filter: the state to restore on Cancel, and the filter being edited.
    @ObservationIgnored var smartFilterPreviewBase: DocumentState?
    /// The last finished preview of a pixel filter, which OK uses as it is when nothing changed since.
    @ObservationIgnored var filterPreviewResult: (settings: FilterSettings, layerID: UUID, signature: Int, tiles: TileGrid)?
    @ObservationIgnored var smartFilterEditIndex: Int?
    var cloneSource: SIMD2<Double>?
    var cloneAligned = true
    @ObservationIgnored var cloneOffset: SIMD2<Double>?
    var retouchStrength = 0.5
    var patternKind = PatternKind.checkerboard
    var patternScale = 32.0
    var dodgeExposure = 0.5
    var dodgeRange = 1
    @ObservationIgnored var smudge: (engine: SmudgeEngine, sampler: StrokeSampler, layer: UUID, last: SIMD2<Double>)?
    var liquify: LiquifySession?
    var liquifyMode = LiquifyEngine.Mode.forward
    var liquifySize = 150.0
    var liquifyPressure = 0.5
    /// Which channels the canvas shows: bits 1 red, 2 green, 4 blue, 8 alpha (15 = the normal view).
    var channelMask = 15
    var isPaletteOpen = false
    var showNavigator = false {
        didSet { if showNavigator { scheduleNavigatorRefresh(delay: 0) } }
    }
    var navigatorImage: CGImage?
    @ObservationIgnored var navigatorTask: Task<Void, Never>?
    /// Histogram of what the Levels layer being edited receives (the layers below it).
    var levelsHistogram: (layerID: UUID, histogram: Histogram)?

    @ObservationIgnored var stroke: (engine: StrokeEngine, sampler: StrokeSampler, layer: UUID, mask: Bool)?
    @ObservationIgnored var lastStrokePoint: SIMD2<Double>?
    @ObservationIgnored var clipboard: (grid: TileGrid, changeCount: Int)?

    /// The floating side panel (layers and friends, or the assistant) and the tool rail.
    var showLayersPanel = false
    var showTools = true
    /// Classic layout docks the panel at the right edge and keeps it open (the web app's "Classic").
    static let classicLayoutKey = "ui.classicLayout"
    var classicLayout = UserDefaults.standard.bool(forKey: EditorSession.classicLayoutKey) {
        didSet { UserDefaults.standard.set(classicLayout, forKey: Self.classicLayoutKey) }
    }
    /// The start card on an untouched blank document can be put away.
    var startCardDismissed = CommandLine.arguments.contains("-uiTestingNewDocument") || UserDefaults.standard.bool(forKey: "skipStartCard")   // `-skipStartCard YES`: a visiting test's start line
    /// The window title (document name), shown in the chip at the top left.
    var documentName = "Untitled"
    var isExportSheetPresented = false
    var isLayerStylePresented = false
    var isImageSizePresented = false
    /// Heal Selection asks before filling a large area: the reason, while the question is up.
    var healWarning: String?
    /// A question or refusal about the text service, while it is up (`AIController+TextGate`).
    var textNotice: AIController.TextNotice?
    var isCanvasSizePresented = false
    /// What the import of a Photoshop file kept and lost, for this window. Shown once when the
    /// file opens and again from File › Import Report…. Not saved with the document.
    var importReport: PSDImportReport? { state.importReport }
    var isImportReportPresented = false
    /// File › Export… › Photoshop File…: the sheet with what the file will hold (`EditorSession+PSD`).
    var isPSDExportPresented = false
    /// Layer › Develop…: the RAW layer being developed again (its id), while the sheet is up.
    var isRawDevelopPresented = false
    var exportOptions = ExportOptions()
    var isExporting = false
    var errorMessage: String?
    var isBatchSheetPresented = false
    /// A sibling app the assistant needed but that isn't running (offers to open it).
    var offlineSibling: SiblingApp?
    /// The name an agent or sibling gave the document (POST /documents with `name`).
    var explicitName: String?
    /// Made through the agent API: never reused as the "untouched start document".
    @ObservationIgnored var madeByAPI = false

    /// Names the untitled document: the window title (and the name Save suggests) and the chip.
    func setDocumentName(_ name: String) {
        explicitName = name
        func apply() {
            guard let window = canvasWindow, let document = NSDocumentController.shared.document(for: window) else { return }
            document.displayName = name
            window.title = name
            documentName = name
        }
        apply()
        // A new window may not be attached yet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated(apply) }
    }

    /// The untouched start document takes another document's content (one undo step).
    func replaceUntouched(with new: DocumentState) {
        document.beginTransaction("New Document")  // an agent request: its own undo step
        edit("New Document") { $0 = new }
        document.endTransaction(undoManager: undoManager)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.canvas.perform(.fitToWindow) }
    }

    /// Set while asking whether a Free Transform may turn this many text layers into pixels.
    var rasterizeTextConfirmation: Int?

    /// Bumped to move the keyboard focus to the omnibar (/ on the canvas).
    var omnibarFocusRequest = 0
    /// A layer whose name field should open (Return in the Layers panel).
    var renameRequest: UUID?

    func requestOmnibarFocus() {
        if UserDefaults.standard.object(forKey: Preferences.showOmnibarKey) as? Bool ?? true, !interfaceHidden {
            omnibarFocusRequest += 1
        } else {
            isPaletteOpen = true
        }
    }

    /// An image a sibling app handed over to edit: Save writes it back (`EditorSession+Linked`).
    /// Set through `link(to:)`, so the link is saved with the document too.
    var linkedImage: LinkedImage?
    /// The document was linked, and after a restart its file can't be reached or written:
    /// what it was linked to and why not. Save explains instead of writing anywhere.
    var brokenLink: (link: DocumentLink, reason: String)?
    /// The linked file's security scope, held open while the window lives.
    @ObservationIgnored var linkAccess: URL?
    /// Counts changes of the document, and its value when the linked file was last saved back.
    @ObservationIgnored var stateGeneration = 0
    @ObservationIgnored var savedBackGeneration: Int?
    @ObservationIgnored var linkedCloser: LinkedWindowCloser?
    /// When the paid-results question was last answered, so the same close doesn't ask it twice.
    @ObservationIgnored var paidQuestionAnsweredAt: Date?
    /// This document's entry in the link journal (`LinkJournal`) while it is linked, and when it was linked.
    @ObservationIgnored var journalID: String?
    @ObservationIgnored var linkedAt: Date?
    /// Steps were made that are not saved back into the linked file.
    var hasUnreturnedEdits = false
    /// How many steps wait to be saved back.
    @ObservationIgnored var unreturnedSteps = 0
    /// With `recovered`: left knowingly (Quit, or Keep for Later) rather than by a stop. "Kept from last time", not "Brought back".
    var keptFromLastTime = false
    /// The journal could not keep the last steps (no room on the disk): what the window says about it, until a write fits again.
    var journalRoomTrouble: String?
    @ObservationIgnored var quickAutosave: Task<Void, Never>?
    /// Brought back from the link journal with edits that were not saved back when Glimmer stopped: said in the
    /// window and in `linkedFile.recovered` until they are saved back or declined.
    var recovered = false
    /// Looks at the linked file while the window is open (`watchLinkedFile`).
    @ObservationIgnored var linkWatch: Timer?

    func setLinkedImage(_ image: LinkedImage) { linkedImage = image }
    /// The document's window, set by the canvas.
    @ObservationIgnored weak var canvasWindow: NSWindow?
    /// A short message shown over the canvas for a few seconds.
    private(set) var toast: String?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    /// Puts back what a small delete removed (a brush preset, a saved action, a swatch), offered as Undo in
    /// the toast that says it was deleted (COMFORT.md 72: small deletes ask nothing, but can be undone).
    private(set) var toastUndo: (() -> Void)?
    /// The toast's button title: Undo, or Show in Finder after an export (COMFORT.md 56).
    private(set) var toastActionTitle = "Undo"

    /// The toast's Undo: puts the deleted thing back and closes the toast.
    func undoToast() {
        toastUndo?()
        toastUndo = nil
        toast = nil
        toastTask?.cancel()
    }

    func showToast(_ message: String, actionTitle: String = "Undo", undo: (() -> Void)? = nil) {
        toast = message
        toastUndo = undo
        toastActionTitle = actionTitle
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(undo == nil ? 3.5 : 8))
            guard !Task.isCancelled else { return }
            self?.toast = nil
            self?.toastUndo = nil
        }
    }

    private(set) var thumbnails: [UUID: CGImage] = [:]
    private(set) var maskThumbnails: [UUID: CGImage] = [:]

    @ObservationIgnored let metal = MetalContext.shared
    @ObservationIgnored private lazy var thumbnailRenderer = metal.flatMap { try? ThumbnailRenderer(context: $0) }
    @ObservationIgnored private var thumbnailKeys: [String: Int] = [:]
    @ObservationIgnored private var thumbnailTask: Task<Void, Never>?
    @ObservationIgnored private var move: (layer: UUID, start: SIMD2<Double>, bounds: PixelRect?)?

    /// How the local agent API addresses this window's document.
    let agentID = UUID().uuidString

    init(document: GlimmerDocument) {
        self.document = document
        canvas.documentSize = document.state.size
        ai = AIController(session: self)
        observeDocument()
        refreshThumbnails()
        // A document read from disk (a restored window) may carry its link.
        document.onLinkRead = { [weak self] in self?.restoreLink() }
        // After every step: a linked document writes its journal entry, an untitled one of the person's own is autosaved soon.
        // (Through the registry, not through this instance: SwiftUI may make more than one session for a document
        // before one of them gets the window, and the step must reach the one that has it.)
        document.willChange = { [weak document] in
            guard let document else { return }
            AgentRegistry.shared.sessions.first { $0.document === document }?.commitLiveEdit()
        }
        document.onStep = { [weak document] in
            guard let document else { return }
            AgentRegistry.shared.sessions.first { $0.document === document }?.afterStep()
        }
        NotificationCenter.default.addObserver(forName: MemoryPressure.changed, object: nil, queue: .main) { [weak self] note in
            let level = MemoryPressure.level(of: note)
            MainActor.assumeIsolated { self?.memoryPressure(level) }
        }
    }

    /// Memory pressure (MemoryPressure): the encoded layers kept between autosaves go, and none are kept until
    /// pressure is normal again (a save then encodes what it writes); a Navigator image nobody sees goes; on critical
    /// also the AI's depth map. The layer thumbnails stay: about 27 KB a layer, and dropping them would blank the
    /// Layers panel for nothing. Pixels, undo and anything unsaved are never touched.
    func memoryPressure(_ level: MemoryPressure.Level) {
        let encoded = document.encodedLayers
        encoded.isPaused = level != .normal
        guard level != .normal else { return }
        MemoryPressure.shared.freedBytes += encoded.byteCount
        encoded.removeAll()
        if !showNavigator { navigatorImage = nil }
        if level == .critical { ai.dropDepthCache() }
    }

    #if DEBUG
    /// The canvas's compositor, by kind (set by the canvas), for GET /api/v1/debug/memory.
    @ObservationIgnored var canvasMemory: ((_ countTiles: Bool) -> [String: Int])?

    /// What this window holds, in bytes by kind (debug builds, GET /api/v1/debug/memory, 2026-11-26). Layer textures
    /// are counted once each, however many layers or grids share them; what undo keeps beyond the document as it is
    /// now isn't reachable here, and shows in the process's Metal total instead.
    /// With `tiles`, also how many layer textures show nothing or are one colour (each read back: slow, so only asked).
    func memoryReport(tiles: Bool = false) -> [String: Any] {
        var seen = Set<UInt64>(), bytes = 0, textures = 0, solid = 0, empty = 0, uniform = 0
        func add(_ grid: TileGrid) {
            for tile in grid.tiles.values {
                switch tile {
                case .solid: solid += 1
                case .texture(let t):
                    guard seen.insert(t.id).inserted else { continue }
                    bytes += t.texture.allocatedSize; textures += 1
                    guard tiles else { continue }
                    switch Tile.content(of: tile.pixels()) {
                    case .empty: empty += 1
                    case .uniform: uniform += 1
                    case .varied: break
                    }
                }
            }
        }
        for layer in state.allLayers {
            switch layer.content {
            case .raster(let grid): add(grid)
            case .smart(let s): add(s.source)
            default: break
            }
            if let mask = layer.mask { add(mask.tiles) }
        }
        if let selection = state.selection { add(selection.tiles) }
        func imageBytes(_ image: CGImage?) -> Int { image.map { $0.bytesPerRow * $0.height } ?? 0 }
        return ["id": agentID, "width": state.width, "height": state.height, "layers": state.allLayers.count,
                "layerTextureBytes": bytes, "layerTextures": textures, "layerSolidTiles": solid,
                "encodedCacheBytes": document.encodedLayers.byteCount,
                "thumbnailBytes": thumbnails.values.reduce(0) { $0 + imageBytes($1) }, "navigatorBytes": imageBytes(navigatorImage),
                "canvas": canvasMemory?(tiles) ?? [:]].merging(tiles ? ["layerEmptyTextures": empty, "layerUniformTextures": uniform] : [:]) { a, _ in a }
    }
    #endif

    var state: DocumentState { document.state }
    var activeLayer: Layer? { state.activeLayer }

    // MARK: Observation

    private func observeDocument() {
        withObservationTracking {
            _ = document.state
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.documentDidChange()
                self.observeDocument()
            }
        }
    }

    private func documentDidChange() {
        stateGeneration += 1
        canvas.documentSize = state.size
        canvas.requestRender()
        thumbnailTask?.cancel()
        thumbnailTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            refreshThumbnails()
        }
        if showNavigator { scheduleNavigatorRefresh(delay: 400) }
    }

    /// The navigator shows a small flattened preview; it's rebuilt off the main
    /// thread once edits pause (longer pauses for very large documents).
    func scheduleNavigatorRefresh(delay: Int) {
        navigatorTask?.cancel()
        guard let metal else { return }
        let snapshot = state
        let pixels = snapshot.width * snapshot.height
        navigatorTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delay + (pixels > 36_000_000 ? 1200 : 0)))
            guard !Task.isCancelled else { return }
            let image = await imageWork(priority: .utility) { () -> CGImage? in
                try? ImageExporter.previewSRGB(snapshot, maxSide: 480, context: metal)
            }
            guard !Task.isCancelled, let self, let image else { return }
            self.navigatorImage = image
        }
    }

    /// Recomputes `levelsHistogram` for `layerID` off the main thread.
    func refreshLevelsHistogram(for layerID: UUID) async {
        guard let metal else { return }
        let below = state.below(layerID)
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let histogram = await imageWork(priority: .utility) { () -> Histogram? in
            guard let full = try? ImageExporter.flattenedSRGB(below, context: metal) else { return nil }
            return Histogram(image: full)
        }
        guard !Task.isCancelled, let histogram else { return }
        levelsHistogram = (layerID, histogram)
    }

    nonisolated static func downscaled(_ image: CGImage, maxSide: Int) -> CGImage? {
        let scale = Double(maxSide) / Double(max(image.width, image.height))
        guard scale < 1 else { return image }
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    private func refreshThumbnails() {
        guard let renderer = thumbnailRenderer else { return }
        var next: [UUID: CGImage] = [:]
        var nextMasks: [UUID: CGImage] = [:]
        var keys: [String: Int] = [:]
        let bounds = state.bounds

        func cached(_ key: String, _ signature: Int, _ old: CGImage?, _ make: () -> CGImage?) -> CGImage? {
            var h = Hasher()
            h.combine(signature)
            h.combine(bounds)
            let k = h.finalize()
            keys[key] = k
            if thumbnailKeys[key] == k, let old { return old }
            return make()
        }

        for layer in state.allLayers {
            let id = layer.id
            switch layer.content {
            case .raster(let grid):
                next[id] = cached("\(id)", grid.contentSignature, thumbnails[id]) {
                    renderer.thumbnail(of: grid, documentBounds: bounds, maxPixels: 96)
                }
            case .smart(let smart):
                let src = PixelRect(x: 0, y: 0, width: smart.width, height: smart.height)
                next[id] = cached("\(id)", smart.source.contentSignature, thumbnails[id]) {
                    renderer.thumbnail(of: smart.source, documentBounds: src, maxPixels: 96)
                }
            default:
                break
            }
            if let mask = layer.mask {
                var h = Hasher()
                h.combine(mask.tiles.contentSignature)
                h.combine(mask.defaultValue)
                nextMasks[id] = cached("\(id).mask", h.finalize(), maskThumbnails[id]) {
                    renderer.thumbnail(of: mask.tiles, documentBounds: bounds, maxPixels: 96, background: mask.defaultValue)
                }
            }
        }
        thumbnailKeys = keys
        thumbnails = next
        maskThumbnails = nextMasks
    }

    // MARK: Editing helpers

    /// `movesPixels`: Move, Free Transform, crop, rotate, flip and merge, which Lock Transparent Pixels lets through.
    func edit(_ name: String, movesPixels: Bool = false, _ change: (inout DocumentState) throws -> Void) {
        commitLiveEdit()
        do {
            try document.edit(name, undoManager: undoManager, movesPixels: movesPixels, change)
        } catch {
            report(error)
        }
    }

    func report(_ error: Error) {
        // A model that isn't downloaded: ask the person (never downloaded without their click).
        if let missing = error as? ModelMissingError, !ai.runningAPISteps {
            ai.modelRequest = ModelDownloadRequest(models: missing.missing, retry: nil)
            return
        }
        errorMessage = PersonMessage.text(for: error)
    }

    // MARK: Live edits (sliders, colour wells)

    @ObservationIgnored private var liveEdit: (name: String, before: DocumentState, movesPixels: Bool)?
    /// The layer a live gesture on "the active layer" changes, fixed while the gesture lasts.
    @ObservationIgnored private var liveLayerTarget: UUID?
    @ObservationIgnored private var liveEditCommit: Task<Void, Never>?
    /// While above zero, a live edit is not committed when the control goes quiet: a slider is
    /// still held (a pause mid-drag must not split it), or a dialog is open whose OK makes the
    /// one step and whose Cancel leaves none (Layer Style).
    @ObservationIgnored private var liveHolds = 0

    /// A slider drag or a dialog begins (`true`) or ends (`false`). The last end commits the
    /// live edit as one undo step.
    func holdLiveEdit(_ held: Bool) {
        if held {
            liveHolds += 1
            liveEditCommit?.cancel()
        } else {
            liveHolds = max(0, liveHolds - 1)
            if liveHolds == 0 { commitLiveEdit() }
        }
    }

    /// Applies a change immediately and records one undo step once the control
    /// goes quiet (or `commitLiveEdit()` is called, e.g. when a drag ends).
    func live(_ name: String, movesPixels: Bool = false, _ change: (inout DocumentState) -> Void) {
        if liveEdit == nil || liveEdit?.name != name {
            commitLiveEdit()
            liveEdit = (name, state, movesPixels)
        }
        change(&document.state)
        liveEditCommit?.cancel()
        guard liveHolds == 0 else { return }
        liveEditCommit = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            commitLiveEdit()
        }
    }

    func commitLiveEdit() {
        liveEditCommit?.cancel()
        liveEditCommit = nil
        if liveHolds == 0 { liveLayerTarget = nil }
        guard let edit = liveEdit else { return }
        liveEdit = nil
        document.commitInteractiveEdit(edit.name, undoManager: undoManager, before: edit.before, movesPixels: edit.movesPixels)
    }

    /// Discards an in-progress live edit (e.g. Cancel in a dialog).
    func revertLiveEdit(to snapshot: DocumentState) {
        liveEditCommit?.cancel()
        liveEdit = nil
        liveHolds = 0
        document.state = snapshot
    }

    /// Live change to the active layer: the layer active when the gesture began, for the whole gesture,
    /// even if another layer becomes active meanwhile (an AI result landing mid-drag, COMFORT.md 77).
    func liveLayer(_ name: String, _ change: @escaping (inout Layer) -> Void) {
        let pinned = liveLayerTarget.flatMap { state.layer(id: $0) != nil ? $0 : nil }
        guard let id = pinned ?? state.activeLayerID else { return }
        liveLayerTarget = id
        live(name) { $0.updateLayer(id, change) }
    }

    /// Records a pending live step, then undoes or redoes (Edit menu, ⌘Y, History's menu): without
    /// this, ⌘Z right after a nudge undid the step before it and the nudge was recorded afterwards.
    func undo() { commitLiveEdit(); undoManager?.undo() }
    func redo() { commitLiveEdit(); undoManager?.redo() }

    // MARK: Commands

    func canPerform(_ id: CommandID) -> Bool { canPerform(id, in: state) }

    /// Whether `id` can run with `layerID` as the active layer: for a context menu on a row that isn't
    /// selected, so the menu shows what it will do to that layer.
    func canPerform(_ id: CommandID, onLayer layerID: UUID?) -> Bool {
        var probe = state
        probe.activeLayerID = layerID ?? probe.activeLayerID
        return canPerform(id, in: probe)
    }

    func canPerform(_ id: CommandID, in s: DocumentState) -> Bool { availability(id, in: s).enabled }

    /// Whether `id` can run, and if not, why, in the window's language (SIBLINGS.md, "Komfort": a disabled
    /// command says why; after Jämmer ce38c13). The menus show the reason as the item's tooltip, ⌘K shows
    /// it under a dimmed row, and a command that has become unavailable says it instead of beeping.
    func availability(_ id: CommandID, onLayer layerID: UUID? = nil) -> (enabled: Bool, reason: String?) {
        var probe = state
        probe.activeLayerID = layerID ?? probe.activeLayerID
        return availability(id, in: probe)
    }

    func availability(_ id: CommandID, in s: DocumentState) -> (enabled: Bool, reason: String?) {
        let path = s.path(of: s.activeLayerID)
        let layer = s.activeLayer
        func no(_ reason: String) -> (Bool, String?) { (false, reason) }
        let ok: (Bool, String?) = (true, nil)
        let noLayer = String(localized: "Select a layer first.")
        let pixelsOnly = String(localized: "This works on a pixel layer. Rasterize the layer first.")
        let needsSelection = String(localized: "Make a selection first.")
        func pixelLayerWithContent() -> (Bool, String?) {
            guard let layer else { return no(noLayer) }
            guard layer.isRaster else { return no(pixelsOnly) }
            return layer.tiles.isEmpty ? no(String(localized: "The layer is empty.")) : ok
        }
        if id.adjustmentKind != nil { return ok }
        if id.filterKind != nil {
            if case .smart? = layer?.content { return ok }
            return pixelLayerWithContent()
        }
        if id == .liquify { return pixelLayerWithContent() }
        if id.alignment != nil {
            guard let layer else { return no(noLayer) }
            return Self.alignBounds(layer) != nil ? ok : no(String(localized: "This layer has no content to align."))
        }
        switch id {
        case .repeatFilter:
            guard lastFilter != nil else { return no(String(localized: "No filter has been applied yet.")) }
            if case .smart? = layer?.content { return ok }
            return layer?.isRaster == true ? ok : no(pixelsOnly)
        case .duplicateLayer, .deleteLayer, .groupLayers, .layerStyle:
            return layer != nil ? ok : no(noLayer)
        case .bringLayerForward, .bringLayerToFront:
            guard let path else { return no(noLayer) }
            return path.last! < s.children(of: Array(path.dropLast())).count - 1 ? ok : no(String(localized: "The layer is already at the top."))
        case .sendLayerBackward, .sendLayerToBack:
            guard let path else { return no(noLayer) }
            return path.last! > 0 ? ok : no(String(localized: "The layer is already at the bottom."))
        case .ungroupLayers:
            return layer?.isGroup == true ? ok : no(String(localized: "Select a group to ungroup."))
        case .toggleLockTransparency:
            guard let layer else { return no(noLayer) }
            return layer.isRaster ? ok : no(String(localized: "Lock Transparent Pixels works on pixel layers."))
        case .toggleClipping:
            guard let path else { return no(noLayer) }
            return layer?.isClipped == true || path.last! > 0 ? ok : no(String(localized: "The bottom layer has nothing below it to clip to."))
        case .addMaskRevealAll, .addMaskHideAll:
            guard let layer else { return no(noLayer) }
            return layer.mask == nil ? ok : no(String(localized: "The layer already has a mask."))
        case .toggleMask, .deleteMask, .editMask:
            return layer?.mask != nil ? ok : no(String(localized: "The layer has no mask."))
        case .convertToSmartObject:
            guard let layer else { return no(noLayer) }
            return (layer.isRaster && !layer.tiles.isEmpty) || layer.isText ? ok : no(String(localized: "Only a pixel layer with content or a text layer can become a smart object."))
        case .trimTransparentEdges:
            if transformSession != nil { return no(String(localized: "Apply or cancel the transform first.")) }
            return cropSession != nil ? no(String(localized: "Apply or cancel the crop first.")) : ok
        case .flipLayerHorizontal, .flipLayerVertical:
            guard let layer else { return no(noLayer) }
            if transformSession != nil { return no(String(localized: "Apply or cancel the transform first.")) }
            return layer.isAdjustment ? no(String(localized: "An adjustment layer has nothing to flip.")) : ok
        case .selectLayerPixels:
            guard let layer else { return no(noLayer) }
            return layer.isAdjustment ? no(String(localized: "An adjustment layer has no pixels of its own.")) : ok
        case .rasterizeLayer:
            guard let layer else { return no(noLayer) }
            if layer.isRaster { return no(String(localized: "The layer is already pixels.")) }
            return layer.isAdjustment ? no(String(localized: "An adjustment layer can't be rasterized.")) : ok
        case .export, .exportPNG, .exportForWeb:
            return isExporting ? no(String(localized: "An export is already running.")) : ok
        case .autoEnhance, .autoStraighten, .suggestCrop, .autoColor, .selectPeople, .copyImageText, .textToLayers,
             .selectSky, .straightenDocument:
            return isUntouchedBlank ? no(String(localized: "Open or make an image first.")) : ok
        case .developRaw:
            #if GLIMMER_RAW
            return s.activeLayer?.raw != nil ? ok : no(String(localized: "The active layer wasn't opened from a RAW file."))
            #else
            return no(String(localized: "The active layer wasn't opened from a RAW file."))
            #endif
        case .importReport:
            #if GLIMMER_PSD
            return importReport != nil ? ok : no(String(localized: "This document didn't come from a Photoshop file."))
            #else
            return no(String(localized: "This document didn't come from a Photoshop file."))
            #endif
        case .reselect:
            return lastSelection != nil ? ok : no(String(localized: "Nothing has been deselected yet."))
        case .deselect, .invertSelection, .aiRemoveObject, .featherSelection, .growSelection, .shrinkSelection, .borderSelection, .smoothSelection, .healSelection:
            return s.selection != nil ? ok : no(needsSelection)
        case .copy, .cut, .fillForeground, .fillBackground, .fillPattern, .layerViaCopy:
            // Without a selection, Copy and Cut take the whole layer.
            guard layer != nil else { return no(noLayer) }
            return s.activeLayer?.isRaster == true ? ok : no(pixelsOnly)
        case .clearPixels, .layerViaCut, .strokeSelection:
            // New Layer via Cut needs a selection, as in Photoshop: there is nothing to cut without one.
            guard s.selection != nil else { return no(needsSelection) }
            return s.activeLayer?.isRaster == true ? ok : no(pixelsOnly)
        case .freeTransform:
            let transformable = s.activeLayer.map { $0.isRaster || $0.isText || $0.isGroup || $0.vectorMask != nil || { if case .smart = $0.content { true } else { false } }($0) } ?? false
            return transformable ? ok : no(layer == nil ? noLayer : String(localized: "This kind of layer can't be transformed."))
        case .zoomIn, .zoomOut, .fitToWindow, .actualSize, .rotateViewLeft, .rotateViewRight, .resetViewRotation:
            return canvas.canPerform(id) ? ok : (false, nil)
        case .clearGuides:
            return s.aids.guides.isEmpty ? no(String(localized: "There are no guides.")) : ok
        case .applyTransform, .cancelTransform:
            return transformSession != nil ? ok : no(String(localized: "Free Transform isn't on (Image › Free Transform)."))
        case .applyCrop, .cancelCrop:
            return cropSession != nil ? ok : no(String(localized: "The Crop tool isn't on (Image › Crop)."))
        case .swapColors, .defaultColors, .brushSmaller, .brushLarger:
            return ok
        case .pasteInto:
            guard s.selection != nil else { return no(needsSelection) }
            if let clip = clipboard, clip.changeCount == NSPasteboard.general.changeCount { return ok }
            let picture = (NSPasteboard.general.types ?? []).contains(where: { [.png, .tiff].contains($0) })
            return picture ? ok : no(String(localized: "There is no picture to paste."))
        case .paste:
            // Whether the pasteboard holds a picture (its types only; nothing is read).
            let types = NSPasteboard.general.types ?? []
            return types.contains(where: { [.png, .tiff, .fileURL].contains($0) }) ? ok : no(String(localized: "There is no picture to paste."))
        case .mergeDown:
            return s.mergeDownGroup() != nil ? ok : no(Self.mergeDownReason(s))
        case .mergeVisible:
            return s.visibleLayersGroup() != nil ? ok : no(String(localized: "Fewer than two layers are visible."))
        case .flattenImage:
            return s.flattenGroup() != nil ? ok : no(String(localized: "The image is already one layer."))
        default:
            return ok
        }
    }

    /// Why Merge Down can't merge (the conditions of DocumentState.mergeDownGroup).
    static func mergeDownReason(_ s: DocumentState) -> String {
        guard let path = s.path(of: s.activeLayerID), let active = s.layer(at: path) else { return String(localized: "Select a layer first.") }
        guard let i = path.last, i > 0 else { return String(localized: "There is no layer below to merge with.") }
        let below = s.children(of: Array(path.dropLast()))[i - 1]
        if !active.isVisible || !below.isVisible { return String(localized: "Both layers must be visible.") }
        if below.isAdjustment { return String(localized: "The layer below is an adjustment layer.") }
        if below.isClipped { return String(localized: "The layer below is clipped.") }
        return String(localized: "The layer below doesn't use the Normal blend mode.")
    }


    func isChecked(_ id: CommandID) -> Bool {
        switch id {
        case .toggleGammaBlending: state.blendSpace == .gamma
        case .toggleClipping: activeLayer?.isClipped == true
        case .toggleLockTransparency: activeLayer?.lockTransparency == true
        case .toggleRulers: state.aids.rulersVisible
        case .toggleGrid: state.aids.grid.isVisible
        case .toggleSnap: state.aids.snap
        case .toggleNavigator: showNavigator
        case .toggleClassicLayout: classicLayout
        case .hideInterface: interfaceHidden
        case .toggleMask: activeLayer?.mask?.isEnabled == false
        case .editMask: editingMask
        default: false
        }
    }

    func perform(_ id: CommandID) {
        // Asked again when it runs: a command that became unavailable since its menu was drawn says why.
        let available = availability(id)
        guard available.enabled else {
            if let reason = available.reason, !ai.runningAPISteps { showToast(reason) }
            return
        }
        if let alignment = id.alignment {
            if let layer = state.activeLayerID { alignLayer(layer, alignment) }
            return
        }
        if let kind = id.adjustmentKind {
            // With a selection, the selection becomes its mask and is dropped, as in Photoshop (one undo step).
            let layer = Layer(name: layerName(kind.title), content: .adjustment(Adjustment(kind)))
            edit(stepName("New \(String(localized: String.LocalizationValue(kind.title)))", english: "New \(kind.title)")) {
                $0.insertLayerMaskedBySelection(layer, keepSelection: false)
            }
            return
        }
        if let kind = id.filterKind {
            openFilter(kind)
            return
        }
        switch id {
        case .commandPalette:
            isPaletteOpen.toggle()
        case .toggleClassicLayout:
            classicLayout.toggle()
            // The canvas just changed width: fit the image to it again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.canvas.perform(.fitToWindow) }
        case .toggleNavigator:
            showNavigator.toggle()
        case .hideInterface:
            interfaceHidden.toggle()
        case .fillForeground: fill(with: foreground, opacity: foregroundOpacity, name: "Fill")
        case .fillBackground: fill(with: background, opacity: backgroundOpacity, name: "Fill")
        case .fillPattern: fillWithPattern()
        case .exportWebProject: exportWebProject()
        case .exportPNG: export(options: ExportOptions(format: .png))
        case .autoEnhance: ai.autoEnhance()
        case .autoStraighten: ai.autoStraighten()
        case .suggestCrop: ai.suggestCrop()
        case .batchProcess: isBatchSheetPresented = true
        case .autoColor: ai.autoColor()
        case .selectPeople: ai.selectPeople()
        case .copyImageText: ai.copyImageText()
        case .textToLayers: ai.textToLayers()
        case .selectSky: ai.selectSky()
        case .straightenDocument: ai.straightenDocument()
        case .exportForWeb:
            var web = ExportOptions.web
            web.colorSpace = .sRGB
            exportOptions = web
            isExportSheetPresented = true
        case .newDocument: DocumentOpener.shared.showNewDocumentWindow()
        case .openDocument: DocumentOpener.shared.showOpenPanel()
        case .showLayers, .showPaths, .showChannels, .showHistory:
            showLayersPanel = true
            inspectorTab = id == .showLayers ? .layers : id == .showPaths ? .paths : id == .showChannels ? .channels : .history
        case .repeatFilter:
            if let f = lastFilter { applyFilter(f) }
        case .liquify:
            beginLiquify()
        case .newLayer:
            addLayer(Layer(name: state.nextLayerName(prefix: layerName("Layer")), content: .raster(TileGrid())), actionName: "New Layer")
        case .newGroup:
            addLayer(Layer(name: state.nextLayerName(prefix: String(localized: "layer.name.group", defaultValue: "Group")), blendMode: .passThrough,
                           content: .group(LayerGroup())), actionName: "New Group")
        case .newSolidFill:
            addFillLayer(Layer(name: layerName("Color Fill"), content: .fill(.solid(SRGBColor(0.2, 0.45, 0.9)))))
        case .newGradientFill:
            let w = Double(state.width), h = Double(state.height)
            addFillLayer(Layer(name: layerName("Gradient Fill"), content: .fill(.gradient(
                GradientFill(start: SIMD2(0, h / 2), end: SIMD2(w, h / 2))))))
        case .newPatternFill:
            addFillLayer(Layer(name: layerName("Pattern Fill"), content: .fill(.pattern(PatternFill()))))
        case .duplicateLayer:
            edit("Duplicate Layer") { $0.duplicateActiveLayer() }
        case .deleteLayer:
            edit("Delete Layer") { $0.deleteActiveLayer() }
        case .bringLayerForward:
            edit("Bring Forward") { $0.moveActiveLayer(by: 1) }
        case .sendLayerBackward:
            edit("Send Backward") { $0.moveActiveLayer(by: -1) }
        case .bringLayerToFront:
            edit("Bring to Front") { $0.moveActiveLayer(by: Int.max / 2) }
        case .sendLayerToBack:
            edit("Send to Back") { $0.moveActiveLayer(by: -Int.max / 2) }
        case .groupLayers:
            edit("Group Layer") { $0.groupActiveLayer(name: $0.nextLayerName(prefix: String(localized: "layer.name.group", defaultValue: "Group"))) }
        case .ungroupLayers:
            edit("Ungroup") { $0.ungroupActiveLayer() }
        case .toggleLockTransparency:
            let locked = activeLayer?.lockTransparency == true
            editActive(locked ? "Unlock Transparent Pixels" : "Lock Transparent Pixels") { $0.lockTransparency = !locked }
        case .toggleClipping:
            let clipped = activeLayer?.isClipped == true
            editActive(clipped ? "Release Clipping Mask" : "Create Clipping Mask") { $0.isClipped = !clipped }
        case .addMaskRevealAll:
            if let selection = state.selection, let id = state.activeLayerID {
                edit("Add Layer Mask") {
                    $0.updateLayer(id) { $0.mask = selection.asMask }
                    $0.selection = nil
                }
            } else {
                editActive("Add Layer Mask") { $0.mask = .revealAll }
            }
        case .addMaskHideAll:
            editActive("Add Layer Mask") { $0.mask = .hideAll }
        case .toggleMask:
            let enabled = activeLayer?.mask?.isEnabled == true
            editActive(enabled ? "Disable Layer Mask" : "Enable Layer Mask") { $0.mask?.isEnabled = !enabled }
        case .deleteMask:
            editActive("Delete Layer Mask") { $0.mask = nil; $0.vectorMask = nil }
        case .editMask:
            editingMask.toggle()
        case .convertToSmartObject:
            convertToSmartObject()
        case .rasterizeLayer:
            rasterizeActiveLayer()
        case .mergeDown:
            merge("Merge Down", group: state.mergeDownGroup()) { $0.applyMergeDown($1) }
        case .mergeVisible:
            merge("Merge Visible", group: state.visibleLayersGroup()) { $0.applyMergeVisible($1, name: String(localized: "Merged")) }
        case .flattenImage:
            merge("Flatten Image", group: state.flattenGroup()) { $0.applyFlatten($1, name: String(localized: "Background")) }
        case .layerStyle:
            isLayerStylePresented = true
        case .toggleGammaBlending:
            let gamma = state.blendSpace == .gamma
            edit(gamma ? "Blend in Linear Light" : "Blend in Gamma Space") { $0.blendSpace = gamma ? .linear : .gamma }
        case .toggleLayersPanel:
            showLayersPanel.toggle()
        case .selectAll:
            edit("Select All") { $0.selection = .all() }
        case .deselect:
            if let current = state.selection { lastSelection = current }
            edit("Deselect") { $0.selection = nil }
        case .reselect:
            guard let last = lastSelection else { return }
            edit("Reselect") { $0.selection = last }
        case .invertSelection:
            edit("Select Inverse") { $0.selection = $0.selection?.inverted() }
        case .selectSubject:
            ai.selectSubject()
        case .featherSelection, .growSelection, .shrinkSelection, .borderSelection, .smoothSelection:
            selectionDialog = id
        case .copy:
            copySelection(cut: false)
        case .cut:
            copySelection(cut: true)
        case .clearPixels:
            clearSelectedPixels()
        case .layerViaCopy:
            layerViaCopy()
        case .layerViaCut:
            layerViaCut()
        case .selectLayerPixels:
            if let id = state.activeLayerID { loadLayerPixels(id) }
        case .flipLayerHorizontal, .flipLayerVertical:
            flipLayer(horizontal: id == .flipLayerHorizontal)
        case .trimTransparentEdges:
            trimTransparentEdges()
        case .strokeSelection:
            isStrokeSheetPresented = true
        case .pasteInto:
            if !pasteInto() { AppSound.beep() }
        case .duplicateDocument:
            duplicateDocument()
        case .freeTransform:
            tool = .freeTransform
        case .applyTransform:
            commitTransform(); tool = .move
        case .cancelTransform:
            cancelTransform(); tool = .move
        case .applyCrop:
            applyCrop(); tool = .move
        case .cancelCrop:
            cropSession = nil; tool = .move
        case .paste: if !paste() { AppSound.beep() }
        case .swapColors: swapColors()
        case .defaultColors: resetColors()
        case .brushSmaller: adjustBrushSize(by: 0.9)
        case .brushLarger: adjustBrushSize(by: 1.1)
        case .flipHorizontal: flipCanvas(.horizontal)
        case .flipVertical: flipCanvas(.vertical)
        case .rotateRight: flipCanvas(.rotateRight)
        case .rotateLeft: flipCanvas(.rotateLeft)
        case .rotate180: flipCanvas(.rotate180)
        case .rotateArbitrary: isRotateSheetPresented = true
        case .crop:
            tool = .crop
        case .imageSize:
            isImageSizePresented = true
        case .canvasSize:
            isCanvasSizePresented = true
        case .importReport:
            #if GLIMMER_PSD
            isImportReportPresented = importReport != nil
            #endif
        case .developRaw:
            #if GLIMMER_RAW
            isRawDevelopPresented = activeLayer?.raw != nil
            #endif
        // How the document is viewed is not an edit of it: no undo step (SIBLINGS.md, "Komfort").
        // It is kept with the document and saved with its next change.
        case .toggleRulers:
            setViewState { $0.aids.rulersVisible.toggle() }
        case .toggleGrid:
            setViewState { $0.aids.grid.isVisible.toggle() }
        case .toggleSnap:
            setViewState { $0.aids.snap.toggle() }
        case .clearGuides:
            edit("Clear Guides") { $0.aids.guides = [] }
        case .aiRemoveBackground:
            ai.removeBackground()
        case .aiRemoveObject:
            ai.fill(mode: .remove, prompt: "", reference: nil)
        #if GLIMMER_HEAL
        case .healSelection:
            ai.healSelection()
        #endif
        case .showAssistant:
            showAI(.assistant)
        case .aiGenerate:
            showAI(.generate)
        case .aiEditImage:
            showAI(.assistant)
        case .aiGenerativeFill:
            showAI(.fill)
        case .aiExpand:
            showAI(.expand)
        case .aiColorMatch:
            showAI(.colorMatch)
        case .aiRelight: showAI(.relight)
        case .aiReflections: showAI(.reflections)
        case .aiHarmonize: showAI(.harmonize)
        case .aiUpscale: showAI(.upscale)
        case .aiDistractions: showAI(.cleanup)
        case .aiPresets: showAI(.presets)
        case .aiLensBlur: showAI(.lensBlur)
        case .placeImage:
            choosePlaceImage()
        case .export:
            isExportSheetPresented = true
        default:
            canvas.perform(id)
        }
    }

    func showAI(_ section: AISection) {
        showLayersPanel = true
        inspectorTab = .ai
        aiSection = section
        aiFocusRequest = (section, UUID())
    }

    /// A command opened an AI section: its text field takes the caret (COMFORT.md 62). A new id each time.
    var aiFocusRequest: (section: AISection, id: UUID)?

    // MARK: Marquee tools

    func beginMarquee(at point: SIMD2<Double>, modifiers: NSEvent.ModifierFlags) {
        commitLiveEdit()
        let op: Selection.Operation = switch (modifiers.contains(.shift), modifiers.contains(.option)) {
        case (true, true): .intersect
        case (true, false): .add
        case (false, true): .subtract
        default: .replace
        }
        marquee = Marquee(start: point, current: point, ellipse: tool == .ellipseMarquee, operation: op)
    }

    func updateMarquee(to point: SIMD2<Double>) {
        marquee?.current = point
    }

    func endMarquee() {
        guard let m = marquee else { return }
        marquee = nil
        let r = m.rect
        if r.width < 1 || r.height < 1 {
            // A click without a drag deselects (replace mode only).
            if m.operation == .replace, state.selection != nil { edit("Deselect") { $0.selection = nil } }
            return
        }
        let shape = m.ellipse ? Selection.ellipse(in: r) : Selection.rectangle(r)
        applySelection(shape, operation: m.operation, name: m.ellipse ? "Elliptical Marquee" : "Rectangular Marquee")
    }

    func addLayer(_ layer: Layer, actionName: String) {
        edit(actionName) { $0.insertLayerAboveActive(layer) }
    }

    /// Layer › New Fill Layer: with a selection, the selection becomes its mask and is dropped, as in Photoshop (one undo step).
    private func addFillLayer(_ layer: Layer) {
        edit("New Fill Layer") { $0.insertLayerMaskedBySelection(layer, keepSelection: false) }
    }

    private func editActive(_ name: String, _ change: @escaping (inout Layer) -> Void) {
        guard let id = state.activeLayerID else { return }
        edit(name) { $0.updateLayer(id, change) }
    }

    // MARK: Smart objects

    private func convertToSmartObject() {
        guard let layer = activeLayer, let metal else { return }
        // Text becomes a smart object of its rendered pixels (no longer editable as text).
        let grid: TileGrid
        switch layer.content {
        case .raster(let tiles): grid = tiles
        case .text(let text): grid = DocumentCompositor.rasterize(text)
        default: return
        }
        guard let bounds = grid.tileBounds else { return }
        do {
            let source = try TileOperations.translate(grid, by: SIMD2(-bounds.x, -bounds.y), context: metal)
            let smart = SmartObject(source: source, width: bounds.width, height: bounds.height,
                                    transform: GlimmerCore.AffineTransform(tx: Double(bounds.x), ty: Double(bounds.y)))
            editActive("Convert to Smart Object") { $0.content = .smart(smart) }
        } catch {
            report(error)
        }
    }

    private func rasterizeActiveLayer() {
        guard let layer = activeLayer, let metal else { return }
        do {
            let bounds = rasterizeBounds(of: layer) ?? state.bounds
            let tiles = try DocumentCompositor.rasterize(layer, bounds: bounds, blendSpace: state.blendSpace, context: metal)
            editActive(layer.isGroup ? "Merge Group" : "Rasterize Layer") {
                $0.content = .raster(tiles)
                if $0.blendMode == .passThrough { $0.blendMode = .normal }
            }
        } catch {
            report(error)
        }
    }

    /// A layer's pixels as the selection, as Photoshop's ⌘-click on a layer thumbnail: what is opaque in it replaces the
    /// selection, is added to it (⇧⌘) or is taken from it (⌥⌘). One undo step. The active layer stays as it was. A layer
    /// that isn't pixels (text, a shape, a fill, a group) is read as it shows; an adjustment layer has nothing to read.
    @discardableResult
    func loadLayerPixels(_ id: UUID, _ op: Selection.Operation = .replace) -> Bool {
        commitLiveEdit()
        guard let layer = state.layer(id: id), !layer.isAdjustment, let metal else { return false }
        do {
            let pixels: TileGrid
            if case .raster(let tiles) = layer.content {
                pixels = tiles
            } else {
                pixels = try DocumentCompositor.rasterize(layer, bounds: rasterizeBounds(of: layer) ?? state.bounds,
                                                          blendSpace: state.blendSpace, context: metal)
            }
            let loaded = Selection.fromAlpha(pixels)
            let next = op == .replace ? loaded : (state.selection ?? Selection()).combined(with: loaded, op)
            let empty = next.bounds(in: state.bounds) == nil
            edit("Load Selection") { $0.selection = empty ? nil : next }
            return true
        } catch {
            report(error)
            return false
        }
    }

    /// Image › Duplicate Image (Photoshop's Duplicate): the whole document, layers, paths and guides, in a new untitled
    /// window named "… copy". The selection, the history and a link to a sibling's file stay with the original.
    func duplicateDocument() {
        commitLiveEdit()
        var copy = state
        copy.selection = nil
        let name = String(localized: "\(explicitName ?? documentName) copy")
        let before = Set(AgentRegistry.shared.sessions.map(ObjectIdentifier.init))
        DocumentOpener.shared.createDocument(copy)
        // The window opens asynchronously: name it once its session is there.
        Task { @MainActor in
            for _ in 0..<100 {
                if let made = AgentRegistry.shared.sessions.first(where: { !before.contains(ObjectIdentifier($0)) }) {
                    made.setDocumentName(name)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Flip Layer Horizontal or Vertical (Photoshop's Edit › Transform › Flip): the active layer mirrored about the middle
    /// of what is on it, its masks along; text and smart objects stay editable, a gradient's ends move. One undo step.
    func flipLayer(horizontal: Bool) {
        commitLiveEdit()
        guard let metal, let layer = activeLayer, !layer.isAdjustment else { return }
        let content = AgentRouter.layerBounds(layer) ?? state.bounds
        let cx = Double(content.x) + Double(content.width) / 2, cy = Double(content.y) + Double(content.height) / 2
        let rot = horizontal ? GlimmerCore.AffineTransform(a: -1, d: 1, tx: 2 * cx) : GlimmerCore.AffineTransform(a: 1, d: -1, ty: 2 * cy)
        // Pixels past the canvas stay: the limit takes in the layer's own extent as well.
        let limit = content.union(state.bounds)
        do {
            let renderer = try SmartObjectRenderer(context: metal)
            let flipped = try transformedLayer(layer, rot, limit: limit, keepText: true, scaleEffects: false, renderer: renderer, metal: metal)
            let id = layer.id
            edit(horizontal ? "Flip Layer Horizontal" : "Flip Layer Vertical", movesPixels: true) { $0.updateLayer(id) { $0 = flipped } }
        } catch {
            report(error)
        }
    }

    /// Merge Down, Merge Visible, Flatten Image: the layers as one group, rasterized over the document,
    /// put in their place as one undo step (DocumentState.applyMerge…, GlimmerCore/Merging.swift).
    private func merge(_ name: String, group: Layer?, apply: (inout DocumentState, TileGrid) -> Void) {
        guard let group, let metal else { return }
        do {
            let tiles = try DocumentCompositor.rasterize(group, bounds: state.bounds, blendSpace: state.blendSpace, context: metal)
            edit(name, movesPixels: true) { apply(&$0, tiles) }
        } catch {
            report(error)
        }
    }

    /// The area worth rasterizing: the document, plus content hanging outside it.
    private func rasterizeBounds(of layer: Layer) -> PixelRect? {
        switch layer.content {
        case .smart(let s): return s.bounds.intersection(PixelRect(x: -8192, y: -8192, width: 16384 + state.width, height: 16384 + state.height))
        default: return state.bounds
        }
    }

    // MARK: Layer panel actions

    func setActiveLayer(_ id: UUID?) {
        guard let id, id != state.activeLayerID else { return }
        commitLiveEdit()
        // Selection is not an undoable edit.
        document.state.activeLayerID = id
    }

    func setVisibility(_ id: UUID, _ visible: Bool) {
        soloVisibility = nil
        edit(visible ? "Show Layer" : "Hide Layer") { $0.updateLayer(id) { $0.isVisible = visible } }
    }

    /// ⌥-click on an eye: shows only that layer (and the groups it is in), one undo step; ⌥-click on the
    /// same eye again brings back the others as they were. Any other change of visibility forgets the solo.
    func toggleSoloVisibility(_ id: UUID) {
        if let solo = soloVisibility, solo.layerID == id {
            soloVisibility = nil
            edit("Show Layers") { state in
                for (layerID, visible) in solo.before { state.updateLayer(layerID) { $0.isVisible = visible } }
            }
            return
        }
        guard let path = state.path(of: id) else { return }
        // The layer and the groups it is in show; what is inside it stays as it is; everything else hides.
        let keep = Set((0..<path.count).compactMap { state.layer(at: Array(path.prefix($0 + 1)))?.id })
        var before: [UUID: Bool] = [:]
        func walk(_ layers: [Layer]) {
            for l in layers {
                before[l.id] = l.isVisible
                if l.id != id { walk(l.children) }
            }
        }
        walk(state.layers)
        edit("Show Only This Layer") { state in
            for layerID in before.keys { state.updateLayer(layerID) { $0.isVisible = keep.contains(layerID) } }
        }
        soloVisibility = (id, before)
    }

    func setExpanded(_ id: UUID, _ expanded: Bool) {
        // Disclosure state is saved with the document but isn't an undoable edit.
        document.state.updateLayer(id) { layer in
            if case .group(var g) = layer.content {
                g.isExpanded = expanded
                layer.content = .group(g)
            }
        }
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, state.layer(id: id)?.name != trimmed else { return }
        edit("Rename Layer") { $0.updateLayer(id) { $0.name = trimmed } }
    }

    func setBlendMode(_ mode: GlimmerCore.BlendMode) {
        guard let id = state.activeLayerID, activeLayer?.blendMode != mode else { return }
        edit("Change Blend Mode") { $0.updateLayer(id) { $0.blendMode = mode } }
    }

    /// Live opacity change during a slider drag; one undo step on release.
    func setOpacity(_ value: Double) {
        liveLayer("Change Opacity") { $0.opacity = min(max(value, 0), 1) }
    }

    /// Moves `id` so it appears directly above the row `target` (nil = bottom of the stack).
    func moveLayer(_ id: UUID, above target: UUID?) {
        edit("Reorder Layers") { $0.moveLayer(id, above: target) }
    }

    func moveLayer(_ id: UUID, intoGroup group: UUID) {
        edit("Move Into Group") { $0.moveLayer(id, intoTopOf: group) }
    }

    // MARK: Move tool

    func beginMove(at point: SIMD2<Double>) {
        guard let layer = activeLayer, !layer.isAdjustment else { return }
        commitLiveEdit()
        move = (layer.id, point, state.aids.snap ? snapBounds(of: layer) : nil)
    }

    /// What the Move tool snaps: the layer's visible extent.
    private func snapBounds(of layer: Layer) -> PixelRect? {
        switch layer.content {
        case .raster(let grid): return grid.tileBounds.flatMap { contentBounds(of: grid, within: $0) }
        case .text(let t): return t.bounds
        case .smart(let s): return s.bounds
        default:
            guard let r = layer.vectorMask?.controlBounds else { return nil }
            return PixelRect(x: Int(r.minX.rounded()), y: Int(r.minY.rounded()), width: Int(r.width.rounded()), height: Int(r.height.rounded()))
        }
    }

    func updateMove(to point: SIMD2<Double>) {
        guard let move else { return }
        var d = point - move.start
        if let b = move.bounds {
            d += snapOffset(forBoxAt: SIMD2(Double(b.x), Double(b.y)) + d, size: SIMD2(Double(b.width), Double(b.height)))
        }
        overrides = LayerOverrides(offsets: [move.layer: SIMD2(Int(d.x.rounded()), Int(d.y.rounded()))])
    }

    /// Esc during a move: the layer goes back where it was, and nothing is recorded.
    func cancelMove() {
        guard move != nil else { return }
        move = nil
        overrides = .none
    }

    func endMove() {
        guard let move else { return }
        let offset = overrides.offsets[move.layer] ?? .zero
        self.move = nil
        commitTranslation(of: move.layer, by: offset, actionName: "Move")
        overrides = .none
    }

    /// Arrow-key nudges: a run of presses (or a held key) is one "Nudge" step, committed once the keys go quiet.
    func nudgeActiveLayer(by offset: SIMD2<Int>) {
        guard let id = state.activeLayerID, offset != .zero, let metal, let layer = state.layer(id: id) else { return }
        do {
            let moved = try TileOperations.translate(layer, by: offset, context: metal)
            live("Nudge", movesPixels: true) { $0.updateLayer(id) { $0 = moved } }
        } catch {
            report(error)
        }
    }

    /// Arrow keys with a selection tool move the selection outline, not the pixels (⇧: ten pixels; one undo
    /// step for a run of nudges), as in Photoshop (COMFORT.md 35).
    func nudgeSelection(by offset: SIMD2<Int>) {
        guard offset != .zero, let selection = state.selection, let metal else { return }
        do {
            var moved = selection
            moved.tiles = try TileOperations.translate(selection.tiles, by: offset, context: metal)
            live("Nudge Selection") { $0.selection = moved }
        } catch {
            report(error)
        }
    }

    /// A change to how the document is viewed (rulers, grid, snap): applied at once, never an undo step.
    func setViewState(_ change: (inout DocumentState) -> Void) {
        commitLiveEdit()
        change(&document.state)
    }

    private func commitTranslation(of id: UUID, by offset: SIMD2<Int>, actionName: String) {
        guard offset != .zero, let metal, let layer = state.layer(id: id) else { return }
        do {
            let moved = try TileOperations.translate(layer, by: offset, context: metal)
            edit(actionName, movesPixels: true) { $0.updateLayer(id) { $0 = moved } }
        } catch {
            report(error)
        }
    }

    /// Layer › Align: the layer's content lined up with the selection's bounds, or the canvas when there is no selection,
    /// as Photoshop's Align to Selection. A move (Lock Transparent Pixels lets it through), one undo step. Answers the
    /// move, nil when the layer has no content to align.
    @discardableResult
    func alignLayer(_ id: UUID, _ alignment: LayerAlignment) -> SIMD2<Int>? {
        commitLiveEdit()
        guard let layer = state.layer(id: id), let content = Self.alignBounds(layer) else { return nil }
        let target = state.selection?.bounds(in: state.bounds) ?? state.bounds
        let offset = alignment.offset(content: content, to: target)
        commitTranslation(of: id, by: offset, actionName: "Align Layer")
        return offset
    }

    /// What Align lines up: what shows of the layer (its mask applied), and for a group what shows of everything in it.
    static func alignBounds(_ layer: Layer) -> PixelRect? {
        if case .group(let g) = layer.content {
            let boxes = g.children.compactMap(alignBounds)
            guard var all = boxes.first else { return nil }
            for box in boxes.dropFirst() { all = all.union(box) }
            return all
        }
        return AgentRouter.visibleBounds(layer)
    }

    /// A new document nobody has drawn in or changed.
    var isUntouchedBlank: Bool {
        document.history.isEmpty && state.textureTileIDs.isEmpty && state.allLayers.count <= 1
    }

    // MARK: Placing images

    func choosePlaceImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = "Choose images to place as new layers"
        panel.prompt = "Place"
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in self?.place(urls: urls) }
        }
    }

    /// `centredAt`: where it was dropped (document pixels); the middle of the canvas when nil.
    func place(urls: [URL], centredAt point: SIMD2<Double>? = nil) {
        // Several images dropped at once are one step and one History row (COMFORT.md 32): clicking a
        // middle "Place Image" row used to give all of them or none, whatever it said.
        if urls.count > 1, !isUntouchedBlank {
            var placed: [(Layer, CGImage)] = []
            for url in urls {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let image = try ImageImporter.image(contentsOf: url)
                    let name = url.deletingPathExtension().lastPathComponent
                    let centre = point ?? SIMD2(Double(state.width) / 2, Double(state.height) / 2)
                    let origin = SIMD2(Int((centre.x - Double(image.width) / 2).rounded()), Int((centre.y - Double(image.height) / 2).rounded()))
                    placed.append((Layer(name: name, content: .raster(try ImageImporter.tiles(from: image, origin: origin))), image))
                } catch {
                    report(error)
                }
            }
            guard !placed.isEmpty else { return }
            edit(placed.count == 1 ? "Place Image" : stepName("Place \(placed.count) Images", english: "Place \(placed.count) Images")) { state in
                for (layer, _) in placed { state.insertLayerAboveActive(layer) }
            }
            for (layer, image) in placed { nameByContent(layer.id, image: image, currentName: layer.name) }
            return
        }
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            do {
                let image = try ImageImporter.image(contentsOf: url)
                try place(image, name: url.deletingPathExtension().lastPathComponent, centredAt: point)
            } catch {
                report(error)
            }
        }
    }

    /// Adds `image` as a new layer centred on the document.
    func place(_ image: CGImage, name: String, centredAt point: SIMD2<Double>? = nil) throws {
        if isUntouchedBlank {
            // Nothing here yet: the image becomes the document, at its own size.
            let tiles = try ImageImporter.tiles(from: image, origin: .zero)
            let layer = Layer(name: name, content: .raster(tiles))
            edit("Open Image") {
                $0.width = image.width
                $0.height = image.height
                $0.layers = [layer]
                $0.activeLayerID = layer.id
                $0.selection = nil
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.canvas.perform(.fitToWindow) }
            return
        }
        // Where it was dropped, or the middle of the canvas.
        let centre = point ?? SIMD2(Double(state.width) / 2, Double(state.height) / 2)
        let origin = SIMD2(Int((centre.x - Double(image.width) / 2).rounded()), Int((centre.y - Double(image.height) / 2).rounded()))
        let tiles = try ImageImporter.tiles(from: image, origin: origin)
        let layer = Layer(name: name, content: .raster(tiles))
        edit("Place Image") { $0.insertLayerAboveActive(layer) }
        nameByContent(layer.id, image: image, currentName: name)
    }

    /// Gives a layer with a camera or clipboard name ("IMG_1234", "Pasted Layer")
    /// a name that says what it shows, found on this Mac. Not an undo step: it
    /// only replaces a name nobody chose.
    func nameByContent(_ id: UUID, image: CGImage, currentName: String) {
        guard ImageLabel.isGeneric(currentName) else { return }
        Task { [weak self] in
            let label = await imageWork(priority: .utility) { () -> String? in
                ImageLabel.name(for: Self.downscaled(image, maxSide: 512) ?? image)
            }
            guard let self, let label, self.state.allLayers.first(where: { $0.id == id })?.name == currentName else { return }
            self.document.state.updateLayer(id) { $0.name = label }
        }
    }

    /// Places images from a pasteboard (files or image data). Returns false if there were none.
    @discardableResult
    func place(from pasteboard: NSPasteboard, centredAt point: SIMD2<Double>? = nil) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            place(urls: urls, centredAt: point)
            return true
        }
        for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier)] {
            if let data = pasteboard.data(forType: type) {
                do {
                    try place(try ImageImporter.image(from: data), name: layerName("Pasted Layer"), centredAt: point)
                } catch {
                    report(error)
                }
                return true
            }
        }
        return false
    }

    // MARK: Export

    /// Saves the document as a project for Glimmer for the web.
    func exportWebProject() {
        guard let metal else { return }
        commitLiveEdit()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.aipsProject]
        panel.message = String(localized: "Fill layers, shapes and smart filters are saved as pixels; the web app has no equivalent.")
        let snapshot = state
        runExportPanel(panel, kind: "aips", ext: "aips") { [weak self] url in
            Task { @MainActor in
                guard let self else { return }
                self.isExporting = true
                defer { self.isExporting = false }
                do {
                    try await imageWork(priority: .userInitiated) {
                        try AipsExporter.exportProject(snapshot, context: metal).write(to: url, options: .atomic)
                    }
                    // A receipt like the image export's, with the way to the file (COMFORT.md 55, 56).
                    self.showToast(String(localized: "Exported \(url.lastPathComponent)."), actionTitle: "Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                } catch {
                    self.report(error)
                }
            }
        }
    }

    /// The name an export suggests: the document's, without its extension ("Holiday" for Holiday.glimmer),
    /// or the linked file's for an image from Flimmer or Jämmer (COMFORT.md 16).
    var exportBaseName: String {
        let name = linkedImage.map { URL(fileURLWithPath: $0.fileName).deletingPathExtension().lastPathComponent }
            ?? URL(fileURLWithPath: documentName).deletingPathExtension().lastPathComponent
        // Safe as a file name (no leading dot, separators or control characters; NFC; at most 120 characters).
        return SafeFileName.make(name, fallback: String(localized: "Untitled"))
    }

    /// Shows a save panel for an export as a sheet on the document's window, named after the document, in the
    /// folder this kind of export (`kind`: "image", "psd", "aips") used last (COMFORT.md 16 and 70).
    #if DEBUG
    /// Debug builds: a folder every export goes to without its save panel (POST /api/v1/debug/export-folder), so a test
    /// checks what an export writes without typing into the save panel, which is another process (2026-11-26). nil: the panel.
    static var debugExportFolder: URL?
    /// The save panel an export last presented, for GET and POST /api/v1/debug/save-panel. The panel is drawn by macOS's
    /// panel service, another process that tests neither read nor press, so the app itself says whether its panel is up
    /// and closes it with the panel's own Cancel (2026-11-26).
    static weak var debugSavePanel: NSSavePanel?
    /// Whether that panel is up: from its presentation to its answer. Kept by the app, because the panel object of a
    /// sandboxed app is a stand-in whose isVisible stays false while the real panel shows (test run 20:27, 2026-11-26).
    static var debugSavePanelUp = false
    /// The window it is a sheet on, if it is one: the stand-in's own cancel(_:) doesn't close the real panel (run
    /// 22:57, 2026-11-26), the window ending its sheet with Cancel does.
    static weak var debugSavePanelWindow: NSWindow?
    #endif

    func runExportPanel(_ panel: NSSavePanel, kind: String, ext: String, completion: @escaping @MainActor (URL) -> Void) {
        panel.nameFieldStringValue = "\(exportBaseName).\(ext)"
        #if DEBUG
        if let folder = Self.debugExportFolder {
            completion(folder.appending(path: panel.nameFieldStringValue))
            return
        }
        #endif
        panel.canCreateDirectories = true
        let key = "export.folder.\(kind)"
        if let path = UserDefaults.standard.string(forKey: key) { panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true) }
        let done: (NSApplication.ModalResponse) -> Void = { response in
            #if DEBUG
            MainActor.assumeIsolated { Self.debugSavePanelUp = false }
            #endif
            guard response == .OK, let url = panel.url else { return }
            UserDefaults.standard.set(url.deletingLastPathComponent().path, forKey: key)
            MainActor.assumeIsolated { completion(url) }
        }
        #if DEBUG
        Self.debugSavePanel = panel
        Self.debugSavePanelUp = true
        Self.debugSavePanelWindow = canvasWindow
        #endif
        if let window = canvasWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
    }

    func export(options: ExportOptions) {
        guard let metal else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [options.format.contentType]
        let ext = options.format == .jpeg ? "jpg" : options.format.contentType.preferredFilenameExtension ?? "png"
        let snapshot = state
        runExportPanel(panel, kind: "image", ext: ext) { [weak self] url in
            Task { @MainActor in
                guard let self else { return }
                self.isExporting = true
                defer { self.isExporting = false }
                do {
                    try await imageWork(priority: .userInitiated) {
                        try ImageExporter.export(snapshot, options: options, to: url, context: metal)
                    }
                    let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    self.showToast(String(localized: "Exported \(url.lastPathComponent) (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)))."),
                                   actionTitle: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                } catch {
                    self.report(error)
                }
            }
        }
    }
}

extension FocusedValues {
    @Entry var editorSession: EditorSession?
}
