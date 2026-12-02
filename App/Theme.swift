import AppKit
import SwiftUI

/// Glimmer's look: near-black surfaces, soft borders and the icon's purple as the accent.
enum Theme {
    static let background = Color(red: 0x0c / 255, green: 0x0d / 255, blue: 0x11 / 255)
    static let panel = Color(red: 0x16 / 255, green: 0x17 / 255, blue: 0x1c / 255)
    static let raised = Color(red: 0x1f / 255, green: 0x20 / 255, blue: 0x27 / 255)
    static let edge = Color(red: 0x2c / 255, green: 0x2e / 255, blue: 0x37 / 255)
    static let ink = Color(red: 0xe8 / 255, green: 0xe9 / 255, blue: 0xef / 255)
    static let muted = Color(red: 0x96 / 255, green: 0x9a / 255, blue: 0xa7 / 255)
    /// The icon's purple, #c45cff (Anders, 2026-12-01): text, icons, borders and marks on the dark surfaces every window
    /// has (5.4 : 1 on `panel`).
    static let accent = Color(nsColor: accentNS)
    static let accentNS = NSColor(srgbRed: 0xc4 / 255, green: 0x5c / 255, blue: 1, alpha: 1)
    /// The accent for filled surfaces with white text (prominent buttons, selected segments, your chat messages):
    /// #9b3fd6, 5.2 : 1 with white, where #c45cff gives only 3.3 : 1.
    static let accentFill = Color(nsColor: accentFillNS)
    static let accentFillNS = NSColor(srgbRed: 0x9b / 255, green: 0x3f / 255, blue: 0xd6 / 255, alpha: 1)
    /// Outline of input fields: 3.1 : 1 against `panel`, where `edge` gives 1.3 : 1.
    static let fieldEdge = Color(red: 0x96 / 255, green: 0x9a / 255, blue: 0xa7 / 255).opacity(0.6)
    /// The canvas surround, as sRGB components.
    static let backgroundRGB: (Double, Double, Double) = (0x0c / 255.0, 0x0d / 255.0, 0x11 / 255.0)
}

extension View {
    /// A floating chrome surface: solid panel colour, hairline border, soft shadow.
    func panelSurface(cornerRadius: CGFloat = 12) -> some View {
        background(Theme.panel.opacity(0.96), in: .rect(cornerRadius: cornerRadius))
            .overlay(RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Theme.edge, lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }
}

/// The small labelled buttons along the top of the canvas (AI, Tools, Layers, Export).
struct ChromeChip: View {
    let title: LocalizedStringKey
    let systemImage: String
    var isOn = false
    var showsTitle = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(.callout.weight(.medium)).imageScale(.small)
                if showsTitle { Text(title).font(.callout) }
            }
            .foregroundStyle(isOn ? Theme.ink : Theme.muted)
            .padding(.horizontal, 10)
            .frame(minHeight: 28)  // grows with larger text
            .background(isOn ? Theme.accent.opacity(0.35) : Theme.panel.opacity(0.96), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isOn ? Theme.accent : Theme.edge, lineWidth: 1))
            .hoverHighlight(cornerRadius: 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A light veil while the pointer is over a plain-style button or row, so it shows it can be clicked
/// (SIBLINGS.md, "Komfort": what can be clicked reacts to hover). Nothing on a disabled control.
struct HoverHighlight: ViewModifier {
    var cornerRadius: CGFloat = 6
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.primary.opacity(hovering && isEnabled ? 0.08 : 0))
                    .allowsHitTesting(false)
            }
            .onHover { hovering = $0 }
    }
}

extension View {
    func hoverHighlight(cornerRadius: CGFloat = 6) -> some View { modifier(HoverHighlight(cornerRadius: cornerRadius)) }
}

/// Every window's root view goes through here (the series' way, after Drömmer): the app's purple as the tint, so a
/// system accent of another colour (System Settings › Appearance) never shows in Glimmer's controls. Focus rings and
/// text selection keep the system's colour, as Apple asks for accessibility. scripts/check-accent.py holds that no
/// window is hosted another way and that no view picks the system's blue or accent colour.
extension View {
    func glimmerWindowRoot() -> some View {
        tint(Theme.accentFill).preferredColorScheme(.dark)
    }
}

enum GlimmerWindow {
    /// Glimmer is always dark (Anders, 2026-12-02, for all four apps): every window, sheet, alert, panel and the open
    /// and save panels, whatever the Mac is set to. Set once, before the first window (AppDelegate).
    @MainActor static func useDarkAppearance() {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    /// A hosting controller whose root is `glimmerWindowRoot()`: the only way an AppKit window gets SwiftUI content.
    @MainActor static func controller<V: View>(_ root: V) -> NSHostingController<some View> {
        NSHostingController(rootView: root.glimmerWindowRoot())
    }
}
