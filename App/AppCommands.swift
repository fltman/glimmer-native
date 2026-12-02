import AppKit
import GlimmerCore
import SwiftUI

/// Builds menus from the command registry and routes them to the focused
/// window's editor session.
struct GlimmerCommands: Commands {
    @FocusedValue(\.editorSession) private var session
    @Environment(\.newDocument) private var newDocument

    private let registry = CommandRegistry.standard

    private static func send(_ action: String) {
        NSApp.sendAction(NSSelectorFromString(action), to: nil, from: nil)
    }

    /// A kept macOS key pressed while text is typed: the text gets what macOS means by it (ReservedKeys), with the
    /// tag its sender carries.
    private static func sendToText(_ action: (selector: String, tag: Int)) {
        let sender = NSMenuItem()
        sender.tag = action.tag
        NSApp.sendAction(NSSelectorFromString(action.selector), to: nil, from: sender)
    }

    var body: some Commands {
        let _ = DocumentOpener.shared.newDocumentAction = newDocument
        CommandGroup(replacing: .importExport) {
            items(registry.descriptors(in: .file))
        }
        // Save, rebuilt so an image handed over by Flimmer or Jämmer saves back from the
        // menu and ⌘S alike. Otherwise these are the document's own actions, sent down the
        // responder chain to it.
        CommandGroup(replacing: .saveItem) {
            // Close lives in this group too.
            Button("Close") {
                // A linked window with edits that are not saved back asks its own question first (`closeLinkedWindow`).
                // So do paid results that are no longer in the image (`askAboutPaidResults`).
                let window = NSApp.keyWindow
                // Through the close button's own handler (every document window has one), not performClose, which would
                // press the button and ask again.
                if let session, window === session.canvasWindow, let closer = session.linkedCloser {
                    closer.close(nil)
                } else if let session, window === session.canvasWindow {
                    session.askAboutPaidResults { session.closeLinkedWindow { window?.performClose(nil) } }
                } else {
                    window?.performClose(nil)
                }
            }
                .keyboardShortcut("w")
            if let link = session?.linkedImage {
                Button("Save Back to \(link.fileName)") { session?.saveLinkedImage() }
                    .keyboardShortcut("s")
                Button("Save a Glimmer Copy…") { session?.saveGlimmerCopy() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            } else if let broken = session?.brokenLink {
                // Was linked, and the file can't be reached: Save explains; it never becomes Save As.
                Button("Save Back to \(broken.link.fileName)") { session?.explainBrokenLink() }
                    .keyboardShortcut("s")
                Button("Save a Glimmer Copy…") { session?.saveGlimmerCopy() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
            } else {
                Button("Save") { Self.send("saveDocument:") }
                    .keyboardShortcut("s")
                Button("Duplicate") { Self.send("duplicateDocument:") }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Rename…") { Self.send("renameDocument:") }
                Button("Move To…") { Self.send("moveDocument:") }
                Menu("Revert To") {
                    Button("Last Saved Version") { Self.send("revertDocumentToSaved:") }
                    Button("Browse All Versions…") { Self.send("browseDocumentVersions:") }
                }
            }
            Divider()
            // Edits of files from Flimmer or Jämmer that are kept and not open now (closed with Keep for Later).
            Button("Linked Files Waiting…") { DocumentOpener.shared.showLinkedWaiting() }
        }
        // The system items read just "Undo"/"Redo"; these name the step (from the
        // document's history) and still go through the responder chain, so text
        // fields keep their own undo.
        CommandGroup(replacing: .undoRedo) {
            let editingText = NSApp.keyWindow?.firstResponder is NSText
            let document = session?.document
            let index = document?.historyIndex ?? 0, history = document?.history ?? []
            Button(editingText || index == 0 ? String(localized: "Undo")
                   : String(localized: "Undo \(UndoName.forMenu(String(localized: String.LocalizationValue(history[index - 1])), language: UndoName.appLanguage))")) {
                if !editingText { session?.commitLiveEdit() }
                NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!editingText && index == 0)
            Button(editingText || index >= history.count ? String(localized: "Redo")
                   : String(localized: "Redo \(UndoName.forMenu(String(localized: String.LocalizationValue(history[index])), language: UndoName.appLanguage))")) {
                if !editingText { session?.commitLiveEdit() }
                NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!editingText && index >= history.count)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            items([.pasteInto])
            Divider()
            items([.fillForeground, .fillBackground, .fillPattern, .strokeSelection])
            #if GLIMMER_HEAL
            items([.healSelection])
            #endif
            Divider()
            items([.copyImageText])
            Divider()
            items([.swapColors, .defaultColors, .brushSmaller, .brushLarger])
        }
        CommandGroup(before: .toolbar) {
            items(registry.descriptors(in: .view).filter { ![.toggleRulers, .toggleGrid, .toggleSnap, .toggleNavigator, .toggleClassicLayout, .hideInterface].contains($0.id) })
            Divider()
            toggle(.hideInterface)
            toggle(.toggleClassicLayout)
            toggle(.toggleNavigator)
            toggle(.toggleRulers)
            toggle(.toggleGrid)
            toggle(.toggleSnap)
            Divider()
        }
        CommandMenu("Image") {
            Menu("Adjustments") {
                items(AdjustmentKind.allCases.map { .newAdjustment($0) })
            }
            items([.autoEnhance, .autoColor, .autoStraighten])
            Divider()
            items([.imageSize, .canvasSize])
            Divider()
            items([.duplicateDocument])
            Divider()
            items([.freeTransform, .applyTransform, .cancelTransform])
            items([.crop, .applyCrop, .cancelCrop, .suggestCrop, .trimTransparentEdges, .straightenDocument])
            Divider()
            items([.rotateRight, .rotateLeft, .rotate180, .rotateArbitrary, .flipHorizontal, .flipVertical])
            Divider()
            toggle(.toggleGammaBlending)
        }
        CommandMenu("Filter") {
            items([.repeatFilter])
            Divider()
            items([.liquify])
            Divider()
            ForEach(["Blur", "Sharpen", "Noise", "Pixelate", "Stylize", "Lens"], id: \.self) { group in
                Menu(LocalizedStringKey(group)) { items(FilterKind.allCases.filter { $0.group == group }.map { .filter($0) }) }
            }
        }
        CommandMenu("Select") {
            items(registry.descriptors(in: .select))
        }
        CommandMenu("AI") {
            items(registry.descriptors(in: .ai))
        }
        CommandMenu("Layer") {
            Menu("New") { items([.newLayer, .newGroup]) }
            Menu("New Adjustment Layer") { items(AdjustmentKind.allCases.map { .newAdjustment($0) }) }
            Menu("New Fill Layer") { items([.newSolidFill, .newGradientFill, .newPatternFill]) }
            Divider()
            items([.duplicateLayer, .layerViaCopy, .layerViaCut, .deleteLayer])
            Divider()
            items([.groupLayers, .ungroupLayers])
            Menu("Arrange") { items([.bringLayerToFront, .bringLayerForward, .sendLayerBackward, .sendLayerToBack]) }
            Menu("Align") { items(LayerAlignment.allCases.map { .align($0) }) }
            items([.flipLayerHorizontal, .flipLayerVertical])
            Divider()
            toggle(.toggleClipping)
            toggle(.toggleLockTransparency)
            Menu("Layer Mask") {
                items([.addMaskRevealAll, .addMaskHideAll])
                Divider()
                toggle(.toggleMask)
                toggle(.editMask)
                items([.deleteMask])
            }
            Menu("Smart Objects") { items([.convertToSmartObject]) }
            items([.textToLayers])
            items([.rasterizeLayer])
            Divider()
            items([.mergeDown, .mergeVisible, .flattenImage])
            #if GLIMMER_RAW
            items([.developRaw])
            #endif
            Divider()
            items([.layerStyle])
        }
    }

    @ViewBuilder
    private func items(_ ids: [CommandID]) -> some View {
        items(ids.compactMap { registry.descriptor(for: $0) })
    }

    @ViewBuilder
    private func items(_ commands: [CommandDescriptor]) -> some View {
        ForEach(commands.filter { !$0.isSystemProvided }) { command in
            Button(LocalizedStringKey(session?.menuBarTitle(for: command.id) ?? Self.restingTitle(command))) {
                // ⌘G, ⇧⌘G, ⌘E, ⌘J and ⌥⇧⌘V are macOS's own in text (ReservedKeys): while text is typed they go to it, also
                // when the item hasn't caught up with the typing yet and the key still reaches it.
                if Self.textIsEditing, let action = ReservedKeys.textAction(for: command.id) {
                    Self.sendToText(action)
                } else {
                    session?.perform(command.id)
                }
            }
            // ⌘A stays with Edit › Select All so text fields keep it; the canvas answers selectAll:.
            .keyboardShortcut(command.id == .selectAll ? nil : command.shortcut?.swiftUI)
            .disabled(isOff(command.id))
            // Why it is dimmed, as the item's tooltip (SIBLINGS.md, "Komfort").
            .help(Text(verbatim: session?.availability(command.id).reason ?? ""))
        }
    }

    /// A text field or view is being typed in (as DocumentView asks it).
    @MainActor private static var textIsEditing: Bool { NSApp.keyWindow?.firstResponder is NSTextView }

    /// Whether a menu bar item is off: it can't run, or it is one of macOS's own keys in text while text is typed, so
    /// the key reaches the text as macOS intends (ReservedKeys).
    private func isOff(_ id: CommandID) -> Bool {
        if Self.textIsEditing, ReservedKeys.textAction(for: id) != nil { return true }
        return !(session?.canPerform(id) ?? false)
    }

    /// A toggle's title with no window to ask: its first state, not the registry's slash title.
    static func restingTitle(_ command: CommandDescriptor) -> String {
        switch command.id {
        case .toggleLayersPanel: "Hide Layers"
        case .toggleClipping: "Create Clipping Mask"
        case .toggleMask: "Disable Layer Mask"
        default: command.title
        }
    }

    /// A menu item with a checkmark, or, for a toggle whose title says what it does now, that title.
    @ViewBuilder
    private func toggle(_ id: CommandID) -> some View {
        let command = registry.descriptor(for: id)!
        if session?.menuBarTitle(for: id) != nil || Self.restingTitle(command) != command.title {
            items([id])
        } else {
            checkmarkToggle(command)
        }
    }

    private func checkmarkToggle(_ command: CommandDescriptor) -> some View {
        let id = command.id
        return Toggle(LocalizedStringKey(command.title), isOn: Binding(
            get: { session?.isChecked(id) ?? false },
            set: { _ in session?.perform(id) }
        ))
        .keyboardShortcut(command.shortcut?.swiftUI)
        .disabled(!(session?.canPerform(id) ?? false))
        .help(Text(verbatim: session?.availability(id).reason ?? ""))
    }
}

extension KeyShortcut {
    var swiftUI: KeyboardShortcut {
        var mods: EventModifiers = []
        if modifiers.contains(.command) { mods.insert(.command) }
        if modifiers.contains(.shift) { mods.insert(.shift) }
        if modifiers.contains(.option) { mods.insert(.option) }
        if modifiers.contains(.control) { mods.insert(.control) }
        return KeyboardShortcut(KeyEquivalent(key), modifiers: mods)
    }
}
