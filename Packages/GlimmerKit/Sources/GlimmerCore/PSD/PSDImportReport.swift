import Foundation

/// What an import of a Photoshop file kept, changed and lost. It is made by the same call that
/// makes the document, so there is no way to import without one, and it is saved with the
/// document: it is the record of what the file lost.
///
/// The notes are kinds with their particulars, not sentences, so the app can say them in the
/// person's language. (This type is in every build; the import itself is behind GLIMMER_PSD.)
public struct PSDImportReport: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable {
        case wasText, wasSmartObject, adjustmentLeftOut, fillLeftOut, effectsNotRead, vectorMaskNotRead
        case blendModeBecameNormal, pixelsIncomplete, groupEndMissing, groupRecordMissing, layersNotRead
        case curvesMayDiffer, masksMerged
        case effectsNotInGlimmer, effectsDrawnOtherwise, effectsMoreThanOne
        case textNotKept, textFontMissing, textKeptAsInFile
        case vectorMaskInverted
        case gradientStyleBecameLinear, gradientDrawnOtherwise
        case smartObjectLinked, smartObjectNotOpened, smartObjectNotAllKept, smartObjectsShownAsInFile
    }

    public struct Note: Sendable, Equatable, Codable {
        public var kind: Kind
        /// The layer the note is about; nil for the document as a whole.
        public var layer: String?
        /// The particular: the adjustment's name, the blend mode's name, the kind of fill, the file's mode.
        public var detail: String?
        /// True when the picture may look different because of it.
        public var changesLook: Bool

        public init(_ kind: Kind, layer: String? = nil, detail: String? = nil, changesLook: Bool = false) {
            self.kind = kind; self.layer = layer; self.detail = detail; self.changesLook = changesLook
        }
    }

    /// "RGB, 8 bits per channel" and the like, as the file says.
    public var source: String
    /// How many layers and groups the file had, and how many of them came in as layers of their own.
    public var layersInFile = 0
    public var layersKept = 0
    public var groupsKept = 0
    /// True when only the file's flattened picture was used.
    public var flattened = false
    public var notes: [Note] = []
    /// How far Glimmer's picture of the layers is from the picture the file carries: the mean
    /// difference per channel on a scale of 0 to 255, and the share of pixels that differ by
    /// more than 8. Filled in by the app, which can draw; nil when it wasn't measured.
    public var meanDifference: Double?
    public var shareVisiblyDifferent: Double?
    /// True when the file says it carries no flattened picture of its own (saved with Maximize
    /// Compatibility off): there is then nothing to compare Glimmer's picture with.
    public var fileHasNoPicture: Bool?

    public init(source: String) { self.source = source }

    public var looksTheSame: Bool { !notes.contains(where: \.changesLook) }
    /// Whether the measured picture matches the file's own (nil when it wasn't measured).
    public var matchesTheFile: Bool? {
        guard let mean = meanDifference, let share = shareVisiblyDifferent else { return nil }
        return share < 0.001 && mean < 1
    }
}

