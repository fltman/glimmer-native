import Compression
import Foundation
import GlimmerCore

/// Writes Photoshop files for the tests, from the same specification as the reader but as
/// separate code: valid ones to read back, and the pieces hostile ones are made of.
public struct PSDTestWriter {
    public init() {}
    public struct Layer {
        public init(name: String = "Layer", rect: PSDFile.Rect = PSDFile.Rect(top: 0, left: 0, bottom: 2, right: 2), blendKey: String = "norm",
                    opacity: UInt8 = 255, clipped: Bool = false, visible: Bool = true, group: UInt32? = nil,
                    planes: [(id: Int, samples: [UInt16])] = [], compression: UInt16 = 0) {
            self.name = name; self.rect = rect; self.blendKey = blendKey; self.opacity = opacity; self.clipped = clipped
            self.visible = visible; self.group = group; self.planes = planes; self.compression = compression
        }
        public var name = "Layer"
        public var rect = PSDFile.Rect(top: 0, left: 0, bottom: 2, right: 2)
        public var blendKey = "norm"
        public var opacity: UInt8 = 255
        public var clipped = false
        public var visible = true
        public var group: UInt32? = nil                 // 1 open, 2 closed, 3 end
        public var planes: [(id: Int, samples: [UInt16])] = []
        public var mask: (rect: PSDFile.Rect, color: UInt8, pixels: [UInt8])? = nil
        public var compression: UInt16 = 0
        public var extraBlocks: [(key: String, body: Data)] = []
    }

    public var large = false
    public var depth = 8
    public var mode: UInt16 = 3
    public var width = 2, height = 2
    public var channels = 3
    public var layers: [Layer] = []
    public var composite: [[UInt16]] = []
    public var compositeCompression: UInt16 = 0
    public var iccProfile: Data?
    /// The global light angle in degrees (image resource 1037), when set.
    public var globalAngle: Int32?
    /// Blocks after the layers and the global mask, such as the linked-layer blocks that carry smart objects' files.
    public var globalBlocks: [(key: String, body: Data)] = []

    public static func be16(_ v: UInt16) -> Data { Data([UInt8(v >> 8), UInt8(v & 0xFF)]) }
    public static func be32(_ v: UInt32) -> Data { be16(UInt16(v >> 16)) + be16(UInt16(v & 0xFFFF)) }
    public func length(_ n: Int) -> Data { large ? Self.be32(UInt32(n >> 32)) + Self.be32(UInt32(n & 0xFFFF_FFFF)) : Self.be32(UInt32(n)) }

    public func samples(_ values: [UInt16], bytes: Int) -> Data {
        var d = Data()
        for v in values { if bytes == 2 { d += Self.be16(v) } else { d.append(UInt8(truncatingIfNeeded: v)) } }
        return d
    }

    public static func packBits(_ row: Data) -> Data {
        // Literal runs only, at most 128 bytes each: valid PackBits, if not the smallest.
        var out = Data(), i = row.startIndex
        while i < row.endIndex {
            let n = min(128, row.endIndex - i)
            out.append(UInt8(n - 1)); out += row[i..<(i + n)]; i += n
        }
        return out
    }

    public static func zlib(_ data: Data) -> Data {
        var out = Data(count: data.count + 64)
        let n = out.withUnsafeMutableBytes { d in data.withUnsafeBytes { s in
            compression_encode_buffer(d.bindMemory(to: UInt8.self).baseAddress!, d.count, s.bindMemory(to: UInt8.self).baseAddress!, s.count, nil, COMPRESSION_ZLIB) } }
        return Data([0x78, 0x9C]) + out.prefix(n) + Data([0, 0, 0, 0])   // a zlib header, the stream, a checksum nobody reads
    }

