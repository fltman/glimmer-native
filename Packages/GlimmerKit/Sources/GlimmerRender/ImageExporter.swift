import CoreGraphics
import Foundation
import GlimmerCore
import ImageIO
import Metal
import UniformTypeIdentifiers

public struct ExportOptions: Equatable, Sendable {
    public enum Format: String, CaseIterable, Sendable, Identifiable {
        case png, jpeg, heic, tiff, webp

        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .png: "PNG"
            case .jpeg: "JPEG"
            case .heic: "HEIC"
            case .tiff: "TIFF"
            case .webp: "WebP"
            }
        }
        public var contentType: UTType {
            switch self {
            case .png: .png
            case .jpeg: .jpeg
            case .heic: .heic
            case .tiff: .tiff
            case .webp: .webP
            }
        }
        public var supportsAlpha: Bool { self != .jpeg }
        /// Bit depths the format can store (WebP is written losslessly, 8-bit).
        public var bitDepths: [BitDepth] {
            switch self {
            case .png: [.eight, .sixteen]
            case .tiff: [.eight, .sixteen, .float32]
            case .jpeg, .heic, .webp: [.eight]
            }
        }
        public var supports16Bit: Bool { bitDepths.contains(.sixteen) }
        public var isLossy: Bool { self == .jpeg || self == .heic }
        /// Shows the quality slider (WebP is lossless at 100 % and lossy below).
        public var hasQuality: Bool { isLossy || self == .webp }
    }

    public enum BitDepth: Int, CaseIterable, Sendable, Identifiable {
        case eight = 8, sixteen = 16
        /// 32-bit float, linear light (HDR values above 1 are kept).
        case float32 = 32

        public var id: Int { rawValue }
        public var title: String {
            switch self {
            case .eight: "8-bit"
            case .sixteen: "16-bit"
            case .float32: "32-bit float (linear)"
            }
        }
    }

    public var format: Format
    public var bitDepth: BitDepth

    /// The depth actually written: the requested one, or the deepest the format supports below it.
    public var effectiveBitDepth: BitDepth {
        format.bitDepths.last { $0.rawValue <= bitDepth.rawValue } ?? .eight
    }
    /// 0...1, lossy formats only.
    public var quality: Double
    public var colorSpace: WorkingColorSpace
    /// Straight sRGB colour used behind transparent pixels for formats without alpha.
    public var matte: SIMD3<Double>
    /// Scale down so the longer side is at most this many pixels (nil = full size).
    public var maxPixelSide: Int?
    /// Lossy formats: lower the quality (and if need be the size) until the file
    /// fits in this many bytes (nil = no limit).
    public var maxBytes: Int?

    /// Settings for the web: JPEG, sRGB, 2048 px, under 500 kB.
    public static let web = ExportOptions(format: .jpeg, quality: 0.85, maxPixelSide: 2048, maxBytes: 500_000)

    public init(format: Format = .png, bitDepth: BitDepth = .eight, quality: Double = 0.92,
                colorSpace: WorkingColorSpace = .sRGB, matte: SIMD3<Double> = SIMD3(1, 1, 1),
                maxPixelSide: Int? = nil, maxBytes: Int? = nil) {
        self.format = format
        self.bitDepth = bitDepth
        self.quality = quality
        self.colorSpace = colorSpace
        self.matte = matte
        self.maxPixelSide = maxPixelSide
        self.maxBytes = maxBytes
    }
}

/// A fixed-size export can't get under its byte limit, even at the lowest quality.
public struct ExportLimitError: Error, LocalizedError, Equatable {
    public var smallest: Int
    public var limit: Int
    public init(smallest: Int, limit: Int) {
        self.smallest = smallest
        self.limit = limit
    }
    public var errorDescription: String? {
        "Even at the lowest quality the image is \(smallest) bytes, over the limit of \(limit)."
    }
}

