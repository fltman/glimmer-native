import Foundation
import Metal
import Synchronization

public enum GlimmerPackageError: Error, Equatable, LocalizedError {
    case notAPackage
    case missingManifest
    case unsupportedFormatVersion(Int)
    case corruptManifest(String)
    case corruptLayer(String)

    public var errorDescription: String? {
        switch self {
        case .notAPackage:
            "The file is not a Glimmer document package."
        case .missingManifest:
            "The document is missing its manifest."
        case .unsupportedFormatVersion(let v):
            "The document was saved by a newer version of Glimmer (format \(v))."
        case .corruptManifest(let reason):
            "The document manifest is damaged: \(reason)"
        case .corruptLayer(let reason):
            "A layer in the document is damaged: \(reason)"
        }
    }
}

/// Reads and writes the `.glimmer` package layout:
///
/// ```
/// Name.glimmer/
///   manifest.json
///   layers/<uuid>.tiles
/// ```
public enum GlimmerPackage {
    public static let manifestFilename = "manifest.json"
    public static let layersDirectory = "layers"
    /// Finder/QuickLook previews (PNG), read by the QuickLook extensions.
    public static let quickLookDirectory = "QuickLook"
    public static let thumbnailFilename = "Thumbnail.png"
    public static let previewFilename = "Preview.png"

    // MARK: Write

    /// - Parameter cache: reuses encoded tile files whose tiles haven't changed.
    public static func fileWrapper(for state: DocumentState, cache: EncodedLayerCache? = nil,
                                   quickLook: (thumbnail: Data, preview: Data)? = nil) throws -> FileWrapper {
        var tileFiles: [String: FileWrapper] = [:]
        func addTiles(_ grid: TileGrid, name: String) throws {
            let data = try cache?.data(for: grid) ?? TileCodec.encode(grid)
            let file = FileWrapper(regularFileWithContents: data)
            file.preferredFilename = name
            tileFiles[name] = file
        }

        func record(_ layer: Layer) throws -> LayerRecord {
            let id = layer.id.uuidString
            var r = LayerRecord(id: layer.id, name: layer.name, kind: .raster, visible: layer.isVisible,
                                opacity: layer.opacity, blendMode: layer.blendMode,
                                clipped: layer.isClipped ? true : nil,
                                effects: layer.effects.hasEnabled || layer.effects != LayerEffects() ? layer.effects : nil)
            r.vectorMask = layer.vectorMask
            r.formerText = layer.formerText
            r.lockTransparency = layer.lockTransparency ? true : nil
            if let raw = layer.raw, raw.data.count <= RawSource.maxBytes {
                var changed = false
                if case .raster(let grid) = layer.content { changed = raw.developedSignature != grid.contentSignature }
                r.raw = .init(fileName: raw.fileName, settings: raw.settings, byteCount: raw.data.count, pixelsChanged: changed ? true : nil)
                let file = FileWrapper(regularFileWithContents: raw.data)
                file.preferredFilename = "\(id).raw"
                tileFiles["\(id).raw"] = file
            }
            if let mask = layer.mask {
                r.mask = .init(defaultValue: mask.defaultValue, enabled: mask.isEnabled,
                               density: mask.density, feather: mask.feather)
                try addTiles(mask.tiles, name: "\(id).mask.tiles")
            }
            switch layer.content {
            case .raster(let grid):
                r.kind = .raster
                try addTiles(grid, name: "\(id).tiles")
            case .adjustment(let adjustment):
                r.kind = .adjustment
                r.adjustment = adjustment
            case .fill(let fill):
                r.kind = .fill
                r.fill = fill
            case .smart(let smart):
                r.kind = .smart
                r.smart = .init(width: smart.width, height: smart.height, transform: smart.transform,
                                filters: smart.filters.isEmpty ? nil : smart.filters)
                try addTiles(smart.source, name: "\(id).smart.tiles")
            case .text(let text):
                r.kind = .text
                r.text = text
            case .group(let group):
                r.kind = .group
                r.expanded = group.isExpanded
                r.children = try group.children.map(record)
            }
            return r
        }

        var manifest = DocumentManifest(
            width: state.width, height: state.height,
            colorSpace: state.colorSpace, blendSpace: state.blendSpace,
            layers: try state.layers.map(record),
            activeLayerID: state.activeLayerID
        )
        manifest.paths = state.paths.isEmpty ? nil : state.paths
        manifest.aids = state.aids == ViewAids() ? nil : state.aids
        manifest.link = state.link
        manifest.importReport = state.importReport
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestFile = FileWrapper(regularFileWithContents: try encoder.encode(manifest))
        manifestFile.preferredFilename = manifestFilename

        let layersDir = FileWrapper(directoryWithFileWrappers: tileFiles)
        layersDir.preferredFilename = layersDirectory
        var root: [String: FileWrapper] = [manifestFilename: manifestFile, layersDirectory: layersDir]
        if let quickLook {
            let thumb = FileWrapper(regularFileWithContents: quickLook.thumbnail)
            thumb.preferredFilename = thumbnailFilename
            let preview = FileWrapper(regularFileWithContents: quickLook.preview)
            preview.preferredFilename = previewFilename
            let dir = FileWrapper(directoryWithFileWrappers: [thumbnailFilename: thumb, previewFilename: preview])
            dir.preferredFilename = quickLookDirectory
            root[quickLookDirectory] = dir
        }
        return FileWrapper(directoryWithFileWrappers: root)
    }

