#if GLIMMER_PSD   // Config/Features.xcconfig switches this
import CoreGraphics
import Foundation
import GlimmerCore

/// Measures how far Glimmer's picture of an imported Photoshop file is from the flattened
/// picture the file itself carries. A file saved for compatibility holds that picture, so an
/// import can be checked against what the program that wrote it saw.
public enum PSDAppearance {
    /// The mean difference per channel (0…255) and the share of pixels that differ by more
    /// than 8 in some channel, both over sRGB with the pictures laid on white. Nil when the
    /// file's own picture can't be read or the sizes differ.
    /// Documents larger than this are not compared: drawing the whole picture twice to measure it
    /// would cost more memory than the import itself.
    public static let largestCompared = 64_000_000

    public static func difference(of state: DocumentState, from file: Data, context: MetalContext) -> (mean: Double, shareVisible: Double)? {
        guard state.width * state.height <= largestCompared, PSDFile.hasFlattenedPicture(file) != false else { return nil }
        guard let theirs = flattenedPicture(in: file) ?? (try? ImageImporter.image(from: file)), theirs.width == state.width, theirs.height == state.height,
              let ours = try? ImageExporter.flattenedSRGB(state, context: context),
              let a = onWhite(ours), let b = onWhite(theirs), a.count == b.count, !a.isEmpty else { return nil }
        return difference(a, b)
    }

    /// The share of a text layer's area that may differ visibly from the file's own pixels of it before those
    /// pixels are kept beside it (`settleFilePixels`). Set from the tests (PSDTextSettleTests): Glimmer's own rendering put
    /// in a file compares at 0 %, and the same text 2 px off differs visibly over 21.7 % of the area.
    public static let textThreshold = 0.03

    /// Each layer that came in as editable text (2026-11-26) or as a smart object (2026-11-27), drawn alone by Glimmer
    /// and compared with the file's own pixels of it (`measured` hears each share).
    /// - Text: when its font is missing, or more than `threshold` of its area differs visibly, the file's pixels are
    ///   kept as a hidden layer right under it, named `asInFile(name)`, and the report says so. Documents over
    ///   `largestCompared` keep the file's pixels for every text layer without comparing.
    /// - A smart object (the coordinator's decision, 2026-11-27): over the same threshold the file's pixels are the
    ///   layer that shows, so the document opens looking as the file did, and Glimmer's smart object lies hidden under
    ///   them, named `smartObjectAside(name)`, to be switched on. One note says how many. Within it, or in a document
    ///   too large to compare, the smart object shows.
    public static func settleFilePixels(_ state: inout DocumentState, report: inout PSDImportReport, filePixels: [UUID: PSDImport.FilePixels],
                                  context: MetalContext, threshold: Double = textThreshold,
                                  smartObjectAside: (String) -> String = { "\($0) (smart object, differs from the file)" },
                                  measured: ((String, Double) -> Void)? = nil, asInFile: (String) -> String) {
        guard !filePixels.isEmpty else { return }
        let measurable = state.width * state.height <= largestCompared
        func visibleShare(_ text: Layer, _ pixels: TileGrid) -> Double? {
            guard measurable else { return nil }
            // The area both cover: the layer's box (the text's, the placed picture's) and the file's pixels of it, inside the canvas.
            var r: PixelRect
            switch text.content {
            case .text(let t): r = t.bounds
            case .smart(let s): r = s.bounds
            default: return nil
            }
            if let p = pixels.contentBounds(cache: TileBoundsCache()) {
                let x0 = min(r.x, p.x), y0 = min(r.y, p.y)
                r = PixelRect(x: x0, y: y0, width: max(r.maxX, p.maxX) - x0, height: max(r.maxY, p.maxY) - y0)
            }
            let region = r.intersection(state.bounds)
            guard !region.isEmpty else { return nil }
            var alone = text
            alone.isVisible = true; alone.opacity = 1; alone.blendMode = .normal; alone.mask = nil; alone.effects = LayerEffects(); alone.isClipped = false
            let file = Layer(name: "file", content: .raster(pixels))
            func picture(_ layer: Layer) -> [UInt8]? {
                let one = DocumentState(width: state.width, height: state.height, layers: [layer])
                return (try? ImageExporter.flattenedSRGB(one, context: context)).flatMap(onWhite)
            }
            guard let a = picture(alone), let b = picture(file), a.count == b.count else { return nil }
            var ca: [UInt8] = [], cb: [UInt8] = []
            ca.reserveCapacity(region.width * region.height * 4); cb.reserveCapacity(region.width * region.height * 4)
            for y in region.y..<region.maxY {
                let start = (y * state.width + region.x) * 4, end = start + region.width * 4
                ca.append(contentsOf: a[start..<end]); cb.append(contentsOf: b[start..<end])
            }
            return difference(ca, cb).shareVisible
        }
        var shownAsInFile = 0
        func settle(_ layers: inout [Layer]) {
            var i = 0
            while i < layers.count {
                if case .group(var g) = layers[i].content {
                    settle(&g.children)
                    layers[i].content = .group(g)
                } else if let file = filePixels[layers[i].id] {
                    let share = file.missingFont == nil ? visibleShare(layers[i], file.grid) : nil
                    if let share { measured?(layers[i].name, share) }
                    if case .smart = layers[i].content {
                        // Over the threshold the file's pixels show, and the smart object lies hidden under them.
                        if let share, share > threshold {
                            var shown = Layer(name: layers[i].name, isVisible: layers[i].isVisible, opacity: layers[i].opacity, blendMode: layers[i].blendMode,
                                              isClipped: layers[i].isClipped, content: .raster(file.grid))
                            shown.mask = layers[i].mask
                            shown.vectorMask = layers[i].vectorMask
                            shown.effects = layers[i].effects
                            layers[i].name = smartObjectAside(layers[i].name)
                            layers[i].isVisible = false
                            layers.insert(shown, at: i + 1)   // above it: the list runs bottom to top
                            i += 1
                            shownAsInFile += 1
                        }
                    } else if file.missingFont != nil || share.map({ $0 > threshold }) ?? !measurable {
                        var kept = Layer(name: asInFile(layers[i].name), isVisible: false, opacity: layers[i].opacity, blendMode: layers[i].blendMode,
                                         isClipped: layers[i].isClipped, content: .raster(file.grid))
                        kept.mask = layers[i].mask
                        layers.insert(kept, at: i)   // under it: the list runs bottom to top
                        i += 1
                        let detail = share.map { String(format: "%.1f %%", $0 * 100) } ?? ""
                        report.notes.append(.init(.textKeptAsInFile, layer: layers[i].name, detail: detail))
                    }
                }
                i += 1
            }
        }
        var layers = state.layers   // settle reads `state` while it changes the list
        settle(&layers)
        if shownAsInFile > 0 { report.notes.append(.init(.smartObjectsShownAsInFile, detail: "\(shownAsInFile)")) }
        state.layers = layers
        state.importReport = report
    }

