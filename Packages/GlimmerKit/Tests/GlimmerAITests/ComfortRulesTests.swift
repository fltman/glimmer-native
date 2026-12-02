import Foundation
import Testing

/// Comfort block 1 (SIBLINGS.md, "Komfort"), held by reading the app's code as the other source checks do:
/// one gesture is one undo step, a cancelled dialog leaves none, view state is never a step, AI results
/// that land after a wait are steps of their own, typed text is never lost, and a plain stroke never
/// grabs a guide.
@Suite struct ComfortRulesTests {
    static func source(_ name: String) throws -> String { try PaidQuestionTests.source(name) }

    @Test func aHeldSliderOrAnOpenDialogIsOneStep() throws {
        let session = try Self.source("EditorSession.swift")
        let live = try #require(PaidQuestionTests.functions(session).first { $0.name == "live" })
        #expect(live.body.contains("guard liveHolds == 0 else { return }"), "a quiet pause commits a held live edit")
        let revert = try #require(PaidQuestionTests.functions(session).first { $0.name == "revertLiveEdit" })
        #expect(revert.body.contains("liveHolds = 0"))
        let slider = try Self.source("PropertiesPanel.swift")
        #expect(slider.contains("liveGesture?(editing)"), "ParameterSlider doesn't say when a drag begins and ends")
        #expect(try Self.source("DocumentView.swift").contains(".environment(\\.liveGesture"))
        #expect(try Self.source("LayersPanel.swift").contains("session.holdLiveEdit(editing)"), "the opacity slider splits a paused drag")
        let style = try Self.source("LayerStyleSheet.swift")
        #expect(style.contains("session.holdLiveEdit(true)") && style.contains("session.holdLiveEdit(false)"))
        #expect(style.contains("session.revertLiveEdit(to: original)"), "Cancel in Layer Style must leave no step")
        let options = try Self.source("ToolOptionsBar.swift")
        #expect(!options.contains("apply { $0.color ="), "the text colour well makes a step per tick")
        let pen = try Self.source("EditorSession+Paths.swift")
        #expect(pen.contains("live(\"Edit Path\") { $0.paths.append(path) }") && pen.contains("updatePath(live: true) { path in"), "a pen click and its drag are two steps")
        let nudge = try #require(PaidQuestionTests.functions(session).first { $0.name == "nudgeActiveLayer" })
        #expect(nudge.body.contains("live(\"Nudge\", movesPixels: true)"), "every arrow-key repeat is its own step")
    }

    @Test func viewStateIsNeverAnUndoStep() throws {
        let session = try Self.source("EditorSession.swift")
        for id in ["toggleRulers", "toggleGrid", "toggleSnap"] {
            let range = try #require(session.range(of: "        case .\(id):\n"))
            let next = session[range.upperBound...].prefix { $0 != "\n" }
            #expect(next.contains("setViewState") && !next.contains("edit("), "\(id) is an undo step")
        }
    }

    @Test func aiResultsThatLandAfterAWaitAreStepsOfTheirOwn() throws {
        for (file, names) in [("AIController.swift", ["Expand", "Remove Background", "Select Subject", "Harmonize", "Lens Blur", "Magic Select"]),
                              ("AIController+Smart.swift", ["Auto Enhance", "Auto Color", "Select People", "Select Sky", "Image Text to Layers"])] {
            let text = try Self.source(file)
            for line in text.split(separator: "\n") where line.contains("document.edit(\"") {
                guard let name = names.first(where: { line.contains("document.edit(\"\($0)\"") }) else { continue }
                #expect(line.contains("separateStep: true"), "\(file): \(name) merges with the step before it")
            }
        }
    }

    @Test func typedTextIsNeverLost() throws {
        let panel = try Self.source("AIPanel.swift")
        #expect(panel.contains("if ai.ask(text) { text = \"\" }"), "the Assistant's field is cleared although nothing was sent")
        let palette = try Self.source("CommandPalette.swift")
        #expect(palette.contains("static func canAsk(_ session: EditorSession) -> Bool"))
        #expect(palette.contains("if case .ask = row, !Palette.canAsk(session) { return }"), "the omnibar drops a request while the assistant is busy")
        #expect(palette.contains("if case .ask = rows[index], !Palette.canAsk(session) { return }"), "the palette drops a request while the assistant is busy")
        #expect(palette.contains("guard !text.isEmpty, Palette.canAsk(session) else { return .handled }"), "⌘Return in the omnibar drops a request while busy")
    }