    public func plane(_ values: [UInt16], width: Int, height: Int, bytes: Int, compression: UInt16) -> Data {
        var raw = samples(values, bytes: bytes)
        switch compression {
        case 1:
            let rowBytes = width * bytes
            var counts = Data(), rows = Data()
            for y in 0..<height {
                let packed = Self.packBits(raw.subdata(in: (y * rowBytes)..<((y + 1) * rowBytes)))
                counts += large ? Self.be32(UInt32(packed.count)) : Self.be16(UInt16(packed.count))
                rows += packed
            }
            return Self.be16(1) + counts + rows
        case 2:
            return Self.be16(2) + Self.zlib(raw)
        case 3:
            // Differences from the sample to the left, row by row.
            let rowBytes = width * bytes
            for y in 0..<height {
                for x in stride(from: width - 1, to: 0, by: -1) {
                    let a = y * rowBytes + x * bytes
                    if bytes == 2 {
                        let cur = UInt16(raw[a]) << 8 | UInt16(raw[a + 1]), prev = UInt16(raw[a - 2]) << 8 | UInt16(raw[a - 1])
                        let d = cur &- prev
                        raw[a] = UInt8(d >> 8); raw[a + 1] = UInt8(d & 0xFF)
                    } else {
                        raw[a] = raw[a] &- raw[a - 1]
                    }
                }
            }
            return Self.be16(3) + Self.zlib(raw)
        default:
            return Self.be16(0) + raw
        }
    }

    public func record(_ layer: Layer, planes: [Data], maskPlane: Data?) -> Data {
        var d = Data()
        for v in [layer.rect.top, layer.rect.left, layer.rect.bottom, layer.rect.right] { d += Self.be32(UInt32(bitPattern: Int32(v))) }
        d += Self.be16(UInt16(planes.count + (maskPlane == nil ? 0 : 1)))
        for (i, p) in planes.enumerated() { d += Self.be16(UInt16(bitPattern: Int16(layer.planes[i].id))) + length(p.count) }
        if let maskPlane { d += Self.be16(UInt16(bitPattern: -2)) + length(maskPlane.count) }
        d += Data("8BIM".utf8) + Data(layer.blendKey.utf8)
        d.append(layer.opacity); d.append(layer.clipped ? 1 : 0); d.append(layer.visible ? 0 : 2); d.append(0)
        var extra = Data()
        if let mask = layer.mask {
            var m = Data()
            for v in [mask.rect.top, mask.rect.left, mask.rect.bottom, mask.rect.right] { m += Self.be32(UInt32(bitPattern: Int32(v))) }
            m.append(mask.color); m.append(0); m += Data([0, 0])
            extra += Self.be32(UInt32(m.count)) + m
        } else {
            extra += Self.be32(0)
        }
        extra += Self.be32(0)                                    // blending ranges
        var name = Data([UInt8(min(layer.name.utf8.count, 255))]) + Data(layer.name.utf8.prefix(255))
        while name.count % 4 != 0 { name.append(0) }
        extra += name
        var blocks = layer.extraBlocks
        let utf16 = Array(layer.name.utf16)
        blocks.append(("luni", Self.be32(UInt32(utf16.count)) + utf16.reduce(Data()) { $0 + Self.be16($1) }))
        if let group = layer.group { blocks.append(("lsct", Self.be32(group))) }
        for block in blocks {
            var body = block.body
            if body.count % 2 == 1 { body.append(0) }
            extra += Data("8BIM".utf8) + Data(block.key.utf8) + Self.be32(UInt32(body.count)) + body
        }
        return d + Self.be32(UInt32(extra.count)) + extra
    }

    public func header() -> Data {
        var d = Data("8BPS".utf8) + Self.be16(large ? 2 : 1) + Data(count: 6)
        d += Self.be16(UInt16(channels)) + Self.be32(UInt32(height)) + Self.be32(UInt32(width)) + Self.be16(UInt16(depth)) + Self.be16(mode)
        return d
    }