    /// The flattened picture as the file stores it: its colour planes, in the file's profile,
    /// taken as they are. A file with a transparent background stores this picture already laid
    /// on white, with the transparency in a further channel; a general image reader applies
    /// that channel once more and gets a paler picture (seen with files from Photoshop,
    /// 2026-11-16), so the planes are read directly and the extra channel is left alone.
    static func flattenedPicture(in file: Data) -> CGImage? {
        guard let psd = try? PSDFile(file), psd.header.mode == .rgb, psd.composite.count >= 3, psd.header.depth == 8 || psd.header.depth == 16 else { return nil }
        let width = psd.header.width, height = psd.header.height, bytes = psd.header.depth / 8
        let count = width * height * bytes
        guard psd.composite.prefix(3).allSatisfy({ $0.count == count }) else { return nil }
        var interleaved = Data(count: width * height * 3 * bytes)
        interleaved.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            let o = out.bindMemory(to: UInt8.self)
            for (c, plane) in psd.composite.prefix(3).enumerated() {
                plane.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                    let p = raw.bindMemory(to: UInt8.self)
                    for i in 0..<(width * height) { for b in 0..<bytes { o[(i * 3 + c) * bytes + b] = p[i * bytes + b] } }
                }
            }
        }
        var space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let icc = psd.iccProfile, let profile = CGColorSpace(iccData: icc as CFData), profile.model == .rgb { space = profile }
        var info = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
        if bytes == 2 { info.insert(.byteOrder16Big) }
        guard let provider = CGDataProvider(data: interleaved as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: bytes * 8, bitsPerPixel: 3 * bytes * 8, bytesPerRow: width * 3 * bytes, space: space,
                       bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// The same measure for two pictures already as 8-bit sRGB over white, of the same size.
    static func difference(_ a: [UInt8], _ b: [UInt8]) -> (mean: Double, shareVisible: Double) {
        var total = 0, visible = 0
        let pixels = min(a.count, b.count) / 4
        guard pixels > 0 else { return (0, 0) }
        for i in 0..<pixels {
            var worst = 0
            for c in 0..<3 {
                let d = abs(Int(a[i * 4 + c]) - Int(b[i * 4 + c]))
                total += d
                worst = max(worst, d)
            }
            if worst > 8 { visible += 1 }
        }
        return (Double(total) / Double(pixels * 3), Double(visible) / Double(pixels))
    }

    /// The picture as 8-bit sRGB over white, so that transparency compares as what is seen.
    static func onWhite(_ image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }
}
#endif
