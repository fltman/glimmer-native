#if GLIMMER_PSD   // Config/Features.xcconfig
import Foundation

/// A Photoshop layer's effects (the "lfx2" block, or "lmfx" when a kind is used more than once), read into
/// Glimmer's own styles: drop shadow, inner shadow, outer glow, stroke and colour overlay (2026-11-26). Untrusted
/// like the rest of the file: through `PSDDescriptor`, which bounds depth, item counts and every length. A block
/// that can't be read leaves the layer without effects and says so in the report; the import goes on.
enum PSDEffects {
    /// Photoshop's effects Glimmer doesn't have, by their keys, with the names the report gives them.
    static let missing: [(key: String, multi: String, name: String)] = [
        ("ebbl", "", "Bevel & Emboss"), ("ChFX", "", "Satin"), ("IrGl", "innerGlowMulti", "Inner Glow"),
        ("GrFl", "gradientFillMulti", "Gradient Overlay"), ("patternFill", "", "Pattern Overlay"),
    ]

    /// Descriptor blend-mode names (the "BlnM" enumeration), onto Glimmer's modes.
    static let blendModes: [String: BlendMode] = [
        "Nrml": .normal, "Drkn": .darken, "Mltp": .multiply, "CBrn": .colorBurn, "linearBurn": .linearBurn,
        "darkerColor": .darkerColor, "Lghn": .lighten, "Scrn": .screen, "CDdg": .colorDodge, "linearDodge": .linearDodge,
        "lighterColor": .lighterColor, "Ovrl": .overlay, "SftL": .softLight, "HrdL": .hardLight, "vividLight": .vividLight,
        "linearLight": .linearLight, "pinLight": .pinLight, "hardMix": .hardMix, "Dfrn": .difference, "Xclu": .exclusion,
        "blendSubtraction": .subtract, "blendDivide": .divide, "H   ": .hue, "Strt": .saturation, "Clr ": .color, "Lmns": .luminosity,
    ]

    /// The layer's effects, or nil when it has none Glimmer reads. Notes go into `report`.
    static func effects(_ source: PSDFile.Layer, globalAngle: Double?, report: inout PSDImportReport) -> LayerEffects? {
        let keys = Set(source.extraKeys)
        guard let block = source.blocks["lmfx"] ?? source.blocks["lfx2"] else {
            // Effects only in the old block (files from before Photoshop CS), or too large to keep: not read.
            if !keys.isDisjoint(with: ["lfx2", "lrFX", "lmfx"]) {
                report.notes.append(.init(.effectsNotRead, layer: source.name, changesLook: true))
            }
            return nil
        }
        var notes: [PSDImportReport.Note] = []
        guard let settings = descriptor(block), let effects = read(settings, layer: source.name, globalAngle: globalAngle, notes: &notes) else {
            report.notes.append(.init(.effectsNotRead, layer: source.name, changesLook: true))
            return nil
        }
        report.notes += notes
        return effects
    }

    /// The block's descriptor: a version (0), a descriptor version (16), then the descriptor.
    static func descriptor(_ block: Data) -> PSDValue? {
        var r = PSDBytes(block)
        guard let version = try? r.u32(), version == 0, let descriptorVersion = try? r.u32(), descriptorVersion == 16 else { return nil }
        var budget = PSDDescriptor.maxItems
        return try? PSDDescriptor.read(&r, budget: &budget)
    }

