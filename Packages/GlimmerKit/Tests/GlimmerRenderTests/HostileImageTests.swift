import CoreGraphics
import Foundation
@testable import GlimmerCore
@testable import GlimmerRender
import ImageIO
import PSDTestSupport
import Testing
import UniformTypeIdentifiers
import zlib

/// Image files are untrusted input (the web, sibling apps, agents). These generate broken,
/// lying and oversized files in every format Glimmer opens and check that opening them
/// never crashes, hangs or decodes without bound: each either opens or is refused.
/// The generators are also used to write fixtures for the live API check
/// (`GLIMMER_FIXTURE_DIR=<dir> swift test --filter HostileImageTests`).
enum HostileFiles {
    /// A small valid picture (a colour ramp with noise, so every codec has something to chew on).
    static func picture(width: Int = 96, height: Int = 64) -> CGImage {
        var px = [UInt8](repeating: 255, count: width * height * 4)
        var seed: UInt32 = 7
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let i = (y * width + x) * 4
                px[i] = UInt8(x * 255 / width)
                px[i + 1] = UInt8(y * 255 / height)
                px[i + 2] = UInt8(seed >> 24)
            }
        }
        let provider = CGDataProvider(data: Data(px) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    static func encoded(_ image: CGImage, _ type: UTType) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    static func be32(_ v: UInt32) -> [UInt8] { [UInt8(v >> 24), UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)] }
    static func be16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 255)] }

    /// A minimal flat PSD: header, three empty sections, raw planar RGB.
    static func psd(width: Int, height: Int, withPixels: Bool = true) -> Data {
        var d: [UInt8] = Array("8BPS".utf8) + be16(1) + [0, 0, 0, 0, 0, 0] + be16(3)
        d += be32(UInt32(height)) + be32(UInt32(width)) + be16(8) + be16(3)
        d += be32(0) + be32(0) + be32(0) + be16(0)
        if withPixels { d += [UInt8](repeating: 128, count: width * height * 3) }
        return Data(d)
    }

    static func pngChunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let t = Array(type.utf8)
        let crc = (t + body).withUnsafeBufferPointer { UInt32(crc32(0, $0.baseAddress, UInt32($0.count))) }
        return be32(UInt32(body.count)) + t + body + be32(crc)
    }

    static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// A well-formed PNG whose header claims `width` × `height` (1-bit grey) over one tiny IDAT.
    static func pngClaiming(width: UInt32, height: UInt32) -> Data {
        let ihdr = be32(width) + be32(height) + [1, 0, 0, 0, 0]
        let idat: [UInt8] = [0x78, 0x9C, 0x63, 0x60, 0x00, 0x00, 0x00, 0x02, 0x00, 0x01]  // zlib of two zero bytes
        return Data(pngSignature + pngChunk("IHDR", ihdr) + pngChunk("IDAT", idat) + pngChunk("IEND", []))
    }

    /// A real decompression bomb: a valid 1-bit PNG of `side` × `side` zeros. The file is
    /// around a hundred kilobytes; decoded as RGBA it would be side² × 4 bytes.
    static func pngBomb(side: Int) -> Data {
        let rowBytes = 1 + (side + 7) / 8
        var stream = z_stream()
        deflateInit_(&stream, Z_BEST_COMPRESSION, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        var out = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        let row = [UInt8](repeating: 0, count: rowBytes)
        for y in 0..<side {
            row.withUnsafeBufferPointer { src in
                stream.next_in = UnsafeMutablePointer(mutating: src.baseAddress)
                stream.avail_in = UInt32(rowBytes)
                repeat {
                    buffer.withUnsafeMutableBufferPointer { dst in
                        stream.next_out = dst.baseAddress
                        stream.avail_out = UInt32(dst.count)
                        deflate(&stream, y == side - 1 ? Z_FINISH : Z_NO_FLUSH)
                        out.append(contentsOf: dst.prefix(dst.count - Int(stream.avail_out)))
                    }
                } while stream.avail_out == 0
            }
        }
        deflateEnd(&stream)
        let ihdr = be32(UInt32(side)) + be32(UInt32(side)) + [1, 0, 0, 0, 0]
        return Data(pngSignature + pngChunk("IHDR", ihdr) + pngChunk("IDAT", out) + pngChunk("IEND", []))
    }

    /// A little-endian TIFF header whose only directory claims `width` × `height` with no pixel data.
    static func tiffClaiming(width: UInt32, height: UInt32) -> Data {
        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8)] }
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24)] }
        func entry(_ tag: UInt16, _ type: UInt16, _ value: UInt32) -> [UInt8] { le16(tag) + le16(type) + le32(1) + le32(value) }
        var d: [UInt8] = [0x49, 0x49] + le16(42) + le32(8)
        let entries = [entry(256, 4, width), entry(257, 4, height), entry(258, 3, 8), entry(259, 3, 1), entry(262, 3, 1),
                       entry(273, 4, 1000), entry(277, 3, 1), entry(278, 4, height), entry(279, 4, 16)]
        d += le16(UInt16(entries.count)) + entries.flatMap { $0 } + le32(0)
        return Data(d)
    }

    /// Valid files in every format Glimmer opens.
    static func valid() throws -> [(name: String, data: Data)] {
        let image = picture()
        var files: [(String, Data)] = []
        for (name, type) in [("png", UTType.png), ("jpeg", .jpeg), ("heic", .heic), ("tiff", .tiff)] {
            if let data = encoded(image, type) { files.append((name, data)) }
        }
        var rgba = [UInt8](repeating: 255, count: 96 * 64 * 4)
        for i in stride(from: 0, to: rgba.count, by: 4) { rgba[i] = UInt8(i / 4 % 256) }
        files.append(("webp", try WebPEncoder.encode(rgba: rgba, width: 96, height: 64)))
        files.append(("psd", psd(width: 96, height: 64)))
        return files
    }

    /// Every broken variant of the valid files, plus the liars and the garbage.
    static func hostile() throws -> [(name: String, data: Data)] {
        var out: [(String, Data)] = []
        for (name, data) in try valid() {
            for percent in [1, 10, 50, 90, 99] {
                out.append(("\(name)-truncated-\(percent)", data.prefix(max(1, data.count * percent / 100))))
            }
            // Flipped bytes at fixed places (the same file every run).
            var seed: UInt32 = 99
            for round in 0..<6 {
                var bytes = [UInt8](data)
                for _ in 0..<(round + 1) * 4 {
                    seed = seed &* 1_664_525 &+ 1_013_904_223
                    let at = Int(seed >> 8) % bytes.count
                    bytes[at] ^= UInt8(truncatingIfNeeded: seed >> 3) | 1
                }
                out.append(("\(name)-corrupt-\(round)", Data(bytes)))
            }
            out.append(("\(name)-header-only", data.prefix(16)))
            out.append(("\(name)-then-garbage", data.prefix(64) + Data(repeating: 0xA5, count: 4096)))
        }
        out.append(("empty", Data()))
        out.append(("one-byte", Data([0xFF])))
        out.append(("text", Data("this is not an image\n".utf8)))
        out.append(("zeros", Data(repeating: 0, count: 65_536)))
        out.append(("random", Data((0..<65_536).map { UInt8(truncatingIfNeeded: $0 &* 2_654_435_761 >> 7) })))
        out.append(("png-claims-100000x100000", pngClaiming(width: 100_000, height: 100_000)))
        out.append(("png-claims-max", pngClaiming(width: 0x7FFF_FFFF, height: 0x7FFF_FFFF)))
        out.append(("png-claims-zero", pngClaiming(width: 0, height: 0)))
        out.append(("png-claims-wide", pngClaiming(width: 32_768, height: 30_000)))
        out.append(("psd-claims-300000x300000", psd(width: 300_000, height: 300_000, withPixels: false)))
        out.append(("psd-claims-30000x30000-no-pixels", psd(width: 30_000, height: 30_000, withPixels: false)))
        out.append(("tiff-claims-200000x200000", tiffClaiming(width: 200_000, height: 200_000)))
        out.append(("tiff-claims-20000x20000-no-pixels", tiffClaiming(width: 20_000, height: 20_000)))
        return out
    }
}

