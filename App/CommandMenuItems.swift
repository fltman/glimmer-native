import GlimmerCore
import SwiftUI

/// A context menu's item from the command registry: the menu bar's title (or its current form for a
/// toggle), its shortcut, and its enabling, for the layer it is about (SIBLINGS.md, "Komfort": a
/// context menu offers the menu bar's items, with the same enabling, titles and shortcuts).
struct CommandMenuButton: View {
    let session: EditorSession
    let id: CommandID
    /// The layer the menu was opened on; it becomes the active layer before the command runs.
    var layerID: UUID? = nil

    var body: some View {
        let descriptor = CommandRegistry.standard.descriptor(for: id)
        Button(LocalizedStringKey(session.contextTitle(for: id, layerID: layerID) ?? descriptor?.title ?? id.rawValue)) {
            if let layerID { session.setActiveLayer(layerID) }
            session.perform(id)
        }
        .keyboardShortcut(descriptor?.shortcut?.swiftUI)
        .disabled(!session.canPerform(id, onLayer: layerID))
        .help(Text(verbatim: session.availability(id, onLayer: layerID).reason ?? ""))
    }
}

/// Several registry items, `nil` for a divider.
struct CommandMenuItems: View {
    let session: EditorSession
    let ids: [CommandID?]
    var layerID: UUID? = nil

    var body: some View {
        ForEach(Array(ids.enumerated()), id: \.offset) { _, id in
            if let id { CommandMenuButton(session: session, id: id, layerID: layerID) } else { Divider() }
        }
    }
}

extension EditorSession {
    /// The current title of a toggle ("Release Clipping Mask" on a clipped layer), where the menu bar
    /// has one title for both states. Nil: the registry's title.
    func contextTitle(for id: CommandID, layerID: UUID? = nil) -> String? {
        let layer = layerID.flatMap { state.layer(id: $0) } ?? activeLayer
        switch id {
        case .toggleClipping: return layer?.isClipped == true ? "Release Clipping Mask" : "Create Clipping Mask"
        case .toggleMask: return layer?.mask?.isEnabled == false ? "Enable Layer Mask" : "Disable Layer Mask"
        case .rasterizeLayer: return layer?.isGroup == true ? "Merge Group" : nil
        // Out of the Select menu, where "All" and "Inverse" say enough, the menu says what it selects.
        case .selectAll: return "Select All"
        case .invertSelection: return "Select Inverse"
        case .selectSubject: return "Select Subject"
        default: return nil
        }
    }

    /// The layer row's context menu: the Layer menu's commands for that layer.
    static let layerMenu: [CommandID?] = [
        .duplicateLayer, .layerViaCopy, nil,
        .groupLayers, .ungroupLayers, nil,
        .bringLayerToFront, .bringLayerForward, .sendLayerBackward, .sendLayerToBack, nil,
        .toggleClipping, .addMaskRevealAll, .toggleMask, .editMask, .deleteMask, nil,
        .convertToSmartObject, .rasterizeLayer, .layerStyle, nil,
        .mergeDown, .mergeVisible, nil,
        .deleteLayer,
    ]

    /// The canvas's context menu, by what is under the pointer and whether there is a selection.
    func canvasMenu(onGuide: Bool) -> [CommandID?] {
        var ids: [CommandID?] = []
        if state.selection != nil {
            ids += [.deselect, .invertSelection, .featherSelection, nil,
                    .layerViaCopy, .copy, .cut, .fillForeground, .clearPixels, nil,
                    .healSelection, .aiRemoveObject, nil]
        } else {
            ids += [.selectAll, .selectSubject, nil]
        }
        ids += [.freeTransform, .layerStyle, .duplicateLayer, .mergeDown, nil]
        if onGuide || !state.aids.guides.isEmpty { ids += [.clearGuides] }
        while ids.last == .some(nil) { ids.removeLast() }
        return ids
    }
}
