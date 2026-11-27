#if GLIMMER_PSD   // Config/Features.xcconfig
import CoreGraphics
import Foundation
import ImageIO

/// Photoshop's smart objects, read into Glimmer's own (2026-11-27). The placed file comes only from inside the document:
/// the file's linked-layer blocks ('lnk2', 'lnkD', 'lnk3') carry each embedded placed file by a unique id, and the
/// layer's 'SoLd' names its id and the four corners it is placed at. A placed file that is *linked* (it lives on disk
/// beside the document, 'liFE', or is an alias, 'liFA') is never opened, looked up or resolved: its entry is read up to
/// its id and no further, so the path it names is not even decoded, and the layer stays the file's pixels of it.
/// Nothing here touches the file system; the placed file's bytes are decoded by ImageIO, as an opened image is.
/// Untrusted like the rest of the file: every length is checked, the entries and the placed files' sizes are bounded.
enum PSDSmartObject {
    /// The placed files the document carries, by their unique id, and the ids of those it only links to.
    struct PlacedFiles: Sendable, Equatable {
        var embedded: [String: Data] = [:]
        var outside: Set<String> = []
    }

    /// The most entries read from the linked-layer blocks.
    static let maxEntries = 1_000
    /// The kinds of placed file Glimmer opens through ImageIO, as it names them. A placed Photoshop document (PSD or PSB)
    /// is read by Glimmer itself, as its flattened picture only (`placedDocument`).
    static let openable: Set<String> = ["public.png", "public.jpeg", "public.tiff", "public.heic", "public.heif"]

    /// The entries of the linked-layer blocks' bodies.
    static func placedFiles(_ bodies: [Data]) -> PlacedFiles {
        var files = PlacedFiles()
        var count = 0
        for body in bodies {
            var r = PSDBytes(body)
            while r.remaining >= 8, count < maxEntries {
                count += 1
                // Each entry: its length in eight bytes, then the entry, padded to a multiple of four.
                guard let high = try? r.u32(), let low = try? r.u32(), high == 0, Int(low) <= r.remaining,
                      var entry = try? r.slice(Int(low)) else { break }
                let pad = (4 - Int(low) % 4) % 4
                if pad > 0, r.remaining >= pad { _ = try? r.skip(pad) }
                // Versions 1 to 7 in the specification; Photoshop writes 8 as well (smart-object-v8.psd, 2026-11-27).
                // The parts read here are the same in all of them.
                guard let kind = try? entry.ascii(4), let version = try? entry.u32(), (1...16).contains(version),
                      let id = try? pascal(&entry), !id.isEmpty else { continue }
                switch kind {
                case "liFD":
                    if let data = embeddedData(&entry) { files.embedded[id] = data }
                case "liFE", "liFA":
                    // Linked to a file outside the document: what follows says where it is, and is never read.
                    files.outside.insert(id)
                default:
                    continue
                }
            }
        }
        return files
    }

    /// An embedded entry after its id: the original name, type and creator, the data's length, an optional
    /// descriptor of how it was opened, then the data.
    static func embeddedData(_ r: inout PSDBytes) -> Data? {
        guard (try? PSDDescriptor.unicode(&r)) != nil, (try? r.skip(8)) != nil,
              let high = try? r.u32(), let low = try? r.u32(), high == 0, let opened = try? r.u8() else { return nil }
        if opened != 0 {
            var budget = PSDDescriptor.maxItems
            guard (try? r.skip(4)) != nil, (try? PSDDescriptor.read(&r, budget: &budget)) != nil else { return nil }
        }
        guard Int(low) <= r.remaining, let data = try? r.slice(Int(low)).rest, !data.isEmpty else { return nil }
        return data
    }

    static func pascal(_ r: inout PSDBytes) throws -> String {
        let n = Int(try r.u8())
        return try r.ascii(n)
    }

    /// What a smart object layer says of its placed file: its id, the corners it is placed at (top-left, top-right,
    /// bottom-right, bottom-left, in document pixels), and what Glimmer doesn't keep of it.
    struct Placement: Equatable {
        var id: String
        var corners: [SIMD2<Double>]
        var notKept: [String]
    }

