import Foundation
import Testing
@testable import GlimmerCore
import PSDTestSupport

/// A Photoshop layer's effects come in as Glimmer's own styles (`PSDEffects`), and what doesn't fit is in the report.
/// Every file here is built byte by byte (PSDTestWriter): nothing fetched.
@Suite struct PSDEffectsTests {
    typealias W = PSDTestWriter
    typealias Item = (key: String, type: String, value: Data)

    static func unit(_ unit: String, _ v: Double) -> Data { Data(unit.utf8) + W.double(v) }
    static func en(_ type: String, _ value: String) -> Data { W.id(type) + W.id(value) }
    static func bool(_ b: Bool) -> Data { Data([b ? 1 : 0]) }
    static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Data {
        W.descriptor("RGBC", [("Rd  ", "doub", W.double(r)), ("Grn ", "doub", W.double(g)), ("Bl  ", "doub", W.double(b))])
    }
    /// An 'lfx2' block: version 0, descriptor version 16, the descriptor.
    static func lfx2(_ items: [Item]) -> Data { W.be32(0) + W.be32(16) + W.descriptor("null", items) }
    static func shadow(_ cls: String = "DrSh", enabled: Bool = true, mode: String = "Mltp", global: Bool = false, angle: Double = 135,
                       distance: Double = 12, spread: Double = 25, size: Double = 8, extra: [Item] = []) -> Data {
        W.descriptor(cls, [("enab", "bool", Self.bool(enabled)), ("Md  ", "enum", Self.en("BlnM", mode)), ("Clr ", "Objc", Self.rgb(51, 102, 153)),
                           ("Opct", "UntF", Self.unit("#Prc", 60)), ("uglg", "bool", Self.bool(global)), ("lagl", "UntF", Self.unit("#Ang", angle)),
                           ("Dstn", "UntF", Self.unit("#Pxl", distance)), ("Ckmt", "UntF", Self.unit("#Prc", spread)), ("blur", "UntF", Self.unit("#Pxl", size))] + extra)
    }
    static func glow(technique: String = "SfBL") -> Data {
        W.descriptor("OrGl", [("enab", "bool", Self.bool(true)), ("Md  ", "enum", Self.en("BlnM", "Scrn")), ("Clr ", "Objc", Self.rgb(255, 255, 190)),
                              ("Opct", "UntF", Self.unit("#Prc", 75)), ("GlwT", "enum", Self.en("BETE", technique)),
                              ("Ckmt", "UntF", Self.unit("#Prc", 10)), ("blur", "UntF", Self.unit("#Pxl", 18))])
    }
    static func stroke(style: String = "InsF", paint: String = "SClr") -> Data {
        W.descriptor("FrFX", [("enab", "bool", Self.bool(true)), ("Styl", "enum", Self.en("FStl", style)), ("PntT", "enum", Self.en("FrFl", paint)),
                              ("Md  ", "enum", Self.en("BlnM", "Nrml")), ("Opct", "UntF", Self.unit("#Prc", 100)), ("Sz  ", "UntF", Self.unit("#Pxl", 4)),
                              ("Clr ", "Objc", Self.rgb(255, 0, 0))])
    }
    static func overlay() -> Data {
        W.descriptor("SoFi", [("enab", "bool", Self.bool(true)), ("Md  ", "enum", Self.en("BlnM", "Ovrl")), ("Opct", "UntF", Self.unit("#Prc", 50)),
                              ("Clr ", "Objc", Self.rgb(0, 255, 0))])
    }
    static func plain(_ cls: String) -> Data { W.descriptor(cls, [("enab", "bool", Self.bool(true))]) }

    /// One pixel layer carrying `block` under `key`, in a file with `globalAngle`.
    static func file(_ block: Data, key: String = "lfx2", globalAngle: Int32? = nil) -> Data {
        var w = W()
        var layer = W.Layer(name: "Styled", planes: [(0, [1, 2, 3, 4]), (1, [1, 2, 3, 4]), (2, [1, 2, 3, 4])])
        layer.extraBlocks = [(key, block)]
        w.layers = [layer]
        w.composite = [[0, 0, 0, 0], [0, 0, 0, 0], [0, 0, 0, 0]]
        w.globalAngle = globalAngle
        return w.data()
    }

