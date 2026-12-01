import AppKit
import GlimmerCore
import GlimmerRender
import GlimmerTools
import QuartzCore
import SwiftUI
import simd

struct CanvasView: NSViewRepresentable {
    let session: EditorSession

    func makeNSView(context: Context) -> CanvasNSView {
        CanvasNSView(session: session)
    }

    func updateNSView(_ view: CanvasNSView, context: Context) {}
}

/// Hosts the Metal canvas and turns mouse, trackpad and keyboard input into
/// view changes and tool actions.
final class CanvasNSView: NSView, NSUserInterfaceValidations {
    /// The canvas reaches under the hidden title bar: a press there is the canvas's (a handle, a ruler
    /// guide, a stroke), never a move of the window.
    override var mouseDownCanMoveWindow: Bool { false }

    private let session: EditorSession
    private var controller: CanvasController { session.canvas }
    private let renderer: CanvasRenderer?
    private let compositor: DocumentCompositor?
    private var displayLink: CADisplayLink?
    private var titleObservation: NSKeyValueObservation?
    private var needsRender = true
    /// The layer the open context menu is about, and where it was opened (document space).
    private var contextLayerID: UUID?
    private var contextPoint: SIMD2<Double>?
    /// Autoscroll (COMFORT.md 74): while a drag is near the canvas's edge the view pans, also while the
    /// mouse stands still, and the drag goes on with the same point under the pointer.
    private var autoscrollTimer: Timer?
    private var lastDragEvent: NSEvent?
    /// The canvas menu's commands that act on a layer (they take the one under the pointer).
    static let layerCommands: Set<CommandID> = [.freeTransform, .layerStyle, .duplicateLayer, .mergeDown, .layerViaCopy, .layerViaCut, .copy, .cut]
    /// The first of two digits typed quickly ("4" then "5" is 45 %).
    private var lastOpacityDigit: (value: Int, time: TimeInterval)?

    private enum Drag {
        case pan(last: SIMD2<Double>)
        case move
        case marquee
        case stroke
        case lasso
        case gradient
        case eyedropper
        case transform
        case crop
        case pen
        case shape
        case guide
        case liquify
    }

    /// Transform box, crop frame, pen paths and their handles.
    private let chromeLines = CAShapeLayer()
    private let chromeHandles = CAShapeLayer()
    /// The handle under the pointer, drawn larger and filled (COMFORT.md 2: a handle shows it can be taken).
    private let chromeHover = CAShapeLayer()
    private var hoverZone: HandleZone?
    private let cropShade = CAShapeLayer()
    private let guideLayer = CAShapeLayer()
    /// The line a drag has snapped to, while it lasts (magenta, apart from the cyan guides).
    private let snapLayer = CAShapeLayer()
    /// The outline while an image is dragged over the canvas.
    private let dropTarget: CAShapeLayer = {
        let l = CAShapeLayer()
        l.strokeColor = NSColor.controlAccentColor.cgColor
        l.fillColor = nil
        l.lineWidth = 3
        l.actions = ["path": NSNull()]
        return l
    }()
    private let gridLayer = CAShapeLayer()
    private let minorGridLayer = CAShapeLayer()
    private var textEditor: NSTextView?
    private var editorLayerID: UUID?
    /// View points per document pixel the editor's fonts are drawn at.
    fileprivate var editorScale: Double = 1
    private lazy var rulers: RulerView = {
        let v = RulerView(frame: bounds)
        v.autoresizingMask = [.width, .height]
        v.transform = { [weak self] in self?.controller.transform }
        return v
    }()

    /// Brush size ring under the pointer.
    private let brushRing = CAShapeLayer()

    /// Dashed outline of the marquee being dragged (white under black dashes).
    private let marqueeBase = CAShapeLayer()
    private let marqueeDashes = CAShapeLayer()
    /// Boxes from Find Distractions and Magic Select click points.
    private let hintLayer = CAShapeLayer()
    private let pointsPositive = CAShapeLayer()
    private let pointsNegative = CAShapeLayer()
    private var drag: Drag?
    private var marqueeShiftFree = true
    private var paletteWasOpen = false
    private var optionHeld = false
    private let pathsLayer = CAShapeLayer()
    private let angleLabel = CATextLayer()
    private var marqueeOptionFree = true