@Suite struct HostileImageTests {
    static func megabytes() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return ok == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// Opens `data` the way every path into Glimmer does. Returns what happened.
    static func open(_ data: Data) -> String {
        do {
            let image = try ImageImporter.image(from: data)
            guard image.width >= 1, image.height >= 1, image.width * image.height <= ImageImporter.maxPixels else {
                return "opened with a bad size \(image.width)×\(image.height)"
            }
            _ = try ImageImporter.tiles(from: image)
            return "opened \(image.width)×\(image.height)"
        } catch let e as ImageImportError {
            return "refused: \(e.errorDescription ?? "")"
        } catch {
            return "other error: \(error)"
        }
    }

    @Test func theValidFilesOpen() throws {
        let files = try HostileFiles.valid()
        #expect(Set(files.map(\.name)) == ["png", "jpeg", "heic", "tiff", "webp", "psd"], "every format has a generator")
        for (name, data) in files { #expect(Self.open(data) == "opened 96×64", "\(name)") }
    }

    @Test func brokenFilesAreRefusedOrOpenedButNeverCrashHangOrBalloon() throws {
        let files = try HostileFiles.hostile()
        #expect(files.count > 80)
        var slow: [String] = [], odd: [String] = []
        for (name, data) in files {
            let start = Date()
            let result = Self.open(data)
            let seconds = Date().timeIntervalSince(start)
            if seconds > 5 { slow.append("\(name) \(seconds)") }
            if !(result.hasPrefix("refused: The image") || result.hasPrefix("opened ")) || result.contains("bad size") { odd.append("\(name): \(result)") }
            // A file that is cut short never opens as half a picture.
            if name.contains("truncated") || name.contains("header-only") || name.contains("then-garbage") {
                if !result.hasPrefix("refused") { odd.append("\(name) opened: \(result)") }
            }
        }
        #expect(slow.isEmpty, "\(slow)")
        #expect(odd.isEmpty, "\(odd)")
        // That memory stays bounded: HostileImageMemoryAloneTests, in a process of its own.
    }

    @Test func wholeFilesWithSomethingAppendedStillOpen() throws {
        // Phones append a video after a JPEG (motion photos), and tools append data after a PNG.
        let trailer = Data(repeating: 0x5A, count: 300_000)
        for (name, data) in try HostileFiles.valid() where ["png", "jpeg"].contains(name) {
            #expect(Self.open(data + trailer) == "opened 96×64", "\(name) with a trailer")
        }
        // A progressive, larger JPEG with restart-free scans and an embedded thumbnail-like marker run.
        let big = try #require(HostileFiles.encoded(HostileFiles.picture(width: 1200, height: 800), .jpeg))
        #expect(Self.open(big) == "opened 1200×800")
        #expect(Self.open(big.prefix(big.count - 2)).hasPrefix("refused"), "without its end marker it is cut short")
    }

    @Test func aFileThatClaimsAHugePictureIsRefusedOnItsHeader() throws {
        for (name, data) in try HostileFiles.hostile() where name.contains("claims") {
            let start = Date()
            let result = Self.open(data)
            #expect(result.hasPrefix("refused"), "\(name): \(result)")
            #expect(Date().timeIntervalSince(start) < 1, "\(name) is refused without decoding")
        }
        let message = ImageImportError.tooLarge(100_000, 100_000).errorDescription ?? ""
        #expect(message.contains("100000 × 100000") && message.contains("256 megapixels"))
    }

    @Test func aDecompressionBombIsRefusedWithoutBeingDecoded() {
        // 30 000 × 30 000 pixels in a file of about 100 kB; as RGBA it would take 3.6 GB.
        let bomb = HostileFiles.pngBomb(side: 30_000)
        #expect(bomb.count < 2_000_000, "\(bomb.count) bytes")
        let start = Date()
        let result = Self.open(bomb)
        #expect(result.hasPrefix("refused: The image is too large (30000 × 30000"), "\(result)")
        #expect(Date().timeIntervalSince(start) < 2)
        // That it takes no memory: HostileImageMemoryAloneTests.
    }

    @Test func aLargeButAllowedPictureStillOpens() throws {
        // 12 000 × 8 000 (96 megapixels) is under the limit and must still open.
        let side = (12_000, 8_000)
        #expect(side.0 * side.1 <= ImageImporter.maxPixels)
        let image = try ImageImporter.image(from: HostileFiles.pngClaimingFlat(width: side.0, height: side.1))
        #expect(image.width == 12_000 && image.height == 8_000)
    }

    /// A Photoshop layer's effects block ('lfx2'), damaged: cut short at many lengths, a length inside it running far
    /// past its end, nested too deep, an item count past the budget, a value of the wrong kind, a wrong version. Each
    /// time the file opens at once, the layer is there without effects, and the report says they weren't read.
    @Test func damagedLayerEffectsAreSkippedWithANote() throws {
        typealias W = PSDTestWriter
        func head(_ descriptor: Data, version: UInt32 = 16) -> Data { W.be32(0) + W.be32(version) + descriptor }
        let rgb = W.descriptor("RGBC", [("Rd  ", "doub", W.double(10)), ("Grn ", "doub", W.double(20)), ("Bl  ", "doub", W.double(30))])
        let shadow = W.descriptor("DrSh", [("enab", "bool", Data([1])), ("Clr ", "Objc", rgb), ("Dstn", "UntF", Data("#Pxl".utf8) + W.double(12))])
        let good = head(W.descriptor("null", [("DrSh", "Objc", shadow)]))
        var nested = W.descriptor("deep", [])
        for _ in 0..<30 { nested = W.descriptor("deep", [("in  ", "Objc", nested)]) }
        var cases: [(String, Data)] = [
            ("nested 30 deep", head(nested)),
            ("an item count past the budget", head(W.unicode("") + W.id("null") + W.be32(1_000_000))),
            ("a name a million characters long", head(W.be32(1_000_000) + W.id("null") + W.be32(0))),
            ("a distance that is text", head(W.descriptor("null", [("DrSh", "Objc", W.descriptor("DrSh", [("Dstn", "TEXT", W.unicode("far"))]))]))),
            ("a wrong descriptor version", head(W.descriptor("null", [("DrSh", "Objc", shadow)]), version: 7)),
        ]
        for length in stride(from: 0, to: good.count, by: max(1, good.count / 23)) { cases.append(("cut at \(length)", good.prefix(length))) }
        for (name, block) in cases {
            var w = W()
            var layer = W.Layer(name: "Styled", planes: [(0, [1, 2, 3, 4]), (1, [1, 2, 3, 4]), (2, [1, 2, 3, 4])])
            layer.extraBlocks = [("lfx2", Data(block))]
            w.layers = [layer]
            w.composite = [[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]]
            let start = Date()
            let (state, report) = try PSDImport.document(from: w.data())
            #expect(Date().timeIntervalSince(start) < 2, "\(name)")
            let styled = try #require(state.layers.first { $0.name == "Styled" }, "\(name)")
            #expect(styled.effects == LayerEffects(), "\(name)")
            #expect(report.notes.contains { $0.kind == .effectsNotRead && $0.layer == "Styled" }, "\(name)")
        }
        // And the whole block, as a check that the cases above fail for their damage only.
        var w = W()
        var layer = W.Layer(name: "Styled", planes: [(0, [1, 2, 3, 4]), (1, [1, 2, 3, 4]), (2, [1, 2, 3, 4])])
        layer.extraBlocks = [("lfx2", good)]
        w.layers = [layer]
        w.composite = [[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]]
        #expect(try PSDImport.document(from: w.data()).state.layers.first?.effects.dropShadow?.distance == 12)
    }

    /// A type layer's EngineData, damaged: cut short at many lengths, nested 40 deep, a string never closed, a
    /// length past the block, a number too large for a Double, a font index past the font list, 300,000 values.
    /// Each time the file opens at once and the layer comes in as pixels, with the "was text" note.
    @Test func damagedTextEngineDataLeavesTheLayerAsPixels() throws {
        typealias W = PSDTestWriter
        let runs: [(length: Int, font: Int, size: Double, color: (Double, Double, Double), extra: String)] = [(3, 0, 20, (0, 0, 0), "")]
        let good = W.engineData(text: "Hi\r", runs: runs, fonts: ["Helvetica"])
        func with(_ text: String) -> Data { Data(text.utf8) }
        var cases: [(String, Data)] = [
            ("nested 40 deep", with(String(repeating: "<< /A ", count: 40) + "1" + String(repeating: " >>", count: 40))),
            ("a string never closed", with("<< /EngineDict << /Editor << /Text (no end")),
            ("a number too large", with("<< /EngineDict << /StyleRun << /RunArray [ << /StyleSheet << /StyleSheetData << /FontSize 1e400 >> >> >> ] >> >> >>")),
            ("a font index past the list", W.engineData(text: "Hi\r", runs: [(3, 5, 20, (0, 0, 0), "")], fonts: ["Helvetica"])),
            ("300,000 values", with("<< /A [ " + String(repeating: "1 ", count: 300_000) + "] >>")),
        ]
        for length in stride(from: 0, to: good.count, by: max(1, good.count / 29)) { cases.append(("cut at \(length)", good.prefix(length))) }
        var blocks = cases.map { ($0.0, W.typeTool("Hi\r", engine: $0.1)) }
        // EngineData whose own length runs past the block.
        var long = W.typeTool("Hi\r", engine: good)
        if let at = long.range(of: Data("tdta".utf8)) { long.replaceSubrange(at.upperBound..<(at.upperBound + 4), with: W.be32(UInt32(good.count + 100_000))) }
        blocks.append(("a length past the block", long))
        for (name, block) in blocks {
            var w = W()
            var layer = W.Layer(name: "Title", planes: [(0, [1, 2, 3, 4]), (1, [1, 2, 3, 4]), (2, [1, 2, 3, 4])])
            layer.extraBlocks = [("TySh", block)]
            w.layers = [layer]
            w.composite = [[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]]
            let start = Date()
            let (state, report, pixels) = try PSDImport.documentWithFilePixels(from: w.data())
            #expect(Date().timeIntervalSince(start) < 2, "\(name)")
            let title = try #require(state.layers.first { $0.name == "Title" }, "\(name)")
            if case .raster = title.content {} else { Issue.record("\(name): came in as \(title.content.kindName)") }
            #expect(pixels.isEmpty && report.notes.contains { $0.kind == .wasText && $0.layer == "Title" }, "\(name)")
        }
        // The intact EngineData does come in as text: the cases above fail for their damage only.
        var w = W()
        var layer = W.Layer(name: "Title", planes: [(0, [1, 2, 3, 4]), (1, [1, 2, 3, 4]), (2, [1, 2, 3, 4])])
        layer.extraBlocks = [("TySh", W.typeTool("Hi\r", engine: good))]
        w.layers = [layer]
        w.composite = [[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]]
        #expect(try PSDImport.document(from: w.data()).state.layers.first?.content.kindName == "text")
    }

    /// A pixel layer's vector mask ('vmsk'), damaged: cut short at many lengths, a subpath claiming more knots than
    /// follow, coordinates far outside the picture, a record type that doesn't exist. Each time the file opens at once,
    /// the layer is there, and its mask (if any) stays inside sensible bounds.
    @Test func damagedVectorMasksOnPixelLayers() throws {
        typealias W = PSDTestWriter
        let good = W.vectorMask([(x: 0.25, y: 0.25), (x: 0.75, y: 0.25), (x: 0.75, y: 0.75), (x: 0.25, y: 0.75)])
        func fixed(_ v: Int32) -> Data { W.be32(UInt32(bitPattern: v)) }
        let far: Data = fixed(Int32.max) + fixed(Int32.min)
        // Version 3, flags 0, the fill rule record, then a subpath's length record claiming `knots`.
        func start(knots: UInt16) -> Data {
            var d = Data()
            d.append(W.be32(3)); d.append(W.be32(0)); d.append(W.be16(6)); d.append(Data(count: 24))
            d.append(W.be16(0)); d.append(W.be16(knots)); d.append(Data(count: 22))
            return d
        }
        var outside = start(knots: 2)
        for _ in 0..<2 { outside.append(W.be16(1)); outside.append(far); outside.append(far); outside.append(far) }
        var unknown = Data()
        unknown.append(W.be32(3)); unknown.append(W.be32(0)); unknown.append(W.be16(99)); unknown.append(Data(count: 24))
        var cases: [(String, Data)] = [
            ("more knots than follow", start(knots: 5_000)),
            ("coordinates far outside", outside),
            ("a record type that doesn't exist", unknown),
        ]
        for length in stride(from: 0, to: good.count, by: max(1, good.count / 19)) { cases.append(("cut at \(length)", good.prefix(length))) }
        for (name, block) in cases {
            var w = W()
            w.width = 8; w.height = 8
            let plane = [UInt16](repeating: 200, count: 64)
            var layer = W.Layer(name: "Photo", rect: PSDFile.Rect(top: 0, left: 0, bottom: 8, right: 8), planes: [(0, plane), (1, plane), (2, plane)])
            layer.extraBlocks = [("vmsk", Data(block))]
            w.layers = [layer]
            w.composite = Array(repeating: Array(repeating: 0, count: 64), count: 3)
            let start = Date()
            let (state, _) = try PSDImport.document(from: w.data())
            #expect(Date().timeIntervalSince(start) < 2, "\(name)")
            let photo = try #require(state.layers.first { $0.name == "Photo" }, "\(name)")
            if case .raster = photo.content {} else { Issue.record("\(name): pixels") }
            #expect((photo.mask?.tiles.count ?? 0) <= 64, "\(name): a mask of \(photo.mask?.tiles.count ?? 0) tiles")
        }
    }

    /// A gradient fill ('GdFl'), damaged: cut short at many lengths, more stops than the budget, a location of 10⁹,
    /// stops that are a string instead of a list, an angle that isn't a number, a scale of 0. Each time the file opens
    /// at once, and the layer is a gradient fill or left out with the fill note.
    @Test func damagedGradientFills() throws {
        typealias W = PSDTestWriter
        let violet = (location: 0, red: 41.0, green: 10.0, blue: 89.0, midpoint: 50)
        let orange = (location: 4096, red: 255.0, green: 124.0, blue: 0.0, midpoint: 50)
        let good = W.gradientFill(colors: [violet, orange])
        var many: [(location: Int, red: Double, green: Double, blue: Double, midpoint: Int)] = []
        for i in 0..<101 { many.append((location: i * 40, red: 1, green: 2, blue: 3, midpoint: 50)) }
        var far = orange
        far.location = 1_000_000_000
        let stringStops = W.be32(16) + W.descriptor("null", [("Grad", "Objc", W.descriptor("Grdn", [("Clrs", "TEXT", W.unicode("not a list"))]))])
        let nanAngle = W.be32(16) + W.descriptor("null", [("Angl", "doub", W.double(.nan)), ("Grad", "Objc", W.descriptor("Grdn", []))])
        var cases: [(String, Data)] = [
            ("more stops than the budget", W.gradientFill(colors: many)),
            ("a location of 10⁹", W.gradientFill(colors: [violet, far])),
            ("stops that are a string", stringStops),
            ("an angle that isn't a number", nanAngle),
            ("a scale of 0", W.gradientFill(colors: [violet, orange], scale: 0)),
            ("an angle of 10⁹ degrees", W.gradientFill(colors: [violet, orange], angle: 1e9)),
        ]
        for length in stride(from: 0, to: good.count, by: max(1, good.count / 23)) { cases.append(("cut at \(length)", good.prefix(length))) }
        for (name, block) in cases {
            var w = W()
            w.width = 8; w.height = 8
            var layer = W.Layer(name: "Gradient", rect: PSDFile.Rect(top: 0, left: 0, bottom: 0, right: 0))
            layer.extraBlocks = [("GdFl", Data(block))]
            w.layers = [layer]
            w.composite = Array(repeating: Array(repeating: 0, count: 64), count: 3)
            let start = Date()
            let (state, report) = try PSDImport.document(from: w.data())
            #expect(Date().timeIntervalSince(start) < 2, "\(name)")
            if let kept = state.layers.first {
                guard case .fill(.gradient(let g)) = kept.content else { Issue.record("\(name): \(kept.content.kindName)"); continue }
                #expect([g.start.x, g.start.y, g.end.x, g.end.y].allSatisfy(\.isFinite) && g.stops.allSatisfy { $0.position.isFinite }, "\(name)")
            } else {
                #expect(report.notes.contains { $0.kind == .fillLeftOut }, "\(name): \(report.notes)")
            }
        }
    }

    /// Smart objects, hostile: the linked-layer block cut short at many lengths, an entry claiming more bytes than
    /// follow, a placed PNG claiming 100,000 × 100,000 pixels, a PSD inside a PSD inside a PSD, an id with no placed
    /// file, corners that aren't numbers or lie on a line. Each time the file opens at once, the layer is there, and a
    /// smart object's picture stays within bounds.
    @Test func damagedSmartObjects() throws {
        typealias W = PSDTestWriter
        let id = "a1b2c3d4-0000-4000-8000-000000000001"
        let square: [Double] = [0, 0, 8, 0, 8, 8, 0, 8]
        func file(_ entries: Data?, placed: Data = W.placedLayer(placedID: id, corners: square)) -> Data {
            var w = W()
            w.width = 8; w.height = 8
            let plane = [UInt16](repeating: 200, count: 64)
            var layer = W.Layer(name: "Placed", rect: PSDFile.Rect(top: 0, left: 0, bottom: 8, right: 8), planes: [(0, plane), (1, plane), (2, plane)])
            layer.extraBlocks = [("SoLd", placed)]
            w.layers = [layer]
            if let entries { w.globalBlocks = [("lnk2", entries)] }
            w.composite = Array(repeating: Array(repeating: 0, count: 64), count: 3)
            return w.data()
        }
        let good = W.linkedEntry(kind: "liFD", id: id, data: PSDSmartObjectTests.png())
        // A PNG whose header claims 100,000 × 100,000 pixels, with right checksums and almost no data.
        func chunk(_ type: String, _ body: Data) -> Data {
            let typed = Data(type.utf8) + body
            return W.be32(UInt32(body.count)) + typed + W.be32(Self.crc32(typed))
        }
        let claim = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            + chunk("IHDR", W.be32(100_000) + W.be32(100_000) + Data([8, 6, 0, 0, 0]))
            + chunk("IDAT", Data([0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01])) + chunk("IEND", Data())
        // A PSD placed in a PSD placed in a PSD: only the outer file's blocks are read, the placed one as its picture.
        var inner = W.sample()
        inner.globalBlocks = [("lnk2", W.linkedEntry(kind: "liFD", id: id, data: W.sample().data()))]
        let nested = file(W.linkedEntry(kind: "liFD", id: id, data: file(W.linkedEntry(kind: "liFD", id: id, data: inner.data()))))
        var cases: [(String, Data)] = [
            ("an entry claiming more than follows", W.be64(1 << 40) + Data("liFD".utf8) + W.be32(7)),
            ("a PNG claiming 100,000 × 100,000", file(W.linkedEntry(kind: "liFD", id: id, data: claim))),
            ("a PSD in a PSD in a PSD", nested),
            ("an id with no placed file", file(W.linkedEntry(kind: "liFD", id: "another", data: PSDSmartObjectTests.png()))),
            ("corners that aren't numbers", file(good, placed: W.placedLayer(placedID: id, corners: [.nan, 0, 8, 0, 8, 8, 0, 8]))),
            ("corners on a line", file(good, placed: W.placedLayer(placedID: id, corners: [0, 0, 4, 0, 8, 0, 2, 0]))),
            ("corners far away", file(good, placed: W.placedLayer(placedID: id, corners: [0, 0, 1e300, 0, 1e300, 1e300, 0, 1e300]))),
            ("a warp mesh claiming 10⁹ numbers", file(good, placed: Self.placed(id: id, mesh: W.be32(1_000_000_000)))),
            ("a warp mesh cut short", file(good, placed: Self.placed(id: id, mesh: W.be32(4) + W.double(1)))),
            ("a warp mesh as Photoshop writes it", file(good, placed: Self.placed(id: id, mesh: W.be32(2) + W.double(1) + W.double(2)))),
        ]
        cases[0].1 = file(cases[0].1)
        for length in stride(from: 0, to: good.count, by: max(1, good.count / 23)) { cases.append(("lnk2 cut at \(length)", file(good.prefix(length)))) }
        let soLd = W.placedLayer(placedID: id, corners: square)
        for length in stride(from: 0, to: soLd.count, by: max(1, soLd.count / 17)) { cases.append(("SoLd cut at \(length)", file(good, placed: soLd.prefix(length)))) }
        // The older 'PlLd' beside it, cut short: its warp is read within bounds or not at all.
        let plLd = PSDSmartObjectTests.olderPlaced(bent: true)
        for length in stride(from: 0, to: plLd.count, by: max(1, plLd.count / 17)) {
            var w = W()
            w.width = 8; w.height = 8
            let plane = [UInt16](repeating: 200, count: 64)
            var layer = W.Layer(name: "Placed", rect: PSDFile.Rect(top: 0, left: 0, bottom: 8, right: 8), planes: [(0, plane), (1, plane), (2, plane)])
            layer.extraBlocks = [("SoLd", soLd), ("PlLd", Data(plLd.prefix(length)))]
            w.layers = [layer]
            w.globalBlocks = [("lnk2", good)]
            w.composite = Array(repeating: Array(repeating: 0, count: 64), count: 3)
            cases.append(("PlLd cut at \(length)", w.data()))
        }
        for (name, data) in cases {
            let start = Date()
            let (state, _) = try PSDImport.document(from: data)
            #expect(Date().timeIntervalSince(start) < 2, "\(name)")
            let layer = try #require(state.layers.first { $0.name == "Placed" }, "\(name)")
            if case .smart(let s) = layer.content {
                #expect(s.width * s.height <= 1_000_000 && [s.transform.a, s.transform.d, s.transform.tx].allSatisfy(\.isFinite), "\(name)")
            } else {
                #expect(layer.content.kindName == "raster", "\(name): \(layer.content.kindName)")
            }
        }
    }

    /// A smart object linked to a file outside the document is never opened, looked up or resolved, whatever its
    /// entry says: a path to ~/.ssh/id_rsa, one climbing out with ../../, and one to a named pipe made here, which
    /// would show it being opened for reading. And the Photoshop reader has no way to reach the file system at all.
    @Test func aLinkedPlacedFileIsNeverTouched() throws {
        typealias W = PSDTestWriter
        let folder = FileManager.default.temporaryDirectory.appending(path: "glimmer-linked-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pipe = folder.appending(path: "placed.png").path
        #expect(mkfifo(pipe, 0o600) == 0)
        let paths = ["~/.ssh/id_rsa", "\(NSHomeDirectory())/.ssh/id_rsa", "../../../../../../../etc/passwd", "../../placed.png", pipe]
        // A writer that opens the pipe without waiting succeeds only while something has it open for reading.
        let openedForReading = Locked(false), stop = Locked(false)
        let watcher = Thread {
            while !stop.value {
                let fd = Darwin.open(pipe, O_WRONLY | O_NONBLOCK)
                if fd >= 0 { openedForReading.value = true; Darwin.close(fd) }
                usleep(200)
            }
        }
        watcher.start()
        for (i, path) in paths.enumerated() {
            for kind in ["liFE", "liFA"] {
                let id = "linked-\(i)-\(kind)"
                var w = W()
                w.width = 8; w.height = 8
                let plane = [UInt16](repeating: 90, count: 64)
                var layer = W.Layer(name: "Linked", rect: PSDFile.Rect(top: 0, left: 0, bottom: 8, right: 8), planes: [(0, plane), (1, plane), (2, plane)])
                layer.extraBlocks = [("SoLd", W.placedLayer(placedID: id, corners: [0, 0, 8, 0, 8, 8, 0, 8]))]
                w.layers = [layer]
                w.globalBlocks = [("lnk2", W.linkedEntry(kind: kind, id: id, path: path))]
                w.composite = Array(repeating: Array(repeating: 0, count: 64), count: 3)
                let (state, report) = try PSDImport.document(from: w.data())
                #expect(state.layers.first?.content.kindName == "raster", "\(path)")
                #expect(report.notes.map(\.kind) == [.smartObjectLinked], "\(path): \(report.notes)")
            }
        }
        usleep(5_000)
        stop.value = true
        while watcher.isExecuting { usleep(1_000) }
        #expect(!openedForReading.value, "the named pipe was opened for reading")
        // No call in the Photoshop reader that could open, look up or resolve a file.
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/GlimmerCore/PSD").standardized
        let names = try FileManager.default.contentsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") }
        #expect(names.contains("PSDSmartObject.swift"))
        let never = try Regex(#"FileManager|FileHandle|Data\(contentsOf|String\(contentsOf|fopen|\bopen\(|fileURLWithPath|CreateWithURL|\bURL\(|resolvingAlias|bookmarkData|expandingTildeInPath|NSHomeDirectory|realpath"#)
        for name in names {
            let text = try String(contentsOf: sources.appending(path: name), encoding: .utf8)
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                #expect(line.firstMatch(of: never) == nil, "\(name): \(line)")
            }
        }
    }

    /// A smart object's 'SoLd' with a warp whose mesh is an object array ('ObAr') of unit floats ('UnFl'), as
    /// Photoshop writes it; `mesh` is the unit floats' count and numbers.
    static func placed(id: String, mesh: Data) -> Data {
        typealias W = PSDTestWriter
        var corners = W.be32(8)
        for v in [0.0, 0, 8, 0, 8, 8, 0, 8] { corners.append(Data("doub".utf8)); corners.append(W.double(v)) }
        let array = W.be32(1) + W.unicode("") + W.id("rationalPoint") + W.be32(1) + W.id("Hrzn") + Data("UnFl".utf8) + Data("#Pxl".utf8) + mesh
        let warp = W.descriptor("warp", [("warpStyle", "enum", W.id("warpStyle") + W.id("warpCustom")), ("customEnvelopeWarp", "Objc",
                                W.descriptor("customEnvelopeWarp", [("meshPoints", "ObAr", array)]))])
        return Data("soLD".utf8) + W.be32(4) + W.be32(16) + W.descriptor("null", [("Idnt", "TEXT", W.unicode(id)), ("Trnf", "VlLs", corners), ("warp", "Objc", warp)])
    }

    /// A value shared with a thread, behind a lock.
    final class Locked<T>: @unchecked Sendable {
        private var stored: T
        private let lock = NSLock()
        init(_ value: T) { stored = value }
        var value: T {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); stored = newValue; lock.unlock() }
        }
    }