#if GLIMMER_PSD
extension PSDImportReport.Note {
    /// The note in English, for the agent API and the logs. The app says it in the person's language.
    public var what: String {
        let detail = detail ?? ""
        return switch kind {
        case .wasText: detail.isEmpty ? "It was text and is now pixels: the words can't be edited as text."
                                      : "It was text (“\(detail)”) and is now pixels: the words can't be edited as text."
        case .curvesMayDiffer: "It is a Curves adjustment with the same points. Between the points the curve may run a little differently than in Photoshop."
        case .wasSmartObject: "It was a smart object and is now pixels: the file placed in it isn't in the document, or couldn't be read."
        case .smartObjectLinked: "It is a smart object linked to a file outside the document. That file is not opened: the layer is the file's own pixels of it."
        case .smartObjectNotOpened: "It is a smart object whose placed file Glimmer doesn't open (not a PNG, JPEG, TIFF, HEIC or Photoshop picture, or too large): the layer is the file's own pixels of it."
        case .smartObjectNotAllKept: "It is a smart object you can transform now. Some of its settings (\(detail)) are not in Glimmer and were left out."
        case .smartObjectsShownAsInFile: "Smart objects that look different in Glimmer: \(detail). The file's own pixels of each are shown; the smart object lies hidden under them, and you can switch it on."
        case .adjustmentLeftOut: "It was a \(detail) adjustment layer. That kind is not read in this version, so it was left out."
        case .fillLeftOut: "It was a \(detail) fill or shape layer. That kind is not read in this version, so it was left out."
        case .effectsNotRead: "Its layer effects (shadows, strokes, glows) were not read."
        case .effectsNotInGlimmer: "Its effects \(detail) are not in Glimmer and were left out. Its other effects are styles you can edit."
        case .effectsDrawnOtherwise: "Some settings of its effects (\(detail)) are not in Glimmer: the effects are drawn as Glimmer draws them."
        case .gradientStyleBecameLinear: "Its gradient is \(detail) in Photoshop. Glimmer's gradients are linear or radial, so it is linear now."
        case .gradientDrawnOtherwise: "Some settings of its gradient (\(detail)) are not in Glimmer: the gradient is drawn as Glimmer draws it."
        case .vectorMaskInverted: "Its vector mask is inverted, which Glimmer's paths can't be: it is the layer's mask now, and can't be edited as a path."
        case .textNotKept: "It is editable text now. Some of its settings (\(detail)) are not in Glimmer and were left out."
        case .textFontMissing: "Its font \(detail) is not on this Mac, so the text is shown in another font. The name is kept: the text uses the font once it is installed."
        case .textKeptAsInFile: detail.isEmpty ? "The file's own pixels of its text are kept as a hidden layer under it, since the font is missing."
                                               : "Its text looks different in Glimmer (\(detail) of the area), so the file's own pixels of it are kept as a hidden layer under it."
        case .effectsMoreThanOne: "It used \(detail) more effects of a kind it already had. Glimmer keeps one of each kind: the first."
        case .vectorMaskNotRead: "Its vector mask was not read; the layer's pixels are shown whole."
        case .blendModeBecameNormal: "The blend mode \(detail) became Normal: Glimmer doesn't have it."
        case .pixelsIncomplete: "Its pixels are incomplete in the file, so the layer came in empty."
        case .groupEndMissing: "The group's end is missing in the file; it came in empty."
        case .groupRecordMissing: "A group in the file has no record of its own; its layers came in without the group."
        case .masksMerged: "It had an outline and a painted mask. The two are now one mask, so the outline can't be edited as a path."
        case .layersNotRead: "Glimmer reads the layers of RGB and grayscale files with 8 or 16 bits per channel. This file is \(detail). Its layers were not read; the picture is the one saved in the file."
        }
    }
}

extension PSDImportReport {
    /// The report as lines in English, the summary first.
    public var lines: [String] {
        var out: [String] = []
        if flattened {
            out.append("Opened as one layer: the file's own flattened picture (\(source)).")
        } else if notes.isEmpty {
            out.append("Everything came through: \(layersKept) \(layersKept == 1 ? "layer" : "layers")\(groupsKept > 0 ? " in \(groupsKept) \(groupsKept == 1 ? "group" : "groups")" : "") (\(source)).")
        } else {
            out.append("\(layersKept) of \(layersInFile) layers came through as layers (\(source)). \(notes.count) \(notes.count == 1 ? "thing" : "things") did not come through as it was:")
        }
        out += notes.map { ($0.layer.map { "“\($0)”: " } ?? "") + $0.what }
        if fileHasNoPicture == true {
            out.append("The file carries no flattened picture of its own (it was saved with Maximize Compatibility off), so Glimmer's picture could not be compared with it.")
        } else if let matches = matchesTheFile, let mean = meanDifference, let share = shareVisiblyDifferent {
            out.append(matches
                ? "Glimmer's picture matches the one saved in the file."
                : String(format: "Glimmer's picture differs from the one saved in the file: %.1f %% of the pixels visibly, %.1f of 255 on average.", share * 100, mean))
        }
        return out
    }
}
#endif