    /// The effects in a descriptor (none, when it holds none Glimmer has). Nil when it isn't an object, or a value
    /// in it is of the wrong kind: the block is damaged.
    static func read(_ d: PSDValue, layer: String, globalAngle: Double?, notes: inout [PSDImportReport.Note]) -> LayerEffects? {
        guard case .object = d else { return nil }
        let scale = (d["Scl "]?.number).map { $0 / 100 } ?? 1
        guard scale.isFinite, scale > 0, scale <= 10 else { return nil }
        let masterOn: Bool = if case .boolean(let on)? = d["masterFXSwitch"] { on } else { true }
        var e = LayerEffects()
        var extra = 0
        var drawnOtherwise: Set<String> = []

        /// The first enabled effect of a kind (and how many more are enabled), from the single key or its list.
        func pick(_ single: String, _ multi: String) -> PSDValue? {
            var all: [PSDValue] = []
            if case .list(let values)? = d[multi] { all = values.filter { if case .object = $0 { true } else { false } } }
            if all.isEmpty, let one = d[single], case .object = one { all = [one] }
            let enabled = all.filter { enabled($0) }
            extra += max(0, enabled.count - 1)
            return enabled.first ?? all.first
        }
        func enabled(_ v: PSDValue) -> Bool { if case .boolean(let on)? = v["enab"] { on } else { true } }
        func number(_ v: PSDValue, _ key: String, _ fallback: Double) -> Double? {
            guard let value = v[key] else { return fallback }
            guard let n = value.number, n.isFinite else { return nil }   // there, but not a number: the block is damaged
            return n
        }
        func percent(_ v: PSDValue, _ key: String, _ fallback: Double) -> Double? { number(v, key, fallback * 100).map { min(max($0 / 100, 0), 1) } }
        func pixels(_ v: PSDValue, _ key: String, _ fallback: Double) -> Double? { number(v, key, fallback).map { min(max($0 * scale, 0), 1000) } }
        func color(_ v: PSDValue, _ fallback: SRGBColor) -> SRGBColor { v["Clr "].flatMap { PSDImport.color(in: $0) } ?? fallback }
        func mode(_ v: PSDValue, _ fallback: BlendMode) -> BlendMode {
            guard case .enumerated(_, let name)? = v["Md  "] else { return fallback }
            if let m = blendModes[name] { return m }
            notes.append(.init(.blendModeBecameNormal, layer: layer, detail: name == "Dslv" ? "Dissolve" : "“\(name.trimmingCharacters(in: .whitespaces))”", changesLook: true))
            return .normal
        }
        /// Spread is a percentage in the files seen; a value in pixels is taken against the size.
        func spread(_ v: PSDValue, size: Double) -> Double? {
            guard let value = v["Ckmt"] else { return 0 }
            guard let n = value.number, n.isFinite else { return nil }
            if case .unitFloat(let unit, _) = value, unit == "#Pxl" { return size > 0 ? min(max(n * scale / size, 0), 1) : 0 }
            return min(max(n / 100, 0), 1)
        }
        func otherwise(_ v: PSDValue) {
            if case .object(_, let items)? = v["TrnS"], let name = items.first(where: { $0.key == "Nm  " })?.value,
               case .string(let n) = name, n != "Linear", !n.isEmpty { drawnOtherwise.insert("contour") }
            if let noise = v["Nose"]?.number, noise > 0 { drawnOtherwise.insert("noise") }
        }
        func shadow(_ v: PSDValue) -> ShadowEffect? {
            var s = ShadowEffect()
            s.isEnabled = masterOn && enabled(v)
            s.color = color(v, .black)
            s.blendMode = mode(v, .multiply)
            let global: Bool = if case .boolean(let g)? = v["uglg"] { g } else { false }
            guard let opacity = percent(v, "Opct", 0.75), let local = number(v, "lagl", 120), let distance = pixels(v, "Dstn", 5),
                  let size = pixels(v, "blur", 5), let spread = spread(v, size: size) else { return nil }
            s.opacity = opacity
            s.angle = global ? (globalAngle ?? 120) : local
            s.distance = distance; s.size = size; s.spread = spread
            otherwise(v)
            return s
        }

        if let v = pick("DrSh", "dropShadowMulti") { guard let s = shadow(v) else { return nil }; e.dropShadow = s }
        if let v = pick("IrSh", "innerShadowMulti") { guard let s = shadow(v) else { return nil }; e.innerShadow = s }
        if let v = pick("OrGl", "outerGlowMulti") {
            var g = GlowEffect()
            g.isEnabled = masterOn && enabled(v)
            g.color = color(v, SRGBColor(1, 1, 0.75))
            g.blendMode = mode(v, .screen)
            guard let opacity = percent(v, "Opct", 0.75), let size = pixels(v, "blur", 5), let spread = spread(v, size: size) else { return nil }
            g.opacity = opacity; g.size = size; g.spread = spread
            if case .enumerated(_, let technique)? = v["GlwT"], technique == "PrBL" { drawnOtherwise.insert("glow technique") }
            otherwise(v)
            e.outerGlow = g
        }
        if let v = pick("FrFX", "frameFXMulti") {
            var s = StrokeEffect()
            s.isEnabled = masterOn && enabled(v)
            s.color = color(v, SRGBColor(0, 0, 0))
            s.blendMode = mode(v, .normal)
            guard let opacity = percent(v, "Opct", 1), let width = pixels(v, "Sz  ", 3) else { return nil }
            s.opacity = opacity; s.width = width
            if case .enumerated(_, let style)? = v["Styl"] {
                s.position = switch style { case "InsF": .inside; case "CtrF": .center; default: .outside }
            }
            if case .enumerated(_, let paint)? = v["PntT"], paint != "SClr" { drawnOtherwise.insert("gradient or pattern stroke") }
            e.stroke = s
        }
        if let v = pick("SoFi", "solidFillMulti") {
            var o = ColorOverlayEffect()
            o.isEnabled = masterOn && enabled(v)
            o.color = color(v, SRGBColor(1, 0, 0))
            o.blendMode = mode(v, .normal)
            guard let opacity = percent(v, "Opct", 1) else { return nil }
            o.opacity = opacity
            e.colorOverlay = o
        }
        let lacking = missing.filter { m in
            let values: [PSDValue] = (d[m.key].map { [$0] } ?? []) + { if case .list(let l)? = d[m.multi] { l } else { [] } }()
            return masterOn && values.contains { if case .object = $0 { enabled($0) } else { false } }
        }.map(\.name)
        if !lacking.isEmpty {
            notes.append(.init(.effectsNotInGlimmer, layer: layer, detail: lacking.joined(separator: ", "), changesLook: true))
        }
        if !drawnOtherwise.isEmpty {
            notes.append(.init(.effectsDrawnOtherwise, layer: layer, detail: drawnOtherwise.sorted().joined(separator: ", "), changesLook: true))
        }
        if extra > 0 {
            notes.append(.init(.effectsMoreThanOne, layer: layer, detail: String(extra), changesLook: true))
        }
        return e
    }
}
#endif
