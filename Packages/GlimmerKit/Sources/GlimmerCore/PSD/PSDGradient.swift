#if GLIMMER_PSD   // Config/Features.xcconfig
import Foundation

/// A Photoshop gradient fill (the 'GdFl' block), read into Glimmer's own gradient fill (2026-11-27). Untrusted like
/// the rest of the file: through `PSDDescriptor`, which bounds depth, item counts and every length; here the stops are
/// at most `maxStops` of each kind, every number is finite and in its range. A block that can't be read leaves the
/// layer out with the fill note, as before; the import goes on.
enum PSDGradient {
    static let maxStops = 100

    enum Outcome: Equatable {
        case gradient(GradientFill, notes: [PSDImportReport.Note])
        /// Not read: the fill note's particular ("gradient", "noise gradient").
        case leftOut(String)
    }

    /// Photoshop's gradient styles Glimmer doesn't have, with the names the report gives them. They are drawn linear.
    static let otherStyles: [String: String] = ["Angl": "Angle", "Rflc": "Reflected", "Dmnd": "Diamond"]

    /// The fill of `block`, for a layer named `layer`. It is laid on a box: the shape's outline (`shape`, its bounds)
    /// when it has one and the gradient is aligned with the layer (Photoshop's default), otherwise the canvas.
    ///
    /// The geometry, as the coordinator approved it (2026-11-26) and not yet checked against a file Photoshop wrote
    /// (the one sample with a gradient fill has 32 bits per channel and opens flattened): centred on the box, moved by
    /// the offset (shares of the box); the half-length is the box's extent along the angle, times the scale. Linear runs
    /// from the centre minus that to the centre plus it, along the angle (counter-clockwise, 0° pointing right); radial
    /// from the centre out to the half-length.
    static func read(_ block: Data, canvas: CGRectLike, shape: CGRectLike?, layer: String) -> Outcome {
        var r = PSDBytes(block)
        guard (try? r.skip(4)) != nil else { return .leftOut("gradient") }   // the version
        var budget = PSDDescriptor.maxItems
        guard let settings = try? PSDDescriptor.read(&r, budget: &budget), let grad = settings["Grad"] else { return .leftOut("gradient") }
        if case .enumerated(_, "ClNs")? = grad["GrdF"] { return .leftOut("noise gradient") }
        var drawnOtherwise: [String] = []

        // Colour stops.
        guard case .list(let colorList)? = grad["Clrs"], (1...maxStops).contains(colorList.count) else { return .leftOut("gradient") }
        var colors: [(position: Double, color: SRGBColor, midpoint: Double)] = []
        var foregroundOrBackground = false
        for stop in colorList {
            guard let position = location(stop), let midpoint = midpoint(stop) else { return .leftOut("gradient") }
            var color = Self.color(stop["Clr "])
            if case .enumerated(_, let kind)? = stop["Type"], kind == "FrgC" || kind == "BckC" {
                // The painter's colours when the gradient was made; Photoshop's own defaults where the file has none.
                foregroundOrBackground = true
                if color == nil { color = kind == "FrgC" ? .black : .white }
            }
            guard let color else { return .leftOut("gradient") }
            colors.append((position, color, midpoint))
        }
        if foregroundOrBackground { drawnOtherwise.append("foreground and background color stops") }

        // Transparency stops; none is opaque throughout.
        var opacities: [(position: Double, opacity: Double, midpoint: Double)] = []
        if let list = grad["Trns"] {
            guard case .list(let alphaList) = list, alphaList.count <= maxStops else { return .leftOut("gradient") }
            for stop in alphaList {
                guard let position = location(stop), let midpoint = midpoint(stop),
                      let opacity = stop["Opct"]?.number, opacity.isFinite, (0...100).contains(opacity) else { return .leftOut("gradient") }
                opacities.append((position, opacity / 100, midpoint))
            }
        }
        if opacities.isEmpty { opacities = [(0, 1, 0.5), (1, 1, 0.5)] }

        // Midpoints away from halfway: a stop is put there with the colour halfway between, so the gradient bends
        // where Photoshop's does; between the stops Glimmer's runs straight. Which stop of a pair holds the midpoint is
        // read as the second (not yet checked against a file Photoshop wrote).
        colors.sort { $0.position < $1.position }
        opacities.sort { $0.position < $1.position }
        var colorStops = colors.map { GradientStop($0.position, $0.color) }
        var alphaStops = opacities.map { GradientStop($0.position, .black, opacity: $0.opacity) }
        var bent = false
        for i in stride(from: colors.count - 1, to: 0, by: -1) where abs(colors[i].midpoint - 0.5) > 0.001 && colors[i].position > colors[i - 1].position {
            let a = colors[i - 1], b = colors[i]
            let half = SRGBColor((a.color.r + b.color.r) / 2, (a.color.g + b.color.g) / 2, (a.color.b + b.color.b) / 2)
            colorStops.insert(GradientStop(a.position + (b.position - a.position) * b.midpoint, half), at: i)
            bent = true
        }
        for i in stride(from: opacities.count - 1, to: 0, by: -1) where abs(opacities[i].midpoint - 0.5) > 0.001 && opacities[i].position > opacities[i - 1].position {
            let a = opacities[i - 1], b = opacities[i]
            alphaStops.insert(GradientStop(a.position + (b.position - a.position) * b.midpoint, .black, opacity: (a.opacity + b.opacity) / 2), at: i)
            bent = true
        }
        if bent { drawnOtherwise.append("midpoints") }

        // One list: a stop wherever either kind has one, each with the colour and the opacity there. Both run straight
        // between their stops, so this is the same gradient.
        var positions: [Double] = []
        for p in (colorStops.map(\.position) + alphaStops.map(\.position)).sorted() where positions.last.map({ p - $0 > 1e-9 }) ?? true {
            positions.append(p)
        }
        let stops = positions.map { p in
            GradientStop(p, GradientStop.sample(colorStops, at: p).0, opacity: GradientStop.sample(alphaStops, at: p).1)
        }

        // Geometry.
        func finite(_ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double? {
            guard let value = settings[key] else { return fallback }
            guard let n = value.number, n.isFinite, range.contains(n) else { return nil }
            return n
        }
        guard let angle = finite("Angl", 90, -3600...3600), let scale = finite("Scl ", 100, 1...10_000) else { return .leftOut("gradient") }
        var offset = SIMD2<Double>(0, 0)
        if let point = settings["Ofst"] {
            // Shares of the box, in per cent.
            let h = point["Hrzn"]?.number ?? 0, v = point["Vrtc"]?.number ?? 0
            guard h.isFinite, v.isFinite, abs(h) <= 10_000, abs(v) <= 10_000 else { return .leftOut("gradient") }
            offset = SIMD2(h, v) / 100
        }
        let reverse: Bool = if case .boolean(let b)? = settings["Rvrs"] { b } else { false }
        let aligned: Bool = if case .boolean(let b)? = settings["Algn"] { b } else { true }
        let box = aligned ? shape ?? canvas : canvas
        let radians = angle * .pi / 180
        let direction = SIMD2(cos(radians), -sin(radians))   // y runs down in the document
        let half = max(0.5, (abs(box.width * cos(radians)) + abs(box.height * sin(radians))) / 2 * scale / 100)
        let center = SIMD2((box.minX + box.maxX) / 2 + box.width * offset.x, (box.minY + box.maxY) / 2 + box.height * offset.y)

        var notes: [PSDImportReport.Note] = []
        var style = GradientStyle.linear
        switch settings["Type"] {
        case .enumerated(_, "Rdl ")?: style = .radial
        case .enumerated(_, let kind)? where otherStyles[kind] != nil:
            notes.append(.init(.gradientStyleBecameLinear, layer: layer, detail: otherStyles[kind], changesLook: true))
        default: break
        }
        if !drawnOtherwise.isEmpty {
            notes.append(.init(.gradientDrawnOtherwise, layer: layer, detail: drawnOtherwise.joined(separator: ", "), changesLook: true))
        }
        let fill = style == .radial
            ? GradientFill(stops: stops, style: .radial, start: center, end: center + direction * half, reverse: reverse)
            : GradientFill(stops: stops, style: .linear, start: center - direction * half, end: center + direction * half, reverse: reverse)
        return .gradient(fill, notes: notes)
    }

    /// A stop's place, 0…4096 in the file, as a share.
    static func location(_ stop: PSDValue) -> Double? {
        guard let n = stop["Lctn"]?.number, n.isFinite, (0...4096).contains(n) else { return nil }
        return n / 4096
    }

    /// A stop's midpoint, 0…100 % in the file (halfway when it has none), as a share.
    static func midpoint(_ stop: PSDValue) -> Double? {
        guard let value = stop["Mdpn"] else { return 0.5 }
        guard let n = value.number, n.isFinite, (0...100).contains(n) else { return nil }
        return n / 100
    }

    /// A stop's colour: RGB (0…255, or the newer 0…1 floats), grayscale or HSB. Other colour models are not guessed at.
    static func color(_ value: PSDValue?) -> SRGBColor? {
        guard let value, case .object(let classID, _) = value else { return nil }
        func n(_ key: String, _ range: ClosedRange<Double>) -> Double? {
            guard let v = value[key]?.number, v.isFinite, range.contains(v) else { return nil }
            return v
        }
        switch classID {
        case "RGBC":
            // 0…255, a little over or under from rounding in the file.
            if let r = n("Rd  ", -0.5...255.5), let g = n("Grn ", -0.5...255.5), let b = n("Bl  ", -0.5...255.5) {
                return SRGBColor(min(max(r, 0), 255) / 255, min(max(g, 0), 255) / 255, min(max(b, 0), 255) / 255)
            }
            if let r = n("redFloat", 0...1), let g = n("greenFloat", 0...1), let b = n("blueFloat", 0...1) { return SRGBColor(r, g, b) }
            return nil
        case "Grsc":
            guard let k = n("Gry ", 0...100) else { return nil }
            return SRGBColor(1 - k / 100, 1 - k / 100, 1 - k / 100)
        case "HSBC":
            guard let h = n("H   ", -3600...3600), let s = n("Strt", 0...100), let v = n("Brgh", 0...100) else { return nil }
            let hue = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
            let sat = s / 100, bright = v / 100
            let f = hue - hue.rounded(.down), p = bright * (1 - sat), q = bright * (1 - sat * f), t = bright * (1 - sat * (1 - f))
            return switch Int(hue) % 6 {
            case 0: SRGBColor(bright, t, p)
            case 1: SRGBColor(q, bright, p)
            case 2: SRGBColor(p, bright, t)
            case 3: SRGBColor(p, q, bright)
            case 4: SRGBColor(t, p, bright)
            default: SRGBColor(bright, p, q)
            }
        default:
            return nil
        }
    }
}
#endif
