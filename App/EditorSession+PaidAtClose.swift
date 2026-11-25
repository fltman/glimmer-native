import AppKit
import GlimmerCore
import GlimmerRender

/// Paid results are kept only while the window is open (COMFORT.md 59). One that is no longer in the image (undone,
/// deleted) is said before the window closes or Glimmer quits, never lost without a word: added back as hidden
/// layers, saved as PNG files, or let go knowingly.
extension AIController {
    /// Paid jobs whose result is in no layer of the document now.
    var paidResultsOutsideDocument: [Job] {
        let ids = Set(session.state.allLayers.map(\.id))
        return jobs.filter { $0.paid && $0.result != nil && $0.resultLayerIDs.isDisjoint(with: ids) }
    }
}

extension EditorSession {
    /// Asks about paid results outside the image, if there are any, and then calls `proceed` unless the person
    /// cancels. Cancel is the default (Return) and Esc cancels too; the button that lets them go takes no key.
    func askAboutPaidResults(cancelled: (@MainActor () -> Void)? = nil, then proceed: @escaping @MainActor () -> Void) {
        // Answered a moment ago for this same close (the close goes on through the button's handler again): not twice.
        if let answered = paidQuestionAnsweredAt, Date().timeIntervalSince(answered) < 3 {
            paidQuestionAnsweredAt = nil
            return proceed()
        }
        let outside = ai.paidResultsOutsideDocument
        guard !outside.isEmpty, let window = canvasWindow else { return proceed() }
        let alert = NSAlert()
        alert.messageText = outside.count == 1
            ? String(localized: "1 paid result isn't in the image and will disappear when it closes.")
            : String(localized: "\(outside.count) paid results aren't in the image and will disappear when it closes.")
        alert.informativeText = String(localized: "They were paid for, then undone or deleted. Add them as hidden layers to keep them in the document, or save them as PNG files.")
        let cancel = alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Add as Hidden Layers"))
        alert.addButton(withTitle: String(localized: "Save as PNG Files…"))
        let letGo = alert.addButton(withTitle: String(localized: "Close Without Them"))
        letGo.hasDestructiveAction = true
        letGo.keyEquivalent = ""
        // NSAlert gives a button titled "Cancel" Esc instead of Return; Return is set back here, Esc comes from the monitor.
        cancel.keyEquivalent = "\r"
        // Return (the first button's key) and Esc both answer Cancel, in every language.
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak alert] event in
            guard let alert, event.window === alert.window, event.keyCode == 53 else { return event }
            cancel.performClick(nil)
            return nil
        }
        // The close goes on only once this sheet is gone: started inside its handler, the system's own question about
        // saving the changed document found a sheet still on the window and the window closed without it.
        let goOn: @MainActor () -> Void = { DispatchQueue.main.async { MainActor.assumeIsolated { proceed() } } }
        alert.beginSheetModal(for: window) { [weak self] response in
            if let escape { NSEvent.removeMonitor(escape) }
            MainActor.assumeIsolated {
                guard let self else { return }
                let chosen = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
                if (1...3).contains(chosen) { self.paidQuestionAnsweredAt = Date() }
                switch chosen {
                case 1:
                    self.addPaidResultsAsHiddenLayers(outside)
                    goOn()   // the document has changed now: the system asks about saving it as for any edit
                case 2:
                    self.savePaidResultsAsPNG(outside, then: goOn, cancelled: cancelled)
                case 3:
                    goOn()
                default:
                    cancelled?()
                }
            }
        }
    }

    /// The results as hidden layers on top, in one step.
    func addPaidResultsAsHiddenLayers(_ jobs: [AIController.Job]) {
        let placed = jobs.compactMap { job -> (job: UUID, layer: Layer)? in
            guard var layer = job.result else { return nil }
            layer.id = UUID()
            layer.isVisible = false
            return (job.id, layer)
        }
        guard !placed.isEmpty else { return }
        edit(stepName("Add Paid Results as Hidden Layers")) { state in
            for p in placed { state.layers.append(p.layer) }
        }
        // They are in the image now: the question isn't asked again as the window goes on closing.
        for p in placed { ai.noteResult(of: p.job, placedAs: p.layer.id) }
    }

    /// The results as PNG files in a folder the person picks (the document's own folder when it has one).
    func savePaidResultsAsPNG(_ jobs: [AIController.Job], then proceed: @escaping @MainActor () -> Void, cancelled: (@MainActor () -> Void)?) {
        guard let window = canvasWindow else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Save Here")
        panel.message = String(localized: "Choose where to save the paid results as PNG files.")
        if let folder = NSDocumentController.shared.document(for: window)?.fileURL?.deletingLastPathComponent() { panel.directoryURL = folder }
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard let self, response == .OK, let folder = panel.url else { cancelled?(); return }
                let access = folder.startAccessingSecurityScopedResource()
                defer { if access { folder.stopAccessingSecurityScopedResource() } }
                do {
                    let metal = try self.ai.metal
                    for job in jobs {
                        guard let layer = job.result else { continue }
                        var single = DocumentState(width: self.state.width, height: self.state.height, layers: [layer])
                        single.blendSpace = self.state.blendSpace
                        let image = try ImageExporter.flattenedSRGB(single, context: metal)
                        let data = try ImageExporter.encode(image, options: ExportOptions(format: .png))
                        let base = SafeFileName.make("\(self.documentName) – \(layer.name)", fallback: String(localized: "Paid result"))
                        var url = folder.appending(path: base + ".png")
                        var n = 2
                        while FileManager.default.fileExists(atPath: url.path) { url = folder.appending(path: "\(base) \(n).png"); n += 1 }
                        try data.write(to: url, options: .atomic)
                    }
                    proceed()
                } catch {
                    self.report(error)   // the window stays open: nothing is let go when a file couldn't be written
                    cancelled?()
                }
            }
        }
    }
}