    static func imported(_ data: Data) throws -> (layer: Layer, report: PSDImportReport) {
        let (state, report) = try PSDImport.document(from: data, limits: PSDImportTests.limits)
        return (try #require(state.layers.first { $0.name == "Styled" }), report)
    }

    @Test func everyEffectGlimmerHasComesInWithItsValues() throws {
        let block = Self.lfx2([("Scl ", "UntF", Self.unit("#Prc", 200)), ("masterFXSwitch", "bool", Self.bool(true)),
                          ("DrSh", "Objc", Self.shadow()), ("IrSh", "Objc", Self.shadow("IrSh", mode: "Nrml", global: true, distance: 3, spread: 0, size: 2)),
                          ("OrGl", "Objc", Self.glow()), ("FrFX", "Objc", Self.stroke()), ("SoFi", "Objc", Self.overlay())])
        let (layer, report) = try Self.imported(Self.file(block, globalAngle: 30))
        let e = layer.effects
        let d = try #require(e.dropShadow)
        #expect(d.isEnabled && d.blendMode == .multiply && abs(d.opacity - 0.6) < 1e-9 && d.angle == 135)
        #expect(d.distance == 24 && d.size == 16 && abs(d.spread - 0.25) < 1e-9, "scaled by Scl 200 %")
        #expect(abs(d.color.r - 0.2) < 1e-9 && abs(d.color.g - 0.4) < 1e-9 && abs(d.color.b - 0.6) < 1e-9)
        let i = try #require(e.innerShadow)
        #expect(i.angle == 30 && i.blendMode == .normal && i.distance == 6, "the global light angle, resource 1037")
        let g = try #require(e.outerGlow)
        #expect(g.blendMode == .screen && g.size == 36 && abs(g.spread - 0.1) < 1e-9 && abs(g.opacity - 0.75) < 1e-9)
        let s = try #require(e.stroke)
        #expect(s.position == .inside && s.width == 8 && s.color == SRGBColor(1, 0, 0))
        let o = try #require(e.colorOverlay)
        #expect(o.blendMode == .overlay && abs(o.opacity - 0.5) < 1e-9 && o.color == SRGBColor(0, 1, 0))
        #expect(!report.notes.contains { $0.layer == "Styled" }, "\(report.notes)")
    }

    @Test func whatDoesNotFitIsInTheReport() throws {
        let block = Self.lfx2([("DrSh", "Objc", Self.shadow(mode: "Dslv", extra: [("Nose", "UntF", Self.unit("#Prc", 20))])),
                          ("OrGl", "Objc", Self.glow(technique: "PrBL")), ("FrFX", "Objc", Self.stroke(paint: "GrFl")),
                          ("ebbl", "Objc", Self.plain("ebbl")), ("ChFX", "Objc", Self.plain("ChFX"))])
        let (layer, report) = try Self.imported(Self.file(block))
        #expect(layer.effects.dropShadow?.blendMode == .normal && layer.effects.stroke != nil)
        let kinds = report.notes.filter { $0.layer == "Styled" }.map(\.kind)
        #expect(kinds.contains(.blendModeBecameNormal))
        let lacking = try #require(report.notes.first { $0.kind == .effectsNotInGlimmer })
        #expect(lacking.detail == "Bevel & Emboss, Satin" && lacking.changesLook)
        let otherwise = try #require(report.notes.first { $0.kind == .effectsDrawnOtherwise })
        #expect(otherwise.detail == "glow technique, gradient or pattern stroke, noise")
        #expect(!kinds.contains(.effectsNotRead))
    }

    @Test func severalOfAKindAndTheMasterSwitch() throws {
        let multi = Self.lfx2([("masterFXSwitch", "bool", Self.bool(false)),
                          ("dropShadowMulti", "VlLs", W.be32(3) + Data("Objc".utf8) + Self.shadow(distance: 7) + Data("Objc".utf8) + Self.shadow(distance: 9)
                            + Data("Objc".utf8) + Self.shadow(enabled: false, distance: 11))])
        let (layer, report) = try Self.imported(Self.file(multi, key: "lmfx"))
        let d = try #require(layer.effects.dropShadow)
        #expect(d.distance == 7 && !d.isEnabled, "the first enabled one, switched off with the master switch")
        #expect(report.notes.first { $0.kind == .effectsMoreThanOne }?.detail == "1")
    }

    @Test func oldEffectsOnlyAreSaidAsBefore() throws {
        let (layer, report) = try Self.imported(Self.file(Data(count: 12), key: "lrFX"))
        #expect(layer.effects == LayerEffects())
        #expect(report.notes.contains { $0.kind == .effectsNotRead && $0.layer == "Styled" })
    }
}
