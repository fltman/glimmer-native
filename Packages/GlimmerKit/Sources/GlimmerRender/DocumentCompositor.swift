import Foundation
import GlimmerCore
import Metal
import os

/// Temporary, non-undoable changes shown while a tool is active (e.g. a layer
/// being dragged). Committed edits go into `DocumentState`.
public struct LayerOverrides: Equatable, Sendable {
    /// Integer pixel offsets per layer id (groups move their descendants).
    public var offsets: [UUID: SIMD2<Int>]
    /// Replacement pixels for raster layers (e.g. a brush stroke in progress).
    public var pixels: [UUID: TileGrid]
    /// Replacement mask tiles (painting a mask).
    public var masks: [UUID: TileGrid]

    public init(offsets: [UUID: SIMD2<Int>] = [:], pixels: [UUID: TileGrid] = [:], masks: [UUID: TileGrid] = [:]) {
        self.offsets = offsets
        self.pixels = pixels
        self.masks = masks
    }

    public static let none = LayerOverrides()

    public static func == (a: LayerOverrides, b: LayerOverrides) -> Bool {
        a.offsets == b.offsets
            && a.pixels.mapValues(\.contentSignature) == b.pixels.mapValues(\.contentSignature)
            && a.masks.mapValues(\.contentSignature) == b.masks.mapValues(\.contentSignature)
    }
}

/// A mask ready for compositing (enabled, feather already applied).
struct ResolvedMask {
    var tiles: TileGrid
    var defaultValue: Float
    var density: Float

    func tile(at coord: TileCoord) -> Tile {
        tiles[coord] ?? .solid(SIMD4(repeating: defaultValue))
    }
}

/// The layer tree flattened into what the per-tile renderer needs.
indirect enum RenderNode {
    struct Common {
        var mode: BlendMode
        var opacity: Float
        var isClipped: Bool
        var mask: ResolvedMask?
    }

    struct Pixels {
        var common: Common
        var grid: TileGrid
        var offset: SIMD2<Int>
        var below: [EffectGrid]
        var above: [EffectGrid]
        var overlay: ColorOverlayEffect?
        /// Only the effects of another node (a fill layer's styles): never the base of a clipping group.
        var effectsOnly = false
    }

    case pixels(Pixels)
    case fill(Common, Fill, ColorOverlayEffect?)
    case adjustment(Common, Adjustment)
    case group(Common, [RenderNode])

    /// The style grids of a pixels node.
    var effects: LayerStyleRenderer.Rendered {
        guard case .pixels(let p) = self else { return LayerStyleRenderer.Rendered() }
        var r = LayerStyleRenderer.Rendered()
        r.below = p.below
        r.above = p.above
        return r
    }

    var common: Common {
        switch self {
        case .pixels(let p): p.common
        case .fill(let c, _, _), .adjustment(let c, _), .group(let c, _): c
        }
    }
}

/// Composites a document into a cache of 256×256 tiles in document space,
/// re-rendering only tiles whose inputs changed.
///
/// Each cached tile is RGBA16Float, premultiplied linear, with a full mip chain
/// so the canvas can minify without aliasing.
public final class DocumentCompositor {
    public static let mipLevels = 9  // 256 → 1
    /// Intervals for Instruments' Points of Interest (rasterizing; the app adds its own steps around it).
    public static let signposter = OSSignposter(subsystem: "com.brattoo.glimmer", category: .pointsOfInterest)

    private struct Entry {
        var signature: Int
        /// nil when nothing visible contributes (fully transparent).
        var texture: MTLTexture?
        /// Mip level the texture starts at: 0 = full 256 px; k = 256 >> k px.
        /// Zoomed-out views keep only the level they show, which saves memory.
        var level = 0
        /// The texture's size in memory (kept, so the shared budget can add it up every frame).
        var bytes = 0
        /// When an update last asked for this tile (`TileBudget`'s clock).
        var lastUse = 0

        init(signature: Int, texture: MTLTexture?, level: Int = 0, lastUse: Int = 0) {
            self.signature = signature
            self.texture = texture
            self.level = level
            self.bytes = texture?.allocatedSize ?? 0
            self.lastUse = lastUse
        }
    }

    /// Released full-size textures kept for reuse (bounded so memory is returned).
    static let poolLimit = 96

    let context: MetalContext
    private let pipelines: TilePipelines
    private let styles: LayerStyleRenderer
    private let smartRenderer: SmartObjectRenderer
    private let featherRenderer: MaskFeatherRenderer
    private lazy var filterEngine = try? FilterEngine(context: context)

    /// Tiles found current at `verifiedRevision` and `verifiedLevel` (see `update(…revision:)`).
    private var verified: Set<TileCoord> = []
    private var verifiedRevision: Int?
    private var verifiedLevel = -1
    /// How many tile signatures the updates have computed (for tests and measurements).
    var signaturesComputed = 0
    /// How many textures of its own (composite, reduced and scratch) the compositor has made (for tests).
    private(set) var texturesMade = 0
    /// Of those, full-size composite tiles (for tests).
    private(set) var fullTexturesMade = 0
    /// The detail level of each tile kept rendered (for tests).
    var cachedLevels: [Int] { cache.values.filter { $0.texture != nil }.map(\.level) }
    /// How many tiles the compositor keeps rendered (for tests).
    var cachedTileCount: Int { cache.count }
    private var cache: [TileCoord: Entry] = [:]
    private var pool: [MTLTexture] = []
    /// How many spare textures the pool holds (for tests).
    var poolCount: Int { pool.count }