    public func layerInfo() -> Data {
        let bytes = max(1, depth / 8)
        var records = Data(), pixels = Data()
        for layer in layers {
            let planes = layer.planes.map { plane($0.samples, width: layer.rect.width, height: layer.rect.height, bytes: bytes, compression: layer.compression) }
            let maskPlane = layer.mask.map { plane($0.pixels.map(UInt16.init), width: $0.rect.width, height: $0.rect.height, bytes: 1, compression: layer.compression) }
            records += record(layer, planes: planes, maskPlane: maskPlane)
            for p in planes { pixels += p }
            if let maskPlane { pixels += maskPlane }
        }
        var info = Self.be16(UInt16(layers.count)) + records + pixels
        if info.count % 2 == 1 { info.append(0) }
        return info
    }

    public func data() -> Data {
        var d = header()
        d += Self.be32(0)                                        // colour mode data
        var resources = Data()
        if let angle = globalAngle {
            resources += Data("8BIM".utf8) + Self.be16(1037) + Data([0, 0]) + Self.be32(4) + Self.be32(UInt32(bitPattern: angle))
        }
        if let icc = iccProfile {
            resources += Data("8BIM".utf8) + Self.be16(1039) + Data([0, 0]) + Self.be32(UInt32(icc.count)) + icc
            if icc.count % 2 == 1 { resources.append(0) }
        }
        d += Self.be32(UInt32(resources.count)) + resources
        let info = layerInfo()
        var section = Data()
        if depth == 16 {
            // 16-bit documents: no layer info here; the layers sit in an 'Lr16' block after the global mask.
            section += length(0) + Self.be32(0)
            var block = Data("8BIM".utf8) + Data("Lr16".utf8) + length(info.count) + info
            while block.count % 4 != 0 { block.append(0) }
            section += block
        } else {
            section += length(info.count) + info + Self.be32(0)
        }
        for (key, body) in globalBlocks {
            var block = Data("8BIM".utf8) + Data(key.utf8) + (large && key == "lnk2" ? Self.be64(UInt64(body.count)) : Self.be32(UInt32(body.count))) + body
            while block.count % 4 != 0 { block.append(0) }
            section += block
        }
        d += length(section.count) + section
        d += Self.be16(compositeCompression)
        let bytes = max(1, depth / 8)
        if compositeCompression == 1 {
            var counts = Data(), rows = Data()
            for channel in composite {
                let raw = samples(channel, bytes: bytes), rowBytes = width * bytes
                for y in 0..<height {
                    let packed = Self.packBits(raw.subdata(in: (y * rowBytes)..<((y + 1) * rowBytes)))
                    counts += large ? Self.be32(UInt32(packed.count)) : Self.be16(UInt16(packed.count)); rows += packed
                }
            }
            d += counts + rows
        } else {
            for channel in composite { d += samples(channel, bytes: bytes) }
        }
        return d
    }

    /// A small document with a little of everything: two pixel layers in a group, a mask, a hidden layer.
    public static func sample(depth: Int = 8, large: Bool = false, compression: UInt16 = 0) -> PSDTestWriter {
        var w = PSDTestWriter()
        w.large = large; w.depth = depth; w.width = 4; w.height = 3
        let full = PSDFile.Rect(top: 0, left: 0, bottom: 3, right: 4)
        func ramp(_ start: UInt16) -> [UInt16] { (0..<12).map { start &+ UInt16($0) &* (depth == 16 ? 2570 : 10) } }
        let back = Layer(name: "Background copy", rect: full, planes: [(0, ramp(10)), (1, ramp(20)), (2, ramp(30))], compression: compression)
        let end = Layer(name: "</Layer group>", rect: .init(top: 0, left: 0, bottom: 0, right: 0), group: 3)
        var inner = Layer(name: "Blå himmel", rect: .init(top: 1, left: 1, bottom: 3, right: 3), blendKey: "mul ", opacity: 128,
                          planes: [(-1, [255, 255, 0, 255]), (0, [1, 2, 3, 4]), (1, [5, 6, 7, 8]), (2, [9, 10, 11, 12])], compression: compression)
        inner.mask = (PSDFile.Rect(top: 1, left: 1, bottom: 2, right: 3), 255, [0, 200])
        var hidden = Layer(name: "Hidden", rect: full, visible: false, planes: [(0, ramp(1)), (1, ramp(2)), (2, ramp(3))], compression: compression)
        hidden.clipped = true
        hidden.extraBlocks = [("TySh", Data([1, 2, 3]))]
        let folder = Layer(name: "Group 1", rect: .init(top: 0, left: 0, bottom: 0, right: 0), blendKey: "pass", group: 1)
        w.layers = [back, end, inner, hidden, folder]
        w.composite = [ramp(100), ramp(110), ramp(120)]
        return w
    }

