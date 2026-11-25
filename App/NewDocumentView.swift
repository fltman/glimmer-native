import GlimmerCore
import SwiftUI

struct NewDocumentView: View {
    /// Closes the hosting window.
    var dismiss: () -> Void = {}

    @Environment(\.self) private var environment

    struct Preset: Hashable, Identifiable {
        let name: String
        let width: Int
        let height: Int
        var id: String { name }
    }

    static let presets: [Preset] = [
        Preset(name: "HD 1920 × 1080", width: 1920, height: 1080),
        Preset(name: "4K 3840 × 2160", width: 3840, height: 2160),
        Preset(name: "Square 1024", width: 1024, height: 1024),
        Preset(name: "Square 2048", width: 2048, height: 2048),
        Preset(name: "Portrait 1080 × 1350", width: 1080, height: 1350),
        Preset(name: "Story 1080 × 1920", width: 1080, height: 1920),
        Preset(name: "A4 at 150 ppi", width: 1240, height: 1754),
    ]

    enum BackgroundChoice: String, CaseIterable, Identifiable {
        case white, black, transparent, custom
        var id: String { rawValue }
        /// A catalog key ("White", "Transparent"), shown through LocalizedStringKey.
        var title: String { rawValue.capitalized }
    }

    @AppStorage("newDocument.width") private var width = 1920
    @AppStorage("newDocument.height") private var height = 1080
    @AppStorage("newDocument.background") private var background = BackgroundChoice.white
    /// The custom background, kept for the next New Document (as sRGB "r g b").
    @AppStorage("newDocument.customColor") private var customColorText = "0.95 0.93 0.88"
    private var customColor: Binding<Color> {
        Binding(get: {
            let v = customColorText.split(separator: " ").compactMap { Double($0) }
            return v.count == 3 ? Color(.sRGB, red: v[0], green: v[1], blue: v[2]) : Color(red: 0.95, green: 0.93, blue: 0.88)
        }, set: { c in
            let r = c.resolve(in: environment)
            customColorText = "\(r.red) \(r.green) \(r.blue)"
        })
    }

    private var sidesValid: Bool {
        (1...DocumentManifest.maxDimension).contains(width) && (1...DocumentManifest.maxDimension).contains(height)
    }
    /// Why this Mac can't hold a canvas of that size, when it can't.
    private var tooLarge: String? { sidesValid ? DocumentLimits.refusal(width: width, height: height) : nil }
    private var isValid: Bool { sidesValid && tooLarge == nil }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Preset", selection: Binding(
                    get: { Self.presets.first { $0.width == width && $0.height == height } },
                    set: { if let p = $0 { width = p.width; height = p.height } }
                )) {
                    Text("Custom").tag(Preset?.none)
                    ForEach(Self.presets) { Text(LocalizedStringKey($0.name)).tag(Optional($0)) }
                }
                LabeledContent("Width") { HStack(spacing: 4) { NumberField(title: "Width", value: $width).labelsHidden(); Text("px").foregroundStyle(.secondary) } }
                LabeledContent("Height") { HStack(spacing: 4) { NumberField(title: "Height", value: $height).labelsHidden(); Text("px").foregroundStyle(.secondary) } }
                Picker("Background", selection: $background) {
                    ForEach(BackgroundChoice.allCases) { Text(LocalizedStringKey($0.title)).tag($0) }
                }
                if background == .custom {
                    ColorPicker("Color", selection: customColor, supportsOpacity: false)
                }
                if !sidesValid {
                    StatusLine(.error, "Width and height must be between 1 and \(DocumentManifest.maxDimension) pixels.")
                } else if let tooLarge {
                    StatusLine(.error, verbatim: tooLarge).fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { close() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 400)
    }

    private var backgroundValue: DocumentState.Background {
        switch background {
        case .white:
            return .white
        case .black:
            return .black
        case .transparent:
            return .transparent
        case .custom:
            let c = customColor.wrappedValue.resolve(in: environment)
            return .color(SIMD4(c.linearRed, c.linearGreen, c.linearBlue, 1))
        }
    }

    private func create() {
        dismiss()
        DocumentOpener.shared.createDocument(.new(width: width, height: height, background: backgroundValue))
    }

    private func close() {
        dismiss()
    }
}