    /// PNG's checksum (CRC-32, ISO 3309).
    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in data {
            c ^= UInt32(byte)
            for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        }
        return c ^ 0xFFFF_FFFF
    }

    /// Writes the fixtures for the live API check when asked to.
    @Test func writesFixturesWhenAsked() throws {
        guard let dir = ProcessInfo.processInfo.environment["GLIMMER_FIXTURE_DIR"], !dir.isEmpty else { return }
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (name, data) in try HostileFiles.hostile() + [("png-bomb-30000", HostileFiles.pngBomb(side: 30_000))] {
            try data.write(to: url.appendingPathComponent(name + ".bin"))
        }
        for (name, data) in try HostileFiles.valid() { try data.write(to: url.appendingPathComponent("valid-" + name + ".bin")) }
    }
}

extension HostileFiles {
    /// A valid, fully encoded 1-bit PNG of zeros (like the bomb, at an allowed size).
    static func pngClaimingFlat(width: Int, height: Int) -> Data {
        let rowBytes = 1 + (width + 7) / 8
        var raw = [UInt8](repeating: 0, count: rowBytes * height)
        var bound = compressBound(UInt(raw.count))
        var out = [UInt8](repeating: 0, count: Int(bound))
        compress2(&out, &bound, &raw, UInt(raw.count), Z_BEST_SPEED)
        let ihdr = be32(UInt32(width)) + be32(UInt32(height)) + [1, 0, 0, 0, 0]
        return Data(pngSignature + pngChunk("IHDR", ihdr) + pngChunk("IDAT", Array(out.prefix(Int(bound)))) + pngChunk("IEND", []))
    }
}

/// The hostile files' memory checks, in a test process of their own (scripts/commit-checked.sh runs the suites named
/// …AloneTests by themselves, after the others): they measure the whole process's footprint, so suites running beside
/// them, such as a 96-megapixel picture opened or a styled document composited, counted too and failed them for
/// nothing (2026-11-26).
@Suite(.serialized) struct HostileImageMemoryAloneTests {
    @Test func brokenFilesNeverBalloon() throws {
        let files = try HostileFiles.hostile()
        let before = HostileImageTests.megabytes()
        for (_, data) in files { _ = HostileImageTests.open(data) }
        #expect(HostileImageTests.megabytes() - before < 600, "memory stays bounded over \(files.count) hostile files")
    }

    @Test func aDecompressionBombTakesNoMemory() {
        let bomb = HostileFiles.pngBomb(side: 30_000)
        let before = HostileImageTests.megabytes()
        _ = HostileImageTests.open(bomb)
        #expect(HostileImageTests.megabytes() - before < 200)
    }
}