    /// A 64 × 48 document with things that come through as more than pixels (a Levels layer, a
    /// shape) and things an import can't keep (a text layer, a Vibrance layer, a layer in
    /// Lighter Color), inside a group, over a plain background.
    public static func mixed() -> PSDTestWriter {
        var w = PSDTestWriter()
        w.width = 64; w.height = 48
        let full = PSDFile.Rect(top: 0, left: 0, bottom: 48, right: 64)
        func plane(_ value: (Int, Int) -> Int) -> [UInt16] { (0..<(64 * 48)).map { UInt16(value($0 % 64, $0 / 64)) } }
        let back = Layer(name: "Background", rect: full, planes: [(0, plane { x, _ in 60 + x * 3 }), (1, plane { _, y in 60 + y * 4 }), (2, plane { _, _ in 150 })], compression: 1)
        let end = Layer(name: "</Layer group>", rect: PSDFile.Rect(top: 0, left: 0, bottom: 0, right: 0), group: 3)
        let box = PSDFile.Rect(top: 12, left: 16, bottom: 36, right: 48)
        func solid(_ r: Int, _ g: Int, _ b: Int) -> [(id: Int, samples: [UInt16])] {
            let n = box.width * box.height
            return [(-1, Array(repeating: 255, count: n)), (0, Array(repeating: UInt16(r), count: n)), (1, Array(repeating: UInt16(g), count: n)), (2, Array(repeating: UInt16(b), count: n))]
        }
        var title = Layer(name: "Title", rect: box, planes: solid(250, 240, 200), compression: 1)
        title.extraBlocks = [("TySh", typeTool("Summer Sale"))]
        var levels = Layer(name: "Levels 1", rect: PSDFile.Rect(top: 0, left: 0, bottom: 0, right: 0))
        levels.extraBlocks = [("levl", Self.levels([(10, 240, 0, 255, 120)]))]
        var vibrance = Layer(name: "Vibrance 1", rect: PSDFile.Rect(top: 0, left: 0, bottom: 0, right: 0))
        vibrance.extraBlocks = [("vibA", Data([0, 0, 0, 16]))]
        var badge = Layer(name: "Badge", rect: PSDFile.Rect(top: 0, left: 0, bottom: 0, right: 0))
        badge.extraBlocks = [("SoCo", solidColor(red: 220, green: 40, blue: 60)),
                             ("vmsk", vectorMask([(x: 0.7, y: 0.1), (x: 0.95, y: 0.1), (x: 0.95, y: 0.4), (x: 0.7, y: 0.4)]))]
        let glow = Layer(name: "Glow", rect: box, blendKey: "diss", opacity: 200, planes: solid(255, 200, 120), compression: 2)
        let folder = Layer(name: "Heading", rect: PSDFile.Rect(top: 0, left: 0, bottom: 0, right: 0), blendKey: "pass", group: 1)
        w.layers = [back, end, title, levels, vibrance, badge, glow, folder]
        w.composite = [plane { x, _ in 60 + x * 3 }, plane { _, y in 60 + y * 4 }, plane { _, _ in 150 }]
        return w
    }