    /// Whether the pool is halved once it has gone unused for `poolIdleSeconds` (the canvas's compositor; one that
    /// exports or rasterizes lives too briefly to need it). A one-shot check, armed by the first use after a trim
    /// and moved on by later uses when it comes due: no timer runs while the pool is unused and trimmed, so many
    /// open documents wake nothing (2026-11-26).
    public var trimsIdlePool = false
    static let poolIdleSeconds = 30.0
    /// The clock and the one-shot scheduler, replaced in tests.
    var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
    var schedule: (_ after: Double, _ body: @escaping @Sendable () -> Void) -> Void = { after, body in
        DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: body)
    }
    /// The compositor, carried to the main queue's check: a canvas's compositor is used on the main thread only.
    private struct MainThreadRef: @unchecked Sendable { weak var compositor: DocumentCompositor? }
    private var poolLastUse = 0.0
    /// Whether a check is waiting to come due.
    private(set) var poolCheckArmed = false
    private var scratch: [MTLTexture] = []

    private var effectsCache: [UUID: (key: Int, value: LayerStyleRenderer.Rendered)] = [:]
    private var smartCache: [UUID: (key: Int, value: TileGrid)] = [:]
    private var featherCache: [UUID: (key: Int, value: TileGrid)] = [:]
    private var textCache: [UUID: (key: Int, value: TileGrid)] = [:]

    /// The canvases' shared limit on tiles out of view (nil: no limit, as for rasterizing and exporting).
    private let budget: TileBudget?
    /// Tiles the budget never evicts: those in view and a ring around them (`keep`).
    private var kept: Set<TileCoord> = []

    public init(context: MetalContext, budget: TileBudget? = nil) throws {
        self.context = context
        self.budget = budget
        self.pipelines = try context.tilePipelines()
        self.styles = LayerStyleRenderer(pipelines: pipelines)
        self.smartRenderer = SmartObjectRenderer(pipelines: pipelines)
        self.featherRenderer = MaskFeatherRenderer(pipelines: pipelines)
        budget?.register(self)
    }

    // MARK: Resolving the tree

    /// Renders anything that needs neighbouring pixels (smart objects, styles,
    /// feathered masks), using caches, and returns the render tree.
    func resolve(_ state: DocumentState, overrides: LayerOverrides) -> [RenderNode] {
        let limit = RegionOps.expand(state.bounds, by: 512)
        var seen = Set<UUID>()

        func mask(for layer: Layer) -> ResolvedMask? {
            guard var m = layer.mask, m.isEnabled, m.density > 0 else { return nil }
            if let painted = overrides.masks[layer.id] { m.tiles = painted }
            var tiles = m.tiles
            if m.feather > 0.25 {
                var h = Hasher()
                h.combine(m.tiles.contentSignature); h.combine(m.feather); h.combine(m.defaultValue)
                let key = h.finalize()
                if let hit = featherCache[layer.id], hit.key == key {
                    tiles = hit.value
                } else if let feathered = try? featherRenderer.feather(m, limit: limit) {
                    featherCache[layer.id] = (key, feathered)
                    tiles = feathered
                }
            }
            return ResolvedMask(tiles: tiles, defaultValue: m.defaultValue, density: Float(m.density))
        }

        func resolveList(_ layers: [Layer], offset: SIMD2<Int>) -> [RenderNode] {
            var nodes: [RenderNode] = []
            var baseHidden = false
            for layer in layers {
                if !layer.isClipped { baseHidden = !layer.isVisible }
                guard layer.isVisible, !(layer.isClipped && baseHidden) else { continue }
                seen.insert(layer.id)
                let o = offset &+ (overrides.offsets[layer.id] ?? .zero)
                let common = RenderNode.Common(mode: layer.blendMode, opacity: Float(layer.opacity),
                                               isClipped: layer.isClipped, mask: mask(for: layer))
                let overlay = layer.effects.colorOverlay.flatMap { $0.isEnabled ? $0 : nil }
                switch layer.content {
                case .raster(let grid):
                    nodes.append(pixelsNode(layer, grid: overrides.pixels[layer.id] ?? grid, common: common, offset: o,
                                            overlay: overlay, limit: limit))
                case .smart(let smart):
                    var h = Hasher()
                    h.combine(smart.source.contentSignature); h.combine(smart.transform); h.combine(limit)
                    h.combine(smart.filters); h.combine(state.bounds)
                    let key = h.finalize()
                    let grid: TileGrid
                    if let hit = smartCache[layer.id], hit.key == key {
                        grid = hit.value
                    } else {
                        var rendered = (try? smartRenderer.render(smart, limit: limit)) ?? TileGrid()
                        // Smart filters run in document space on the transformed pixels.
                        for f in smart.filters where f.isEnabled {
                            if let filtered = try? filterEngine?.apply(f.settings, to: rendered, frame: state.bounds, selection: nil) {
                                rendered = filtered
                            }
                        }
                        grid = rendered
                        smartCache[layer.id] = (key, grid)
                    }
                    nodes.append(pixelsNode(layer, grid: grid, common: common, offset: o, overlay: overlay, limit: limit))
                case .text(let text):
                    let key = text.hashValue
                    let grid: TileGrid
                    if let override = overrides.pixels[layer.id] {
                        grid = override
                    } else if let hit = textCache[layer.id], hit.key == key {
                        grid = hit.value
                    } else {
                        grid = Self.rasterize(text)
                        textCache[layer.id] = (key, grid)
                    }
                    nodes.append(pixelsNode(layer, grid: grid, common: common, offset: o, overlay: overlay, limit: limit))
                case .fill(let fill):
                    // A masked fill (a shape) has an outline, so layer styles apply: they are rendered from
                    // the mask's shape and drawn around the fill.
                    var styles = LayerStyleRenderer.Rendered()
                    if layer.effects.hasSpatialEffects, let m = common.mask, m.defaultValue < 0.5, let area = m.tiles.tileBounds {
                        let opaque = TileGrid.solid(SIMD4(1, 1, 1, 1), covering: area)
                        styles = pixelsNode(layer, grid: opaque, common: common, offset: o, overlay: nil, limit: limit).effects
                    }
                    if !styles.below.isEmpty {
                        nodes.append(.pixels(RenderNode.Pixels(common: common, grid: TileGrid(), offset: o, below: styles.below,
                                                               above: [], overlay: nil, effectsOnly: true)))
                    }
                    nodes.append(.fill(common, fill, overlay))
                    if !styles.above.isEmpty {
                        nodes.append(.pixels(RenderNode.Pixels(common: common, grid: TileGrid(), offset: o, below: [],
                                                               above: styles.above, overlay: nil, effectsOnly: true)))
                    }
                case .adjustment(let adjustment):
                    nodes.append(.adjustment(common, adjustment))
                case .group(let group):
                    nodes.append(.group(common, resolveList(group.children, offset: o)))
                }
            }
            return nodes
        }

        let nodes = resolveList(state.layers, offset: .zero)
        // Forget caches for layers that are gone or hidden.
        effectsCache = effectsCache.filter { seen.contains($0.key) }
        smartCache = smartCache.filter { seen.contains($0.key) }
        featherCache = featherCache.filter { seen.contains($0.key) }
        textCache = textCache.filter { seen.contains($0.key) }
        return nodes
    }

    private func pixelsNode(_ layer: Layer, grid: TileGrid, common: RenderNode.Common, offset: SIMD2<Int>,
                            overlay: ColorOverlayEffect?, limit: PixelRect) -> RenderNode {
        var rendered = LayerStyleRenderer.Rendered()
        if layer.effects.hasSpatialEffects {
            var h = Hasher()
            h.combine(grid.contentSignature)
            h.combine(layer.effects)
            h.combine(limit)
            if let m = common.mask { h.combine(m.tiles.contentSignature); h.combine(m.defaultValue) }
            let key = h.finalize()
            if let hit = effectsCache[layer.id], hit.key == key {
                rendered = hit.value
            } else {
                rendered = (try? styles.render(pixels: grid, mask: common.mask, effects: layer.effects, limit: limit))
                    ?? LayerStyleRenderer.Rendered()
                effectsCache[layer.id] = (key, rendered)
            }
        }
        return .pixels(RenderNode.Pixels(common: common, grid: grid, offset: offset,
                                         below: rendered.below, above: rendered.above, overlay: overlay))
    }

    // MARK: Signatures

    /// Layer-space tiles feeding output tile `coord` for content shifted by `offset`.
    private func sourceCoords(_ coord: TileCoord, offset: SIMD2<Int>) -> [TileCoord] {
        offset == .zero ? [coord] : coord.rect.offsetBy(-offset.x, -offset.y).tileCoords
    }

    private func combine(_ c: RenderNode.Common, _ h: inout Hasher) {
        h.combine(c.mode); h.combine(c.opacity); h.combine(c.isClipped)
        if let m = c.mask { h.combine(m.density); h.combine(m.defaultValue) } else { h.combine(-1) }
    }

    /// What a node's look depends on apart from its tiles (blend mode, opacity, mask settings, offset, adjustment and
    /// fill settings, effect modes), hashed once per update instead of once per tile: hashing an adjustment's
    /// dictionaries for every tile of every frame was most of the canvas's drawing time while panning (profile
    /// 2026-11-25: 76–88 %). Everything is still in the signature; only where it is hashed moved.
    indirect enum NodeKey {
        case leaf(Int)
        case group(Int, [NodeKey])
        var value: Int { switch self { case .leaf(let v), .group(let v, _): v } }
    }

    func keys(_ nodes: [RenderNode]) -> [NodeKey] {
        nodes.map { node in
            var h = Hasher()
            combine(node.common, &h)
            switch node {
            case .pixels(let p):
                h.combine(0)
                h.combine(p.offset.x); h.combine(p.offset.y)
                for e in p.below + p.above { h.combine(e.mode) }
                h.combine(p.overlay)
                return .leaf(h.finalize())
            case .fill(_, let fill, let overlay):
                h.combine(1); h.combine(fill); h.combine(overlay)
                return .leaf(h.finalize())
            case .adjustment(_, let adjustment):
                h.combine(2); h.combine(adjustment)
                return .leaf(h.finalize())
            case .group(_, let children):
                h.combine(3); h.combine(children.count)
                return .group(h.finalize(), keys(children))
            }
        }
    }

    /// Hashes everything that affects `coord`: each node's key and the tiles it reads there. Returns whether
    /// anything could be visible there.
    @discardableResult
    func signature(_ nodes: [RenderNode], keys: [NodeKey], at coord: TileCoord, into h: inout Hasher) -> Bool {
        var visible = false
        for (node, key) in zip(nodes, keys) {
            h.combine(key.value)
            switch node {
            case .pixels(let p):
                for lc in sourceCoords(coord, offset: p.offset) {
                    h.combine(lc)
                    if let t = p.grid[lc] { t.combineIdentity(into: &h); visible = true }
                    p.common.mask?.tile(at: lc).combineIdentity(into: &h)
                    for e in p.below + p.above {
                        if let t = e.grid[lc] { t.combineIdentity(into: &h); visible = true }
                    }
                }
            case .fill:
                node.common.mask?.tile(at: coord).combineIdentity(into: &h)
                visible = true
            case .adjustment:
                node.common.mask?.tile(at: coord).combineIdentity(into: &h)
            case .group(_, let children):
                node.common.mask?.tile(at: coord).combineIdentity(into: &h)
                if case .group(_, let childKeys) = key, signature(children, keys: childKeys, at: coord, into: &h) { visible = true }
            }
        }
        return visible
    }

    // MARK: Updating

    /// Re-composites up to `budget` stale tiles from `coords` (in priority order).
    /// Returns true when stale tiles remain.
    @discardableResult
    public func update(
        _ state: DocumentState,
        overrides: LayerOverrides = .none,
        coords: [TileCoord],
        budget: Int = .max,
        detailLevel: Int = 0,
        commandBuffer: MTLCommandBuffer,
        revision: Int? = nil
    ) -> Bool {
        let level = max(0, min(detailLevel, 5))
        // The same document revision, with no live overrides and at the same detail: tiles already found current
        // are current still, and a pan only checks the tiles coming into view (profile 2026-11-25).
        let trusted = revision != nil && overrides == .none
        if !trusted || revision != verifiedRevision || level != verifiedLevel {
            verified.removeAll(keepingCapacity: true)
            verifiedRevision = trusted ? revision : nil
            verifiedLevel = level
        }
        let nodes = resolve(state, overrides: overrides)
        let nodeKeys = keys(nodes)   // once per update, not per tile
        var reductions: [(TileCoord, MTLTexture)] = []
        let gamma = state.blendSpace == .gamma
        var done = 0
        var remaining = false
        var mipTargets: [MTLTexture] = []
        let now = self.budget?.tick() ?? 0   // the shared tile budget, not the parameter

        for coord in coords {
            cache[coord]?.lastUse = now
            if verifiedRevision != nil, verified.contains(coord) { continue }
            signaturesComputed += 1
            var h = Hasher()
            h.combine(gamma)
            let visible = signature(nodes, keys: nodeKeys, at: coord, into: &h)
            let sig = h.finalize()
            if let entry = cache[coord], entry.signature == sig {
                // Up to date: keep it if it has enough detail, shrink it if it has more than needed.
                if entry.level <= level {
                    if entry.level < level, let t = entry.texture { reductions.append((coord, t)) }
                    if verifiedRevision != nil { verified.insert(coord) }
                    continue
                }
            }
            if done >= budget {
                remaining = true
                break
            }
            done += 1

            guard visible else {
                if let old = cache[coord]?.texture { recycle(old) }
                cache[coord] = Entry(signature: sig, texture: nil, lastUse: now)
                if verifiedRevision != nil { verified.insert(coord) }
                continue
            }
            let reuse = cache[coord].flatMap { $0.level == 0 ? $0.texture : nil }
            guard let texture = reuse ?? makeCompositeTexture() else { continue }
            render(nodes, at: coord, into: texture, clear: true, gamma: gamma, commandBuffer: commandBuffer)
            mipTargets.append(texture)
            cache[coord] = Entry(signature: sig, texture: texture, lastUse: now)
            if verifiedRevision != nil { verified.insert(coord) }
            if level > 0 { reductions.append((coord, texture)) }
        }

        if !mipTargets.isEmpty || !reductions.isEmpty, let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.label = "Composite mips"
            for texture in mipTargets { blit.generateMipmaps(for: texture) }
            // Keep only the levels a zoomed-out view samples.
            for (coord, full) in reductions {
                guard var entry = cache[coord], entry.texture === full else { continue }
                let fromLevel = level - entry.level
                guard fromLevel > 0, let small = makeReducedTexture(level: level) else { continue }
                for i in 0..<small.mipmapLevelCount {
                    let size = max(1, TileGeometry.size >> (level + i))
                    blit.copy(from: full, sourceSlice: 0, sourceLevel: fromLevel + i, sourceOrigin: MTLOrigin(),
                              sourceSize: MTLSize(width: size, height: size, depth: 1),
                              to: small, destinationSlice: 0, destinationLevel: i, destinationOrigin: MTLOrigin())
                }
                if entry.level == 0 { recycle(full) }
                entry.texture = small
                entry.level = level
                entry.bytes = small.allocatedSize
                cache[coord] = entry
            }
            blit.endEncoding()
        }
        return remaining
    }

    private func makeReducedTexture(level: Int) -> MTLTexture? {
        let size = TileGeometry.size >> level
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: TileGeometry.pixelFormat,
                                                         width: size, height: size, mipmapped: true)
        d.mipmapLevelCount = Self.mipLevels - level
        d.usage = [.shaderRead]
        d.storageMode = .private
        let t = context.device.makeTexture(descriptor: d)
        if t != nil { texturesMade += 1 }
        t?.label = "Composite tile (level \(level))"
        return t
    }

    private func recycle(_ texture: MTLTexture) {
        guard texture.width == TileGeometry.size, pool.count < Self.poolLimit else { return }
        pool.append(texture)
        notePoolUse()
    }

    private func notePoolUse() {
        guard trimsIdlePool else { return }
        poolLastUse = now()
        guard !poolCheckArmed else { return }
        poolCheckArmed = true
        let ref = MainThreadRef(compositor: self)
        schedule(Self.poolIdleSeconds) { ref.compositor?.poolCheckComesDue() }
    }

    /// Used since it was armed: armed again for the rest of the 30 s. Unused: the pool is halved, and nothing is armed
    /// until it is used again.
    private func poolCheckComesDue() {
        let idle = now() - poolLastUse
        if idle < Self.poolIdleSeconds {
            let ref = MainThreadRef(compositor: self)
            schedule(Self.poolIdleSeconds - idle) { ref.compositor?.poolCheckComesDue() }
            return
        }
        poolCheckArmed = false
        trimPool()
    }

    /// Halves the pool of spare textures (the newest go); returns the bytes given back.
    @discardableResult
    func trimPool() -> Int {
        let gone = pool.count / 2
        let bytes = pool.suffix(gone).reduce(0) { $0 + $1.allocatedSize }
        pool.removeLast(gone)
        return bytes
    }

    /// Detail level for a view showing `zoom` device pixels per document pixel.
    public static func detailLevel(forZoom zoom: Double) -> Int {
        guard zoom > 0, zoom < 0.5 else { return 0 }
        return min(5, Int(log2(1 / zoom).rounded(.down)))
    }

    // MARK: Rendering one tile

    /// What a clipped layer is clipped to.
    private struct ClipSource {
        var alpha: MTLTexture
        var mask: MTLTexture
        var density: Float
    }

    private func beginPass(_ target: MTLTexture, clear: Bool, _ cb: MTLCommandBuffer) -> MTLRenderCommandEncoder? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = clear ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        return cb.makeRenderCommandEncoder(descriptor: pass)
    }

    private func bindMasks(_ e: MTLRenderCommandEncoder, mask: Tile?, clip: ClipSource?) {
        e.setFragmentTexture(mask.map(pipelines.texture(for:)) ?? pipelines.white, index: 1)
        e.setFragmentTexture(clip?.alpha ?? pipelines.white, index: 2)
        e.setFragmentTexture(clip?.mask ?? pipelines.white, index: 3)
    }

    private func layerUniforms(_ c: RenderNode.Common, gamma: Bool, clip: ClipSource?, coord: TileCoord) -> LayerUniforms {
        var u = LayerUniforms()
        u.mode = c.mode.shaderIndex
        u.opacity = c.opacity
        u.gammaSpace = gamma ? 1 : 0
        u.maskDensity = c.mask?.density ?? 0
        u.clipDensity = clip?.density ?? 0
        u.tileOrigin = SIMD2(Float(coord.rect.x), Float(coord.rect.y))
        return u
    }

    private func maskTexture(_ c: RenderNode.Common, at coord: TileCoord) -> MTLTexture {
        c.mask.map { pipelines.texture(for: $0.tile(at: coord)) } ?? pipelines.white
    }

    private func render(_ nodes: [RenderNode], at coord: TileCoord, into target: MTLTexture, clear: Bool,
                        gamma: Bool, commandBuffer cb: MTLCommandBuffer) {
        guard var encoder = beginPass(target, clear: clear, cb) else { return }
        var temps: [MTLTexture] = []
        defer { scratch.append(contentsOf: temps) }
        var base: ClipSource?  // the current clipping base; nil hides clipped layers
        let s = Float(TileGeometry.size)

        for node in nodes {
            let c = node.common
            let clip: ClipSource?
            if c.isClipped {
                guard let b = base else { continue }
                clip = b
            } else {
                clip = nil
            }

            switch node {
            case .pixels(let p):
                encoder.setRenderPipelineState(pipelines.layer)
                let u = layerUniforms(c, gamma: gamma, clip: clip, coord: coord)
                let lcs = sourceCoords(coord, offset: p.offset)
                func rect(_ lc: TileCoord) -> SIMD4<Float> {
                    let o = lc.origin &+ p.offset &- coord.origin
                    return SIMD4(Float(o.x), Float(o.y), s, s)
                }
                func drawEffects(_ effects: [EffectGrid]) {
                    for effect in effects {
                        var eu = u
                        eu.mode = effect.mode.shaderIndex
                        eu.maskDensity = 0  // effects are already shaped by the mask
                        for lc in lcs {
                            guard let tile = effect.grid[lc] else { continue }
                            encoder.setFragmentTexture(pipelines.texture(for: tile), index: 0)
                            bindMasks(encoder, mask: nil, clip: clip)
                            encoder.setFragmentBytes(&eu, length: MemoryLayout<LayerUniforms>.stride, index: 0)
                            pipelines.drawQuad(encoder, rect: rect(lc))
                        }
                    }
                }
                drawEffects(p.below)
                var lu = u
                if let overlay = p.overlay {
                    lu.overlay = SIMD4(overlay.color.linear, Float(overlay.opacity))
                    lu.overlayMode = overlay.blendMode.shaderIndex
                }
                for lc in lcs {
                    guard let tile = p.grid[lc] else { continue }
                    encoder.setFragmentTexture(pipelines.texture(for: tile), index: 0)
                    bindMasks(encoder, mask: p.common.mask?.tile(at: lc), clip: clip)
                    encoder.setFragmentBytes(&lu, length: MemoryLayout<LayerUniforms>.stride, index: 0)
                    pipelines.drawQuad(encoder, rect: rect(lc))
                }
                drawEffects(p.above)
                if !c.isClipped, !p.effectsOnly {
                    let alpha = p.offset == .zero
                        ? (p.grid[coord].map(pipelines.texture(for:)) ?? pipelines.clear) : pipelines.white
                    base = ClipSource(alpha: alpha, mask: maskTexture(c, at: coord), density: c.mask?.density ?? 0)
                }

            case .fill(_, let fill, let overlay):
                encoder.setRenderPipelineState(pipelines.layer)
                var u = layerUniforms(c, gamma: gamma, clip: clip, coord: coord)
                if let overlay {  // a Color Overlay recolours fills and shapes too
                    u.overlay = SIMD4(overlay.color.linear, Float(overlay.opacity))
                    u.overlayMode = overlay.blendMode.shaderIndex
                }
                var source = pipelines.white
                var lut = pipelines.white
                switch fill {
                case .solid(let color):
                    source = pipelines.solid(SIMD4(color.linear, 1))
                case .gradient(let g):
                    u.sourceKind = g.style == .linear ? 1 : 2
                    u.gradientStart = SIMD2(Float(g.start.x), Float(g.start.y))
                    u.gradientEnd = SIMD2(Float(g.end.x), Float(g.end.y))
                    u.gradientReverse = g.reverse ? 1 : 0
                    lut = pipelines.lut(key: g.stops.hashValue) { Self.gradientTable(g.stops) }
                case .pattern(let pattern):
                    u.sourceKind = 3
                    u.patternKind = pattern.kind.shaderIndex
                    u.patternScale = Float(pattern.scale)
                    u.patternForeground = SIMD4(pattern.foreground.linear, 1)
                    u.patternBackground = SIMD4(pattern.background.linear, 1)
                }
                encoder.setFragmentTexture(source, index: 0)
                encoder.setFragmentTexture(lut, index: 4)
                bindMasks(encoder, mask: c.mask?.tile(at: coord), clip: clip)
                encoder.setFragmentBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
                pipelines.drawQuad(encoder, rect: TilePipelines.fullTile)
                if !c.isClipped {
                    base = ClipSource(alpha: pipelines.white, mask: maskTexture(c, at: coord), density: c.mask?.density ?? 0)
                }

            case .adjustment(_, let adjustment):
                encoder.setRenderPipelineState(pipelines.adjust)
                var u = AdjustUniforms()
                u.kind = adjustment.kind.shaderIndex
                u.mode = c.mode.shaderIndex
                u.opacity = c.opacity
                u.gammaSpace = gamma ? 1 : 0
                u.maskDensity = c.mask?.density ?? 0
                u.clipDensity = clip?.density ?? 0
                u.setParameters(adjustment.shaderParameters)
                let lut = adjustment.kind.usesLUT
                    ? pipelines.lut(key: adjustment.hashValue) { adjustment.lookupTable() } : pipelines.white
                encoder.setFragmentTexture(lut, index: 0)
                bindMasks(encoder, mask: c.mask?.tile(at: coord), clip: clip)
                encoder.setFragmentBytes(&u, length: MemoryLayout<AdjustUniforms>.stride, index: 0)
                pipelines.drawQuad(encoder, rect: TilePipelines.fullTile)
                if !c.isClipped {
                    base = ClipSource(alpha: pipelines.white, mask: maskTexture(c, at: coord), density: c.mask?.density ?? 0)
                }

            case .group(_, let children):
                encoder.endEncoding()
                let maskTile = c.mask?.tile(at: coord)
                if c.mode == .passThrough {
                    // Children blend straight into this target; opacity and mask
                    // then pull the result back toward the saved backdrop.
                    let needsMix = c.opacity < 1 || c.mask != nil || clip != nil
                    var backup: MTLTexture?
                    // Without memory for the backup the group is drawn unmixed rather than not at all.
                    if needsMix, let b = scratchTexture(), let blit = cb.makeBlitCommandEncoder() {
                        temps.append(b)
                        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0, to: b, destinationSlice: 0,
                                  destinationLevel: 0, sliceCount: 1, levelCount: 1)
                        blit.endEncoding()
                        backup = b
                    }
                    render(children, at: coord, into: target, clear: false, gamma: gamma, commandBuffer: cb)
                    guard let next = beginPass(target, clear: false, cb) else { return }
                    encoder = next
                    if let backup {
                        encoder.setRenderPipelineState(pipelines.passthroughMix)
                        var u = layerUniforms(c, gamma: gamma, clip: clip, coord: coord)
                        encoder.setFragmentTexture(backup, index: 0)
                        bindMasks(encoder, mask: maskTile, clip: clip)
                        encoder.setFragmentBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
                        pipelines.drawQuad(encoder, rect: TilePipelines.fullTile)
                    }
                    if !c.isClipped {
                        base = ClipSource(alpha: pipelines.white, mask: maskTexture(c, at: coord), density: c.mask?.density ?? 0)
                    }
                } else {
                    guard let temp = scratchTexture() else {
                        // No memory to draw the group apart: it is left out of this tile, and the pass goes on.
                        guard let next = beginPass(target, clear: false, cb) else { return }
                        encoder = next
                        continue
                    }
                    temps.append(temp)
                    render(children, at: coord, into: temp, clear: true, gamma: gamma, commandBuffer: cb)
                    guard let next = beginPass(target, clear: false, cb) else { return }
                    encoder = next
                    encoder.setRenderPipelineState(pipelines.layer)
                    var u = layerUniforms(c, gamma: gamma, clip: clip, coord: coord)
                    encoder.setFragmentTexture(temp, index: 0)
                    bindMasks(encoder, mask: maskTile, clip: clip)
                    encoder.setFragmentBytes(&u, length: MemoryLayout<LayerUniforms>.stride, index: 0)
                    pipelines.drawQuad(encoder, rect: TilePipelines.fullTile)
                    if !c.isClipped {
                        base = ClipSource(alpha: temp, mask: maskTexture(c, at: coord), density: c.mask?.density ?? 0)
                    }
                }
            }
        }
        encoder.endEncoding()
    }

    /// Text layers render through Core Text into tiles at their own position.
    public static func rasterize(_ text: TextLayer) -> TileGrid {
        guard let image = text.render() else { return TileGrid() }
        let b = text.bounds
        return (try? ImageImporter.tiles(from: image, origin: SIMD2(b.x, b.y))) ?? TileGrid()
    }

    static func gradientTable(_ stops: [GradientStop]) -> [SIMD4<Float>] {
        (0..<1024).map { i in
            let (c, o) = GradientStop.sample(stops, at: Double(i) / 1023)
            return SIMD4(Float(c.r), Float(c.g), Float(c.b), Float(o))
        }
    }

    // MARK: Textures

    /// The composited tile at `coord`, if it has been rendered and isn't empty.
    public func texture(at coord: TileCoord) -> MTLTexture? {
        cache[coord]?.texture
    }

    /// Drops cached tiles outside `bounds` (e.g. after the document shrinks).
    public func purge(outside bounds: PixelRect) {
        let keep = Set(bounds.tileCoords)
        for (coord, entry) in cache where !keep.contains(coord) {
            if let t = entry.texture { recycle(t) }
            cache[coord] = nil; verified.remove(coord)
        }
    }

    /// Nil when there is no memory for it: the tile keeps what it showed, and the shortage is
    /// noted (`GraphicsMemory`). Drawing the screen never ends the app.
    private func makeCompositeTexture() -> MTLTexture? {
        if let reused = pool.popLast() { notePoolUse(); return reused }
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: TileGeometry.pixelFormat,
            width: TileGeometry.size, height: TileGeometry.size, mipmapped: true)
        d.mipmapLevelCount = Self.mipLevels
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let texture = context.device.makeTexture(descriptor: d) else {
            GraphicsMemory.noteShortage()
            return nil
        }
        texturesMade += 1
        fullTexturesMade += 1
        texture.label = "Composite tile"
        return texture
    }

    private func scratchTexture() -> MTLTexture? {
        if let reused = scratch.popLast() { return reused }
        let d = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: TileGeometry.pixelFormat,
            width: TileGeometry.size, height: TileGeometry.size, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let texture = context.device.makeTexture(descriptor: d) else {
            GraphicsMemory.noteShortage()
            return nil
        }
        texturesMade += 1
        texture.label = "Group tile"
        return texture
    }

    // MARK: The shared budget

    /// The canvas, after each update: `coords` (the tiles in view and a ring around them) are never evicted; then
    /// the shared budget is kept across all canvases (`TileBudget`).
    public func keep(_ coords: Set<TileCoord>) {
        kept = coords
        budget?.enforce()
    }

    /// `coords` and the tiles around them (a pan's next step is ready, and never evicted).
    public static func withRing(_ coords: [TileCoord]) -> Set<TileCoord> {
        var all = Set(coords)
        for c in coords { for dy in -1...1 { for dx in -1...1 { all.insert(TileCoord(c.x + dx, c.y + dy)) } } }
        return all
    }

    /// Bytes of the composite tiles the budget may evict (those not kept).
    var evictableBytes: Int {
        cache.reduce(0) { $0 + (kept.contains($1.key) ? 0 : $1.value.bytes) }
    }

    /// The tiles the budget may evict, with when they were last asked for.
    func evictable() -> [(coord: TileCoord, lastUse: Int, bytes: Int)] {
        cache.compactMap { kept.contains($0.key) || $0.value.texture == nil ? nil : ($0.key, $0.value.lastUse, $0.value.bytes) }
    }

    /// Drops one composite tile; it is composited again when it is next asked for. Never a kept one.
    func evict(_ coord: TileCoord) {
        guard !kept.contains(coord) else { return }
        cache[coord] = nil
        verified.remove(coord)
    }

    // MARK: Memory pressure

    /// Bytes of the textures the compositor holds: composite tiles, pooled and scratch textures.
    public var heldBytes: Int {
        cache.values.reduce(0) { $0 + ($1.texture?.allocatedSize ?? 0) }
            + pool.reduce(0) { $0 + $1.allocatedSize } + scratch.reduce(0) { $0 + $1.allocatedSize }
    }

    /// How many layers' rendered styles, smart objects, feathered masks and texts are kept (for tests).
    var sideCacheCount: Int { effectsCache.count + smartCache.count + featherCache.count + textCache.count }

    /// Bytes of the textures kept beside the tiles for each layer: rendered styles, smart objects, feathered masks
    /// and text, each texture counted once.
    public var sideCacheBytes: Int { sideCaches.values.reduce(0, +) }

    /// The side caches' bytes by kind, each texture counted once across them.
    private var sideCaches: [String: Int] {
        var seen = Set<ObjectIdentifier>()
        func bytes(_ grids: [TileGrid]) -> Int {
            grids.reduce(0) { sum, grid in
                sum + grid.tiles.values.reduce(0) { s, tile in
                    guard case .texture(let t) = tile, seen.insert(ObjectIdentifier(t.texture)).inserted else { return s }
                    return s + t.texture.allocatedSize
                }
            }
        }
        return ["effects": bytes(effectsCache.values.flatMap { ($0.value.below + $0.value.above).map(\.grid) }),
                "smartObjects": bytes(smartCache.values.map(\.value)),
                "featheredMasks": bytes(featherCache.values.map(\.value)),
                "text": bytes(textCache.values.map(\.value))]
    }

    /// The rendered styles' tiles by what they hold (`Tile.content`, each read back): how many show nothing, how many
    /// are one colour. For GET /api/v1/debug/memory?tiles=1; reads every tile, so only when asked.
    public var effectsTileContent: [String: Int] {
        var seen = Set<ObjectIdentifier>(), all = 0, empty = 0, uniform = 0
        for entry in effectsCache.values {
            for grid in (entry.value.below + entry.value.above).map(\.grid) {
                for tile in grid.tiles.values {
                    guard case .texture(let t) = tile, seen.insert(ObjectIdentifier(t.texture)).inserted else { continue }
                    all += 1
                    switch Tile.content(of: tile.pixels()) {
                    case .empty: empty += 1
                    case .uniform: uniform += 1
                    case .varied: break
                    }
                }
            }
        }
        return ["effectsTextures": all, "effectsEmptyTextures": empty, "effectsUniformTextures": uniform]
    }

    /// What this compositor holds, in bytes by kind, for the Debug build's GET /api/v1/debug/memory (2026-11-26).
    public var memory: [String: Int] {
        var m = sideCaches.mapKeys { "\($0)Bytes" }
        m["compositeTiles"] = cache.values.filter { $0.texture != nil }.count
        m["compositeBytes"] = cache.values.reduce(0) { $0 + ($1.texture?.allocatedSize ?? 0) }
        m["poolBytes"] = pool.reduce(0) { $0 + $1.allocatedSize }
        // How long the pool has gone unused, while trimming counts it: the 30 s it waits are timed from this.
        if trimsIdlePool, poolLastUse > 0 { m["poolIdleMs"] = Int((now() - poolLastUse) * 1000) }
        m["scratchBytes"] = scratch.reduce(0) { $0 + $1.allocatedSize }
        m["layersWithStyles"] = effectsCache.count
        return m
    }

    /// Gives back what can be rebuilt, when the Mac runs short of memory: composite tiles outside `keeping`, the
    /// pooled and scratch textures, and what is kept for layers not in `liveLayers` (rendered styles, smart objects,
    /// feathered masks, text). Nothing of the document is touched: a dropped tile is composited again when it is
    /// asked for, and looks the same. Returns the texture bytes given back, the side caches' included (they were
    /// left out of the count, 2026-11-26).
    @discardableResult
    public func shed(keeping: Set<TileCoord>, liveLayers: Set<UUID>) -> Int {
        let before = heldBytes + sideCacheBytes
        for coord in Array(cache.keys) where !keeping.contains(coord) {
            cache[coord] = nil
            verified.remove(coord)   // never "current" without a texture
        }
        pool.removeAll()
        scratch.removeAll()
        effectsCache = effectsCache.filter { liveLayers.contains($0.key) }
        smartCache = smartCache.filter { liveLayers.contains($0.key) }
        featherCache = featherCache.filter { liveLayers.contains($0.key) }
        textCache = textCache.filter { liveLayers.contains($0.key) }
        return before - heldBytes - sideCacheBytes
    }

    // MARK: Rasterizing

    /// Renders `layer` on its own (normal blending, full opacity, no mask, no
    /// styles) into raster tiles covering `bounds`. Used for Rasterize Layer,
    /// Merge Group, the merges and Pattern Fill; the caller keeps the layer's own properties.
    public static func rasterize(_ layer: Layer, bounds: PixelRect, blendSpace: BlendSpace,
                                 context: MetalContext) throws -> TileGrid {
        rasterize(layer, bounds: bounds, blendSpace: blendSpace, using: try DocumentCompositor(context: context))
    }

    /// `rasterize` with a given compositor (tests read what it allocated) and batch size.
    static func rasterize(_ layer: Layer, bounds: PixelRect, blendSpace: BlendSpace,
                          using compositor: DocumentCompositor, batch: Int = 64) -> TileGrid {
        var solo = layer
        solo.isVisible = true
        solo.opacity = 1
        solo.blendMode = layer.isGroup && layer.blendMode == .passThrough ? .passThrough : .normal
        solo.mask = nil
        solo.isClipped = false
        solo.effects = LayerEffects()
        let state = DocumentState(width: max(1, bounds.maxX), height: max(1, bounds.maxY),
                                  blendSpace: blendSpace, layers: [solo])
        return compositor.renderTiles(state, coords: bounds.tileCoords, batch: batch)
    }

    /// Renders `state` at `coords` straight into new layer tiles, `batch` tiles per command buffer. There is no
    /// composite texture, no mip levels and no copy: beyond the result, only the scratch textures of one tile's
    /// groups are made, however large the document (profile 2026-11-26: Pattern Fill on 8000×6000 made ~0.94 GB
    /// of textures per step, half of it thrown away). Tiles where nothing can be visible are left out.
    func renderTiles(_ state: DocumentState, coords: [TileCoord], batch: Int = 64) -> TileGrid {
        let signpost = Self.signposter.beginInterval("Rasterize", id: Self.signposter.makeSignpostID(), "\(coords.count) tiles")
        defer { Self.signposter.endInterval("Rasterize", signpost) }
        let nodes = resolve(state, overrides: .none)
        let nodeKeys = keys(nodes)
        let gamma = state.blendSpace == .gamma
        var grid = TileGrid()
        for start in stride(from: 0, to: coords.count, by: max(1, batch)) {
            guard let cb = context.commandQueue.makeCommandBuffer() else { continue }
            for coord in coords[start..<min(start + max(1, batch), coords.count)] {
                var h = Hasher()
                guard signature(nodes, keys: nodeKeys, at: coord, into: &h) else { continue }
                guard let tile = TileTexture.makeTextureOrNote(device: context.device) else { continue }   // no memory: this tile is left as it was
                render(nodes, at: coord, into: tile, clear: true, gamma: gamma, commandBuffer: cb)
                grid[coord] = .texture(TileTexture(tile))
            }
            cb.commit()
            cb.waitUntilCompleted()
        }
        return grid
    }

    // MARK: Full-document rendering (export, thumbnails, tests)

    /// Composites every tile of the document and returns premultiplied linear
    /// Float16 RGBA pixels for `region` (default: the whole document).
    public func renderPixels(
        _ state: DocumentState, overrides: LayerOverrides = .none, region: PixelRect? = nil
    ) throws -> (buffer: MTLBuffer, bytesPerRow: Int, rect: PixelRect) {
        let rect = (region ?? state.bounds).intersection(state.bounds)
        guard !rect.isEmpty else { throw RenderError.resourceCreationFailed("empty region") }
        let bytesPerRow = rect.width * TileGeometry.bytesPerPixel
        guard let buffer = context.device.makeBuffer(length: bytesPerRow * rect.height, options: .storageModeShared) else {
            throw RenderError.resourceCreationFailed("export buffer")
        }
        memset(buffer.contents(), 0, buffer.length)

        let coords = rect.tileCoords
        // Batch so huge documents don't build one enormous command buffer.
        for batch in stride(from: 0, to: coords.count, by: 64) {
            let slice = Array(coords[batch..<min(batch + 64, coords.count)])
            guard let cb = context.commandQueue.makeCommandBuffer() else { continue }
            update(state, overrides: overrides, coords: slice, commandBuffer: cb)
            if let blit = cb.makeBlitCommandEncoder() {
                for coord in slice {
                    guard let texture = texture(at: coord) else { continue }
                    let part = coord.rect.intersection(rect)
                    let src = MTLOrigin(x: part.x - coord.rect.x, y: part.y - coord.rect.y, z: 0)
                    let offset = (part.y - rect.y) * bytesPerRow + (part.x - rect.x) * TileGeometry.bytesPerPixel
                    blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: src,
                              sourceSize: MTLSize(width: part.width, height: part.height, depth: 1),
                              to: buffer, destinationOffset: offset,
                              destinationBytesPerRow: bytesPerRow,
                              destinationBytesPerImage: bytesPerRow * rect.height)
                }
                blit.endEncoding()
            }
            cb.commit()
            cb.waitUntilCompleted()
        }
        return (buffer, bytesPerRow, rect)
    }
}

private extension Dictionary {
    func mapKeys<K: Hashable>(_ f: (Key) -> K) -> [K: Value] { Dictionary<K, Value>(uniqueKeysWithValues: map { (f($0.key), $0.value) }) }
}
