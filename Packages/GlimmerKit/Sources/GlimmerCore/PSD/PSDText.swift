#if GLIMMER_PSD   // Config/Features.xcconfig
import CoreGraphics
import CoreText
import Foundation

/// A Photoshop type layer ('TySh') as Glimmer's own editable text (2026-11-26): the words, the font, size, colour,
/// tracking, leading and alignment of each style run, point or box text, and the layer's rotation or skew. Read from
/// the block's text descriptor and its EngineData (`PSDEngineData`). What Glimmer's text has no counterpart for is said
/// in the report. Nil when the block can't be read: the layer then comes in as pixels, as before.
enum PSDText {
    struct Result {
        var layer: TextLayer
        /// The font the file asks for when this Mac doesn't have it (the name is kept on the layer).
        var missingFont: String?
    }

    static func read(_ source: PSDFile.Layer, report: inout PSDImportReport) -> Result? {
        guard let block = source.blocks["TySh"] else { return nil }
        var r = PSDBytes(block)
        guard let version = try? r.u16(), version == 1 else { return nil }
        var m: [Double] = []
        for _ in 0..<6 {
            guard let v = try? PSDDescriptor.double(&r), v.isFinite, abs(v) < 1_000_000 else { return nil }
            m.append(v)
        }
        guard let textVersion = try? r.u16(), textVersion == 50, let descriptorVersion = try? r.u32(), descriptorVersion == 16 else { return nil }
        var budget = PSDDescriptor.maxItems
        guard let text = try? PSDDescriptor.read(&r, budget: &budget), case .string(let words)? = text["Txt "],
              case .raw(let engineBytes)? = text["EngineData"], let engine = PSDEngineData.parse(engineBytes) else { return nil }
        var warp: PSDValue?
        if let v = try? r.u16(), v == 1, let dv = try? r.u32(), dv == 16 {
            var b = PSDDescriptor.maxItems
            warp = try? PSDDescriptor.read(&r, budget: &b)
        }

        // The transform: x' = xx·x + yx·y + tx, y' = xy·x + yy·y + ty. Its scale goes into the size; a rotation or a
        // skew stays as the layer's transform, about the text's anchor.
        let (xx, xy, yx, yy, tx, ty) = (m[0], m[1], m[2], m[3], m[4], m[5])
        let scale = abs(xx * yy - xy * yx).squareRoot()
        guard scale > 1e-6 else { return nil }

        var notKept: [String] = []
        let fonts = (engine.at("ResourceDict", "FontSet")?.array ?? []).map { $0.at("Name")?.string ?? "" }
        let defaults = engine.at("ResourceDict", "StyleSheetSet", 0, "StyleSheetData")
        let runs = engine.at("EngineDict", "StyleRun", "RunArray")?.array ?? []
        let lengths = (engine.at("EngineDict", "StyleRun", "RunLengthArray")?.array ?? []).compactMap(\.number)
        guard !runs.isEmpty else { return nil }

        struct Style: Equatable { var font: String; var size: Double; var color: SRGBColor; var tracking: Double; var leading: Double? }
        func style(_ run: PSDEngineValue) -> Style? {
            let data = run.at("StyleSheet", "StyleSheetData")
            func value(_ key: String) -> PSDEngineValue? { data?[key] ?? defaults?[key] }
            var font = ""
            if let index = value("Font")?.number {
                guard index >= 0, Int(index) < fonts.count else { return nil }   // an index past the font list: damaged
                font = fonts[Int(index)]
            }
            let size = (value("FontSize")?.number ?? 12) * scale
            guard size.isFinite, size > 0, size <= 5000 else { return nil }
            var color = SRGBColor(0, 0, 0)
            if let v = value("FillColor")?.at("Values")?.array?.compactMap(\.number), v.count >= 3 {
                let c = v.suffix(3).map { min(max($0, 0), 1) }
                color = SRGBColor(c[c.startIndex], c[c.startIndex + 1], c[c.startIndex + 2])
            }
            let tracking = min(max(value("Tracking")?.number ?? 0, -1000), 10_000)
            let auto = value("AutoLeading")?.bool ?? true
            let leading = auto ? nil : value("Leading")?.number.map { $0 * scale }
            if value("FauxBold")?.bool == true, !notKept.contains("faux bold") { notKept.append("faux bold") }
            if value("FauxItalic")?.bool == true, !notKept.contains("faux italic") { notKept.append("faux italic") }
            return Style(font: font, size: size, color: color, tracking: tracking, leading: leading)
        }
        var styles: [Style] = []
        for run in runs {
            guard let s = style(run) else { return nil }
            styles.append(s)
        }
        // Photoshop's invisible-characters font stands for the layer's own.
        let base = styles.first { $0.font != "AdobeInvisFont" && !$0.font.isEmpty } ?? styles[0]

        // Photoshop ends its text with a return and breaks lines with returns.
        var string = words
        if string.hasSuffix("\r") { string.removeLast() }
        string = string.replacingOccurrences(of: "\r", with: "\n")

        var t = TextLayer(string: string, fontName: base.font.isEmpty ? "HelveticaNeue" : base.font, size: base.size, color: base.color,
                          tracking: base.tracking, lineHeight: base.leading.map { min(max($0 / base.size, 0.5), 5) } ?? 1.2, origin: .zero)
        let justification = engine.at("EngineDict", "ParagraphRun", "RunArray", 0, "ParagraphSheet", "Properties", "Justification")?.number
            ?? engine.at("ResourceDict", "ParagraphSheetSet", 0, "Properties", "Justification")?.number ?? 0
        switch Int(justification) {
        case 1: t.alignment = .right
        case 2: t.alignment = .center
        case 3, 4, 5, 6: notKept.append("justified alignment")
        default: break
        }

        // Runs that differ from the layer's style, in UTF-16 offsets of the text as Glimmer keeps it.
        var location = 0
        let limit = (string as NSString).length
        var styled: [TextStyleRun] = []
        for (i, s) in styles.enumerated() {
            let length = i < lengths.count ? max(0, Int(min(lengths[i], Double(Int32.max)))) : 0
            defer { location += length }
            guard s != base, s.font != "AdobeInvisFont", location < limit else { continue }
            let run = TextStyleRun(location: location, length: min(length, limit - location),
                                   fontName: s.font != base.font && !s.font.isEmpty ? s.font : nil,
                                   size: s.size != base.size ? s.size : nil, color: s.color != base.color ? s.color : nil)
            if run.fontName != nil || run.size != nil || run.color != nil { styled.append(run) }
        }
        if !styled.isEmpty { t.styles = styled }

        if case .enumerated(_, let o)? = text["Ornt"], o == "Vrtc" { notKept.append("vertical text") }
        if let w = warp, case .enumerated(_, let style)? = w["warpStyle"], style != "warpNone" {
            let styles: [String: TextWarp.Style] = ["warpArc": .arc, "warpArch": .arch, "warpBulge": .bulge, "warpWave": .wave, "warpFlag": .flag, "warpRise": .rise]
            if let s = styles[style] {
                func n(_ key: String) -> Double { min(max((w[key]?.number ?? 0) / 100, -1), 1) }
                t.warp = TextWarp(style: s, bend: n("warpValue"), horizontal: n("warpPerspective"), vertical: n("warpPerspectiveOther"))
            } else {
                notKept.append("a warp Glimmer doesn't have")
            }
        }

        // Where it stands: box text from its box, point text from its first baseline at the anchor.
        let shape = engine.at("EngineDict", "Rendered", "Shapes", "Children", 0, "Cookie", "Photoshop")
        if shape?["ShapeType"]?.number == 1, let box = shape?["BoxBounds"]?.array?.compactMap(\.number), box.count == 4,
           box.allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }), box[2] > box[0] {
            t.origin = SIMD2(tx + box[0] * scale, ty + box[1] * scale)
            t.boxWidth = (box[2] - box[0]) * scale
        } else {
            let width = Double(t.layoutSize.width) - 2
            let along: Double = switch t.alignment { case .left: 0; case .center: width / 2; case .right: width }
            t.origin = SIMD2(tx - along, ty - firstBaseline(t))
        }
        let a = xx / scale, b = xy / scale, c = yx / scale, d = yy / scale
        if abs(a - 1) > 1e-6 || abs(b) > 1e-6 || abs(c) > 1e-6 || abs(d - 1) > 1e-6 {
            t.transform = AffineTransform(a: a, b: b, c: c, d: d, tx: tx - (a * tx + c * ty), ty: ty - (b * tx + d * ty))
        }

        if !notKept.isEmpty {
            report.notes.append(.init(.textNotKept, layer: source.name, detail: notKept.joined(separator: ", "), changesLook: true))
        }
        let missing = ([t.fontName] + (t.styles ?? []).compactMap(\.fontName)).first { !installed($0) }
        if let missing {
            report.notes.append(.init(.textFontMissing, layer: source.name, detail: missing, changesLook: true))
        }
        return Result(layer: t, missingFont: missing)
    }

    /// Whether this Mac has the font by that PostScript name (Core Text gives a substitute when it doesn't).
    static func installed(_ name: String) -> Bool {
        (CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 12, nil)) as String) == name
    }

    /// How far below the top of the text box the first line's baseline falls, as Glimmer lays the text out.
    static func firstBaseline(_ t: TextLayer) -> Double {
        let framesetter = CTFramesetterCreateWithAttributedString(t.attributedString())
        let height = 1_000_000.0
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: t.boxWidth ?? Double(t.layoutSize.width), height: height), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), path, nil)
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return t.size * 0.8 }
        var origin = CGPoint.zero
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 1), &origin)
        return height - Double(origin.y)
    }
}
#endif