    @Test func onlyTheMoveToolOrCommandGrabsAGuide() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("tool == .move || (command && tool != .hand)"))
        #expect(canvas.contains("Self.grabsGuide(tool: session.effectiveTool, command: event.modifierFlags.contains(.command)), let g = hitGuide(at: p)"))
    }

    /// Block 2: the canvas shows the pointer of the zone under it, from the same zones a press uses, and a
    /// press never applies a transform.
    @Test func thePointerAndThePressAskTheSameZones() throws {
        let transform = try Self.source("EditorSession+Transform.swift")
        let press = try #require(PaidQuestionTests.functions(transform).first { $0.name == "transformMouseDown" })
        #expect(press.body.contains("HandleZones.zone(of:"), "Free Transform's press doesn't use the zones the pointer shows")
        #expect(!press.body.contains("commitTransform") && !press.body.contains("applyTransform"), "a press can apply the transform")
        #expect(!transform.contains("applyTransformFromClick"))
        let crop = try Self.source("EditorSession+Crop.swift")
        #expect(crop.contains("switch HandleZones.zone(of: doc, corners: Self.cropCorners(r)"))
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("session.hoverPoint = p\n        pointer(at: p, command: event.modifierFlags.contains(.command)).set()"), "moving over the canvas doesn't update the pointer")
        let start = try #require(canvas.range(of: "private func pointer(at p: SIMD2<Double>, command: Bool) -> NSCursor {"))
        let end = try #require(canvas.range(of: "\n    }\n", range: start.upperBound..<canvas.endIndex))
        let pointer = canvas[start.upperBound..<end.lowerBound]
        #expect(pointer.contains("session.transformZone(at:") && pointer.contains("session.cropZone(at:") && pointer.contains("hitGuide(at: p)") && pointer.contains("rulersVisible"))
    }

    /// Block 3: context menus offer the menu bar's commands (one menu per row, from the registry, with the
    /// same enabling and shortcuts), the canvas has one, and so do History, Paths and Channels.
    @Test func contextMenusComeFromTheRegistry() throws {
        let layers = try Self.source("LayersPanel.swift")
        // The row's own part (mainRow) has no menu of its own: two menus on one row hid one of them (Rename…).
        let main = try #require(layers.range(of: "private var mainRow: some View {"))
        let mainEnd = try #require(layers.range(of: "\n    }\n", range: main.upperBound..<layers.endIndex))
        #expect(!layers[main.upperBound..<mainEnd.lowerBound].contains(".contextMenu"), "a layer row has more than one context menu")
        #expect(layers.contains("CommandMenuItems(session: session, ids: EditorSession.layerMenu, layerID: layer.id)"))
        #expect(layers.contains("Button(\"Rename…\")"))
        #expect(layers.contains(".onDeleteCommand"), "⌫ in the Layers list does nothing")
        let items = try Self.source("CommandMenuItems.swift")
        #expect(items.contains(".keyboardShortcut(descriptor?.shortcut?.swiftUI)") && items.contains(".disabled(!session.canPerform(id, onLayer: layerID))"))
        for id in [".mergeDown", ".mergeVisible", ".layerViaCopy", ".groupLayers", ".bringLayerForward", ".editMask"] {
            #expect(items.contains(id), "the layer menu lacks \(id)")
        }
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("override func menu(for event: NSEvent) -> NSMenu?") && canvas.contains("session.canvasMenu(onGuide:"), "the canvas has no context menu")
        #expect(canvas.contains("item.isEnabled = available.enabled"))
        #expect(canvas.contains("if event.modifierFlags.contains(.control), let menu = menu(for: event)"), "Control-click doesn't open the canvas menu")
        for panel in ["HistoryPanel.swift", "PathsPanel.swift", "ChannelsPanel.swift"] {
            #expect(try Self.source(panel).contains(".contextMenu"), "\(panel) rows have no context menu")
        }
    }

    /// COMFORT.md 60 (Jämmer 1865d97): Return never starts what costs or destroys, and Esc cancels in both
    /// languages, NSAlert included (it gives Esc only to a button titled exactly "Cancel" in English).
    @Test func returnNeverPaysAndEscapeAlwaysCancels() throws {
        for (name, text) in try PaidQuestionTests.allSources() {
            let lines = text.components(separatedBy: "\n")
            for (i, line) in lines.enumerated() {
                let costly = ["Button(\"Run\")", "Button(\"Send\")", "\"I Know, Send\"", "Button(\"Discard\"", "Button(\"Move to Trash\"", "Button(\"Delete"]
                guard costly.contains(where: line.contains) else { continue }
                let next = lines[i..<min(i + 3, lines.count)].joined(separator: "\n")
                #expect(!next.contains(".keyboardShortcut(.defaultAction)"), "\(name):\(i + 1): Return answers a button that costs or destroys")
            }
            // Every NSAlert with a Cancel button wires Esc to it explicitly.
            if text.contains("NSAlert()"), text.contains("withTitle: String(localized: \"Cancel\")") {
                // Either the helper, or (where Cancel also takes Return, as Esc's NSAlert default would remove it) an Esc monitor.
                let helper = text.contains("alert.escapeCancels(alert.addButton(withTitle: String(localized: \"Cancel\")))")
                let monitor = text.contains("event.keyCode == 53") && text.contains("cancel.performClick(nil)")
                #expect(helper || monitor, "\(name): Esc doesn't reach Cancel in Swedish")
            }
        }
        let view = try Self.source("DocumentView.swift")
        #expect(!view.contains("Button(\"Send\") { notice.proceed?() }"), "the first-use question for a paid text service is an alert, where Return sends")
        #expect(view.contains("TextNoticeSheet(notice: notice)"))
    }

    /// Block 4: a disabled command says why (menus, context menus, the canvas menu, ⌘K, and at run time),
    /// and planning can be stopped, with Stop on a plan stopping only its own jobs.
    @Test func aDisabledCommandSaysWhyAndPlanningCanBeStopped() throws {
        let session = try Self.source("EditorSession.swift")
        #expect(session.contains("func availability(_ id: CommandID, in s: DocumentState) -> (enabled: Bool, reason: String?)"))
        #expect(session.contains("func canPerform(_ id: CommandID, in s: DocumentState) -> Bool { availability(id, in: s).enabled }"), "canPerform and the reason can disagree")
        let perform = try #require(session.range(of: "    func perform(_ id: CommandID) {"))
        #expect(session[perform.upperBound...].prefix(400).contains("showToast(reason)"), "a command that became unavailable stays silent")
        #expect(try Self.source("AppCommands.swift").contains(".help(Text(verbatim: session?.availability(command.id).reason ?? \"\"))"), "menu items don't say why they are dimmed")
        #expect(try Self.source("CommandMenuItems.swift").contains("availability(id, onLayer: layerID).reason"))
        #expect(try Self.source("CanvasView.swift").contains("item.toolTip = available.reason"))
        let palette = try Self.source("CommandPalette.swift")
        #expect(palette.contains("reason: Palette.reason(row, session: session)") && palette.contains("if let why = reason(row, session: session) { session.showToast(why) }"), "⌘K beeps instead of saying why")
        let agent = try Self.source("AIController+Agent.swift")
        #expect(agent.contains("func stopPlanning()") && agent.contains("job.planID == messageID"), "Stop on a plan stops jobs it didn't start")
        #expect(try Self.source("AIPanel.swift").contains("Button(\"Stop\") { ai.stopPlanning() }"), "planning can't be stopped")
    }

    /// Block 5: Swedish everywhere (the palette's categories, undo names, plurals from the catalogue),
    /// hover feedback, a visible snap line, Esc cancels a drag, and image drops land where they fall.
    @Test func swedishHoverSnapEscAndDrops() throws {
        let palette = try Self.source("CommandPalette.swift")
        #expect(palette.contains("Text(verbatim: Palette.shownSubtitle(item.subtitle).uppercased())"), "the palette's category column is English in Swedish")
        #expect(!palette.contains("Text(item.subtitle"))
        for (name, text) in try PaidQuestionTests.allSources() {
            for line in text.split(separator: "\n") where line.contains("Text($0.rawValue.capitalized)") {
                Issue.record("\(name): a raw value is shown untranslated: \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: PaidQuestionTests.app.appending(path: "Localizable.xcstrings"))) as? [String: Any]
        let strings = try #require(catalog?["strings"] as? [String: Any])
        for key in ["%lld images", "Process %lld Images", "%lld blurry"] {
            let loc = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            for lang in ["en", "sv"] {
                let plural = ((loc?[lang] as? [String: Any])?["variations"] as? [String: Any])?["plural"] as? [String: Any]
                #expect(plural?["one"] != nil && plural?["other"] != nil, "\(key) has no \(lang) plural forms (\"1 images\")")
            }
        }
        for key in ["Hide Layer", "Show Layer", "Edit %@", "Tool"] {
            #expect(((strings[key] as? [String: Any])?["localizations"] as? [String: Any])?["sv"] != nil, "\(key) has no Swedish")
        }
        #expect(try Self.source("Theme.swift").contains("struct HoverHighlight: ViewModifier"))
        #expect(palette.contains(".onHover { if $0 { selection = index } }"), "the pointer doesn't move the palette's highlight")
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("for line in session.snapLines") && canvas.contains("session.snapLines = []"), "snapping draws no line")
        #expect(canvas.contains("if event.keyCode == 53, let d = drag, cancelDrag(d) { return }"), "Esc doesn't cancel a drag")
        #expect(canvas.contains("session.place(from: sender.draggingPasteboard, centredAt:"), "a dropped image doesn't land where it is dropped")
        #expect(canvas.contains("showDropTarget(ok)"), "a drop has no marker")
        #expect(try Self.source("DocumentView.swift").contains("WindowImageDrop(session: session)"), "images can only be dropped on the canvas")
    }

    /// Block 6: number fields update as you type and take the arrow keys, the filter panel has value
    /// fields and a working Preview switch and doesn't run the filter twice, exports suggest the document's
    /// name in the folder used last, Batch Process remembers itself, and removing a model asks.
    @Test func numbersFiltersExportsBatchAndRemove() throws {
        let field = try Self.source("NumberField.swift")
        #expect(field.contains("onKeyPress(keys: [.upArrow, .downArrow]") && field.contains("if let v = Int(text.trimmingCharacters(in: .whitespaces)) { value = v }"))
        for sheet in ["ImageSizeSheet.swift", "CanvasSizeSheet.swift", "NewDocumentView.swift", "ExportSheet.swift"] {
            #expect(!(try Self.source(sheet)).contains("value: $width, format:"), "\(sheet) has a size field that commits only on Return")
            #expect((try Self.source(sheet)).contains("NumberField("), "\(sheet) doesn't use NumberField")
        }
        let filters = try Self.source("EditorSession+Filters.swift")
        #expect(filters.contains("func hideFilterPreview()") && filters.contains("if let base = smartFilterPreviewBase { document.state = base }"), "Preview off leaves a smart filter showing")
        #expect(filters.contains("if let p = filterPreviewResult, p.settings == settings"), "OK runs the filter a second time")
        #expect(!filters.contains("let result = try engine.apply(settings, to: layer.tiles"), "OK runs the filter on the main thread")
        #expect(try Self.source("ToolOptionsBar.swift").contains("session.hideFilterPreview()"))
        #expect(try Self.source("DocumentView.swift").contains(".offset(filterPanelOffset)"), "the filter panel can't be moved")
        let session = try Self.source("EditorSession.swift")
        #expect(!session.contains("\"Untitled.\\(ext)\""), "an export suggests Untitled")
        #expect(session.contains("panel.nameFieldStringValue = \"\\(exportBaseName).\\(ext)\"") && session.contains("\"export.folder.\\(kind)\""))
        #expect(!(try Self.source("PSDExportSheet.swift")).contains("Untitled.psd"))
        let batch = try Self.source("BatchSheet.swift")
        #expect(batch.contains(".onAppear(perform: loadRemembered)") && batch.contains("bookmarkData(options: .withSecurityScope"), "Batch Process forgets its settings")
        #expect(batch.contains("Button(\"Remove from List\")") && batch.contains(".onDeleteCommand"), "a single file can't be removed from the batch")
        #expect(batch.contains("Button(\"Stop\") { runner.cancel() }"))
        #expect(batch.contains("Text(verbatim: processBlocker)"), "Process is greyed without saying why")
        let settings = try Self.source("SettingsView.swift")
        #expect(settings.contains("Button(\"Remove…\", role: .destructive) { removing = model }") && !settings.contains("try? await ModelStore.shared.remove(model)"), "Remove model doesn't ask, or swallows its error")
    }

    /// Block 7: tooltips with shortcuts, Reduce Motion, menu titles that say what they do, second shortcuts
    /// anywhere in the window, Reselect, handles reachable at the window's edge, and AI waits that end.
    @Test func polish() throws {
        #expect(try Self.source("CommandMenuItems.swift").contains("func commandHelp(_ title: String, _ id: CommandID) -> Text"))
        #expect(try Self.source("NavigatorView.swift").contains(".help(commandHelp(\"Zoom In\", .zoomIn))"))
        #expect(try Self.source("LayersPanel.swift").contains(".help(commandHelp(title, id))"))
        #expect(try Self.source("CanvasView.swift").contains("!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion"), "the marching ants ignore Reduce Motion")
        #expect(try Self.source("DocumentView.swift").contains(".transition(reduceMotion ? .opacity"))
        let commands = try Self.source("AppCommands.swift")
        #expect(commands.contains("session?.menuBarTitle(for: command.id) ?? Self.restingTitle(command)"), "a toggle shows a slash title")
        #expect(try Self.source("DocumentView.swift").contains(".keyboardShortcut(\"=\", modifiers: .command)"), "⌘= works only on the canvas")
        #expect(try Self.source("EditorSession.swift").contains("edit(\"Reselect\") { $0.selection = last }"))
        #expect(try Self.source("CanvasView.swift").contains("override var mouseDownCanMoveWindow: Bool { false }"), "a press under the title bar moves the window")
        #expect(try Self.source("EditorSession+Transform.swift").contains("reach: { self.reachableHandle($0) }"), "a handle on the window's edge can't be grabbed")
        #expect(try Self.source("EditorSession+Crop.swift").contains("reachableHandle($0, world: c.world, local: c.local)"))
        #expect(try Self.source("HistoryPanel.swift").contains(".onChange(of: document.historyIndex)"), "History doesn't follow Undo")
        #expect(try Self.source("LayersPanel.swift").contains("proxy.scrollTo(id)"), "the layers list doesn't follow the active layer")
        let agent = try Self.source("AIController+Agent.swift")
        #expect(!agent.contains("try? await AgentPlanner.suggestions"), "Suggest Edits fails silently")
        #expect(try Self.source("AIController.swift").contains("self?.isPreparingLensBlur = false"), "a cancelled Lens Blur stays stuck")
        #expect(!(try Self.source("AIPanel.swift")).contains("ForEach(ai.messages.suffix(10))"), "the chat hides older messages for good")
    }

    /// Opacity can be typed and set with the digit keys; ⌥-click on an eye shows only that layer.
    @Test func opacityAndSolo() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("if let digit = key.wholeNumberValue, !mods.contains(.shift)") && canvas.contains("percent = last.value * 10 + digit"))
        let layers = try Self.source("LayersPanel.swift")
        #expect(layers.contains("NumberField(title: \"Opacity\"") && layers.contains("session.toggleSoloVisibility(layer.id)"))
        #expect(try Self.source("EditorSession.swift").contains("edit(\"Show Only This Layer\")"))
    }

    /// Live readouts while dragging: size, offset, angle, and a marquee's size.
    @Test func liveReadouts() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("case .scale: readout = (") && canvas.contains("case .move(_, let start):") && canvas.contains("} else if let m = session.marquee {"))
        let transform = try Self.source("EditorSession+Transform.swift")
        #expect(transform.contains("let left = max(inset + ruler, chrome && showTools ? 104 : 0)"), "handles hide under the floating tools")
    }

    /// COMFORT.md 31 and 77: a pending live step (slider, nudge) is recorded before any other change and
    /// before Undo/Redo, a live gesture keeps its layer when another becomes active, and the canvas text
    /// editor's typing steps leave the window's UndoManager with it.
    @Test func undoNamesWhatItUndoes() throws {
        let document = try Self.source("GlimmerDocument.swift")
        #expect(document.contains("willChange?()\n        let before = state"), "an edit from an AI job can be swept into a pending slider step")
        let session = try Self.source("EditorSession.swift")
        #expect(session.contains("document.willChange = {") && session.contains("liveLayerTarget = id"))
        #expect(session.contains("func undo() { commitLiveEdit(); undoManager?.undo() }"))
        let commands = try Self.source("AppCommands.swift")
        #expect(commands.contains("if !editingText { session?.commitLiveEdit() }\n                NSApp.sendAction(Selector((\"undo:\"))"), "⌘Z undoes the step before a pending nudge")
        #expect(try Self.source("CanvasView.swift").contains("removeAllActions(withTarget: editor)"))
        #expect(!(try Self.source("HistoryPanel.swift")).contains("undoManager?.undo()"))
    }

    /// COMFORT.md 57: what was typed in the AI panel or the selection bar survives switching panels and Deselect.
    @Test func draftsSurvive() throws {
        let panel = try Self.source("AIPanel.swift")
        for key in ["assistant", "generate.prompt", "fill.prompt", "expand.prompt", "relight.environment"] {
            #expect(panel.contains("ai.drafts[\"\(key)\", default: \"\"]"), "\(key) is kept in the view and lost on a switch")
        }
        #expect(!panel.contains("@State private var prompt = \"\""))
        let bar = try Self.source("SelectionBar.swift")
        #expect(bar.contains("session.ai.drafts[\"selection.prompt\"") && bar.contains("if session.ai.paidQuestion == nil { prompt = \"\" }"))
    }

    /// COMFORT.md 72 and 59: small deletes offer Undo; a paid result can be added again without paying.
    @Test func nothingMadeOrPaidForIsLost() throws {
        #expect(try Self.source("ToolOptionsBar.swift").contains("store.restore(preset, at: index)"), "a deleted brush preset can't be brought back")
        #expect(try Self.source("AIPanel.swift").contains("ai.savedActions.insert(action, at: min(index, ai.savedActions.count))"), "a deleted action can't be brought back")
        #expect(try Self.source("DocumentView.swift").contains("UserDefaults.standard.set(before, forKey: \"swatches.saved\")"), "a removed swatch can't be brought back")
        #expect(try Self.source("DocumentView.swift").contains("Button(LocalizedStringKey(session.toastActionTitle)) { session.undoToast() }"))
        let ai = try Self.source("AIController.swift")
        #expect(ai.contains("jobs[i].result = layer") && ai.contains("func addAgain(_ jobID: UUID)"), "a paid result is lost after undo and one more edit")
        #expect(try Self.source("AIPanel.swift").contains("ai.addAgain(job.id)"))
    }

    /// COMFORT.md 62, 63, 50, 51, 52, 65, 42, 43, 55, 56.
    @Test func secondRowOfPatterns() throws {
        let session = try Self.source("EditorSession.swift")
        #expect(session.contains("aiFocusRequest = (section, UUID())"), "a shortcut opens an AI section without the caret in its field")
        let panel = try Self.source("AIPanel.swift")
        #expect(panel.components(separatedBy: "ai.session.aiFocusRequest?.section == .").count - 1 >= 4)
        #expect(panel.components(separatedBy: "// Return asks to run").count - 1 == 3, "Return does nothing in Generate, Fill or Expand")
        #expect(panel.contains("Button(\"Try Again\", action: retry)"))
        let ai = try Self.source("AIController.swift")
        #expect(ai.contains("job.retry = { [weak self] in self?.run(paid: paid, asks: asks, title, work, apply: apply, ended: ended) }"))
        #expect(ai.contains("if jobs.contains(where: { $0.status == .running && $0.title == title })"), "a second click starts the same job twice")
        #expect(try Self.source("ModelDownloadSheet.swift").contains("ProgressView(value: fraction > 0 ? fraction : nil)"))
        #expect(try Self.source("PropertiesPanel.swift").contains(".onTapGesture(count: 2) { reset() }"), "a slider can't be reset")
        #expect(try Self.source("ImportReportSheet.swift").contains(".keyboardShortcut(.cancelAction)"))
        #expect(try Self.source("PathsPanel.swift").contains(".onExitCommand { renaming = nil }"))
        let options = try Self.source("ToolOptionsBar.swift")
        #expect(options.contains("DecimalField(title:") && !options.contains("Button(\"Cancel\") { session.cancelTransform(); session.tool = .move }\n                .keyboardShortcut(.cancelAction)"), "Esc in the W field cancels the transform")
        #expect(session.contains("actionTitle: \"Show in Finder\") {\n                        NSWorkspace.shared.activateFileViewerSelecting([url])"), "Export Web Project gives no receipt")
    }

    /// Found in the GUI check after 10b5ca2: a press in the hidden title bar's band moved the window (the
    /// top ruler sat there), and ⌫ in the Layers list did nothing once the list was inside a ScrollViewReader.
    /// Also COMFORT.md 49 (Ollama: asking, error, not running) and 68 (Open Settings… lands on AI).
    @Test func guiCheckFindings() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("controller.titlebarInset = max(0, Double(canvasTop - window.contentLayoutRect.maxY))"))
        #expect(!canvas.contains("p.y < 18"), "a ruler test still assumes the ruler starts at the top edge")
        let layers = try Self.source("LayersPanel.swift")
        let delete = try #require(layers.range(of: ".onDeleteCommand {"))
        let readerEnd = try #require(layers.range(of: "proxy.scrollTo(id) } }"))
        let overlay = try #require(layers.range(of: "if session.state.layers.isEmpty {"))
        #expect(delete.lowerBound > readerEnd.lowerBound && delete.lowerBound < overlay.lowerBound)
        #expect(layers[readerEnd.upperBound..<delete.lowerBound].components(separatedBy: "\n        }\n").count == 1, "onDeleteCommand sits outside the list")
        let settings = try Self.source("SettingsView.swift")
        #expect(settings.contains("@State private var checkingLocal = true") && !settings.contains("if let models = try? await OllamaTextModel.installed"))
        #expect(try Self.source("DocumentView.swift").contains("UserDefaults.standard.set(\"ai\", forKey: SettingsView.tabKey); openSettings()"))
    }

    /// COMFORT.md 47, 48, 76, 69, 71, 35.
    @Test func thirdRowOfPatterns() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("if session.paintRefusal != nil { return .operationNotAllowed }"), "painting an unpaintable layer shows the crosshair, then an alert")
        #expect(!(try Self.source("EditorSession+Tools.swift")).contains("errorMessage = layer.isGroup || layer.isAdjustment"))
        let layers = try Self.source("LayersPanel.swift")
        #expect(layers.contains(".draggable(LayerReference(id: layer.id))") && !layers.contains("for: String.self"), "a layer drags as plain text")
        #expect(try Self.source("../project.yml").contains("com.brattoo.glimmer.layer-reference"))
        #expect(try Self.source("EditorSession+Guides.swift").contains("NSHapticFeedbackManager.defaultPerformer.perform(.alignment"))
        let batch = try Self.source("BatchSheet.swift")
        #expect(batch.contains("self.unreadable.insert(url)") && batch.contains("(runner.ratings[$0]?.stars ?? 5) < 4"), "Keep drops an unreadable file unseen")
        #expect(batch.contains(".dropDestination(for: URL.self) { urls, _ in\n                            guard let folder"))
        #expect(try Self.source("AIPanel.swift").contains("reference = image"), "Fill's reference takes no drop")
        #expect(canvas.contains("session.nudgeTransform(by:") && canvas.contains("session.nudgeSelection(by:"), "arrows only nudge with the Move tool")
    }

    /// COMFORT.md 36: a mode's commands are in the menu bar too.
    @Test func modeCommandsInTheMenuBar() throws {
        let commands = try Self.source("AppCommands.swift")
        #expect(commands.contains("items([.freeTransform, .applyTransform, .cancelTransform])"))
        #expect(commands.contains("items([.crop, .applyCrop, .cancelCrop"))
        #expect(commands.contains("items([.swapColors, .defaultColors, .brushSmaller, .brushLarger])"))
    }

    /// COMFORT.md 33, 34, 38: copy, cut and paste from the Layers list; Paste in the canvas menu; Paths and
    /// History answer the keyboard (Return renames a path, ⌫ deletes it, ↑↓ step through History).
    @Test func listsTakeTheKeyboardAndThePasteboard() throws {
        let layers = try Self.source("LayersPanel.swift")
        #expect(layers.contains(".onCopyCommand { session.perform(.copy); return NSPasteboard.general.asItemProviders() }") && layers.contains(".onPasteCommand(of:"))
        #expect(try Self.source("CommandMenuItems.swift").contains(".mergeDown, nil, .paste, nil]"))
        let paths = try Self.source("PathsPanel.swift")
        #expect(paths.contains(".onDeleteCommand {") && paths.contains(".onKeyPress(.return) {"))
        #expect(try Self.source("HistoryPanel.swift").contains("List(selection: Binding(get: { document.historyIndex }"))
    }

    /// COMFORT.md 37 and 32: the canvas menu is about the layer under the pointer; several dropped images are one step.
    @Test func underThePointerAndOneDrop() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("layer.tiles.alpha(at:") && canvas.contains("session.setActiveLayer(layer)"))
        #expect(try Self.source("EditorSession.swift").contains("stepName(\"Place \\(placed.count) Images\""))
    }

    /// COMFORT.md 44 and 46: Return in a field never applies a canvas mode; pen anchors have their own pointer.
    @Test func returnStaysInFieldsAndPenPointers() throws {
        let options = try Self.source("ToolOptionsBar.swift")
        #expect(!options.contains("Button(\"Apply\") { session.commitTransform(); session.tool = .move }\n                .keyboardShortcut(.defaultAction)"))
        #expect(!options.contains("Button(\"Crop\") { session.applyCrop(); session.tool = .move }\n            .keyboardShortcut(.defaultAction)"))
        #expect(try Self.source("CanvasView.swift").contains("switch session.penZone(at: d, viewTolerance: 7)"))
    }

    /// COMFORT.md 74: a drag near the canvas's edge pans the view, also while the mouse stands still.
    @Test func autoscroll() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true)") && canvas.contains("controller.pan(by: -step)"))
        #expect(canvas.contains("autoscrollTimer?.invalidate(); autoscrollTimer = nil; lastDragEvent = nil"), "autoscroll outlives the drag")
    }

    /// COMFORT.md 52, 35, 65, 34.
    @Test func fourthRowOfPatterns() throws {
        let panel = try Self.source("AIPanel.swift")
        #expect(panel.contains("private struct JobButton: View") && panel.contains("JobButton(title: \"Generate Layer\", ai: ai)"))
        #expect(panel.contains("defaultValue: DocumentEffects.LensBlurParameters().bokeh * 100"))
        #expect(try Self.source("LayerStyleSheet.swift").contains("default: GlowEffect().size"))
        #expect(try Self.source("EditorSession+Paths.swift").contains("func nudgeActivePath(by offset: SIMD2<Int>)"))
        #expect(try Self.source("ChannelsPanel.swift").contains(".onKeyPress(keys: [.upArrow, .downArrow])"))
        #expect(try Self.source("BatchSheet.swift").contains(".quickLookPreview($quickLookURL, in: files)"))
    }

    /// COMFORT.md 2 and 33: the handle under the pointer lights up; Paste Here lands where the menu was opened.
    @Test func hoverAndPasteHere() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("if handle != hoverZone { hoverZone = handle; updateToolChrome() }"))
        #expect(canvas.contains("if !session.paste(centredAt: point) { AppSound.beep() }"))
        #expect(try Self.source("CommandMenuItems.swift").contains("case .paste: return \"Paste Here\""))
    }

    /// COMFORT.md 23, 25, 33: the canvas shows focus with Full Keyboard Access and Esc hands it the keyboard
    /// without losing what was typed; the side panel's tabs are in the View menu; paths copy and paste.
    @Test func focusPanelsAndPaths() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("NSApp.isFullKeyboardAccessEnabled ? .exterior : .none") && canvas.contains("func focusCanvas()"))
        #expect(try Self.source("CommandPalette.swift").contains(".onKeyPress(.escape) { focused = false; NSApp.keyWindow?.focusCanvas(); return .handled }"))
        let paths = try Self.source("PathsPanel.swift")
        #expect(paths.contains(".onCopyCommand {") && paths.contains(".onPasteCommand(of: [.glimmerPath])"))
        #expect(try Self.source("../project.yml").contains("com.brattoo.glimmer.path"))
        #expect(try Self.source("../Config/menus-en.txt").contains("View › History Panel"))
    }

    /// A number field has a name for VoiceOver of its own, not only a placeholder: the Layers panel's Opacity stands
    /// with no label beside it (test-accessibility.sh found it, 2026-11-25).
    @Test func numberFieldsHaveAnAccessibilityName() throws {
        let source = try Self.source("NumberField.swift")
        #expect(source.components(separatedBy: ".accessibilityLabel(Text(title))").count - 1 == 2, "NumberField and DecimalField both name themselves")
    }

    /// Nothing along the top is cut off in a narrow window (COMFORT.md, Drömmer 84b8c3b): the window has a smallest
    /// size, and the chips fall back to icons (their titles stay as accessibility labels).
    @Test func theTopChipsAreNeverClipped() throws {
        let view = try Self.source("DocumentView.swift")
        #expect(view.contains(".frame(minWidth: 640, minHeight: 420)"), "the document window has no smallest size")
        #expect(view.contains("chips(titles: true)") && view.contains("chips(titles: false)") && view.contains("ViewThatFits(in: .horizontal)"))
        #expect(try Self.source("Theme.swift").contains(".accessibilityLabel(Text(title))"), "a chip without its title still has a name")
        #expect(view.contains("ScrollView(.vertical, showsIndicators: false) { ToolPalette(session: session) }"), "the tool palette can't scroll when the window is low")
        // Seen in Swedish at 640 pt: the title chip under the chips, the options bar under the side panel, the omnibar wider than the window.
        #expect(view.contains("geo.size.width - 84 - chromeWidth - 24") && view.contains(".onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { chromeWidth = $0 }"))
        #expect(view.contains(".padding(.trailing, session.showLayersPanel && !session.classicLayout ? 352 : 0)"))
        let omnibar = try Self.source("CommandPalette.swift")
        #expect(omnibar.contains(".frame(maxWidth: 720)") && !omnibar.contains(".frame(width: 720)"))
    }

    /// A result that was paid for is never dropped from the job list while the document is open (COMFORT.md 59).
    @Test func aPaidResultStaysInTheJobList() throws {
        let ai = try Self.source("AIController.swift")
        #expect(ai.contains("!($0.paid && $0.result != nil)") && !ai.contains("if jobs.count > 30 { jobs.removeLast() }"))
    }

    /// The start card shrinks in a low window instead of lying over the omnibar (seen at 640 × 452).
    @Test func theStartCardFitsALowWindow() throws {
        let view = try Self.source("DocumentView.swift")
        #expect(view.contains("StartCard(session: session, logoSide: 96)") && view.contains("StartCard(session: session, logoSide: 0)"))
    }

    /// Closing a window (close button, File › Close) or quitting says which paid results are no longer in the image,
    /// and offers to keep them as hidden layers or PNG files (COMFORT.md 59). Cancel takes Return and Esc; letting
    /// them go takes no key.
    @Test func paidResultsOutsideTheImageAreSaidBeforeClosing() throws {
        let ask = try Self.source("EditorSession+PaidAtClose.swift")
        #expect(ask.contains("$0.paid && $0.result != nil && $0.resultLayerIDs.isDisjoint(with: ids)"))
        #expect(ask.range(of: "let cancel = alert.addButton")!.lowerBound < ask.range(of: "\"Add as Hidden Layers\"")!.lowerBound, "Cancel is the first button: Return answers it")
        #expect(ask.contains("letGo.keyEquivalent = \"\"") && ask.contains("letGo.hasDestructiveAction = true"))
        #expect(ask.contains("event.keyCode == 53") && ask.contains("cancel.performClick(nil)"), "Esc answers Cancel")
        #expect(ask.contains("cancel.keyEquivalent = \"\\r\""), "Return answers Cancel (NSAlert gives a \"Cancel\" button Esc instead)")
        #expect(ask.contains("DispatchQueue.main.async { MainActor.assumeIsolated { proceed() } }"), "the close goes on after the sheet is gone, so the system can ask about saving")
        #expect(try Self.source("EditorSession+Linked.swift").contains("session.askAboutPaidResults { session.closeLinkedWindow(proceed) }"), "the close button asks")
        #expect(try Self.source("AppCommands.swift").contains("closer.close(nil)"), "File › Close goes the same way")
        #expect(try Self.source("DocumentView.swift").contains("session.watchCloseButton()"), "every window's close button is watched")
        #expect(try Self.source("DocumentOpener.swift").contains("!$0.ai.paidResultsOutsideDocument.isEmpty"), "quitting asks too")
        #expect(try Self.source("AIController.swift").contains("jobs[i].resultLayerIDs.insert(copy.id)"), "Add Again counts as in the image")
    }

    /// Autosave's Finder and QuickLook previews and the Navigator get a small composite (ImageExporter.previewSRGB),
    /// never a full-size flatten scaled down afterwards: on 8000×6000 that flatten took about a gigabyte (2026-11-26).
    @Test func previewsAreCompositedSmall() throws {
        let document = try Self.source("GlimmerDocument.swift")
        #expect(document.contains("ImageExporter.previewSRGB(state, maxSide: 1600") && !document.contains("let full = try? ImageExporter.flattenedSRGB(state"), "autosave's previews")
        #expect(try Self.source("EditorSession.swift").contains("ImageExporter.previewSRGB(snapshot, maxSide: 480"), "the Navigator")
    }

    /// Analyses that look at a small picture get a small composite too (a deliberate change: SmallAnalysisTests).
    @Test func analysesLookAtASmallComposite() throws {
        let smart = try Self.source("AIController+Smart.swift")
        #expect(smart.contains("SmartAnalysis.insights(of: try ImageExporter.previewSRGB(snapshot, maxSide: 1024"), "the Smart panel's analysis")
        #expect(smart.contains("let probe = try ImageExporter.previewSRGB(snapshot, maxSide: 2048"), "Straighten Document's search")
        #expect(!(try Self.source("Intents.swift")).contains("flattenedSRGB"), "Auto Color and Auto Enhance")
    }

    /// Memory pressure reaches whatever can give memory back, and never what can't be rebuilt (App/MemoryPressure.swift).
    @Test func memoryPressureGivesBackOnlyWhatCanBeRebuilt() throws {
        let pressure = try Self.source("MemoryPressure.swift")
        #expect(pressure.contains("makeMemoryPressureSource(eventMask: [.normal, .warning, .critical]"))
        #expect(try Self.source("DocumentOpener.swift").contains("MemoryPressure.shared.start()"), "listening from launch")
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("forName: MemoryPressure.changed") && canvas.contains("compositor.shed(keeping: keep"), "the canvas")
        let session = try Self.source("EditorSession.swift")
        #expect(session.contains("forName: MemoryPressure.changed") && session.contains("encoded.removeAll()"), "the document's encoded layers")
        let start = try #require(session.range(of: "func memoryPressure("))
        let end = try #require(session.range(of: "\n    }\n", range: start.upperBound..<session.endIndex))
        let body = String(session[start.lowerBound..<end.lowerBound])
        for never in ["undoManager", "document.edit", "document.state =", "history"] {
            #expect(!body.contains(never), "memory pressure touches \(never)")
        }
        let server = try Self.source("AgentServer.swift")
        for name in ["memory-pressure", "memory", "export-folder", "save-panel", "draw-times", "step-limit"] {   // the simulation, the report, exports without their panel, the panel seen from inside
            let route = try #require(server.range(of: "case [\"api\", \"v1\", \"debug\", \"\(name)\"]"))
            let debugStart = try #require(server.range(of: "#if DEBUG", options: .backwards, range: server.startIndex..<route.lowerBound))
            #expect(!server[debugStart.upperBound..<route.lowerBound].contains("#endif"), "the route \(name) is in a Debug-only block")
        }
        for (file, text, marker) in [("EditorSession", session, "func memoryReport("), ("CanvasView", canvas, "session.canvasMemory =")] {
            let at = try #require(text.range(of: marker), "\(file): \(marker)")
            let debugStart = try #require(text.range(of: "#if DEBUG", options: .backwards, range: text.startIndex..<at.lowerBound))
            #expect(!text[debugStart.upperBound..<at.lowerBound].contains("#endif"), "\(file)'s memory report is Debug-only")
        }
        let release = try String(contentsOf: SiteExportTests.repo.appending(path: "scripts/check-release-outside.sh"), encoding: .utf8)
        // Every debug route, in the release check's list (a route added later goes onto the end of it).
        let routes = try #require(release.split(separator: "\n").first { $0.hasPrefix("for route in ") }, "the release check lists the routes")
        for route in ["fixture", "memory-pressure", "memory", "export-folder", "save-panel", "draw-times", "step-limit", "perform", "clipboard", "appearance"] {
            #expect(routes.split(whereSeparator: { $0 == " " || $0 == ";" }).contains(Substring(route)), "the release check asks for the debug route \(route)")
        }
        let drawTimes = try Self.source("DrawTimes.swift")
        #expect(drawTimes.hasPrefix("#if DEBUG\n") && drawTimes.hasSuffix("#endif\n"), "the draw-times aid is compiled only into Debug builds")
        #expect(drawTimes.contains("private var ring = [Double](repeating: 0, count: kept)"), "a fixed ring: nothing allocated while drawing")
        let timed = try #require(canvas.range(of: "defer { DrawTimes.shared.add("))
        let timedStart = try #require(canvas.range(of: "#if DEBUG", options: .backwards, range: canvas.startIndex..<timed.lowerBound))
        #expect(!canvas[timedStart.upperBound..<timed.lowerBound].contains("#endif"), "draw() is timed only in Debug builds")
        let at = try #require(session.range(of: "static var debugExportFolder: URL?"))
        let debugStart = try #require(session.range(of: "#if DEBUG", options: .backwards, range: session.startIndex..<at.lowerBound))
        #expect(!session[debugStart.upperBound..<at.lowerBound].contains("#endif"), "exports skip their panel only in Debug builds")
        let kept = try #require(session.range(of: "        Self.debugSavePanel = panel\n"))
        let keptStart = try #require(session.range(of: "#if DEBUG", options: .backwards, range: session.startIndex..<kept.lowerBound))
        #expect(!session[keptStart.upperBound..<kept.lowerBound].contains("#endif"), "the panel is kept for the tests only in Debug builds")
    }

    /// Every canvas shares one limit on composite tiles out of view, and keeps what is in view (TileBudget).
    @Test func canvasesShareOneTileBudget() throws {
        let canvas = try Self.source("CanvasView.swift")
        #expect(canvas.contains("DocumentCompositor(context: $0, budget: .shared)"))
        #expect(canvas.contains("compositor.keep(DocumentCompositor.withRing(tiles))"))
    }

    /// A layer's bounds come one way in every answer (AgentRouter.boundsInfo: after the mask, uncut, with
    /// overflowsCanvas): GET document and transform_layer's step info disagreed for a masked layer (2026-11-26).
    @Test func everyAnswerGivesALayersBoundsOneWay() throws {
        let server = try Self.source("AgentServer.swift"), agent = try Self.source("AIController+Agent.swift"),
            transform = try Self.source("AIController+Transform.swift")
        #expect(server.components(separatedBy: "[\"bounds\": [\"x\"").count - 1 == 1, "only boundsInfo writes a layer's bounds")
        #expect(server.contains("d.merge(boundsInfo(layer, canvas: canvas))"), "GET document")
        #expect(server.contains("info.merge(boundsInfo(layer, canvas: session.state.bounds))"), "add_image")
        #expect(agent.contains("AgentRouter.boundsInfo(layer, canvas: session.state.bounds)"), "add_text")
        #expect(transform.contains("AgentRouter.boundsInfo(after, canvas: s.state.bounds)"), "transform_layer")
        for (name, text) in [("AIController+Agent", agent), ("AIController+Transform", transform)] {
            #expect(!text.contains("layerBounds("), "\(name) gives bounds of its own")
            #expect(!text.contains("[\"bounds\": [\"x\""), "\(name) writes bounds of its own")
        }
    }

    /// No test script drives the Mac through System Events: its keys go to whatever app is in front and its
    /// "set frontmost" reaches any app (2026-11-26). Keys go through scripts/safekey.swift to the copy's own pid, checked
    /// in front before every key; menus through safemenu, buttons and sheets through axread.
    @Test func noTestScriptUsesSystemEvents() throws {
        let scripts = SiteExportTests.repo.appending(path: "scripts")
        let names = try FileManager.default.contentsOfDirectory(atPath: scripts.path).filter { $0.hasSuffix(".sh") || $0.hasSuffix(".py") }
        #expect(names.count > 20)
        for name in names {
            let text = try String(contentsOf: scripts.appending(path: name), encoding: .utf8)
            #expect(!text.contains("application \"System Events\"") && !text.contains("application \\\"System Events\\\""), "\(name) uses System Events")
            #expect(!text.contains("to key code ") && !text.contains("to keystroke "), "\(name) sends AppleScript keys")
            // In zsh a bare `log` is the builtin that lists logins: macOS's log tool only by its path.
            #expect(!text.contains("$(log show") && !text.contains(" log show ") && !text.contains("\nlog show") && !text.contains(" log stream "),
                    "\(name) calls `log` without /usr/bin/")
        }
        let keys = try String(contentsOf: scripts.appending(path: "safekey.swift"), encoding: .utf8)
        #expect(keys.contains("e.postToPid(pid)") && keys.contains("guard inFront() else"), "keys go to the pid, only while it is in front")
    }

    /// The test scripts compile their helper tools only through scripts/build-test-tools.sh: under the build lock (every
    /// build and test run takes it, small compiles too, e570991), never under the GUI lock (the two are never nested),
    /// and so before a test takes the GUI lock.
    @Test func testToolsAreCompiledUnderTheBuildLock() throws {
        let scripts = SiteExportTests.repo.appending(path: "scripts")
        for name in try FileManager.default.contentsOfDirectory(atPath: scripts.path) where name.hasSuffix(".sh") && name != "build-test-tools.sh" {
            let text = try String(contentsOf: scripts.appending(path: name), encoding: .utf8)
            #expect(!text.contains("swiftc"), "\(name) compiles without scripts/build-test-tools.sh")
        }
        let tools = try String(contentsOf: scripts.appending(path: "build-test-tools.sh"), encoding: .utf8)
        #expect(tools.contains("exec scripts/with-build-lock.sh \"$0\""), "it compiles under the build lock")
        #expect(tools.contains("if [[ \"${GLIMMER_HOLDS_GUI_LOCK:-}\" == 1 ]]; then"), "and never under the GUI lock")
        let app = try String(contentsOf: scripts.appending(path: "test-app.sh"), encoding: .utf8)
        #expect(app.contains("then scripts/build-test-tools.sh axread safekey window-shot || exit 1; fi"), "test-app.sh builds them before the lock")
        let restart = try String(contentsOf: scripts.appending(path: "test-linked-restart.sh"), encoding: .utf8)
        #expect(restart.contains("then scripts/build-test-tools.sh handover axread safekey || exit 1; fi"), "so does test-linked-restart.sh")
    }

    /// No test script takes a file name from `ls` of a glob: a glob that matches nothing (`(N)`) gives `ls` no names,
    /// and `ls` then lists the current folder, the repository. test-psd-save-panel.sh's file became the build folder,
    /// and the step after it ran `rm -f` on it (2026-11-26; rm refused a folder). The glob's own sorting does it.
    @Test func noTestScriptListsAGlobWithLs() throws {
        let scripts = SiteExportTests.repo.appending(path: "scripts")
        // `ls` of a (N) glob, or a name taken from `$(ls …*…)`: without (N) zsh stops on no match, but the form is the same.
        let ls = try Regex(#"\bls\b[^|\n]*\(N"#), taken = try Regex(#"\$\(ls\b[^|)\n]*\*"#)
        for name in try FileManager.default.contentsOfDirectory(atPath: scripts.path) where name.hasSuffix(".sh") {
            let text = try String(contentsOf: scripts.appending(path: name), encoding: .utf8)
            #expect(!text.contains(ls) && !text.contains(taken), "\(name) takes a name from ls of a glob")
        }
        let panel = try String(contentsOf: scripts.appending(path: "test-psd-save-panel.sh"), encoding: .utf8)
        #expect(panel.contains(#"psds=("$OUT"/*.psd(N.om))"#), "the newest saved file, by the glob")
        #expect(panel.contains(#"[[ -n "$FILE" && "$FILE" == "$OUT"/*.psd ]] && rm -f "$FILE""#), "and removed only inside the export folder")
    }

    /// The Develop RAW window has a Stop (Esc): nothing opens, a decode already running runs out with its result
    /// dropped, and the next open waits for it, so two large decodes never run side by side (2026-11-26).
    @Test func developRawHasAStopAndNeverTwoDecodesAtOnce() throws {
        let opener = try Self.source("DocumentOpener.swift")
        #expect(opener.contains("Button(\"Stop\") { model.stop() }") && opener.contains(".keyboardShortcut(.cancelAction)"), "Stop, and Esc")
        #expect(opener.contains("if let previous { await previous.value }"), "a new open waits for a stopped decode")
        #expect(opener.contains("guard !open.stopped else { return }   // stopped: the result is dropped"), "a stopped result is dropped")
        #expect(opener.contains("if error is RawOpenStopped { return }"), "File › Open says nothing more after Stop")
        let raw = try String(contentsOf: SiteExportTests.repo.appending(path: "Packages/GlimmerKit/Sources/GlimmerRender/RawLayer.swift"), encoding: .utf8)
        #expect(raw.components(separatedBy: "try Task.checkCancellation()").count - 1 == 2, "before the decoder, and before the tiles")
    }

    /// Every build and test run in scripts/ takes the build lock (e570991): a script that runs swift test, swift build
    /// or xcodebuild either runs itself under scripts/with-build-lock.sh, or sends that line through it. Tests built
    /// under the lock may run later without building (--skip-build: evaluate-models.sh, under the model lock, the two
    /// never held at once). There is no XCUITest: it moved the real pointer and typed system-wide (retired 2026-11-26, removed 2026-11-30).
    @Test func everyBuildAndTestInScriptsTakesTheBuildLock() throws {
        let scripts = SiteExportTests.repo.appending(path: "scripts")
        let xcodebuild = try Regex(#"\bxcodebuild +(-|\$|archive|test|build)"#)
        for name in try FileManager.default.contentsOfDirectory(atPath: scripts.path)
        where name.hasSuffix(".sh") && !["with-build-lock.sh", "check-fetching.sh"].contains(name) {
            let text = try String(contentsOf: scripts.appending(path: name), encoding: .utf8)
            let locksItself = text.contains("with-build-lock.sh\" \"$0\"") || text.contains("with-build-lock.sh\" \"${0:A}\"")
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                guard line.contains("swift test") || line.contains("swift build") || line.contains(xcodebuild) else { continue }
                #expect(locksItself || line.contains("with-build-lock.sh") || line.contains("--skip-build"), "\(name): \(line.prefix(140))")
            }
        }
        let evaluate = try String(contentsOf: scripts.appending(path: "evaluate-models.sh"), encoding: .utf8)
        #expect(evaluate.contains("scripts/with-build-lock.sh swift build --package-path Packages/GlimmerKit --build-tests"), "built under the build lock first")
        // And it doesn't come back: no UI testing target in the project, and no script that runs one.
        #expect(!FileManager.default.fileExists(atPath: scripts.appending(path: "uitest.sh").path), "scripts/uitest.sh is back")
        let project = try String(contentsOf: scripts.deletingLastPathComponent().appending(path: "project.yml"), encoding: .utf8)
        #expect(!project.contains("bundle.ui-testing"), "project.yml has a UI testing target again")
    }

    /// An agent's step ends only once its work is in the document: apply_filter waits for the filter, which runs off
    /// the main thread. It returned before the filter landed, so the next step saw the layer unchanged (a develop_raw
    /// right after a blur wasn't refused, test-raw-api 2026-11-26).
    @Test func theAgentsFilterStepWaitsForTheFilter() throws {
        let agent = try Self.source("AIController+Agent.swift"), filters = try Self.source("EditorSession+Filters.swift")
        // In general: a step that starts a job (AIController.run) ends when that job has.
        #expect(agent.contains("try await execute(step)\n                try await finishJobs(startedAfter: earlier)"), "every API step waits for the jobs it started")
        // And no step calls a function that hands back its detached work (returns a Task) without awaiting it.
        let returnsTask = try Regex(#"func ([A-Za-z]+)\([^)]*\)[^{]*-> Task<"#)
        var names: Set<String> = []
        for file in try PaidQuestionTests.allSources() {
            for m in file.text.matches(of: returnsTask) { if let n = m.output[1].substring { names.insert(String(n)) } }
        }
        #expect(names.contains("applyFilter"))
        let execute = try #require(agent.range(of: "private func execute(_ step: AgentStep) async throws {"))
        for line in agent[execute.upperBound...].split(separator: "\n") {
            for name in names where line.contains(".\(name)(") || line.contains(" \(name)(") {
                #expect(line.contains("await "), "a step calls \(name), which returns its work, without awaiting it: \(line)")
            }
        }
        #expect(agent.contains("if let error = await s.applyFilter(FilterSettings(kind, values))?.value { throw error }"))
        #expect(filters.contains("func applyFilter(_ settings: FilterSettings) -> Task<Error?, Never>?"))
        #expect(filters.contains("        return Task { [weak self] in\n            let result = await imageWork"), "the work that runs off the main thread is what is returned")
    }

    /// A test copy is stopped only by the pid test-app.sh recorded for it, while that pid is still the copy's program
    /// started at the recorded time, never by name: TERM, then KILL after 5 s. A copy an earlier run left running is
    /// stopped before the next one starts (2026-11-26: copies 16521 and 83393 outlived their runs; TERM hadn't ended them).
    @Test func testCopiesAreStoppedOnlyByTheirRecordedPid() throws {
        let scripts = SiteExportTests.repo.appending(path: "scripts")
        let app = try String(contentsOf: scripts.appending(path: "test-app.sh"), encoding: .utf8)
        #expect(app.contains(#"[[ "$1" == <-> && "$(ps -o comm= -p "$1" 2>/dev/null)" == "$2/Contents/MacOS/Glimmer" && "$(started_at "$1")" == "$3" ]]"#), "the same program, started then")
        let stop = try #require(app.range(of: "stop_copy() {"))
        let end = try #require(app.range(of: "\n}\n", range: stop.upperBound..<app.endIndex))
        let stopBody = String(app[stop.upperBound..<end.lowerBound])
        #expect(stopBody.contains("same_copy \"$@\" || return 0\n  kill -TERM \"$1\""), "checked before TERM")
        #expect(stopBody.contains("same_copy \"$@\" && { kill -KILL \"$1\""), "checked again before KILL")
        // Every signal to the copy goes through stop_copy; the only other kill is of the script's own limit watcher.
        for line in app.split(separator: "\n") where line.contains("kill -") && !line.contains("kill -0") {
            #expect(stopBody.contains(line) || line.contains("$COPY_WATCH"), "test-app.sh: \(line)")
        }
        #expect(app.contains(#"if [[ -n "$start" ]]; then PID=$p; PID_START=$start; print -r -- "$APP"$'\n'"$PID_START" > "$RECORDS/$PID"; fi"#), "recorded as soon as it is found")
        #expect(app.contains(#"stop_copy "${record:t}" "$left_app" "$left_start" || exit 1"#), "a copy left running is stopped first")
        for name in try FileManager.default.contentsOfDirectory(atPath: scripts.path) where name.hasSuffix(".sh") {
            let text = try String(contentsOf: scripts.appending(path: name), encoding: .utf8)
            #expect(!text.contains("pkill ") && !text.contains("killall "), "\(name) stops something by its name")
        }
    }

    /// The menus as the app has them (Config/menus-en.txt) leave macOS's own keys alone but for the four Glimmer
    /// keeps, which are off while text is typed and send the text what macOS means by them (ReservedKeys, 2026-11-27).
    @Test func theMenusLeaveMacOSsKeysAloneButTheNamedFour() throws {
        let menus = try String(contentsOf: SiteExportTests.repo.appending(path: "Config/menus-en.txt"), encoding: .utf8)
        let kept = ["⌘J": "Layer › New Layer via Copy", "⌘G": "Layer › Group Layers", "⇧⌘G": "Layer › Ungroup", "⌘E": "Layer › Merge Down"]
        for line in menus.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let title = String(parts[0]), key = String(parts[1])
            if ["⌘G", "⇧⌘G", "⌘E", "⌘J", "⌥⌘D"].contains(key) { #expect(kept[key] == title, "\(title) takes macOS's \(key)") }
            for viewKey in ["␣", "Space", "⌫", "⌦", "←", "→", "↑", "↓", "↩", "⇥", "⎋"] { #expect(!key.contains(viewKey), "\(title): \(key)") }
        }
        let commands = try Self.source("AppCommands.swift")
        #expect(commands.contains("if Self.textIsEditing, let action = ReservedKeys.textAction(for: command.id) {\n                    Self.sendToText(action)"))
        #expect(commands.contains(".disabled(isOff(command.id))") && commands.contains("if Self.textIsEditing, ReservedKeys.textAction(for: id) != nil { return true }"), "off while text is typed")
    }

    /// A request of steps is refused in the series' order (the-apps COMFORT.md, from Flimmer's K2a, 2026-11-27): the
    /// request's own schema for every step, then the document, then what is missing for every step, then the price
    /// for every step. scripts/test-agent-errors.sh tries each alone and each pair in a test copy.
    @Test func aRequestOfStepsIsRefusedInTheSeriesOrder() throws {
        let server = try Self.source("AgentServer.swift")
        let schema = try #require(server.range(of: "let checked = Array(p.dropFirst(4)) == [\"steps\"] && r.method == \"POST\" ? try checkedSteps(r) : nil"))
        let document = try #require(server.range(of: "guard let session = AgentRegistry.shared.session(p[3]) else {"))
        #expect(schema.upperBound < document.lowerBound, "the schema before the document")
        let runnable = try #require(server.range(of: "static func stepsAreRunnable("))
        let body = server[runnable.upperBound...]
        let missing = try #require(body.range(of: "throw APIError.modelMissing("))
        let selection = try #require(body.range(of: "throw APIError.unprocessable(\"no_selection\""))
        let paid = try #require(body.range(of: "throw APIError(402, \"paid_not_allowed\""))
        #expect(missing.upperBound < paid.lowerBound && selection.upperBound < paid.lowerBound, "what is missing before the price")
        let check = try #require(server.range(of: "static func checkedSteps("))
        #expect(!server[check.upperBound..<runnable.lowerBound].contains("paid_not_allowed"), "no price in the schema pass")
        #expect(FileManager.default.isExecutableFile(atPath: SiteExportTests.repo.appending(path: "scripts/test-agent-errors.sh").path))
    }

    /// Past the time limit the answer is 202 with the job running; steps that work on the main thread may have ended
    /// by the time it is made, and then it is the answer in place, never 202 "done" (run 23:33, 2026-11-27).
    @Test func aLateAnswerNeverSays202Done() throws {
        let server = try Self.source("AgentServer.swift")
        #expect(server.contains("if StepAnswer.choose(atOnce: atOnce, finishedInTime: finishedInTime, hasResults: outcome.results != nil) == .running {"))
        #expect(server.contains("await StepAnswer.finishes(job.task, within: syncStepLimit)"), "the package's tested rule, not a copy (StepAnswerTests)")
    }

    /// The gate commits only the tree its checks saw (the-apps COMFORT.md, from Jämmer, 4f051b7): commit-checked.sh
    /// marks the start and runs check-unchanged.sh last. The check itself, on a throwaway repository: a clean tree
    /// passes; a file changed and changed back, a file changed with its old time put back, and a new file are refused.
    @Test func theGateCommitsOnlyTheTreeItsChecksSaw() throws {
        let scripts = SiteExportTests.repo.appending(path: "scripts")
        let gate = try String(contentsOf: scripts.appending(path: "commit-checked.sh"), encoding: .utf8)
        let start = try #require(gate.range(of: "scripts/check-unchanged.sh start \"$LOGS\""))
        let firstCheck = try #require(gate.range(of: "run message scripts/check-message.py"))
        let end = try #require(gate.range(of: "run unchanged scripts/check-unchanged.sh end \"$LOGS\"\ngit add -A && git commit"))
        #expect(start.upperBound < firstCheck.lowerBound && firstCheck.upperBound < end.lowerBound)

        let folder = FileManager.default.temporaryDirectory.appending(path: "glimmer-unchanged-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "logs"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        @discardableResult func run(_ tool: String, _ args: String...) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.currentDirectoryURL = folder
            p.standardOutput = Pipe(); p.standardError = Pipe()
            try p.run(); p.waitUntilExit()
            return p.terminationStatus
        }
        let check = scripts.appending(path: "check-unchanged.sh").path
        func write(_ name: String, _ text: String) throws { try text.write(to: folder.appending(path: name), atomically: false, encoding: .utf8) }
        try run("/usr/bin/git", "init", "-q")
        try write(".gitignore", "logs/\n"); try write("a.txt", "a\n"); try write("b.txt", "b\n")
        try run("/bin/zsh", check, "start", "logs")
        #expect(try run("/bin/zsh", check, "end", "logs") == 0, "a clean tree passes")
        try run("/bin/zsh", check, "start", "logs")
        try write("a.txt", "changed\n"); try write("a.txt", "a\n")
        #expect(try run("/bin/zsh", check, "end", "logs") == 1, "changed and changed back")
        try run("/bin/zsh", check, "start", "logs")
        let b = folder.appending(path: "b.txt")
        let old = try FileManager.default.attributesOfItem(atPath: b.path)[.modificationDate]
        try write("b.txt", "other\n")
        try FileManager.default.setAttributes([.modificationDate: old as Any], ofItemAtPath: b.path)
        #expect(try run("/bin/zsh", check, "end", "logs") == 1, "changed, its old time put back: the hash sees it")
        try run("/bin/zsh", check, "start", "logs")
        try write("new.txt", "new\n")
        #expect(try run("/bin/zsh", check, "end", "logs") == 1, "a new file")
    }

    /// Keys are kept under the copy's own identity: Glimmer and its Debug build keep their items, and a copy under
    /// another identity (guest, offline, the update rehearsal) never asks for Glimmer's keychain at launch, which
    /// held the Release copies before their agent server (round of 2026-11-28).
    @Test func keysAreKeptUnderTheCopysOwnIdentity() throws {
        let providers = try String(contentsOf: SiteExportTests.repo.appending(path: "Packages/GlimmerKit/Sources/GlimmerAI/Providers.swift"), encoding: .utf8)
        #expect(providers.contains("KeychainSecretStore(service: keychainService, account: $0)"))
        #expect(!providers.contains("KeychainSecretStore(service: AppIdentity.glimmerBundleID"))
        #expect(providers.contains("public static var keychainService: String { AppIdentity.ownBundleID }"))
    }

    /// Tests run in a guest or offline copy, never with the Debug build's own id: its container is the one a person
    /// trying the Debug build uses, and test-linked-restart emptied it on every run from 2026-11-16 to 2026-11-26.
    @Test func testsNeverUseTheDebugBuildsOwnContainer() throws {
        let scripts = SiteExportTests.repo.appending(path: "scripts")
        for name in try FileManager.default.contentsOfDirectory(atPath: scripts.path) where name.hasSuffix(".sh") || name.hasSuffix(".py") {
            let text = try String(contentsOf: scripts.appending(path: name), encoding: .utf8)
            #expect(!text.contains("Containers/com.brattoo.glimmer.debug/"), "\(name) reaches into the Debug build's own container")
        }
        let app = try String(contentsOf: scripts.appending(path: "test-app.sh"), encoding: .utf8)
        #expect(app.contains("GLIMMER_TEST_APP=$(scripts/guest-copy.sh | tail -1)"), "test-app.sh runs the guest copy by default")
        #expect(app.contains("!= com.brattoo.glimmer.debug ]]"), "and refuses a copy with the Debug id")
        #expect(app.contains("scripts/guest-clean.sh"), "and empties the guest's container afterwards")
        let restart = try String(contentsOf: scripts.appending(path: "test-linked-restart.sh"), encoding: .utf8)
        #expect(restart.contains("[[ \"$ID\" == com.brattoo.glimmer.debug.guest ]]"), "test-linked-restart runs only the guest copy")
        #expect(restart.contains("DATA=\"$HOME/Library/Containers/com.brattoo.glimmer.debug.guest/Data\""), "and empties only its container")
    }

    /// Fill and Pattern Fill without a selection stop at the canvas's edge (PixelOps.fill, Selection.covering).
    @Test func fillsStopAtTheCanvasEdge() throws {
        let tools = try Self.source("EditorSession+Tools.swift"), agent = try Self.source("AIController+Agent.swift")
        #expect(tools.contains("PixelOps(context: metal).fill(layer.tiles"))
        #expect(tools.contains("(state.selection ?? .covering(state.bounds)).asMask"))
        #expect(agent.contains("PixelOps(context: metal).fill(layer.tiles"))
    }

    /// Image work off the main actor runs in an autorelease pool (the-apps COMFORT, after the 8K pass, 2026-11-30): Core
    /// Graphics, ImageIO, Vision and Core ML hand back autoreleased objects, and Swift's cooperative threads don't drain a
    /// pool between jobs, so an 8K document's exports left about 1.2 GB behind. imageWork pools its work; a Task.detached
    /// in App/ is allowed only with "Task.detached kept:" and the reason on the line above it.
    @Test func imageWorkIsPooled() throws {
        let root = SiteExportTests.repo
        let helper = try String(contentsOf: root.appending(path: "Packages/GlimmerKit/Sources/GlimmerCore/DetachedWork.swift"), encoding: .utf8)
        #expect(helper.contains("try await detachedWork(priority: priority) { try autoreleasepool { try body() } }")
                && helper.contains("await detachedWork(priority: priority) { autoreleasepool { body() } }"), "imageWork runs its work in a pool")
        let app = root.appending(path: "App")
        var unexplained: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: app.path) where name.hasSuffix(".swift") {
            let lines = try String(contentsOf: app.appending(path: name), encoding: .utf8).components(separatedBy: "\n")
            for (i, line) in lines.enumerated() where line.contains("Task.detached") && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                if i == 0 || !lines[i - 1].contains("Task.detached kept:") { unexplained.append("\(name):\(i + 1)") }
            }
        }
        #expect(unexplained.isEmpty, "Task.detached without imageWork and without a reason: \(unexplained)")
    }

    /// A key saved or removed in Settings is seen at once by an open window and by its service's model list (Flimmer's
    /// keyreload, 2026-12-01). The counting itself is tested in KeyChangesTests; this keeps the window's reads on it.
    @Test func keyPresenceFollowsSettings() throws {
        let root = SiteExportTests.repo
        let ai = try String(contentsOf: root.appending(path: "App/AIController.swift"), encoding: .utf8)
        for name in ["static var hasImageKey: Bool", "var hasTextModel: Bool", "static var missingKeys: MissingKeys"] {
            let start = try #require(ai.range(of: name), "\(name) is in AIController")
            let body = ai[start.lowerBound...].prefix(260)
            #expect(body.contains("KeyChanges.shared.generation"), "\(name) is read through KeyChanges")
        }
        let settings = try String(contentsOf: root.appending(path: "App/SettingsView.swift"), encoding: .utf8)
        let text = try #require(settings.range(of: "private struct ProviderTextSettings"))
        let save = try #require(settings[text.lowerBound...].range(of: "private func save()"))
        #expect(settings[save.lowerBound...].prefix(700).contains("await loadModels()"), "saving a text service's key reads its model list again")
        // The banner and the selection bar name and need the chosen services' keys, not OpenRouter's alone (PROVIDERS.md rule 2).
        let panel = try String(contentsOf: root.appending(path: "App/AIPanel.swift"), encoding: .utf8)
        let bar = try String(contentsOf: root.appending(path: "App/SelectionBar.swift"), encoding: .utf8)
        #expect(panel.contains("AIController.missingKeys") && !panel.contains("Add your OpenRouter key"), "the AI panel's banner names the chosen service without a key")
        #expect(bar.contains("AIController.hasImageKey") && !bar.contains("hasAPIKey") && !bar.contains("OpenRouter key"),
                "the selection bar's Generate and Remove need the chosen picture service's key")
    }

    /// Lock Transparent Pixels holds at the commit point for every edit but those that only move pixels, which say so
    /// with `movesPixels: true`. These are exactly they: a painting path that took the exemption would let the lock
    /// through unseen, so a new one fails here until it is named (and tried in test-agent-coverage.sh).
    @Test func onlyEditsThatMovePixelsAreLetPastTheTransparencyLock() throws {
        let files = ["EditorSession.swift", "EditorSession+Crop.swift", "EditorSession+Transform.swift", "EditorSession+Tools.swift",
                     "EditorSession+Filters.swift", "AIController+Agent.swift", "AIController+Coverage.swift", "AIController+Canvas.swift",
                     "AIController+Transform.swift", "AgentServer.swift", "CanvasView.swift", "LayersPanel.swift"]
        var found: [String] = []
        for file in files {
            let lines = try Self.source(file).components(separatedBy: "\n")
            for (n, line) in lines.enumerated() where line.contains("movesPixels: true") {
                // The method it is in: the nearest declaration at the type's level above it.
                let method = lines[..<n].reversed().first { $0.hasPrefix("    func ") || $0.hasPrefix("    private func ") }
                    .flatMap { $0.split(separator: "func ").last?.prefix { $0.isLetter || $0.isNumber } }.map(String.init) ?? "?"
                found.append("\(file) \(method)")
            }
        }
        #expect(Set(found) == ["EditorSession.swift flipLayer", "EditorSession.swift merge", "EditorSession.swift nudgeActiveLayer",
                               "EditorSession.swift commitTranslation", "EditorSession+Crop.swift cropCanvas",
                               "EditorSession+Crop.swift transformCanvas", "EditorSession+Transform.swift commitTransform"],
                "\(Set(found).sorted())")
        let document = try Self.source("GlimmerDocument.swift")
        #expect(document.contains("if !movesPixels { after.keepTransparencyLocks(from: before) }"), "edit applies the lock")
        #expect(document.contains("after.keepTransparencyLocks(from: before)\n            state = after"), "an interactive commit applies it too")
    }


    // COMFORT 83: a text set through accessibility (Voice Control, dictation) reaches the binding, so every TextField bound to
    // a string carries .followsAccessibilityValue in its own modifier chain (App/AXValueFollower.swift).

    /// The string TextFields in `text` without the follower, by line number. A field's chain is its own line, the lines
    /// indented deeper than it, and the lines at its indent that go on with a modifier.
    static func unfollowedTextFields(_ text: String) -> [Int] {
        let lines = text.components(separatedBy: "\n")
        func indent(_ s: String) -> Int { s.prefix { $0 == " " }.count }
        var missing: [Int] = []
        // SecureField( contains no "TextField(", so it is named; a TextField(value:format:) may give its value on this
        // line or the next ones, so any TextField( counts.
        for (i, line) in lines.enumerated() where (line.contains("TextField(") || line.contains("SecureField(")) && !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
            let own = indent(line)
            var chain = [line]
            for next in lines[(i + 1)...] {
                let trimmed = next.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { continue }
                if indent(next) > own || (indent(next) == own && trimmed.hasPrefix(".")) { chain.append(next) } else { break }
            }
            if !chain.contains(where: { $0.contains(".followsAccessibilityValue(") }) { missing.append(i + 1) }
        }
        return missing
    }

    @Test func theReaderFindsATextFieldWithoutTheFollower() {
        let without = "        VStack {\n            TextField(\"Name\", text: $name)\n                .textFieldStyle(.roundedBorder)\n            Button(\"Save\") {}\n        }"
        #expect(Self.unfollowedTextFields(without) == [2])
        let with = "            TextField(\"Name\", text: $name)\n                .textFieldStyle(.roundedBorder)\n                .followsAccessibilityValue($name)\n            Text(\"x\")"
        #expect(Self.unfollowedTextFields(with).isEmpty)
        let secure = "            SecureField(\"Key\", text: $key)\n                .onSubmit(save)"
        #expect(Self.unfollowedTextFields(secure) == [1], "a SecureField has the same fault")
        let number = "            TextField(\"Radius\", value: $radius, format: .number)\n                .frame(width: 70)"
        #expect(Self.unfollowedTextFields(number) == [1], "and a field bound to a number")
        // A follower further down, on another view, doesn't count for this one.
        let other = "            TextField(\"A\", text: $a)\n            TextField(\"B\", text: $b)\n                .followsAccessibilityValue($b)"
        #expect(Self.unfollowedTextFields(other) == [1])
    }

    @Test func everyStringTextFieldFollowsATextSetThroughAccessibility() throws {
        var count = 0
        for (name, text) in try PaidQuestionTests.allSources() where name != "AXValueFollower.swift" {
            count += text.components(separatedBy: ".followsAccessibilityValue(").count - 1
            #expect(Self.unfollowedTextFields(text).isEmpty, "\(name), lines \(Self.unfollowedTextFields(text)): a TextField or SecureField without .followsAccessibilityValue")
        }
        #expect(count >= 30, "the follower is on \(count) fields")
        let follower = try Self.source("AXValueFollower.swift")
        // Observed without asking for values (with .new a focused field's text recursed without end in Flimmer), the look
        // queued, nothing taken while the field is edited, and handed on the way typing does.
        #expect(follower.contains("cell.observe(\\.stringValue, options: [])") && !follower.contains("options: [.new]"))
        #expect(follower.contains("if field.currentEditor() != nil {"))
        #expect(follower.contains("field.delegate?.controlTextDidChange?("))
        #expect(follower.contains("DispatchQueue.main.async"))
    }
}