public enum ImageExporter {
    /// Flattens the document to a CGImage in linear extended sRGB (Float16, premultiplied).
    /// `region`: only that part of the canvas (the image is its size), for work that knows where its pixels can be.
    public static func flatten(_ state: DocumentState, region: PixelRect? = nil, context: MetalContext) throws -> CGImage {
        let compositor = try DocumentCompositor(context: context)
        let (buffer, bytesPerRow, rect) = try compositor.renderPixels(state, region: region)
        let data = Data(bytesNoCopy: buffer.contents(), count: buffer.length, deallocator: .custom { _, _ in
            _ = buffer  // keep the Metal buffer alive as long as the data
        })
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                width: rect.width, height: rect.height,
                bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: bytesPerRow,
                space: ImageImporter.workingColorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.floatComponents.rawValue
                    | CGBitmapInfo.byteOrder16Little.rawValue
                    | CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw RenderError.resourceCreationFailed("flattened image") }
        return image
    }

    /// The document composite as 8-bit straight sRGB (what AI models receive).
    public static func flattenedSRGB(_ state: DocumentState, context: MetalContext) throws -> CGImage {
        try convert(flatten(state, context: context), options: ExportOptions(format: .png))
    }

    /// A small composite as 8-bit straight sRGB, at most `maxSide` on its long side (Finder and QuickLook previews,
    /// the Navigator). It composites the way a zoomed-out canvas does: tiles at full detail, kept only at the reduced
    /// mip level the size needs, so a large document never has a full-size image or a texture per full tile at once.
    /// Autosave did a full `flattenedSRGB` of the document for a 1600 px preview: on 8000×6000 about 1.1 GB of
    /// textures and buffers, and a 48-megapixel colour conversion on the CPU (profile notes 2026-11-26).
    public static func previewSRGB(_ state: DocumentState, maxSide: Int, context: MetalContext) throws -> CGImage {
        try previewSRGB(state, maxSide: maxSide, using: DocumentCompositor(context: context))
    }

    /// The detail level for a preview: the most reduction that still leaves at least `maxSide` pixels, so the last
    /// step down (on the CPU) is less than 2×.
    static func previewLevel(longSide: Int, maxSide: Int) -> Int {
        guard maxSide > 0, longSide > maxSide else { return 0 }
        var level = 0
        while level < 5, longSide >> (level + 1) >= maxSide { level += 1 }
        return level
    }

    static func previewSRGB(_ state: DocumentState, maxSide: Int, using compositor: DocumentCompositor) throws -> CGImage {
        let bounds = state.bounds
        guard !bounds.isEmpty, maxSide > 0 else { throw RenderError.resourceCreationFailed("empty preview") }
        let level = previewLevel(longSide: max(bounds.width, bounds.height), maxSide: maxSide)
        let scale = 1 << level
        let width = (bounds.width + scale - 1) / scale, height = (bounds.height + scale - 1) / scale
        let bytesPerRow = width * TileGeometry.bytesPerPixel
        let context = compositor.context
        guard let buffer = context.device.makeBuffer(length: bytesPerRow * height, options: .storageModeShared) else {
            throw RenderError.resourceCreationFailed("preview buffer")
        }
        memset(buffer.contents(), 0, buffer.length)
        let coords = bounds.tileCoords
        for batch in stride(from: 0, to: coords.count, by: 64) {
            let slice = Array(coords[batch..<min(batch + 64, coords.count)])
            guard let cb = context.commandQueue.makeCommandBuffer() else { continue }
            compositor.update(state, coords: slice, detailLevel: level, commandBuffer: cb)
            if let blit = cb.makeBlitCommandEncoder() {
                for coord in slice {
                    // Level 0 of a reduced texture is the tile at 1/scale (composited at full detail, mipped down). Without
                    // memory for the reduced copy the tile stays full-size, mipped: its level `level` is the same pixels.
                    guard let texture = compositor.texture(at: coord) else { continue }
                    let sourceLevel = texture.width == TileGeometry.size >> level ? 0 : level
                    guard texture.width >> sourceLevel == TileGeometry.size >> level, sourceLevel < texture.mipmapLevelCount else { continue }
                    let part = coord.rect.intersection(bounds)
                    let x0 = part.x / scale, y0 = part.y / scale
                    let x1 = min(width, (part.maxX + scale - 1) / scale), y1 = min(height, (part.maxY + scale - 1) / scale)
                    guard x1 > x0, y1 > y0 else { continue }
                    let src = MTLOrigin(x: x0 - coord.rect.x / scale, y: y0 - coord.rect.y / scale, z: 0)
                    blit.copy(from: texture, sourceSlice: 0, sourceLevel: sourceLevel, sourceOrigin: src,
                              sourceSize: MTLSize(width: x1 - x0, height: y1 - y0, depth: 1),
                              to: buffer, destinationOffset: y0 * bytesPerRow + x0 * TileGeometry.bytesPerPixel,
                              destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * height)
                }
                blit.endEncoding()
            }
            cb.commit()
            cb.waitUntilCompleted()
        }
        let data = Data(bytesNoCopy: buffer.contents(), count: buffer.length, deallocator: .custom { _, _ in _ = buffer })
        guard let provider = CGDataProvider(data: data as CFData),
              let reduced = CGImage(
                width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: bytesPerRow,
                space: ImageImporter.workingColorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.floatComponents.rawValue
                    | CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw RenderError.resourceCreationFailed("preview image") }
        let srgb = try convert(reduced, options: ExportOptions(format: .png))
        // The last step down, under 2×, with Core Graphics.
        let fit = Double(maxSide) / Double(max(width, height))
        guard fit < 1 else { return srgb }
        let w = max(1, Int((Double(width) * fit).rounded())), h = max(1, Int((Double(height) * fit).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw RenderError.resourceCreationFailed("preview context")
        }
        ctx.interpolationQuality = .high
        ctx.draw(srgb, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { throw RenderError.resourceCreationFailed("preview image") }
        return out
    }

    /// One layer on its own (normal blending, full opacity, no mask) over the document bounds.
    public static func layerImageSRGB(_ layer: Layer, in state: DocumentState, context: MetalContext) throws -> CGImage {
        var solo = layer
        solo.isVisible = true
        solo.opacity = 1
        solo.blendMode = layer.isGroup ? .passThrough : .normal
        solo.mask = nil
        solo.isClipped = false
        var single = state
        single.layers = [solo]
        return try flattenedSRGB(single, context: context)
    }

    /// Converts a linear image to the export colour space and bit depth, and
    /// flattens it over the matte when the format has no alpha.
    public static func convert(_ image: CGImage, options: ExportOptions) throws -> CGImage {
        let depth = options.effectiveBitDepth
        let p3 = options.colorSpace == .displayP3
        // Float output stays linear and unclamped; integer output is gamma-encoded.
        let space = depth == .float32
            ? CGColorSpace(name: p3 ? CGColorSpace.extendedLinearDisplayP3 : CGColorSpace.extendedLinearSRGB)!
            : CGColorSpace(name: p3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
        let keepAlpha = options.format.supportsAlpha
        let bpc = depth.rawValue
        let alpha: CGImageAlphaInfo = keepAlpha ? .premultipliedLast : .noneSkipLast
        var info = alpha.rawValue
        switch depth {
        case .eight: break
        case .sixteen: info |= CGBitmapInfo.byteOrder16Little.rawValue
        case .float32: info |= CGBitmapInfo.byteOrder32Little.rawValue | CGBitmapInfo.floatComponents.rawValue
        }

        guard let ctx = CGContext(data: nil, width: image.width, height: image.height,
                                  bitsPerComponent: bpc, bytesPerRow: 0, space: space, bitmapInfo: info) else {
            throw RenderError.resourceCreationFailed("export context")
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if !keepAlpha {
            let m = options.matte
            ctx.setFillColor(CGColor(srgbRed: m.x, green: m.y, blue: m.z, alpha: 1))
            ctx.fill(rect)
        }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: rect)
        guard let converted = ctx.makeImage() else { throw RenderError.resourceCreationFailed("export image") }
        return converted
    }

    /// Encodes `image`, honouring `maxPixelSide` and `maxBytes`. With a byte
    /// limit, the quality is found by bisection; when even a low quality is too
    /// big, the image is scaled down too, so the limit is always met when possible.
    /// With `keepSize`, the size is fixed (a podcast cover must stay 3000 × 3000):
    /// only the quality goes down, and `ExportLimitError` says when that isn't enough.
    public static func encode(_ image: CGImage, options: ExportOptions, keepSize: Bool) throws -> Data {
        guard keepSize, let limit = options.maxBytes, limit > 0 else { return try encode(image, options: options) }
        var opts = options
        opts.maxPixelSide = nil
        guard options.format.hasQuality else {
            let data = try encodeOnce(image, options: opts)
            guard data.count <= limit else { throw ExportLimitError(smallest: data.count, limit: limit) }
            return data
        }
        opts.quality = min(options.quality, 0.98)
        let first = try encodeOnce(image, options: opts)
        if first.count <= limit { return first }
        var lo = 0.05, hi = opts.quality
        var probe = opts
        probe.quality = lo
        var best = try encodeOnce(image, options: probe)
        guard best.count <= limit else { throw ExportLimitError(smallest: best.count, limit: limit) }
        for _ in 0..<7 {
            probe.quality = (lo + hi) / 2
            let data = try encodeOnce(image, options: probe)
            if data.count <= limit { best = data; lo = probe.quality } else { hi = probe.quality }
        }
        return best
    }

    /// The centre square of `image`, resampled in linear light to exactly `side` × `side`
    /// (up or down): cover art for podcasts and albums. `background` fills transparent
    /// areas, since cover art is opaque.
    public static func squareCover(_ image: CGImage, side: Int, background: SIMD3<Double>? = nil) throws -> CGImage {
        let edge = min(image.width, image.height)
        let crop = CGRect(x: (image.width - edge) / 2, y: (image.height - edge) / 2, width: edge, height: edge)
        guard side > 0, let square = image.cropping(to: crop),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 16, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                                  bitmapInfo: CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
                                      | CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw RenderError.resourceCreationFailed("cover context")
        }
        ctx.interpolationQuality = .high
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        if let b = background {
            ctx.setFillColor(CGColor(srgbRed: b.x, green: b.y, blue: b.z, alpha: 1))
            ctx.fill(rect)
        }
        ctx.draw(square, in: rect)
        guard let out = ctx.makeImage() else { throw RenderError.resourceCreationFailed("cover image") }
        return out
    }

    public static func encode(_ image: CGImage, options: ExportOptions) throws -> Data {
        var source = image
        if let side = options.maxPixelSide, side > 0, max(image.width, image.height) > side {
            source = try resized(image, maxSide: side)
        }
        guard let limit = options.maxBytes, limit > 0, options.format.hasQuality else {
            return try encodeOnce(source, options: options)
        }
        var opts = options
        opts.quality = min(options.quality, 0.98)  // WebP at 100 % is lossless, never smaller
        var smallest: Data?
        for _ in 0..<4 {
            let first = try encodeOnce(source, options: opts)
            if first.count <= limit { return first }
            var lo = 0.05, hi = opts.quality, best: Data?
            var probe = opts
            probe.quality = lo
            let floor = try encodeOnce(source, options: probe)
            if floor.count <= limit {
                best = floor
                for _ in 0..<6 {
                    probe.quality = (lo + hi) / 2
                    let data = try encodeOnce(source, options: probe)
                    if data.count <= limit { best = data; lo = probe.quality } else { hi = probe.quality }
                }
            }
            if let best { return best }
            if floor.count < smallest?.count ?? .max { smallest = floor }
            // Too big even at low quality: shrink and try again.
            let k = max(0.3, min(0.9, sqrt(Double(limit) / Double(floor.count)) * 0.95))
            let side = max(16, Int(Double(max(source.width, source.height)) * k))
            source = try resized(source, maxSide: side)
        }
        if let smallest { return smallest }
        return try encodeOnce(source, options: opts)
    }

    /// `image` scaled so its longer side is `maxSide`, resampled in linear light.
    public static func resized(_ image: CGImage, maxSide: Int) throws -> CGImage {
        let k = Double(maxSide) / Double(max(image.width, image.height))
        guard k < 1 else { return image }
        let w = max(1, Int((Double(image.width) * k).rounded())), h = max(1, Int((Double(image.height) * k).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 16, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                                  bitmapInfo: CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
                                      | CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw RenderError.resourceCreationFailed("resize context")
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { throw RenderError.resourceCreationFailed("resized image") }
        return out
    }

    /// In an autorelease pool of its own: ImageIO hands back autoreleased objects, among them the image it converted, and the
    /// threads exports run on (Swift's cooperative pool) don't drain a pool between jobs. Without it an 8K PNG export left
    /// about 490 MB behind until the thread happened to drain (measured 2026-11-30, the 8K pass).
    static func encodeOnce(_ image: CGImage, options: ExportOptions) throws -> Data {
        try autoreleasepool { try encodeOnceInPool(image, options: options) }
    }

    private static func encodeOnceInPool(_ image: CGImage, options: ExportOptions) throws -> Data {
        if options.format == .webp { return try encodeWebP(image, options: options) }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData, options.format.contentType.identifier as CFString, 1, nil) else {
            throw RenderError.resourceCreationFailed("no encoder for \(options.format.title)")
        }
        var props: [CFString: Any] = [:]
        if options.format.isLossy { props[kCGImageDestinationLossyCompressionQuality] = options.quality }
        CGImageDestinationAddImage(dest, try convert(image, options: options), props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw RenderError.resourceCreationFailed("encoding \(options.format.title) failed")
        }
        return data as Data
    }

    /// WebP through `WebPEncoder` (lossless or lossy by quality), with the ICC profile embedded for Display P3.
    static func encodeWebP(_ image: CGImage, options: ExportOptions) throws -> Data {
        var eight = options
        eight.bitDepth = .eight
        let converted = try convert(image, options: eight)
        let w = converted.width, h = converted.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = converted.colorSpace,
                  let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(converted, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { throw RenderError.resourceCreationFailed("WebP pixels") }
        // Straight alpha.
        for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] < 255 && px[i + 3] > 0 {
            let a = Int(px[i + 3])
            for c in 0..<3 { px[i + c] = UInt8(min((Int(px[i + c]) * 255 + a / 2) / a, 255)) }
        }
        let icc = options.colorSpace == .displayP3 ? converted.colorSpace?.copyICCData() as Data? : nil
        // 100 % is lossless (VP8L); anything lower is lossy (VP8).
        if options.quality >= 0.995 {
            return try WebPEncoder.encode(rgba: px, width: w, height: h, iccProfile: icc)
        }
        return try WebPEncoder.encodeLossy(rgba: px, width: w, height: h, quality: options.quality, iccProfile: icc)
    }

    public static func export(_ state: DocumentState, options: ExportOptions, to url: URL,
                              context: MetalContext) throws {
        let flat = try flatten(state, context: context)
        try encode(flat, options: options).write(to: url, options: .atomic)
    }
}