    init(session: EditorSession) {
        self.session = session
        let metal = MetalContext.shared
        self.renderer = metal.flatMap { try? CanvasRenderer(context: $0) }
        // One limit on tiles out of view, shared by every open canvas (TileBudget).
        self.compositor = metal.flatMap { try? DocumentCompositor(context: $0, budget: .shared) }
        compositor?.trimsIdlePool = true   // half the spare textures go after 30 s unused
        super.init(frame: .zero)
        NotificationCenter.default.addObserver(forName: .glimmerPreferencesChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setNeedsRender() }
        }
        NotificationCenter.default.addObserver(forName: MemoryPressure.changed, object: nil, queue: .main) { [weak self] note in
            let level = MemoryPressure.level(of: note)
            MainActor.assumeIsolated { self?.shedMemory(level) }
        }
        #if DEBUG
        session.canvasMemory = { [weak self] countTiles in
            guard let compositor = self?.compositor else { return [:] }
            return countTiles ? compositor.memory.merging(compositor.effectsTileContent) { a, _ in a } : compositor.memory
        }
        #endif
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        registerForDraggedTypes([.fileURL, .png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier)])
        controller.onNeedsRender = { [weak self] in
            self?.setNeedsRender()
            self?.updateMarqueeOverlay()
        }
        for (layer, color) in [(marqueeBase, NSColor.white), (marqueeDashes, NSColor.black)] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineWidth = 1
            layer.actions = ["path": NSNull()]
        }
        marqueeDashes.lineDashPattern = [4, 4]
        hintLayer.fillColor = NSColor.systemOrange.withAlphaComponent(0.12).cgColor
        hintLayer.strokeColor = NSColor.systemOrange.cgColor
        hintLayer.lineWidth = 2
        hintLayer.lineDashPattern = [6, 3]
        for (layer, color) in [(pointsPositive, NSColor.systemGreen), (pointsNegative, NSColor.systemRed)] {
            layer.fillColor = color.cgColor
            layer.strokeColor = NSColor.white.cgColor
            layer.lineWidth = 2
        }
        brushRing.fillColor = nil
        brushRing.strokeColor = NSColor.white.cgColor
        brushRing.lineWidth = 1
        brushRing.shadowColor = NSColor.black.cgColor
        brushRing.shadowOpacity = 0.9
        brushRing.shadowRadius = 0.5
        brushRing.shadowOffset = .zero
        chromeLines.fillColor = nil
        chromeLines.strokeColor = NSColor.controlAccentColor.cgColor
        chromeLines.lineWidth = 1
        chromeHandles.fillColor = NSColor.white.cgColor
        chromeHandles.strokeColor = NSColor.controlAccentColor.cgColor
        chromeHandles.lineWidth = 1
        chromeHover.fillColor = NSColor.controlAccentColor.cgColor
        chromeHover.strokeColor = NSColor.white.cgColor
        chromeHover.lineWidth = 1
        cropShade.fillColor = NSColor.black.withAlphaComponent(0.5).cgColor
        cropShade.fillRule = .evenOdd
        guideLayer.strokeColor = NSColor.systemCyan.cgColor
        guideLayer.lineWidth = 1
        snapLayer.strokeColor = NSColor.systemPink.cgColor
        snapLayer.lineWidth = 1
        gridLayer.strokeColor = NSColor.gray.withAlphaComponent(0.45).cgColor
        gridLayer.lineWidth = 0.5
        pathsLayer.fillColor = nil
        pathsLayer.strokeColor = NSColor.systemBlue.withAlphaComponent(0.45).cgColor
        pathsLayer.lineWidth = 1
        angleLabel.fontSize = 11
        angleLabel.alignmentMode = .center
        angleLabel.foregroundColor = NSColor.white.cgColor
        angleLabel.backgroundColor = NSColor.black.withAlphaComponent(0.7).cgColor
        angleLabel.cornerRadius = 4
        angleLabel.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        angleLabel.isHidden = true
        minorGridLayer.strokeColor = NSColor.gray.withAlphaComponent(0.2).cgColor
        minorGridLayer.lineWidth = 0.5
        for layer in [pathsLayer, minorGridLayer, hintLayer, pointsPositive, pointsNegative, brushRing, chromeLines, chromeHandles, cropShade, guideLayer, gridLayer, snapLayer] {
            layer.actions = ["path": NSNull()]
        }
        observeSession()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .image }
    override func accessibilityIdentifier() -> String { "canvas" }
    override func isAccessibilityEnabled() -> Bool { true }
    override func accessibilityLabel() -> String? { String(localized: "Canvas") }
    override func accessibilityValue() -> Any? {
        let state = session.state
        let zoom = Int((controller.zoom * 100).rounded())
        var text = String(localized: "\(state.width) by \(state.height) pixels, \(state.allLayers.count) layers, zoom \(zoom) percent")
        if let layer = state.activeLayer { text += ", " + String(localized: "active layer \(layer.name)") }
        if state.selection != nil { text += ", " + String(localized: "has a selection") }
        text += ", " + String(localized: "tool \(session.tool.title)")
        return text
    }
    override var acceptsFirstResponder: Bool { true }

    // A focus ring around the canvas when the keyboard moves the focus (Full Keyboard Access), so it is
    // clear where keys go (COMFORT.md 23). Without Full Keyboard Access the canvas has the keys whenever
    // nothing else asks, and a ring around the whole picture would only be in the way.
    override var focusRingType: NSFocusRingType {
        get { NSApp.isFullKeyboardAccessEnabled ? .exterior : .none }
        set {}
    }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 2, dy: 2) }
    override func drawFocusRingMask() { NSBezierPath(rect: bounds.insetBy(dx: 2, dy: 2)).fill() }
    override func becomeFirstResponder() -> Bool { noteFocusRingMaskChanged(); return super.becomeFirstResponder() }
    override func resignFirstResponder() -> Bool { noteFocusRingMaskChanged(); return super.resignFirstResponder() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var metalLayer: CAMetalLayer? { layer as? CAMetalLayer }

    override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.device = renderer?.device
        layer.pixelFormat = CanvasRenderer.pixelFormat
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.addSublayer(pathsLayer)
        layer.addSublayer(angleLabel)
        layer.addSublayer(minorGridLayer)
        layer.addSublayer(gridLayer)
        layer.addSublayer(guideLayer)
        layer.addSublayer(snapLayer)
        layer.addSublayer(cropShade)
        layer.addSublayer(hintLayer)
        layer.addSublayer(chromeLines)
        layer.addSublayer(chromeHandles)
        layer.addSublayer(chromeHover)
        layer.addSublayer(marqueeBase)
        layer.addSublayer(marqueeDashes)
        layer.addSublayer(pointsPositive)
        layer.addSublayer(pointsNegative)
        layer.addSublayer(brushRing)
        return layer
    }

    /// Re-renders and refreshes cursors whenever inputs the canvas draws change.
    private func observeSession() {
        withObservationTracking {
            _ = session.document.state
            _ = session.overrides
            _ = session.effectiveTool
            _ = session.marquee
            _ = session.ai.distractions
            _ = session.ai.magicPoints
            _ = session.lasso
            _ = session.gradientDrag
            _ = session.hoverPoint
            _ = session.brush.size
            _ = session.transformSession
            _ = session.cropSession
            _ = session.activePathID
            _ = session.shapeDrag
            _ = session.snapLines
            _ = session.guideDrag
            _ = session.editingText
            _ = session.tool
            _ = session.cloneSource
            _ = session.liquify
            _ = session.liquifySize
            _ = session.channelMask
            _ = session.isPaletteOpen
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // When the palette closes its text field is gone: take the keyboard back, so
                // single-key shortcuts work without first clicking the canvas.
                if self.paletteWasOpen, !self.session.isPaletteOpen, self.session.editingText == nil,
                   !(self.window?.firstResponder is NSText) {
                    self.window?.makeFirstResponder(self)
                }
                self.paletteWasOpen = self.session.isPaletteOpen
                self.setNeedsRender()
                self.updateMarqueeOverlay()
                self.window?.invalidateCursorRects(for: self)
                self.observeSession()
            }
        }
    }

    // MARK: Lifecycle

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        displayLink?.invalidate()
        displayLink = nil
        guard let hostWindow = window else { return }
        session.canvasWindow = hostWindow
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        updateBackingScale()
        // The title bar is hidden; the chip at the top left shows the document's name instead.
        titleObservation = window?.observe(\.title, options: [.initial, .new]) { [weak self] window, _ in
            let title = window.title
            Task { @MainActor in self?.session.documentName = title }
        }
        window?.makeFirstResponder(self)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateBackingScale()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        setNeedsRender()
    }

    /// Below the title bar's band: the rulers are drawn and pressed where the press reaches the app.
    private var rulerFrame: NSRect {
        let top = CGFloat(controller.titlebarInset)
        return NSRect(x: 0, y: top, width: bounds.width, height: max(bounds.height - top, 0))
    }

    private func updateTitlebarInset() {
        guard let window else { controller.titlebarInset = 0; return }
        let canvasTop = convert(bounds, to: nil).maxY
        controller.titlebarInset = max(0, Double(canvasTop - window.contentLayoutRect.maxY))
        rulers.topInset = CGFloat(controller.titlebarInset)
    }

    override func layout() {
        super.layout()
        updateTitlebarInset()
        if rulers.superview != nil { rulers.frame = rulerFrame }
        updateDrawableSize()
        controller.viewDidResize(to: SIMD2(bounds.width, bounds.height))
        setNeedsRender()
    }

    /// The top ruler starts below the title bar's band (`titlebarInset`).
    private func inTopRuler(_ p: SIMD2<Double>) -> Bool {
        p.y >= controller.titlebarInset && p.y < controller.titlebarInset + Double(RulerView.thickness)
    }
    private func inRulers(_ p: SIMD2<Double>) -> Bool {
        inTopRuler(p) || (p.x < Double(RulerView.thickness) && p.y >= controller.titlebarInset)
    }

    private func updateBackingScale() {
        let scale = window?.backingScaleFactor ?? 2
        metalLayer?.contentsScale = scale
        controller.backingScale = scale
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = metalLayer?.contentsScale ?? 2
        metalLayer?.drawableSize = CGSize(width: max(1, bounds.width * scale),
                                          height: max(1, bounds.height * scale))
    }

    // MARK: Rendering

    func setNeedsRender() {
        needsRender = true
        displayLink?.isPaused = false
    }

    @objc private func step(_ link: CADisplayLink) {
        // Marching ants animate while there is a selection, unless Reduce Motion is on (then they stand still).
        let animating = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && (session.state.selection.map { !$0.tiles.isEmpty } ?? false)
        guard needsRender || animating else {
            link.isPaused = true
            return
        }
        needsRender = false
        draw()
        if animating { link.isPaused = false }
    }

    private func updateMarqueeOverlay() {
        updateHints()
        updateBrushRing()
        updateToolChrome()
        updateTextEditor()
        if let d = session.shapeDrag {
            let r = CGRectLike(x0: d.start.x, y0: d.start.y, x1: d.end.x, y1: d.end.y)
            let path = CGMutablePath()
            let t = controller.transform
            switch session.shapeKind {
            case .line:
                path.addLines(between: [d.start, d.end].map { flipped(t.viewPoint(fromDocument: $0)) })
            case .ellipse:
                let c = SIMD2((r.minX + r.maxX) / 2, (r.minY + r.maxY) / 2)
                let pts = (0...48).map { i -> CGPoint in
                    let a = Double(i) / 48 * 2 * .pi
                    return flipped(t.viewPoint(fromDocument: c + SIMD2(cos(a) * r.width / 2, sin(a) * r.height / 2)))
                }
                path.addLines(between: pts)
            case .rectangle:
                let pts = [SIMD2(r.minX, r.minY), SIMD2(r.maxX, r.minY), SIMD2(r.maxX, r.maxY), SIMD2(r.minX, r.maxY), SIMD2(r.minX, r.minY)]
                path.addLines(between: pts.map { flipped(t.viewPoint(fromDocument: $0)) })
            case .roundedRectangle:
                let pts = EditorSession.roundedRectPolygon(r, radius: session.shapeCornerRadius)
                path.addLines(between: (pts + [pts[0]]).map { flipped(t.viewPoint(fromDocument: $0)) })
            }
            marqueeBase.path = path
            marqueeDashes.path = path
            return
        }
        if let points = session.lasso, !points.isEmpty {
            let path = CGMutablePath()
            var all = points
            if session.effectiveTool == .polygonLasso, let hover = session.hoverPoint {
                all.append(controller.documentPoint(hover))
            }
            path.addLines(between: all.map { flipped(controller.transform.viewPoint(fromDocument: $0)) })
            marqueeBase.path = path
            marqueeDashes.path = path
            return
        }
        if let g = session.gradientDrag {
            let path = CGMutablePath()
            path.addLines(between: [g.start, g.end].map { flipped(controller.transform.viewPoint(fromDocument: $0)) })
            for p in [g.start, g.end] {
                let c = flipped(controller.transform.viewPoint(fromDocument: p))
                path.addEllipse(in: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8))
            }
            marqueeBase.path = path
            marqueeDashes.path = path
            return
        }
        guard let m = session.marquee else {
            marqueeBase.path = nil
            marqueeDashes.path = nil
            return
        }
        let r = m.rect
        let corners = [SIMD2(r.minX, r.minY), SIMD2(r.maxX, r.minY), SIMD2(r.maxX, r.maxY), SIMD2(r.minX, r.maxY)]
            .map { controller.transform.viewPoint(fromDocument: $0) }
        let path = CGMutablePath()
        if m.ellipse {
            // An ellipse in document space, mapped through the (possibly rotated) view.
            let t = controller.transform
            let c = SIMD2((r.minX + r.maxX) / 2, (r.minY + r.maxY) / 2)
            for i in 0...64 {
                let a = Double(i) / 64 * 2 * .pi
                let p = t.viewPoint(fromDocument: c + SIMD2(cos(a) * r.width / 2, sin(a) * r.height / 2))
                i == 0 ? path.move(to: CGPoint(x: p.x, y: p.y)) : path.addLine(to: CGPoint(x: p.x, y: p.y))
            }
        } else {
            path.addLines(between: corners.map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
        }
        // The Metal layer isn't flipped: convert from view (y-down) coordinates.
        var flip = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
        let flipped = path.copy(using: &flip)
        marqueeBase.path = flipped
        marqueeDashes.path = flipped
    }

    /// Memory pressure (MemoryPressure): the composite tiles in view stay, with a ring of one tile around them on a
    /// warning; the rest is composited again when it comes into view. What is kept for layers that are gone goes too,
    /// and on critical also for hidden layers.
    private func shedMemory(_ level: MemoryPressure.Level) {
        guard level != .normal, let compositor else { return }
        let state = session.document.state
        var keep = Set(controller.visibleTiles(in: state.bounds))
        if level == .warning {
            for c in Array(keep) { for dy in -1...1 { for dx in -1...1 { keep.insert(TileCoord(c.x + dx, c.y + dy)) } } }
        }
        let live = Set(state.allLayers.filter { level == .warning || $0.isVisible }.map(\.id))
        MemoryPressure.shared.freedBytes += compositor.shed(keeping: keep, liveLayers: live)
        setNeedsRender()
    }

    private func draw() {
        guard let renderer, let compositor, let metalLayer, bounds.width > 0, bounds.height > 0,
              let drawable = metalLayer.nextDrawable(),
              let commandBuffer = renderer.context.commandQueue.makeCommandBuffer() else { return }
        #if DEBUG
        // The measuring aid (GET /api/v1/debug/draw-times): one timestamp here, one write into a fixed ring at the end.
        let drawBegan = DispatchTime.now().uptimeNanoseconds
        defer { DrawTimes.shared.add(Double(DispatchTime.now().uptimeNanoseconds - drawBegan) / 1_000_000) }
        #endif
        let state = session.document.state
        let tiles = controller.visibleTiles(in: state.bounds)
        compositor.purge(outside: state.bounds)
        // Composite progressively so huge documents stay responsive.
        let more = compositor.update(state, overrides: session.overrides, coords: tiles, budget: 96,
                                     detailLevel: DocumentCompositor.detailLevel(forZoom: controller.zoom),
                                     commandBuffer: commandBuffer, revision: session.document.revision)
        // The tiles in view and a ring around them stay; beyond them the shared budget evicts the least recently shown.
        compositor.keep(DocumentCompositor.withRing(tiles))
        // An edit or this frame found no memory for a piece of the image (never seen in practice;
        // see GraphicsMemoryError). Said once per shortage, with what to do about it.
        if GraphicsMemory.takeShortage(), session.errorMessage == nil {
            session.errorMessage = String(localized: "Glimmer ran out of memory, so part of the last edit or of the picture on screen may be missing. Undo the last step, close other documents or merge some layers, then try again.")
        }
        let frame = CanvasFrame(
            transform: controller.transform,
            viewSize: SIMD2(bounds.width, bounds.height),
            backingScale: Double(metalLayer.contentsScale),
            documentSize: state.size,
            pasteboardColor: pasteboardColor(),
            checkerSize: Preferences.checkerSize
        )
        renderer.encode(frame, tiles: tiles, tile: compositor.texture(at:), selection: state.selection,
                        time: CACurrentMediaTime(), channelMask: session.channelMask, into: commandBuffer, target: drawable.texture)
        commandBuffer.present(drawable)
        commandBuffer.commit()
        if more { setNeedsRender() }
    }

    private func pasteboardColor() -> SIMD4<Float> {
        if let grey = Preferences.canvasBackground.grey {
            return LinearColor.fromSRGB(grey, grey, grey)
        }
        // "Match System" is Glimmer's own near-black, the same as the web app.
        let color = LinearColor.fromSRGB(Theme.backgroundRGB.0, Theme.backgroundRGB.1, Theme.backgroundRGB.2)
        return color
    }

    private func handleSquares(_ points: [SIMD2<Double>], into path: CGMutablePath, size: Double = 7) {
        for p in points {
            let c = flipped(controller.transform.viewPoint(fromDocument: p))
            path.addRect(CGRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size))
        }
    }

    private func updateToolChrome() {
        let t = controller.transform
        let showRulers = session.state.aids.rulersVisible
        if showRulers, rulers.superview == nil { rulers.frame = rulerFrame; addSubview(rulers) } else if !showRulers, rulers.superview != nil { rulers.removeFromSuperview() }
        if showRulers { rulers.needsDisplay = true }
        func v(_ d: SIMD2<Double>) -> CGPoint { flipped(t.viewPoint(fromDocument: d)) }
        let lines = CGMutablePath(), handles = CGMutablePath(), hover = CGMutablePath()
        cropShade.path = nil

        if let ts = session.transformSession {
            let corners = ts.corners
            lines.addLines(between: (corners + [corners[0]]).map(v))
            // Drawn where they are grabbed: inside the canvas's edges (EditorSession.reachableHandle).
            let reach = corners.map { session.reachableHandle($0) }
            let edgeHandles = (0..<4).map { (reach[$0] + reach[($0 + 1) % 4]) / 2 }
            handleSquares(reach + edgeHandles, into: handles)
            switch hoverZone {
            case .corner(let i)?: handleSquares([reach[i]], into: hover, size: 11)
            case .edge(let i)?: handleSquares([edgeHandles[i]], into: hover, size: 11)
            default: break
            }
        }
        if let c = session.cropSession {
            let r = c.rect
            let outer = CGMutablePath()
            let big = [SIMD2(-1e5, -1e5), SIMD2(1e5, -1e5), SIMD2(1e5, 1e5), SIMD2(-1e5, 1e5)]
            outer.addLines(between: big.map(v)); outer.closeSubpath()
            let rc = c.corners
            outer.addLines(between: rc.map(v)); outer.closeSubpath()
            cropShade.path = outer
            lines.addLines(between: (rc + [rc[0]]).map(v))
            let thirds = abs(c.angle) > 1e-6 ? 6 : 3  // a finer grid helps when straightening
            for i in 1..<thirds {
                let fx = r.minX + r.width * Double(i) / Double(thirds), fy = r.minY + r.height * Double(i) / Double(thirds)
                lines.move(to: v(c.world(SIMD2(fx, r.minY)))); lines.addLine(to: v(c.world(SIMD2(fx, r.maxY))))
                lines.move(to: v(c.world(SIMD2(r.minX, fy)))); lines.addLine(to: v(c.world(SIMD2(r.maxX, fy))))
            }
            let cropPoints = session.cropHandles(r).map { c.world(session.reachableHandle($0, world: c.world, local: c.local)) }
            handleSquares(cropPoints, into: handles)
            switch hoverZone {
            case .corner(let i)?: handleSquares([cropPoints[[0, 2, 4, 6][i]]], into: hover, size: 11)
            case .edge(let i)?: handleSquares([cropPoints[[1, 3, 5, 7][i]]], into: hover, size: 11)
            default: break
            }
        }
        if session.effectiveTool == .pen || session.activePathID != nil, let path = session.activePath {
            for sub in path.subpaths where !sub.anchors.isEmpty {
                let poly = VectorPath(name: "", subpaths: [sub]).polygons()[0]
                lines.addLines(between: poly.map(v))
                if session.effectiveTool == .pen {
                    for a in sub.anchors {
                        if a.handleIn != a.point { lines.move(to: v(a.handleIn)); lines.addLine(to: v(a.point)) }
                        if a.handleOut != a.point { lines.move(to: v(a.point)); lines.addLine(to: v(a.handleOut)) }
                        handleSquares([a.point], into: handles, size: 6)
                        handleSquares([a.handleIn, a.handleOut].filter { $0 != a.point }, into: handles, size: 4)
                    }
                }
            }
        }
        if session.liquify == nil, let m = session.cloneMarker(for: session.hoverPoint) {
            let c = v(m)
            let r = max(session.brush.size * t.scale / 2, 4)
            lines.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            lines.move(to: CGPoint(x: c.x - 5, y: c.y)); lines.addLine(to: CGPoint(x: c.x + 5, y: c.y))
            lines.move(to: CGPoint(x: c.x, y: c.y - 5)); lines.addLine(to: CGPoint(x: c.x, y: c.y + 5))
        }
        chromeLines.path = lines
        chromeHandles.path = handles
        chromeHover.path = hover

        // Every saved path, faintly (the active one is drawn above with its handles).
        let saved = CGMutablePath()
        for path in session.state.paths where path.id != session.activePathID {
            for poly in path.polygons() where poly.count > 1 { saved.addLines(between: poly.map(v)) }
        }
        pathsLayer.path = saved

        // Live readouts while dragging (SIBLINGS.md, "Komfort"): the angle while turning, the size while
        // scaling, the offset while moving a transform box, and a marquee's size. At the box centre (corners
        // are often off screen), or beside a marquee.
        var readout: (text: String, at: CGPoint)?
        if let ts = session.transformSession, let handle = ts.handle {
            let c = v(ts.box.centre)
            switch handle {
            case .rotate: readout = (String(format: "%.1f°", ts.box.rotation * 180 / .pi), c)
            case .scale: readout = ("\(Int(abs(ts.box.size.x).rounded())) × \(Int(abs(ts.box.size.y).rounded())) px", c)
            case .move(_, let start):
                let dx = Int((ts.box.x - start.x).rounded()), dy = Int((ts.box.y - start.y).rounded())
                readout = ("Δ \(dx >= 0 ? "+" : "")\(dx), \(dy >= 0 ? "+" : "")\(dy) px", c)
            default: break
            }
        } else if let m = session.marquee {
            let r = m.rect
            let corner = v(SIMD2(r.maxX, r.maxY))
            readout = ("\(Int(r.width.rounded())) × \(Int(r.height.rounded())) px", CGPoint(x: corner.x + 46, y: corner.y - 16))
        }
        if let readout {
            angleLabel.string = readout.text
            let width = CGFloat(readout.text.count) * 7 + 14
            angleLabel.frame = CGRect(x: readout.at.x - width / 2, y: readout.at.y - 9, width: width, height: 18)
            angleLabel.isHidden = false
        } else {
            angleLabel.isHidden = true
        }

        // Guides and grid.
        let aids = session.state.aids
        let guides = CGMutablePath()
        let viewRect = t.visibleDocumentRect(viewSize: SIMD2(bounds.width, bounds.height))
        for g in aids.guides {
            if g.axis == .vertical {
                guides.move(to: v(SIMD2(g.position, Double(viewRect.y)))); guides.addLine(to: v(SIMD2(g.position, Double(viewRect.maxY))))
            } else {
                guides.move(to: v(SIMD2(Double(viewRect.x), g.position))); guides.addLine(to: v(SIMD2(Double(viewRect.maxX), g.position)))
            }
        }
        if let g = session.guideDrag {
            if g.axis == .vertical {
                guides.move(to: v(SIMD2(g.position, Double(viewRect.y)))); guides.addLine(to: v(SIMD2(g.position, Double(viewRect.maxY))))
            } else {
                guides.move(to: v(SIMD2(Double(viewRect.x), g.position))); guides.addLine(to: v(SIMD2(Double(viewRect.maxX), g.position)))
            }
        }
        guideLayer.path = guides
        // Where the current drag snapped (SIBLINGS.md, "Komfort": snapping shows its line).
        let snaps = CGMutablePath()
        for line in session.snapLines {
            if line.vertical {
                snaps.move(to: v(SIMD2(line.position, Double(viewRect.y)))); snaps.addLine(to: v(SIMD2(line.position, Double(viewRect.maxY))))
            } else {
                snaps.move(to: v(SIMD2(Double(viewRect.x), line.position))); snaps.addLine(to: v(SIMD2(Double(viewRect.maxX), line.position)))
            }
        }
        snapLayer.path = snaps
        let grid = CGMutablePath()
        if aids.grid.isVisible, aids.grid.spacing * t.scale >= 6 {
            let s = aids.grid.spacing
            let w = Double(session.state.width), h = Double(session.state.height)
            var x = 0.0
            while x <= w { grid.move(to: v(SIMD2(x, 0))); grid.addLine(to: v(SIMD2(x, h))); x += s }
            var y = 0.0
            while y <= h { grid.move(to: v(SIMD2(0, y))); grid.addLine(to: v(SIMD2(w, y))); y += s }
        }
        gridLayer.path = grid
        // Fainter lines between the main ones, when there is room for them.
        let minor = CGMutablePath()
        let step = aids.grid.spacing / Double(max(aids.grid.subdivisions, 1))
        if aids.grid.isVisible, aids.grid.subdivisions > 1, step * t.scale >= 6 {
            let w = Double(session.state.width), h = Double(session.state.height)
            var i = 1
            while Double(i) * step <= max(w, h) {
                let p = Double(i) * step
                if i % aids.grid.subdivisions != 0 {
                    if p <= w { minor.move(to: v(SIMD2(p, 0))); minor.addLine(to: v(SIMD2(p, h))) }
                    if p <= h { minor.move(to: v(SIMD2(0, p))); minor.addLine(to: v(SIMD2(w, p))) }
                }
                i += 1
            }
        }
        minorGridLayer.path = minor
    }

    // MARK: Text editing

    private func updateTextEditor() {
        // Commit the open editor when editing ended (Esc, a click elsewhere, a tool change).
        if session.editingText != nil, session.effectiveTool != .type { session.editingText = nil }
        if let editor = textEditor, let id = editorLayerID, session.editingText != id {
            textEditor = nil
            editorLayerID = nil
            let string = editor.string
            let runs = Self.styleRuns(of: editor, scale: editorScale)
            // The editor's typing steps leave with it: they were in the window's UndoManager, and the next
            // ⌘Z named the step before them but undid typing in a view that was gone (COMFORT.md 31).
            window?.undoManager?.removeAllActions(withTarget: editor)
            if let storage = editor.textStorage { window?.undoManager?.removeAllActions(withTarget: storage) }
            editor.removeFromSuperview()
            session.overrides = .none
            session.textStyler = nil
            session.textSelectionStyle = nil
            session.textSelectionIsRange = false
            session.commitText(string, runs: runs, id: id)
            window?.makeFirstResponder(self)
        }
        guard let id = session.editingText, let layer = session.state.layer(id: id), case .text(let text) = layer.content else {
            return
        }
        // A transformed text is edited where it shows: at its transformed origin, turned and
        // scaled like it (a skew isn't shown while typing).
        let t = text.transform ?? .identity
        let turn = atan2(t.b, t.a) * 180 / .pi
        let textScale = (t.a * t.a + t.b * t.b).squareRoot()
        let scale = controller.transform.scale * textScale
        let v = controller.transform.viewPoint(fromDocument: t.apply(text.origin))
        let origin = CGPoint(x: v.x, y: v.y)  // subview frames use the (flipped) view space
        let editor: NSTextView
        var isNewEditor = false
        if let existing = textEditor {
            editor = existing
            // Zoomed while typing: scale every stretch's font, keeping each word's style.
            if abs(scale - editorScale) > 1e-9, let storage = editor.textStorage {
                let ratio = scale / editorScale
                storage.beginEditing()
                storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                    guard let f = value as? NSFont else { return }
                    storage.addAttribute(.font, value: NSFont(descriptor: f.fontDescriptor, size: f.pointSize * ratio) ?? f, range: range)
                }
                storage.endEditing()
                editorScale = scale
            }
        } else {
            // TextKit 1 from the start: the editor measures with the layout manager, and a view
            // that switches over after selecting leaves the first highlight behind.
            editor = TextLayerEditor(usingTextLayoutManager: false)
            editor.drawsBackground = false
            editor.isRichText = true  // words can have their own font, size and colour
            editor.importsGraphics = false
            editor.allowsUndo = true
            editor.textContainerInset = .zero
            // fitEditor sizes it (a turned view that sizes itself measures its bounding box).
            editor.isVerticallyResizable = false
            editor.textContainer?.lineFragmentPadding = 0
            editorScale = scale
            editor.textStorage?.setAttributedString(Self.editorText(text, scale: scale))
            editor.delegate = self
            addSubview(editor)
            textEditor = editor
            editorLayerID = id
            session.textStyler = self
            window?.makeFirstResponder(editor)
            isNewEditor = true
            // Hide the layer's own pixels while editing.
            session.overrides = LayerOverrides(pixels: [id: TileGrid()])
        }
        // What new typing looks like when the text is empty (otherwise the letter before the caret decides).
        if editor.string.isEmpty { editor.typingAttributes = Self.editorAttributes(text.baseStyle, scale: scale) }
        editor.alignment = text.alignment == .center ? .center : (text.alignment == .right ? .right : .left)
        // A turned view's frame is its bounding box, so place and size it unturned, then turn it.
        editor.frameRotation = 0
        if let box = text.boxWidth {
            editor.isHorizontallyResizable = false
            editor.textContainer?.widthTracksTextView = true
            editor.frame = CGRect(x: origin.x, y: origin.y, width: box * scale, height: editor.frame.height)
        } else {
            editor.isHorizontallyResizable = true
            editor.textContainer?.widthTracksTextView = false
            editor.textContainer?.containerSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
            editor.frame.origin = origin
        }
        editor.frameRotation = turn  // about the frame's origin, the text's top-left
        fitEditor()
        if isNewEditor {
            editor.selectAll(nil)
        }
        updateTextSelectionStyle()
    }

    /// The text layer as the editor shows it: every stretch in its font, size and colour.
    fileprivate static func editorText(_ text: TextLayer, scale: Double) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for run in text.resolvedRuns() {
            out.append(NSAttributedString(string: (text.string as NSString).substring(with: run.range),
                                          attributes: editorAttributes(run.style, scale: scale)))
        }
        return out
    }

    fileprivate static func editorAttributes(_ style: TextStyle, scale: Double) -> [NSAttributedString.Key: Any] {
        [.font: NSFont(name: style.fontName, size: style.size * scale) ?? .systemFont(ofSize: style.size * scale),
         .foregroundColor: NSColor(srgbRed: style.color.r, green: style.color.g, blue: style.color.b, alpha: 1)]
    }

    /// The style of each stretch of the editor's text, in document pixels.
    fileprivate static func styleRuns(of editor: NSTextView, scale: Double) -> [(range: NSRange, style: TextStyle)] {
        guard let storage = editor.textStorage, storage.length > 0 else { return [] }
        var runs: [(range: NSRange, style: TextStyle)] = []
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attrs, range, _ in
            runs.append((range, style(from: attrs, scale: scale)))
        }
        return runs
    }

    fileprivate static func style(from attrs: [NSAttributedString.Key: Any], scale: Double) -> TextStyle {
        let font = attrs[.font] as? NSFont ?? .systemFont(ofSize: 12)
        let rgb = (attrs[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB)
        // Zoom makes sizes like 39.99999; a hundredth of a pixel is plenty.
        let size = ((Double(font.pointSize) / max(scale, 1e-9)) * 100).rounded() / 100
        return TextStyle(fontName: font.fontName, size: size,
                         color: rgb.map { SRGBColor($0.redComponent, $0.greenComponent, $0.blueComponent) } ?? .black)
    }

    /// Tells the options bar the style at the caret or the start of the selection.
    fileprivate func updateTextSelectionStyle() {
        guard let editor = textEditor, let storage = editor.textStorage else { return }
        let sel = editor.selectedRange()
        let attrs: [NSAttributedString.Key: Any]
        if storage.length == 0 {
            attrs = editor.typingAttributes
        } else if sel.length > 0 {
            attrs = storage.attributes(at: min(sel.location, storage.length - 1), effectiveRange: nil)
        } else {
            attrs = editor.typingAttributes
        }
        let style = Self.style(from: attrs, scale: editorScale)
        if session.textSelectionStyle != style { session.textSelectionStyle = style }
        if session.textSelectionIsRange != (sel.length > 0) { session.textSelectionIsRange = sel.length > 0 }
    }

    fileprivate func fitEditor() {
        guard let editor = textEditor, let font = editor.font, let lm = editor.layoutManager, let tc = editor.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let turn = editor.frameRotation
        editor.frameRotation = 0  // (sizing a turned view sizes its bounding box: the highlight drew a line too low)
        let width = editor.isHorizontallyResizable ? max(used.width + font.pointSize, font.pointSize * 2) : editor.frame.width
        editor.frame.size = CGSize(width: width, height: max(used.height, font.pointSize * 1.3) + 4)
        editor.frameRotation = turn
        if turn != 0 { editor.needsDisplay = true }  // a turned view redraws only part of itself otherwise
    }

    /// Ends text editing (Esc / ⌘⏎ / clicking elsewhere).
    func endTextEditing() {
        guard session.editingText != nil else { return }
        session.editingText = nil
        updateTextEditor()
    }

    private func flipped(_ v: SIMD2<Double>) -> CGPoint {
        layer?.isGeometryFlipped == true ? CGPoint(x: v.x, y: v.y) : CGPoint(x: v.x, y: bounds.height - v.y)
    }

    override func flagsChanged(with event: NSEvent) {
        // ⌘ lets any tool take a guide: show it at once, not at the next mouse move.
        if drag == nil, let hover = session.hoverPoint {
            pointer(at: hover, command: event.modifierFlags.contains(.command)).set()
        }
        let held = event.modifierFlags.contains(.option)
        if held != optionHeld {
            optionHeld = held
            updateBrushRing()
        }
        super.flagsChanged(with: event)
    }

    private func updateBrushRing() {
        let tool = session.effectiveTool
        if optionHeld, tool == .cloneStamp || tool == .healingBrush, let hover = session.hoverPoint {
            // ⌥ sets the source: a target instead of the brush outline.
            let c = flipped(hover), path = CGMutablePath()
            path.addEllipse(in: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
            path.move(to: CGPoint(x: c.x - 12, y: c.y)); path.addLine(to: CGPoint(x: c.x + 12, y: c.y))
            path.move(to: CGPoint(x: c.x, y: c.y - 12)); path.addLine(to: CGPoint(x: c.x, y: c.y + 12))
            brushRing.path = path
            return
        }
        let paints = tool == .brush || tool == .eraser || EditorSession.retouchTools.contains(tool) || session.liquify != nil
        guard paints, let hover = session.hoverPoint else {
            brushRing.path = nil
            return
        }
        let size = session.liquify != nil ? session.liquifySize : session.brush.size
        let r = max(size * controller.transform.scale / 2, 1)
        let c = flipped(hover)
        let path = CGMutablePath()
        path.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        if r < 4 {
            path.move(to: CGPoint(x: c.x - 6, y: c.y)); path.addLine(to: CGPoint(x: c.x + 6, y: c.y))
            path.move(to: CGPoint(x: c.x, y: c.y - 6)); path.addLine(to: CGPoint(x: c.x, y: c.y + 6))
        }
        brushRing.path = path
    }

    private func updateHints() {
        let t = controller.transform
        func point(_ d: SIMD2<Double>) -> CGPoint { flipped(t.viewPoint(fromDocument: d)) }
        let boxes = CGMutablePath()
        let state = session.state
        for d in session.ai.distractions {
            let r = d.pixelRect(width: state.width, height: state.height)
            let corners = [SIMD2(Double(r.x), Double(r.y)), SIMD2(Double(r.maxX), Double(r.y)),
                           SIMD2(Double(r.maxX), Double(r.maxY)), SIMD2(Double(r.x), Double(r.maxY))]
            boxes.addLines(between: corners.map(point))
            boxes.closeSubpath()
        }
        hintLayer.path = boxes
        let positive = CGMutablePath(), negative = CGMutablePath()
        for p in session.ai.magicPoints {
            let c = point(p.location)
            (p.positive ? positive : negative).addEllipse(in: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10))
        }
        pointsPositive.path = positive
        pointsNegative.path = negative
    }

    // MARK: Pointer input

    private func location(of event: NSEvent) -> SIMD2<Double> {
        let p = convert(event.locationInWindow, from: nil)
        return SIMD2(p.x, p.y)
    }

    override func scrollWheel(with event: NSEvent) {
        let zoomModifier = !event.modifierFlags.isDisjoint(with: [.option, .command])
        if event.hasPreciseScrollingDeltas, !zoomModifier {
            controller.pan(by: SIMD2(event.scrollingDeltaX, event.scrollingDeltaY))
        } else {
            let step = event.hasPreciseScrollingDeltas ? 0.01 : 0.1
            controller.zoom(by: exp(event.scrollingDeltaY * step), around: location(of: event))
        }
    }

    override func magnify(with event: NSEvent) {
        controller.zoom(by: 1 + event.magnification, around: location(of: event))
    }

    override func rotate(with event: NSEvent) {
        if event.phase == .began { controller.beginRotationGesture() }
        controller.rotateGesture(by: -Double(event.rotation) * .pi / 180, around: location(of: event))
    }

    override func smartMagnify(with event: NSEvent) {
        controller.toggleFitAndActualSize(around: location(of: event))
    }

    override func mouseDown(with event: NSEvent) {
        // Control-click is a right-click on the Mac: the context menu, not the tool.
        if event.modifierFlags.contains(.control), let menu = menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        let p = location(of: event)
        if session.editingText != nil, session.effectiveTool != .type { endTextEditing() }
        // Rulers: drag out a guide. Existing guides: drag with the move tool (off-canvas deletes).
        if session.state.aids.rulersVisible, inRulers(p) {
            let d = controller.documentPoint(p)
            session.guideDrag = inTopRuler(p) ? (nil, .horizontal, d.y) : (nil, .vertical, d.x)
            drag = .guide
            return
        }
        // The Move tool takes hold of a guide, and any other tool (but the Hand) while ⌘ is held, as in Photoshop.
        // A plain brush stroke that starts near a guide paints; it used to move the guide.
        if session.transformSession == nil, session.cropSession == nil, session.liquify == nil, session.editingText == nil,
           Self.grabsGuide(tool: session.effectiveTool, command: event.modifierFlags.contains(.command)), let g = hitGuide(at: p) {
            session.guideDrag = (g.id, g.axis, g.position)
            drag = .guide
            return
        }
        if session.liquify != nil {
            session.liquifyDrag(to: controller.documentPoint(p), start: true, pressure: pressure(event))
            drag = .liquify
            return
        }
        switch session.effectiveTool {
        case .move:
            let d = controller.documentPoint(p)
            if event.clickCount == 2, session.textLayer(at: d) != nil {
                // Double-click on text edits it.
                session.tool = .type
                session.typeClick(at: d)
                return
            }
            session.beginMove(at: d)
            drag = .move
        case .rectangleMarquee, .ellipseMarquee:
            session.beginMarquee(at: controller.documentPoint(p), modifiers: event.modifierFlags)
            // ⇧ and ⌥ held at the press choose add/subtract; once released they are free
            // to mean "square" and "from the centre" for the rest of the drag.
            marqueeShiftFree = !event.modifierFlags.contains(.shift)
            marqueeOptionFree = !event.modifierFlags.contains(.option)
            drag = .marquee
        case .magicSelect:
            // Click adds a point on the object; ⌥-click marks what to leave out.
            session.ai.magicSelect(at: controller.documentPoint(p), positive: !event.modifierFlags.contains(.option))
        case let t where (t == .cloneStamp || t == .healingBrush) && event.modifierFlags.contains(.option):
            session.setCloneSource(controller.documentPoint(p))
        case .brush, .eraser, .cloneStamp, .healingBrush, .dodge, .burn, .blur, .sharpen, .smudge, .patternStamp:
            session.beginStroke(at: controller.documentPoint(p), pressure: pressure(event), tilt: tilt(event),
                                rotation: penRotation(event), erase: session.effectiveTool == .eraser, straightLine: event.modifierFlags.contains(.shift))
            drag = .stroke
        case .lasso:
            session.beginLasso(at: controller.documentPoint(p), modifiers: event.modifierFlags)
            drag = .lasso
        case .polygonLasso:
            session.polygonClick(at: controller.documentPoint(p), modifiers: event.modifierFlags,
                                 doubleClick: event.clickCount == 2)
        case .magicWand:
            session.magicWand(at: controller.documentPoint(p), modifiers: event.modifierFlags)
        case .paintBucket:
            session.paintBucket(at: controller.documentPoint(p))
        case .gradient:
            let d = controller.documentPoint(p)
            session.gradientDrag = (d, d)
            drag = .gradient
        case .eyedropper:
            session.sampleColor(at: controller.documentPoint(p), intoBackground: event.modifierFlags.contains(.option))
            drag = .eyedropper
        case .freeTransform:
            let grabbedInside = session.transformZone(at: controller.documentPoint(p), viewTolerance: 8) == .inside
            session.transformMouseDown(at: controller.documentPoint(p), viewTolerance: 8,
                                       command: event.modifierFlags.contains(.command))
            if grabbedInside { NSCursor.closedHand.set() }   // the open hand closes while it moves
            drag = .transform
        case .crop:
            if session.cropZone(at: controller.documentPoint(p), viewTolerance: 8)?.zone == .inside { NSCursor.closedHand.set() }
            session.cropMouseDown(at: session.snapped(controller.documentPoint(p)), viewTolerance: 8)
            drag = .crop
        case .type:
            if let editing = session.editingText {
                endTextEditing()
                // Clicking another text layer goes straight into it.
                let d = controller.documentPoint(p)
                if let other = session.textLayer(at: d), other.id != editing { session.typeClick(at: d) }
            } else {
                session.typeClick(at: controller.documentPoint(p))
            }
        case .pen:
            session.penMouseDown(at: session.snapped(controller.documentPoint(p)), viewTolerance: 7)
            drag = .pen
        case .shape:
            let d = session.snapped(controller.documentPoint(p))
            session.shapeDrag = (d, d)
            drag = .shape
        default:
            beginPan(at: p)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = location(of: event)
        lastDragEvent = event
        updateAutoscroll(at: p)
        switch drag {
        case .pan(let last):
            controller.pan(by: p - last)
            drag = .pan(last: p)
        case .move:
            session.updateMove(to: controller.documentPoint(p))
        case .transform:
            session.transformDrag(to: controller.documentPoint(p), shift: event.modifierFlags.contains(.shift))
        case .crop:
            session.cropDrag(to: session.snapped(controller.documentPoint(p)), fromCentre: event.modifierFlags.contains(.option),
                             constrain: event.modifierFlags.contains(.shift))
        case .pen:
            session.penDragged(to: controller.documentPoint(p), breakSymmetry: event.modifierFlags.contains(.option))
        case .shape:
            guard let s0 = session.shapeDrag else { break }
            var d = session.snapped(controller.documentPoint(p))
            if event.modifierFlags.contains(.shift) {
                let v = d - s0.start
                if session.shapeKind == .line {
                    let a = (atan2(v.y, v.x) / (.pi / 4)).rounded() * (.pi / 4)
                    d = s0.start + SIMD2(cos(a), sin(a)) * simd_length(v)
                } else {
                    let side = max(abs(v.x), abs(v.y))
                    d = s0.start + SIMD2(v.x < 0 ? -side : side, v.y < 0 ? -side : side)
                }
            }
            session.shapeDrag = (s0.start, d)
        case .liquify:
            session.liquifyDrag(to: controller.documentPoint(p), start: false, pressure: pressure(event))
        case .guide:
            guard let g = session.guideDrag else { break }
            let d = session.snapped(controller.documentPoint(p))
            session.guideDrag = (g.id, g.axis, g.axis == .vertical ? d.x : d.y)
        case .stroke:
            session.continueStroke(to: controller.documentPoint(p), pressure: pressure(event), tilt: tilt(event),
                                   rotation: penRotation(event))
            session.hoverPoint = p
        case .lasso:
            session.extendLasso(to: controller.documentPoint(p))
        case .gradient:
            guard let g = session.gradientDrag else { break }
            var d = controller.documentPoint(p)
            if event.modifierFlags.contains(.shift) {
                // Constrain to 45° steps.
                let v = d - g.start
                let a = (atan2(v.y, v.x) / (.pi / 4)).rounded() * (.pi / 4)
                let len = simd_length(v)
                d = g.start + SIMD2(cos(a), sin(a)) * len
            }
            session.gradientDrag = (g.start, d)
        case .eyedropper:
            session.sampleColor(at: controller.documentPoint(p), intoBackground: event.modifierFlags.contains(.option))
        case .marquee:
            var d = controller.documentPoint(p)
            let shift = event.modifierFlags.contains(.shift), option = event.modifierFlags.contains(.option)
            if !shift { marqueeShiftFree = true }
            if !option { marqueeOptionFree = true }
            if shift, marqueeShiftFree, let m = session.marquee {
                // Shift constrains to a square / circle.
                let v = d - m.start
                let side = max(abs(v.x), abs(v.y))
                d = m.start + SIMD2(v.x < 0 ? -side : side, v.y < 0 ? -side : side)
            } else {
                d = session.snapped(d)
            }
            session.marquee?.fromCentre = option && marqueeOptionFree
            session.updateMarquee(to: d)
        case nil:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        switch drag {
        case .move: session.endMove()
        case .marquee: session.endMarquee()
        case .stroke: session.endStroke(at: controller.documentPoint(location(of: event)))
        case .lasso: session.finishLasso()
        case .gradient: session.finishGradient()
        case .transform: session.transformMouseUp()
        case .liquify: session.liquifyMouseUp()
        case .crop: session.cropMouseUp()
        case .pen: session.penMouseUp()
        case .shape: session.finishShape()
        case .guide:
            if let g = session.guideDrag {
                session.guideDrag = nil
                let p = location(of: event)
                let extent = Double(g.axis == .vertical ? session.state.width : session.state.height)
                let outside = inRulers(p) || p.y < controller.titlebarInset || p.x > bounds.width || p.y > bounds.height
                    || g.position < 0 || g.position > extent
                if let id = g.id {
                    outside ? session.removeGuide(id) : session.moveGuide(id, to: g.position.rounded(), live: false)
                } else if !outside {
                    session.addGuide(g.axis, at: g.position.rounded())
                }
            }
        default: break
        }
        endDrag()
        // The pointer for where the drag ended (a closed hand opens again, a handle shows its arrows).
        pointer(at: location(of: event), command: event.modifierFlags.contains(.command)).set()
    }

    // MARK: Context menu (SIBLINGS.md, "Komfort": right-click offers the menu bar's commands for what is there)

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = location(of: event)
        let menu = NSMenu()
        menu.autoenablesItems = false
        // The menu is about the layer under the pointer (COMFORT.md 37): the topmost visible pixel layer with
        // something there, named at the top; its commands make it the active layer first.
        let d = controller.documentPoint(p)
        contextPoint = d
        let under = session.state.allLayers.reversed().first { layer in
            layer.isVisible && layer.isRaster && layer.tiles.alpha(at: SIMD2(Int(d.x.rounded(.down)), Int(d.y.rounded(.down)))) > 0.05
        }
        contextLayerID = under?.id
        if let under, under.id != session.state.activeLayerID {
            let header = NSMenuItem(title: String(localized: "Layer “\(under.name)”"), action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            menu.addItem(.separator())
        }
        for id in session.canvasMenu(onGuide: hitGuide(at: p) != nil) {
            guard let id else { menu.addItem(.separator()); continue }
            let descriptor = CommandRegistry.standard.descriptor(for: id)
            let title = session.contextTitle(for: id) ?? descriptor?.title ?? id.rawValue
            let item = NSMenuItem(title: String(localized: String.LocalizationValue(title)), action: #selector(runContextCommand(_:)), keyEquivalent: "")
            if let shortcut = descriptor?.shortcut {
                item.keyEquivalent = String(shortcut.key).lowercased()
                var mask: NSEvent.ModifierFlags = []
                if shortcut.modifiers.contains(.command) { mask.insert(.command) }
                if shortcut.modifiers.contains(.shift) { mask.insert(.shift) }
                if shortcut.modifiers.contains(.option) { mask.insert(.option) }
                if shortcut.modifiers.contains(.control) { mask.insert(.control) }
                item.keyEquivalentModifierMask = mask
            }
            item.representedObject = id.rawValue
            item.target = self
            let available = session.availability(id, onLayer: Self.layerCommands.contains(id) ? under?.id : nil)
            item.isEnabled = available.enabled
            item.toolTip = available.reason   // why it is dimmed
            menu.addItem(item)
        }
        return menu
    }

    /// VoiceOver's "show menu" (VO-⇧-M) opens the same menu, at the middle of the canvas.
    override func accessibilityPerformShowMenu() -> Bool {
        let centre = NSPoint(x: bounds.midX, y: bounds.midY)
        guard let window, let event = NSEvent.mouseEvent(with: .rightMouseDown, location: convert(centre, to: nil), modifierFlags: [],
                                                         timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                         eventNumber: 0, clickCount: 1, pressure: 1),
              let menu = menu(for: event) else { return false }
        menu.popUp(positioning: nil, at: centre, in: self)
        return true
    }

    @objc private func runContextCommand(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String else { return }
        let id = CommandID(rawValue: raw)
        if Self.layerCommands.contains(id), let layer = contextLayerID { session.setActiveLayer(layer) }
        if id == .paste, let point = contextPoint {
            if !session.paste(centredAt: point) { AppSound.beep() }
            return
        }
        session.perform(id)
    }

    override func otherMouseDown(with event: NSEvent) { beginPan(at: location(of: event)) }
    override func otherMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { endDrag() }

    private func beginPan(at p: SIMD2<Double>) {
        drag = .pan(last: p)
        NSCursor.closedHand.push()
    }

    /// Cancels a drag in progress: the move, marquee, guide, gradient or shape is dropped and nothing is
    /// recorded. False for drags Esc doesn't cancel this way (a stroke is already painted; Transform,
    /// Crop and Liquify have their own Esc, which cancels the whole session).
    private func cancelDrag(_ d: Drag) -> Bool {
        switch d {
        case .move: session.cancelMove()
        case .marquee: session.marquee = nil
        case .guide: session.guideDrag = nil
        case .gradient: session.gradientDrag = nil
        case .shape: session.shapeDrag = nil
        default: return false
        }
        drag = nil
        session.snapLines = []
        pointer(at: session.hoverPoint ?? .zero, command: false).set()
        return true
    }

    /// How far into the edge band the pointer is (points, signed), for the drags that make sense to carry on.
    private func autoscrollVector(at p: SIMD2<Double>) -> SIMD2<Double> {
        switch drag {
        case .marquee?, .move?, .crop?, .transform?, .lasso?, .shape?, .gradient?: break
        default: return .zero
        }
        let m = 24.0, w = Double(bounds.width), h = Double(bounds.height), top = controller.titlebarInset
        func band(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v < lo + m ? v - (lo + m) : v > hi - m ? v - (hi - m) : 0 }
        return SIMD2(band(p.x, 0, w), band(p.y, top, h))
    }

    private func updateAutoscroll(at p: SIMD2<Double>) {
        if autoscrollVector(at: p) == .zero {
            autoscrollTimer?.invalidate(); autoscrollTimer = nil
        } else if autoscrollTimer == nil {
            autoscrollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.autoscrollTick() }
            }
        }
    }

    private func autoscrollTick() {
        guard let event = lastDragEvent else { return }
        let v = autoscrollVector(at: location(of: event))
        guard v != .zero else { autoscrollTimer?.invalidate(); autoscrollTimer = nil; return }
        // Faster the further out (up to about 20 points a frame); the content moves the other way, to show what is past the edge.
        let step = SIMD2(max(-20, min(20, v.x * 0.5)), max(-20, min(20, v.y * 0.5)))
        controller.pan(by: -step)
        mouseDragged(with: event)
    }

    private func endDrag() {
        autoscrollTimer?.invalidate(); autoscrollTimer = nil; lastDragEvent = nil
        if case .pan = drag { NSCursor.pop() }
        drag = nil
        if !session.snapLines.isEmpty { session.snapLines = [] }
    }

    /// Whether a press with `tool` takes hold of a guide under the pointer.
    nonisolated static func grabsGuide(tool: ToolID, command: Bool) -> Bool {
        tool == .move || (command && tool != .hand)
    }

    private func hitGuide(at p: SIMD2<Double>) -> Guide? {
        let d = controller.documentPoint(p)
        let tol = 4 / max(controller.transform.scale, 0.001)
        return session.state.aids.guides.first { g in
            abs((g.axis == .vertical ? d.x : d.y) - g.position) < tol
        }
    }

    /// Pen pressure through the pressure curve in Settings › Tablet (1 for a mouse).
    private func pressure(_ event: NSEvent) -> Double {
        guard event.subtype == .tabletPoint else { return 1 }
        return TabletSettings.curve(Double(max(event.pressure, 0.01)))
    }

    /// Pen tilt in document orientation (AppKit's tilt has y up); zero for a mouse.
    private func tilt(_ event: NSEvent) -> SIMD2<Double> {
        guard event.subtype == .tabletPoint, TabletSettings.useTilt else { return .zero }
        let t = event.tilt
        let viewAngle = controller.transform.rotation
        // Undo the view rotation so the dab leans the way the pen does on screen.
        let x = Double(t.x), y = -Double(t.y)
        return SIMD2(x * cos(-viewAngle) - y * sin(-viewAngle), x * sin(-viewAngle) + y * cos(-viewAngle))
    }

    private func penRotation(_ event: NSEvent) -> Double {
        event.subtype == .tabletPoint ? Double(event.rotation) : 0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let p = location(of: event)
        session.hoverPoint = p
        pointer(at: p, command: event.modifierFlags.contains(.command)).set()
        // The handle under the pointer lights up, from the same zones a press uses.
        let d = controller.documentPoint(p)
        let zone = session.transformZone(at: d, viewTolerance: 8) ?? session.cropZone(at: d, viewTolerance: 8)?.zone
        let handle: HandleZone? = switch zone { case .corner?, .edge?: zone; default: nil }
        if handle != hoverZone { hoverZone = handle; updateToolChrome() }
    }

    override func cursorUpdate(with event: NSEvent) {
        pointer(at: location(of: event), command: event.modifierFlags.contains(.command)).set()
    }

    // MARK: Pointer (SIBLINGS.md, "Komfort": the pointer says what a press will do)

    /// The pointer for a view point: what is under it (a ruler, a transform or crop handle, a guide) before
    /// the tool's own. Transform and Crop ask the same zones their presses use (HandleZones).
    private func pointer(at p: SIMD2<Double>, command: Bool) -> NSCursor {
        let d = controller.documentPoint(p)
        let toView = { (doc: SIMD2<Double>) in self.controller.transform.viewPoint(fromDocument: doc) }
        if session.state.aids.rulersVisible, inRulers(p) {
            return inTopRuler(p) ? .rowResize : .columnResize   // drag out a horizontal or a vertical guide
        }
        if let zone = session.transformZone(at: d, viewTolerance: 8), let t = session.transformSession {
            let distorted = t.mode != .scaleRotate || t.quad != nil
            return Self.pointer(for: zone, viewCorners: (distorted ? t.corners : t.box.corners).map(toView), outside: .arrow)
        }
        // Pen: over an anchor or a handle the pointer says it can be dragged; over the first anchor of an
        // open path, that a click closes it (COMFORT.md 46). The tolerance is the press's.
        if session.effectiveTool == .pen {
            switch session.penZone(at: d, viewTolerance: 7) {
            case .handle, .anchor: return .openHand
            case .close: return .pointingHand
            case .none: break
            }
        }
        if let crop = session.cropZone(at: d, viewTolerance: 8) {
            return Self.pointer(for: crop.zone, viewCorners: crop.corners.map(toView), outside: .crosshair)
        }
        if session.transformSession == nil, session.cropSession == nil, session.liquify == nil, session.editingText == nil,
           Self.grabsGuide(tool: session.effectiveTool, command: command), let g = hitGuide(at: p) {
            return g.axis == .horizontal ? .rowResize : .columnResize
        }
        return toolPointer
    }

    /// A zone's pointer: two-way arrows along the handle's direction on screen, an open hand inside
    /// (the box moves), the turning arrow outside a transform box, `outside` elsewhere.
    static func pointer(for zone: HandleZone, viewCorners: [SIMD2<Double>], outside: NSCursor) -> NSCursor {
        switch zone {
        case .corner, .edge:
            switch HandleZones.resizeDirection(for: zone, corners: viewCorners) {
            case .horizontal?: return .frameResize(position: .right, directions: .all)
            case .vertical?: return .frameResize(position: .top, directions: .all)
            case .diagonalDown?: return .frameResize(position: .topLeft, directions: .all)
            case .diagonalUp?: return .frameResize(position: .topRight, directions: .all)
            case nil: return .arrow
            }
        case .inside: return .openHand
        case .rotate: return rotatePointer
        case .outside: return outside
        }
    }

    /// The turning arrow (macOS has none of its own): a symbol with a light edge, readable on any image.
    static let rotatePointer: NSCursor = {
        let size = NSSize(width: 22, height: 22)
        let image = NSImage(size: size, flipped: false) { rect in
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            guard let symbol = NSImage(systemSymbolName: "arrow.trianglehead.clockwise.rotate.90", accessibilityDescription: nil)?
                    .withSymbolConfiguration(config) ?? NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil) else { return false }
            let r = NSRect(x: (rect.width - symbol.size.width) / 2, y: (rect.height - symbol.size.height) / 2,
                           width: symbol.size.width, height: symbol.size.height)
            for (dx, dy) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1)] {
                tinted(symbol, .white).draw(in: r.offsetBy(dx: dx, dy: dy))
            }
            tinted(symbol, .black).draw(in: r)
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 11, y: 11))
    }()

    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    /// The tool's own pointer, where nothing on the canvas asks for another.
    private var toolPointer: NSCursor {
        if session.paintRefusal != nil { return .operationNotAllowed }
        return switch session.effectiveTool {
        case .hand: .openHand
        case .rectangleMarquee, .ellipseMarquee, .magicSelect, .lasso, .polygonLasso, .magicWand,
             .brush, .eraser, .gradient, .eyedropper, .paintBucket, .crop, .pen, .shape,
             .cloneStamp, .healingBrush, .dodge, .burn, .blur, .sharpen, .smudge, .patternStamp: .crosshair
        case .type: .iBeam
        default: .arrow
        }
    }

    override func mouseExited(with event: NSEvent) {
        session.hoverPoint = nil
    }

    override func tabletPoint(with event: NSEvent) {
        mouseDragged(with: event)
    }

    override func resetCursorRects() {
        // The tool's pointer for the whole view; mouseMoved puts the zone's pointer over handles, guides and rulers.
        addCursorRect(bounds, cursor: toolPointer)
    }

    // MARK: Keyboard

    /// Digit keys set opacity, as in Photoshop: 1 is 10 %, 5 is 50 %, 0 is 100 %, and two digits typed
    /// quickly give the exact value (4 5 is 45 %, 0 5 is 5 %). With a painting tool it is the brush's
    /// opacity, otherwise the active layer's (one undo step, however many digits).
    private func setOpacity(digit: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        let percent: Int
        if let last = lastOpacityDigit, now - last.time < 0.6 {
            percent = last.value * 10 + digit
            lastOpacityDigit = nil
        } else {
            percent = digit == 0 ? 100 : digit * 10
            lastOpacityDigit = (digit, now)
        }
        let value = Double(max(percent, 1)) / 100
        if [.brush, .eraser, .paintBucket, .patternStamp].contains(session.effectiveTool) {
            session.brush.opacity = value
            session.showToast(String(localized: "Brush opacity \(Int(value * 100)) %"))
        } else if session.activeLayer != nil {
            session.setOpacity(value)
            session.showToast(String(localized: "Layer opacity \(Int(value * 100)) %"))
        }
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 48, mods.isDisjoint(with: [.command, .control, .option]) {  // Tab
            // With Full Keyboard Access, Tab moves the focus on (the canvas mustn't trap it);
            // otherwise it hides the interface, as in other editors (also View › Hide Interface).
            if NSApp.isFullKeyboardAccessEnabled {
                if mods.contains(.shift) { window?.selectPreviousKeyView(nil) } else { window?.selectNextKeyView(nil) }
            } else {
                session.perform(.hideInterface)
            }
            return
        }
        if event.charactersIgnoringModifiers == "/", mods.isDisjoint(with: [.command, .control, .option]) {
            // / jumps to the search bar (or the palette when the bar is hidden).
            session.requestOmnibarFocus()
            return
        }
        if mods == .command, let key = event.charactersIgnoringModifiers {
            if key == "y" { session.redo(); return }  // second Redo, as in the web app
            if key == "=" { session.perform(.zoomIn); return }  // ⌘= without Shift
        }
        if event.keyCode == 51, mods.contains(.option) || mods.contains(.command) {  // ⌥⌫ / ⌘⌫ fill
            session.perform(mods.contains(.option) ? .fillForeground : .fillBackground)
            return
        }
        if event.keyCode == 49 {  // space
            if !event.isARepeat { session.temporaryHand = true }
            return
        }
        // Arrows move what the tool works on: the transform box, a selection's outline, or the layer.
        if session.transformSession != nil, let arrow = arrowOffset(event) {
            session.nudgeTransform(by: mods.contains(.shift) ? arrow &* 10 : arrow)
            return
        }
        if [.rectangleMarquee, .ellipseMarquee, .lasso, .polygonLasso, .magicWand].contains(session.effectiveTool),
           session.state.selection != nil, let arrow = arrowOffset(event) {
            session.nudgeSelection(by: mods.contains(.shift) ? arrow &* 10 : arrow)
            return
        }
        if session.effectiveTool == .pen, session.activePath != nil, let arrow = arrowOffset(event) {
            session.nudgeActivePath(by: mods.contains(.shift) ? arrow &* 10 : arrow)
            return
        }
        if session.effectiveTool == .move, let arrow = arrowOffset(event) {
            session.nudgeActiveLayer(by: mods.contains(.shift) ? arrow &* 10 : arrow)
            return
        }
        if mods.isDisjoint(with: [.command, .control, .option]),
           let key = event.charactersIgnoringModifiers?.lowercased().first {
            if key == "m" {
                // M toggles between the rectangular and elliptical marquee.
                session.tool = session.tool == .rectangleMarquee ? .ellipseMarquee : .rectangleMarquee
                return
            }
            if key == "l" {
                session.tool = session.tool == .lasso ? .polygonLasso : .lasso
                return
            }
            if let digit = key.wholeNumberValue, !mods.contains(.shift) {
                setOpacity(digit: digit)
                return
            }
            switch key {
            case "o":
                // O is Dodge, ⇧O is Burn.
                session.tool = mods.contains(.shift) ? .burn : .dodge
                return
            case "u" where session.tool == .shape:
                // U again steps through the shapes.
                let kinds = EditorSession.ShapeKind.allCases
                session.shapeKind = kinds[(kinds.firstIndex(of: session.shapeKind)! + 1) % kinds.count]
                return
            case "x": session.swapColors(); return
            case "d": session.resetColors(); return
            case "[": session.adjustBrushSize(by: 0.9); return
            case "]": session.adjustBrushSize(by: 1.1); return
            default: break
            }
            if let tool = ToolID.allCases.first(where: { $0.shortcutKey == key && Self.availableTools.contains($0) }) {
                session.tool = tool
                return
            }
        }
        if event.keyCode == 53 || event.keyCode == 36, session.effectiveTool == .magicSelect, !session.ai.magicPoints.isEmpty {
            // Return keeps the Magic Select result, Esc discards it.
            if event.keyCode == 53 { session.ai.cancelMagicSelect() } else { session.ai.resetMagicSelect() }
            return
        }
        // Esc during a drag cancels the drag, and only that (SIBLINGS.md, "Komfort"); it used to deselect while the drag went on.
        if event.keyCode == 53, let d = drag, cancelDrag(d) { return }
        let isReturn = event.keyCode == 36 || event.keyCode == 76, isEscape = event.keyCode == 53
        if session.liquify != nil, isReturn || isEscape {
            isReturn ? session.commitLiquify() : session.cancelLiquify()
            return
        }
        if session.transformSession != nil, isReturn || isEscape {
            isReturn ? session.commitTransform() : session.cancelTransform()
            session.tool = .move
            return
        }
        if session.cropSession != nil, isReturn || isEscape {
            isReturn ? session.applyCrop() : (session.cropSession = nil)
            session.tool = .move
            return
        }
        if session.effectiveTool == .pen, isReturn || isEscape {
            isEscape ? session.discardUnfinishedPath() : session.finishPathSegment()
            if isEscape { session.activePathID = nil }
            return
        }
        if session.lasso != nil, event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 53 {
            event.keyCode == 53 ? session.cancelLasso() : session.finishLasso()
            return
        }
        if event.keyCode == 51 || event.keyCode == 117, session.canPerform(.clearPixels) {  // ⌫ / ⌦
            session.perform(.clearPixels)
            return
        }
        if event.keyCode == 53, session.state.selection != nil {  // Esc deselects
            session.perform(.deselect)
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            session.temporaryHand = false
            return
        }
        super.keyUp(with: event)
    }

    /// Tools implemented so far (see docs/PLAN.md for the rest).
    static let availableTools: [ToolID] = [.move, .rectangleMarquee, .ellipseMarquee, .lasso, .polygonLasso, .magicWand,
                                           .magicSelect, .crop, .freeTransform, .brush, .eraser, .paintBucket, .gradient,
                                           .cloneStamp, .healingBrush, .patternStamp, .dodge, .burn, .blur, .sharpen, .smudge,
                                           .type, .pen, .shape, .eyedropper, .hand]

    private func arrowOffset(_ event: NSEvent) -> SIMD2<Int>? {
        switch event.keyCode {
        case 123: SIMD2(-1, 0)
        case 124: SIMD2(1, 0)
        case 125: SIMD2(0, 1)
        case 126: SIMD2(0, -1)
        default: nil
        }
    }

    // MARK: Paste and drop

    @objc override func selectAll(_ sender: Any?) {
        session.perform(.selectAll)
    }

    @objc func paste(_ sender: Any?) {
        if !session.paste() { AppSound.beep() }
    }

    @objc func copy(_ sender: Any?) { session.perform(.copy) }
    @objc func cut(_ sender: Any?) { session.perform(.cut) }
    @objc func delete(_ sender: Any?) { session.perform(.clearPixels) }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return session.canPerform(.copy) }
        if item.action == #selector(cut(_:)) { return session.canPerform(.cut) }
        if item.action == #selector(delete(_:)) { return session.canPerform(.clearPixels) }
        if item.action == #selector(paste(_:)) {
            if session.clipboard?.changeCount == NSPasteboard.general.changeCount { return true }
            let pb = NSPasteboard.general
            return pb.canReadObject(forClasses: [NSURL.self], options: [
                .urlReadingContentsConformToTypes: [UTType.image.identifier],
            ]) || pb.availableType(from: [.png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier)]) != nil
        }
        return true
    }

    // Dropping an image: the canvas is outlined while it would take it, and the image lands where it is dropped
    // (SIBLINGS.md, "Komfort"; COMFORT.md 22). A drop it can't take shows no plus badge.
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let ok = canAccept(sender.draggingPasteboard)
        showDropTarget(ok)
        return ok ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        canAccept(sender.draggingPasteboard) ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { showDropTarget(false) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { showDropTarget(false) }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        showDropTarget(false)
        let p = convert(sender.draggingLocation, from: nil)
        return session.place(from: sender.draggingPasteboard, centredAt: controller.documentPoint(SIMD2(p.x, p.y)))
    }

    private func showDropTarget(_ on: Bool) {
        if on {
            dropTarget.path = CGPath(rect: bounds.insetBy(dx: 2, dy: 2), transform: nil)
            if dropTarget.superlayer == nil { layer?.addSublayer(dropTarget) }
        } else {
            dropTarget.removeFromSuperlayer()
        }
    }

    private func canAccept(_ pb: NSPasteboard) -> Bool {
        pb.canReadObject(forClasses: [NSURL.self], options: [
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]) || pb.availableType(from: [.png, .tiff]) != nil
    }
}