    /// For trying the import in the app (scripts/test-psd-import.sh): a layer with a drop shadow and a bevel, two type
    /// layers (one in Helvetica, one in a font no Mac has), and a layer of pixels with a vector mask. 120 × 60.
    public static func styled() -> PSDTestWriter {
        var w = PSDTestWriter()
        w.width = 120; w.height = 60
        let n = 120 * 60
        func full(_ v: UInt16) -> [UInt16] { [UInt16](repeating: v, count: n) }
        let canvas = PSDFile.Rect(top: 0, left: 0, bottom: 60, right: 120)
        let back = Layer(name: "Background", rect: canvas, planes: [(0, full(230)), (1, full(230)), (2, full(230))])
        let square = PSDFile.Rect(top: 10, left: 10, bottom: 30, right: 30)
        func sq(_ v: UInt16) -> [UInt16] { [UInt16](repeating: v, count: 400) }
        var styled = Layer(name: "Styled", rect: square, planes: [(0, sq(200)), (1, sq(40)), (2, sq(40)), (-1, sq(255))])
        func unit(_ u: String, _ v: Double) -> Data { Data(u.utf8) + double(v) }
        let rgb = descriptor("RGBC", [("Rd  ", "doub", double(0)), ("Grn ", "doub", double(0)), ("Bl  ", "doub", double(0))])
        let shadow = descriptor("DrSh", [("enab", "bool", Data([1])), ("Md  ", "enum", id("BlnM") + id("Mltp")), ("Clr ", "Objc", rgb),
                                         ("Opct", "UntF", unit("#Prc", 75)), ("uglg", "bool", Data([0])), ("lagl", "UntF", unit("#Ang", 120)),
                                         ("Dstn", "UntF", unit("#Pxl", 4)), ("Ckmt", "UntF", unit("#Prc", 0)), ("blur", "UntF", unit("#Pxl", 4))])
        let bevel = descriptor("ebbl", [("enab", "bool", Data([1]))])
        styled.extraBlocks = [("lfx2", be32(0) + be32(16) + descriptor("null", [("masterFXSwitch", "bool", Data([1])), ("DrSh", "Objc", shadow), ("ebbl", "Objc", bevel)]))]
        func typeLayer(_ name: String, font: String, y: Double) -> Layer {
            var t = Layer(name: name, rect: canvas, planes: [(0, full(0)), (1, full(0)), (2, full(0)), (-1, full(0))])
            let engine = engineData(text: "Sale\r", runs: [(5, 0, 18, (0, 0, 0), "")], fonts: [font])
            t.extraBlocks = [("TySh", typeTool("Sale\r", engine: engine, transform: [1, 0, 0, 1, 50, y]))]
            return t
        }
        var masked = Layer(name: "Masked", rect: canvas, planes: [(0, full(40)), (1, full(120)), (2, full(220))])
        masked.extraBlocks = [("vmsk", vectorMask([(x: 0.7, y: 0.2), (x: 0.95, y: 0.2), (x: 0.95, y: 0.8), (x: 0.7, y: 0.8)]))]
        w.layers = [back, styled, typeLayer("Sale", font: "Helvetica", y: 25), typeLayer("Missing", font: "NoSuchFont-Regular", y: 50), masked]
        w.composite = [full(230), full(230), full(230)]
        return w
    }

    // MARK: Settings blocks (descriptors, paths, adjustments), as the specification lays them out

    public static func be64(_ v: UInt64) -> Data { be32(UInt32(v >> 32)) + be32(UInt32(v & 0xFFFF_FFFF)) }
    public static func double(_ v: Double) -> Data { be64(v.bitPattern) }
    public static func unicode(_ text: String) -> Data {
        let units = Array(text.utf16)
        return be32(UInt32(units.count)) + units.reduce(Data()) { $0 + be16($1) }
    }
    /// "4 bytes (length), followed either by string or (if length is zero) 4-byte ID".
    public static func id(_ key: String) -> Data { key.utf8.count == 4 ? be32(0) + Data(key.utf8) : be32(UInt32(key.utf8.count)) + Data(key.utf8) }
    public static func descriptor(_ classID: String, _ items: [(key: String, type: String, value: Data)]) -> Data {
        var d = unicode("") + id(classID) + be32(UInt32(items.count))
        for item in items { d += id(item.key) + Data(item.type.utf8) + item.value }
        return d
    }