    // MARK: Read

    public static func state(from wrapper: FileWrapper) throws -> DocumentState {
        guard wrapper.isDirectory else { throw GlimmerPackageError.notAPackage }
        guard let data = wrapper.fileWrappers?[manifestFilename]?.regularFileContents else {
            throw GlimmerPackageError.missingManifest
        }
        let manifest = try decodeManifest(data)
        let files = wrapper.fileWrappers?[layersDirectory]?.fileWrappers ?? [:]

        func tiles(_ name: String, for record: LayerRecord) throws -> TileGrid {
            guard let data = files[name]?.regularFileContents else {
                throw GlimmerPackageError.corruptLayer("missing pixels for “\(record.name)”")
            }
            return try TileCodec.decode(data)
        }

        func layer(_ r: LayerRecord) throws -> Layer {
            let id = r.id.uuidString
            let content: LayerContent
            switch r.kind {
            case .raster:
                content = .raster(try tiles("\(id).tiles", for: r))
            case .adjustment:
                guard let a = r.adjustment else { throw GlimmerPackageError.corruptLayer("adjustment “\(r.name)”") }
                content = .adjustment(a)
            case .fill:
                guard let f = r.fill else { throw GlimmerPackageError.corruptLayer("fill “\(r.name)”") }
                content = .fill(f)
            case .smart:
                guard let s = r.smart else { throw GlimmerPackageError.corruptLayer("smart object “\(r.name)”") }
                content = .smart(SmartObject(source: try tiles("\(id).smart.tiles", for: r),
                                             width: s.width, height: s.height, transform: s.transform,
                                             filters: s.filters ?? []))
            case .text:
                guard let t = r.text else { throw GlimmerPackageError.corruptLayer("text “\(r.name)”") }
                content = .text(t)
            case .group:
                content = .group(LayerGroup(children: try (r.children ?? []).map(layer), isExpanded: r.expanded ?? true))
            }
            var mask: LayerMask?
            if let m = r.mask {
                mask = LayerMask(tiles: try tiles("\(id).mask.tiles", for: r), defaultValue: m.defaultValue,
                                 isEnabled: m.enabled, density: min(max(m.density, 0), 1), feather: max(0, m.feather))
            }
            var made = Layer(id: r.id, name: r.name, isVisible: r.visible, opacity: min(max(r.opacity, 0), 1),
                             blendMode: r.blendMode, mask: mask, vectorMask: r.vectorMask, isClipped: r.clipped ?? false,
                             effects: r.effects ?? LayerEffects(), content: content)
            made.formerText = r.formerText.map { String($0.prefix(10_000)) }
            made.lockTransparency = r.lockTransparency ?? false
            // The RAW file is kept only when it is there whole: the layer's pixels stand without it.
            if let raw = r.raw, case .raster(let grid) = content, let bytes = files["\(id).raw"]?.regularFileContents,
               bytes.count == raw.byteCount, bytes.count <= RawSource.maxBytes {
                made.raw = RawSource(data: bytes, fileName: String(raw.fileName.prefix(255)), settings: raw.settings,
                                     developedSignature: raw.pixelsChanged == true ? nil : grid.contentSignature)
            }
            return made
        }

        let layers = try manifest.layers.map(layer)
        var state = DocumentState(
            width: manifest.width, height: manifest.height,
            colorSpace: manifest.colorSpace, blendSpace: manifest.blendSpace, layers: layers)
        if state.path(of: manifest.activeLayerID) != nil { state.activeLayerID = manifest.activeLayerID }
        state.paths = manifest.paths ?? []
        state.aids = manifest.aids ?? ViewAids()
        state.link = manifest.link
        state.importReport = manifest.importReport
        return state
    }