import UniformTypeIdentifiers

extension CanvasNSView: NSTextViewDelegate {
    /// Esc (and ⌘⏎ / Enter on the keypad) ends text editing; plain Return inserts a line break.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) || selector == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            endTextEditing()
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)), NSApp.currentEvent?.modifierFlags.contains(.command) == true
            || NSApp.currentEvent?.keyCode == 76 {
            endTextEditing()
            return true
        }
        return false
    }

    func textDidChange(_ notification: Notification) {
        fitEditor()
        updateTextSelectionStyle()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        // A turned text view doesn't erase all of its old highlight by itself.
        textEditor?.needsDisplay = true
        updateTextSelectionStyle()
    }
}

extension CanvasNSView: TextStyler {
    func style(selectionOnly: Bool, fontName: String?, size: Double?, color: SRGBColor?) {
        guard let editor = textEditor, let storage = editor.textStorage, fontName != nil || size != nil || color != nil else { return }
        let scale = editorScale
        func restyle(_ attrs: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            var style = Self.style(from: attrs, scale: scale)
            if let fontName { style.fontName = fontName }
            if let size { style.size = max(size, 1) }
            if let color { style.color = color }
            var out = attrs
            for (k, v) in Self.editorAttributes(style, scale: scale) { out[k] = v }
            return out
        }
        let range = selectionOnly ? editor.selectedRange() : NSRange(location: 0, length: storage.length)
        if range.length > 0, editor.shouldChangeText(in: range, replacementString: nil) {
            // Through shouldChange/didChange so ⌘Z in the editor undoes it.
            storage.beginEditing()
            storage.enumerateAttributes(in: range) { attrs, sub, _ in storage.setAttributes(restyle(attrs), range: sub) }
            storage.endEditing()
            editor.didChangeText()
        }
        if !selectionOnly || range.length == 0 { editor.typingAttributes = restyle(editor.typingAttributes) }
        fitEditor()
        updateTextSelectionStyle()
    }
}