    /// The layer's 'SoLd' ('SoLE' for a linked one): 'soLD', version, the descriptor's version, the descriptor.
    static func placement(_ source: PSDFile.Layer) -> Placement? {
        guard let block = source.blocks["SoLd"] ?? source.blocks["SoLE"] else { return nil }
        var r = PSDBytes(block)
        guard (try? r.ascii(4)) == "soLD", (try? r.skip(8)) != nil else { return nil }
        var budget = PSDDescriptor.maxItems
        guard let settings = try? PSDDescriptor.read(&r, budget: &budget), case .string(let id)? = settings["Idnt"], !id.isEmpty else { return nil }
        // The corners: the perspective quad when there is one, otherwise the transform; eight finite numbers each.
        func corners(_ key: String) -> [SIMD2<Double>]? {
            guard case .list(let values)? = settings[key], values.count == 8 else { return nil }
            let n = values.compactMap(\.number)
            guard n.count == 8, n.allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else { return nil }
            return stride(from: 0, to: 8, by: 2).map { SIMD2(n[$0], n[$0 + 1]) }
        }
        guard let quad = corners("nonAffineTransform") ?? corners("Trnf") else { return nil }
        var notKept: [String] = []
        if settings["filterFX"] != nil { notKept.append("smart filters") }
        // The warp: in 'SoLd', or only in the older 'PlLd' beside it, where Photoshop keeps a split warp while 'SoLd'
        // says none (four layers of a sample, 2026-11-27).
        let warps = [settings["warp"], olderWarp(source)].compactMap { $0 }
        if warps.contains(where: { !isFlat($0) }) { notKept.append("warp") }
        return Placement(id: id, corners: quad, notKept: notKept)
    }

    /// The warp in a layer's 'PlLd': 'plcL', version, the id (a Pascal string), page, pages, anti-alias and kind, the
    /// transform's eight numbers, the warp's version and its descriptor's version, then the warp. Nil when absent or
    /// unreadable.
    static func olderWarp(_ source: PSDFile.Layer) -> PSDValue? {
        guard let block = source.blocks["PlLd"] else { return nil }
        var r = PSDBytes(block)
        guard (try? r.ascii(4)) == "plcL", (try? r.skip(4)) != nil, let n = try? r.u8(), (try? r.skip(Int(n))) != nil,
              (try? r.skip(16 + 64 + 8)) != nil else { return nil }
        var budget = PSDDescriptor.maxItems
        return try? PSDDescriptor.read(&r, budget: &budget)
    }

    /// Whether a smart object's warp bends nothing. Photoshop writes a custom warp with an even 4 × 4 mesh over its
    /// bounds for a smart object it never warped (seen in its own files, 2026-11-27); a named style bends nothing at a
    /// value of 0. A mesh of another size is taken as bent.
    static func isFlat(_ warp: PSDValue) -> Bool {
        guard case .enumerated(_, let style)? = warp["warpStyle"] else { return true }
        if style == "warpNone" { return true }
        if style != "warpCustom" {
            // A named style without its value is taken as bent.
            return (warp["warpValue"]?.number ?? 1) == 0 && [warp["warpPerspective"], warp["warpPerspectiveOther"]].allSatisfy { ($0?.number ?? 0) == 0 }
        }
        guard let mesh = warp["customEnvelopeWarp"]?["meshPoints"], case .list(let xs)? = mesh["Hrzn"], case .list(let ys)? = mesh["Vrtc"],
              xs.count == 16, ys.count == 16, let bounds = warp["bounds"],
              let left = bounds["Left"]?.number, let top = bounds["Top "]?.number,
              let right = bounds["Rght"]?.number, let bottom = bounds["Btom"]?.number else { return false }
        for row in 0..<4 {
            for column in 0..<4 {
                guard let x = xs[row * 4 + column].number, let y = ys[row * 4 + column].number else { return false }
                let evenX = left + (right - left) * Double(column) / 3, evenY = top + (bottom - top) * Double(row) / 3
                guard abs(x - evenX) < 0.5, abs(y - evenY) < 0.5 else { return false }
            }
        }
        return true
    }