    /// A solid colour fill's block ('SoCo'): version 16 and a descriptor holding the colour.
    public static func solidColor(red: Double, green: Double, blue: Double) -> Data {
        let color = descriptor("RGBC", [("Rd  ", "doub", double(red)), ("Grn ", "doub", double(green)), ("Bl  ", "doub", double(blue))])
        return be32(16) + descriptor("null", [("Clr ", "Objc", color)])
    }

    /// A gradient fill's block ('GdFl'): version 16 and a descriptor laid out as Photoshop writes it. Colours are RGB
    /// 0…255, locations 0…4096, opacities and midpoints in per cent.
    public static func gradientFill(colors: [(location: Int, red: Double, green: Double, blue: Double, midpoint: Int)],
                                    opacities: [(location: Int, opacity: Double, midpoint: Int)] = [],
                                    type: String = "Lnr ", angle: Double = 90, scale: Double? = nil, reverse: Bool? = nil,
                                    align: Bool? = nil, offset: (Double, Double)? = nil, form: String = "CstS") -> Data {
        func unit(_ u: String, _ v: Double) -> Data { Data(u.utf8) + double(v) }
        func long(_ v: Int) -> Data { be32(UInt32(bitPattern: Int32(v))) }
        var stops: [Data] = []
        for c in colors {
            let rgb = descriptor("RGBC", [("Rd  ", "doub", double(c.red)), ("Grn ", "doub", double(c.green)), ("Bl  ", "doub", double(c.blue))])
            let kind = id("Clry") + id("UsrS")
            stops.append(descriptor("Clrt", [("Clr ", "Objc", rgb), ("Type", "enum", kind), ("Lctn", "long", long(c.location)), ("Mdpn", "long", long(c.midpoint))]))
        }
        let given: [(location: Int, opacity: Double, midpoint: Int)] = opacities.isEmpty ? [(0, 100, 50), (4096, 100, 50)] : opacities
        var alphas: [Data] = []
        for a in given {
            alphas.append(descriptor("TrnS", [("Opct", "UntF", unit("#Prc", a.opacity)), ("Lctn", "long", long(a.location)), ("Mdpn", "long", long(a.midpoint))]))
        }
        func list(_ items: [Data]) -> Data {
            var d = be32(UInt32(items.count))
            for item in items { d.append(Data("Objc".utf8)); d.append(item) }
            return d
        }
        let grad = descriptor("Grdn", [("Nm  ", "TEXT", unicode("Test")), ("GrdF", "enum", id("GrdF") + id(form)),
                                       ("Intr", "doub", double(4096)), ("Clrs", "VlLs", list(stops)), ("Trns", "VlLs", list(alphas))])
        var items: [(key: String, type: String, value: Data)] = [("Angl", "UntF", unit("#Ang", angle)), ("Type", "enum", id("GrdT") + id(type))]
        if let reverse { items.append(("Rvrs", "bool", Data([reverse ? 1 : 0]))) }
        if let align { items.append(("Algn", "bool", Data([align ? 1 : 0]))) }
        if let scale { items.append(("Scl ", "UntF", unit("#Prc", scale))) }
        if let offset { items.append(("Ofst", "Objc", descriptor("Pnt ", [("Hrzn", "UntF", unit("#Prc", offset.0)), ("Vrtc", "UntF", unit("#Prc", offset.1))]))) }
        items.append(("Grad", "Objc", grad))
        return be32(16) + descriptor("null", items)
    }