    static func decodeManifest(_ data: Data) throws -> DocumentManifest {
        struct VersionProbe: Decodable { var formatVersion: Int }
        let decoder = JSONDecoder()

        let version: Int
        do {
            version = try decoder.decode(VersionProbe.self, from: data).formatVersion
        } catch {
            throw GlimmerPackageError.corruptManifest("no format version")
        }
        guard version <= DocumentManifest.currentFormatVersion else {
            throw GlimmerPackageError.unsupportedFormatVersion(version)
        }

        let manifest: DocumentManifest
        do {
            manifest = try decoder.decode(DocumentManifest.self, from: data)
        } catch {
            throw GlimmerPackageError.corruptManifest(String(describing: error))
        }
        let range = 1...DocumentManifest.maxDimension
        guard range.contains(manifest.width), range.contains(manifest.height) else {
            throw GlimmerPackageError.corruptManifest("invalid size \(manifest.width)×\(manifest.height)")
        }
        return manifest
    }
}

/// Remembers encoded layer files by tile identity so autosave only re-encodes
/// layers that changed. Safe to use from the background writer.
public final class EncodedLayerCache: Sendable {
    private let entries = Mutex<[Int: Data]>([:])
    private let limit: Int
    private let byteLimit: Int

    /// `byteLimit`: the most encoded bytes kept (a full 96-megapixel layer of detailed pixels
    /// encodes to several hundred megabytes; counting entries alone let the cache hold gigabytes).
    public init(limit: Int = 64, byteLimit: Int = 384 * 1_048_576) {
        self.limit = limit
        self.byteLimit = byteLimit
    }

    /// The budget for one document's cache: a thirty-second of the Mac's memory, at most 1 GB (512 MB on 16 GB).
    /// It was an eighth, per document: three open documents could keep 6 GB of encoded layers on a 16 GB Mac that
    /// already swapped (2026-11-26). 512 MB still holds about five unchanged 24-megapixel layers between autosaves.
    public static func documentBudget(physicalMemory: UInt64) -> Int {
        Int(min(physicalMemory / 32, 1 << 30))
    }

    /// Encoded bytes held right now.
    public var byteCount: Int { entries.withLock { $0.values.reduce(0) { $0 + $1.count } } }

    private let paused = Mutex(false)

    /// While the Mac is short of memory nothing new is kept (a save then encodes every layer it writes).
    public var isPaused: Bool {
        get { paused.withLock { $0 } }
        set { paused.withLock { $0 = newValue } }
    }

    /// Drops everything kept (memory pressure). Saving still works; it encodes again.
    public func removeAll() { entries.withLock { $0.removeAll() } }

    public func data(for tiles: TileGrid) throws -> Data {
        let key = tiles.contentSignature
        if let hit = entries.withLock({ $0[key] }) { return hit }
        let data = try TileCodec.encode(tiles)
        guard !isPaused else { return data }
        entries.withLock { dict in
            if dict.count >= limit || dict.values.reduce(data.count, { $0 + $1.count }) > byteLimit { dict.removeAll() }
            // A layer bigger than the whole budget isn't kept at all.
            if data.count <= byteLimit { dict[key] = data }
        }
        return data
    }
}

/// Binary layer pixel format (little-endian):
///
/// ```
/// "GLTL" | version u32 | tileSize u32 | count u32
/// per tile: x i32 | y i32 | kind u8
///   kind 0 (solid): r g b a f32
///   kind 1 (lzfse):  byteCount u32 | LZFSE(Float16 RGBA, 256×256, row-major)
/// ```
public enum TileCodec {
    static let magic: [UInt8] = Array("GLTL".utf8)
    static let version: UInt32 = 1