/// The canvas's text editor. Pasted or dropped text takes the style where it lands instead of
/// bringing fonts and colours from another app.
final class TextLayerEditor: NSTextView {
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }

    /// A selection that reaches the end of the text is filled to the edge of what is being
    /// drawn. For a turned editor that is its bounding box, larger than the editor: keep
    /// the drawing inside the editor's own box.
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect.intersection(bounds))
    }
}

/// Pixel rulers along the top and left edges. Purely visual; clicks fall through
/// to the canvas, which turns ruler drags into guides.
final class RulerView: NSView {
    static let thickness: CGFloat = 18
    var transform: () -> ViewTransform? = { nil }
    /// Where this view starts in the canvas (below the title bar's band); canvas y = own y + topInset.
    var topInset: CGFloat = 0 { didSet { if topInset != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let t = transform() else { return }
        let th = Self.thickness
        NSColor.windowBackgroundColor.withAlphaComponent(0.92).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: th).fill()
        NSRect(x: 0, y: 0, width: th, height: bounds.height).fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: th - 1, width: bounds.width, height: 1).fill()
        NSRect(x: th - 1, y: 0, width: 1, height: bounds.height).fill()

        // Pick a step that leaves ~60 pt between labelled ticks.
        let steps: [Double] = [1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000]
        let step = steps.first { $0 * t.scale >= 60 } ?? 10000
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
                                                    .foregroundColor: NSColor.secondaryLabelColor]
        NSColor.tertiaryLabelColor.setFill()
        let topLeft = t.documentPoint(fromView: SIMD2(0, Double(topInset))), bottomRight = t.documentPoint(fromView: SIMD2(bounds.width, bounds.height + topInset))
        // Horizontal ruler.
        var x = (min(topLeft.x, bottomRight.x) / step).rounded(.down) * step
        while x <= max(topLeft.x, bottomRight.x) {
            for i in 0..<10 {
                let dx = x + step * Double(i) / 10
                let vx = t.viewPoint(fromDocument: SIMD2(dx, topLeft.y)).x
                guard vx >= th else { continue }
                let h: CGFloat = i == 0 ? th : (i == 5 ? 7 : 4)
                NSRect(x: vx, y: th - h, width: 1, height: h).fill()
            }
            let vx = t.viewPoint(fromDocument: SIMD2(x, topLeft.y)).x
            if vx >= th { NSString(string: "\(Int(x))").draw(at: NSPoint(x: vx + 2, y: 1), withAttributes: attrs) }
            x += step
        }
        // Vertical ruler.
        var y = (min(topLeft.y, bottomRight.y) / step).rounded(.down) * step
        while y <= max(topLeft.y, bottomRight.y) {
            for i in 0..<10 {
                let dy = y + step * Double(i) / 10
                let vy = t.viewPoint(fromDocument: SIMD2(topLeft.x, dy)).y - topInset
                guard vy >= th else { continue }
                let w: CGFloat = i == 0 ? th : (i == 5 ? 7 : 4)
                NSRect(x: th - w, y: vy, width: w, height: 1).fill()
            }
            let vy = t.viewPoint(fromDocument: SIMD2(topLeft.x, y)).y - topInset
            if vy >= th {
                NSGraphicsContext.saveGraphicsState()
                let xf = NSAffineTransform()
                xf.translateX(by: 1, yBy: vy + 2)
                xf.rotate(byDegrees: 90)
                xf.concat()
                NSString(string: "\(Int(y))").draw(at: NSPoint(x: 0, y: -10), withAttributes: attrs)
                NSGraphicsContext.restoreGraphicsState()
            }
            y += step
        }
        NSColor.windowBackgroundColor.setFill()
        NSRect(x: 0, y: 0, width: th, height: th).fill()
    }
}

extension NSWindow {
    /// Gives the canvas the keyboard (after Esc in a field), so single-key shortcuts work at once (COMFORT.md 23).
    func focusCanvas() {
        func find(_ view: NSView) -> CanvasNSView? {
            if let c = view as? CanvasNSView { return c }
            for sub in view.subviews { if let c = find(sub) { return c } }
            return nil
        }
        if let content = contentView, let canvas = find(content) { makeFirstResponder(canvas) }
    }
}