    /// A smart object layer's block ('SoLd'): 'soLD', version 4, descriptor version 16, and a descriptor with the placed
    /// file's id, its transform (four corners, x then y, top-left first) and, when asked, smart filters and a warp.
    public static func placedLayer(placedID: String, corners: [Double], filters: Bool = false, warp: String = "warpNone", key: String = "Trnf") -> Data {
        var list = be32(UInt32(corners.count))
        for v in corners { list.append(Data("doub".utf8)); list.append(double(v)) }
        var items: [(key: String, type: String, value: Data)] = [("Idnt", "TEXT", unicode(placedID)), ("placed", "TEXT", unicode(placedID)), (key, "VlLs", list)]
        items.append(("warp", "Objc", descriptor("warp", [("warpStyle", "enum", id("warpStyle") + id(warp))])))
        if filters { items.append(("filterFX", "Objc", descriptor("filterFXStyle", [("enab", "bool", Data([1]))]))) }
        return Data("soLD".utf8) + be32(4) + be32(16) + descriptor("null", items)
    }

    /// One entry of a linked-layer block ('lnk2'): its length in eight bytes, the kind ('liFD' carries the file,
    /// 'liFE' links to one on disk, 'liFA' is an alias), version 7, the id, and then for 'liFD' the file's bytes, for
    /// the others what the specification puts there: a descriptor naming where the file is (`path`).
    public static func linkedEntry(kind: String, id: String, data: Data = Data(), path: String = "") -> Data {
        var e = Data(kind.utf8) + be32(7) + Data([UInt8(id.utf8.count)]) + Data(id.utf8)
        e += unicode(kind == "liFD" ? "placed.png" : (path as NSString).lastPathComponent)
        e += Data("png ".utf8) + Data("8BIM".utf8)
        if kind == "liFD" {
            e += be64(UInt64(data.count)) + Data([0]) + data
        } else {
            let link = descriptor("ExternalFileLink", [("fullPath", "TEXT", unicode(path)), ("relPath", "TEXT", unicode(path)), ("originalPath", "TEXT", unicode(path))])
            e += be64(0) + Data([0]) + be32(16) + link
        }
        var entry = be64(UInt64(e.count)) + e
        while entry.count % 4 != 0 { entry.append(0) }
        return entry
    }

    /// A vector mask's block ('vmsk'): version 3, flags, then 26-byte path records for one closed
    /// path with corner points, given as shares of the image (x, y from 0 to 1).
    public static func vectorMask(_ corners: [(x: Double, y: Double)], flags: UInt32 = 0) -> Data {
        func fixed(_ share: Double) -> Data { be32(UInt32(bitPattern: Int32((share * 16_777_216).rounded()))) }
        var d = be32(3) + be32(flags)
        d += be16(6) + Data(count: 24)                                   // the fill rule record
        d += be16(0) + be16(UInt16(corners.count)) + Data(count: 22)     // a closed subpath of that many knots
        for c in corners {
            let point = fixed(c.y) + fixed(c.x)                          // vertical first
            d += be16(1) + point + point + point                         // control before, anchor, control after
        }
        return d
    }

    /// A Levels block ('levl'): version 2 and 29 sets of five shorts; the first four are given.
    public static func levels(_ sets: [(inFloor: UInt16, inCeiling: UInt16, outFloor: UInt16, outCeiling: UInt16, gamma: UInt16)]) -> Data {
        var d = be16(2)
        for i in 0..<29 {
            let set = i < sets.count ? sets[i] : (0, 255, 0, 255, 100)
            d += be16(set.0) + be16(set.1) + be16(set.2) + be16(set.3) + be16(set.4)
        }
        return d
    }

    /// A Curves block ('curv'), version 4: each curve is its points as (input, output), 0 to 255.
    public static func curves(_ curves: [[(input: UInt16, output: UInt16)]]) -> Data {
        // The layout files from Photoshop hold: one byte, version 1, a four-byte bit map of the curves present.
        var d = Data([0]) + be16(1) + be32(UInt32((1 << curves.count) - 1))
        for curve in curves {
            d += be16(UInt16(curve.count))
            for point in curve { d += be16(point.output) + be16(point.input) }   // output first
        }
        return d
    }