    /// Results of work done on several cores at once, filled in by index.
    private final class Slots<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [T?]
        private var failure: (any Error)?
        init(count: Int) { values = Array(repeating: nil, count: count) }
        func set(_ i: Int, _ value: T) { lock.lock(); values[i] = value; lock.unlock() }
        func fail(_ error: any Error) { lock.lock(); if failure == nil { failure = error }; lock.unlock() }
        func result() throws -> [T?] { if let failure { throw failure }; return values }
    }

    public static func encode(_ grid: TileGrid) throws -> Data {
        let coords = grid.tiles.keys.sorted()
        // Compressing is the slow part of saving: the texture tiles are compressed on all cores.
        let compressed = Slots<Data>(count: coords.count)
        let tiles = coords.map { grid[$0]! }
        nonisolated(unsafe) let work = tiles
        DispatchQueue.concurrentPerform(iterations: coords.count) { i in
            guard case .texture = work[i] else { return }
            do {
                let raw = work[i].pixels().withUnsafeBytes { Data($0) }
                compressed.set(i, try (raw as NSData).compressed(using: .lzfse) as Data)
            } catch {
                compressed.fail(error)
            }
        }
        let packed = try compressed.result()
        var out = Data()
        out.append(contentsOf: magic)
        out.appendLE(version)
        out.appendLE(UInt32(TileGeometry.size))
        out.appendLE(UInt32(grid.count))
        for (i, coord) in coords.enumerated() {
            out.appendLE(Int32(coord.x))
            out.appendLE(Int32(coord.y))
            switch tiles[i] {
            case .solid(let c):
                out.append(0)
                for v in [c.x, c.y, c.z, c.w] { out.appendLE(v.bitPattern) }
            case .texture:
                out.append(1)
                let data = packed[i] ?? Data()
                out.appendLE(UInt32(data.count))
                out.append(data)
            }
        }
        return out
    }

    public static func decode(_ data: Data) throws -> TileGrid {
        var reader = ByteReader(data: data)
        guard try reader.bytes(4) == magic else { throw GlimmerPackageError.corruptLayer("bad magic") }
        let version: UInt32 = try reader.read()
        guard version <= Self.version else { throw GlimmerPackageError.corruptLayer("tile format \(version)") }
        let size: UInt32 = try reader.read()
        guard size == TileGeometry.size else { throw GlimmerPackageError.corruptLayer("tile size \(size)") }
        let count: UInt32 = try reader.read()

        var grid = TileGrid()
        // Read the tile list first, then decompress the texture tiles on all cores.
        var pending: [(coord: TileCoord, data: Data)] = []
        for _ in 0..<count {
            let x: Int32 = try reader.read()
            let y: Int32 = try reader.read()
            let kind: UInt8 = try reader.read()
            let coord = TileCoord(Int(x), Int(y))
            switch kind {
            case 0:
                let r: UInt32 = try reader.read(), g: UInt32 = try reader.read()
                let b: UInt32 = try reader.read(), a: UInt32 = try reader.read()
                grid[coord] = .solid(SIMD4(Float(bitPattern: r), Float(bitPattern: g),
                                           Float(bitPattern: b), Float(bitPattern: a)))
            case 1:
                let length: UInt32 = try reader.read()
                pending.append((coord, try reader.data(Int(length))))
            default:
                throw GlimmerPackageError.corruptLayer("unknown tile kind \(kind)")
            }
        }
        let decoded = Slots<Tile>(count: pending.count)
        nonisolated(unsafe) let work = pending
        DispatchQueue.concurrentPerform(iterations: pending.count) { i in
            let (coord, compressed) = work[i]
            guard let raw = try? (compressed as NSData).decompressed(using: .lzfse) as Data else {
                decoded.fail(GlimmerPackageError.corruptLayer("tile \(coord.x),\(coord.y) does not decompress"))
                return
            }
            guard raw.count == TileGeometry.byteCount else {
                decoded.fail(GlimmerPackageError.corruptLayer("tile \(coord.x),\(coord.y) has \(raw.count) bytes"))
                return
            }
            guard let texture = try? TileTexture.makeTexture() else {
                decoded.fail(GraphicsMemoryError())   // opening fails with the message; nothing is half-loaded
                return
            }
            raw.withUnsafeBytes { bytes in
                texture.replace(region: MTLRegionMake2D(0, 0, TileGeometry.size, TileGeometry.size),
                                mipmapLevel: 0, withBytes: bytes.baseAddress!,
                                bytesPerRow: TileGeometry.bytesPerRow)
            }
            decoded.set(i, .texture(TileTexture(texture)))
        }
        for (i, tile) in try decoded.result().enumerated() {
            if let tile { grid[pending[i].coord] = tile }
        }
        return grid
    }
}

private struct ByteReader {
    let data: Data
    var offset = 0

    mutating func bytes(_ n: Int) throws -> [UInt8] {
        [UInt8](try self.data(n))
    }

    mutating func data(_ n: Int) throws -> Data {
        guard n >= 0, offset + n <= data.count else {
            throw GlimmerPackageError.corruptLayer("truncated")
        }
        let start = data.startIndex + offset
        offset += n
        return data.subdata(in: start..<(start + n))
    }

    mutating func read<T: FixedWidthInteger>() throws -> T {
        let bytes = try data(MemoryLayout<T>.size)
        return bytes.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(as: T.self)) }
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