    /// The placed file as a picture, when it is a kind Glimmer opens and no larger than `maxPixels`. Checked on its
    /// header before anything is decoded, as for any opened image.
    static func picture(_ data: Data, maxPixels: Int) -> CGImage? {
        if data.starts(with: Data("8BPS".utf8)) { return placedDocument(data, maxPixels: maxPixels) }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) as String?,
              openable.contains(type),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int,
              w >= 1, h >= 1, w <= 100_000, h <= 100_000, w * h <= maxPixels else { return nil }
        return try? ImageImporter.image(from: data)
    }

    /// A placed Photoshop document as its flattened picture, with its transparency. Photoshop stores that picture laid
    /// on white with the transparency beside it; ImageIO applies the transparency once more and gets it paler (seen with
    /// placed PSB files from Photoshop, 2026-11-27, 80 % of a layer off), so the colours are taken back off the white
    /// here. RGB or grayscale, 8 or 16 bits; anything else is not opened.
    static func placedDocument(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let flat = try? PSDFile.flattenedOnly(data, limits: PSDFile.Limits(maxCanvasPixels: maxPixels, maxDecodedBytes: maxPixels * 10)) else { return nil }
        let header = flat.header
        guard header.mode == .rgb || header.mode == .grayscale, header.depth == 8 || header.depth == 16 else { return nil }
        let colors = header.mode == .rgb ? 3 : 1, bytes = header.depth / 8, n = header.width * header.height
        guard flat.planes.count >= colors, flat.planes.prefix(colors).allSatisfy({ $0.count == n * bytes }) else { return nil }
        let alpha: Data? = flat.transparent && flat.planes.count > colors && flat.planes[colors].count == n * bytes ? flat.planes[colors] : nil
        // No transparency beside the flattened picture, though a single layer has one: what Photoshop's Convert to Smart
        // Object makes of one layer (C.psb in a sample, 2026-11-27). That layer is the picture.
        if alpha == nil, let single = singleLayer(data, header: header, maxPixels: maxPixels) { return single }
        // Straight RGBA, 16 bits per sample, from the planes.
        func sample(_ plane: Data, _ i: Int) -> Double {
            bytes == 1 ? Double(plane[plane.startIndex + i]) / 255
                       : Double(UInt16(plane[plane.startIndex + 2 * i]) << 8 | UInt16(plane[plane.startIndex + 2 * i + 1])) / 65535
        }
        var out = [UInt16](repeating: 0, count: n * 4)
        for i in 0..<n {
            let a = alpha.map { sample($0, i) } ?? 1
            for c in 0..<3 {
                let stored = sample(flat.planes[colors == 3 ? c : 0], i)
                // Taken off the white it was laid on: stored = colour·a + (1 − a).
                let straight = a > 1e-6 ? min(max((stored - (1 - a)) / a, 0), 1) : 0
                out[i * 4 + c] = UInt16((straight * 65535).rounded())
            }
            out[i * 4 + 3] = UInt16((a * 65535).rounded())
        }
        let wanted: CGColorSpaceModel = colors == 3 ? .rgb : .monochrome
        var space = CGColorSpace(name: CGColorSpace.sRGB)!
        if colors == 3, let icc = flat.iccProfile, let profile = CGColorSpace(iccData: icc as CFData), profile.model == wanted { space = profile }
        let bytesOut = out.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let provider = CGDataProvider(data: bytesOut as CFData) else { return nil }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        return CGImage(width: header.width, height: header.height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: header.width * 8,
                       space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// The picture of a placed document that is one plain layer of pixels (normal, opaque, visible, no mask, nothing
    /// but pixels), on its canvas. Nil for anything else; the layers of a placed document are read for this alone.
    static func singleLayer(_ data: Data, header: PSDFile.Header, maxPixels: Int) -> CGImage? {
        guard let file = try? PSDFile(data, limits: PSDFile.Limits(maxCanvasPixels: maxPixels, maxDecodedBytes: maxPixels * 10)),
              file.layers.count == 1, let layer = file.layers.first, layer.group == .none, layer.opacity == 255, layer.isVisible,
              layer.blendKey == "norm", layer.mask == nil, layer.blocks.isEmpty, layer.rect.width > 0, layer.rect.height > 0 else { return nil }
        let gray = header.mode == .grayscale
        let space = gray ? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)! : CGColorSpace(name: CGColorSpace.sRGB)!
        guard let image = PSDImport.image(layer, gray: gray, space: space),
              let ctx = CGContext(data: nil, width: header.width, height: header.height, bitsPerComponent: 16, bytesPerRow: header.width * 8,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue) else { return nil }
        // Placed where the layer is on its canvas (CoreGraphics counts from the bottom).
        ctx.draw(image, in: CGRect(x: layer.rect.left, y: header.height - layer.rect.bottom, width: layer.rect.width, height: layer.rect.height))
        return ctx.makeImage()
    }

    /// The corners as Glimmer's transform from the picture's pixels; nil for corners that make no picture (all on a line).
    static func transform(_ corners: [SIMD2<Double>], width: Int, height: Int) -> AffineTransform? {
        let t = AffineTransform.quad(sourceSize: SIMD2(Double(width), Double(height)), to: corners)
        let values = [t.a, t.b, t.c, t.d, t.tx, t.ty, t.g, t.h]
        guard values.allSatisfy(\.isFinite), abs(t.a * t.d - t.b * t.c) > 1e-9 else { return nil }
        return t
    }
}
#endif