    /// A string as EngineData writes it: UTF-16 big-endian after a byte-order mark, with ( ) and \ escaped.
    public static func engineString(_ text: String) -> String {
        var bytes: [UInt8] = [0xFE, 0xFF]
        for u in text.utf16 { bytes += [UInt8(u >> 8), UInt8(u & 0xFF)] }
        var out = "("
        for b in bytes {
            if b == 0x28 || b == 0x29 || b == 0x5C { out += "\\" }
            out += String(UnicodeScalar(b))
        }
        return out + ")"
    }

    /// EngineData for these runs (a font index, a size, a colour 0…1 and more keys), as Photoshop lays it out. `box`:
    /// left, top, right, bottom of a text box; nil for point text. The text should end with a return, as Photoshop's does.
    public static func engineData(text: String, runs: [(length: Int, font: Int, size: Double, color: (Double, Double, Double), extra: String)],
                                  fonts: [String], justification: Int = 0, box: [Double]? = nil) -> Data {
        func n(_ v: Double) -> String { String(format: "%.4f", v) }
        let styleRuns = runs.map { r in
            "<< /StyleSheet << /StyleSheetData << /Font \(r.font) /FontSize \(n(r.size)) /FillColor << /Type 1 /Values [ 1.0 \(n(r.color.0)) \(n(r.color.1)) \(n(r.color.2)) ] >> /Tracking 0 /AutoLeading true \(r.extra) >> >> >>"
        }.joined(separator: " ")
        let shape = box.map { b in "<< /ShapeType 1 /Cookie << /Photoshop << /ShapeType 1 /BoxBounds [ \(b.map(n).joined(separator: " ")) ] >> >> >>" }
            ?? "<< /ShapeType 0 /Cookie << /Photoshop << /ShapeType 0 /PointBase [ 0.0 0.0 ] >> >> >>"
        let text = """
        << /EngineDict << /Editor << /Text \(engineString(text)) >> \
        /ParagraphRun << /RunArray [ << /ParagraphSheet << /Properties << /Justification \(justification) >> >> >> ] /RunLengthArray [ \(text.utf16.count) ] >> \
        /StyleRun << /RunArray [ \(styleRuns) ] /RunLengthArray [ \(runs.map { String($0.length) }.joined(separator: " ")) ] >> \
        /Rendered << /Shapes << /Children [ \(shape) ] >> >> >> \
        /ResourceDict << /FontSet [ \(fonts.map { "<< /Name \(engineString($0)) /Script 0 >>" }.joined(separator: " ")) ] \
        /StyleSheetSet [ << /StyleSheetData << /Font 0 /FontSize 12.0 >> >> ] >> >>
        """
        return Data(text.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) })
    }

    /// A type layer's block ('TySh') with EngineData: the transform (xx, xy, yx, yy, tx, ty), the orientation
    /// ("Hrzn" or "Vrtc") and a warp style ("warpNone", "warpArc" …) with its value.
    public static func typeTool(_ words: String, engine: Data, transform: [Double] = [1, 0, 0, 1, 0, 0], orientation: String = "Hrzn",
                                warp: String = "warpNone", warpValue: Double = 0) -> Data {
        var d = be16(1)
        for v in transform { d += double(v) }
        d += be16(50) + be32(16) + descriptor("TxLr", [("Txt ", "TEXT", unicode(words)), ("Ornt", "enum", id("Ornt") + id(orientation)),
                                                       ("EngineData", "tdta", be32(UInt32(engine.count)) + engine)])
        d += be16(1) + be32(16) + descriptor("warp", [("warpStyle", "enum", id("warpStyle") + id(warp)), ("warpValue", "doub", double(warpValue))])
        for v in [0.0, 0, 0, 0] { d += double(v) }
        return d
    }

    /// A type layer's block ('TySh') holding these words.
    public static func typeTool(_ words: String) -> Data {
        var d = be16(1)
        for v in [1.0, 0, 0, 1, 0, 0] { d += double(v) }
        d += be16(50) + be32(16) + descriptor("TxLr", [("Txt ", "TEXT", unicode(words))])
        d += be16(1) + be32(16) + descriptor("warp", [])
        for v in [0.0, 0, 0, 0] { d += double(v) }
        return d
    }
}
