import GlimmerCore
import GlimmerRender
import GlimmerTools
import SwiftUI
import UniformTypeIdentifiers

struct DocumentView: View {
    @State private var session: EditorSession
    @Environment(\.undoManager) private var undoManager
    @Environment(\.openSettings) private var openSettings
    @Environment(\.controlActiveState) private var activeState
    @AppStorage(Preferences.showOmnibarKey) private var showOmnibar = true
    @AppStorage(SelectionBar.showKey) private var showSelectionBar = true
    /// The chips' width at the top right, measured: the title chip gives way to it (Swedish chips are wider).
    @State private var chromeWidth: CGFloat = 360

    init(document: GlimmerDocument) {
        _session = State(initialValue: EditorSession(document: document))
    }

    /// Where the floating filter panel was dragged to, kept for the window.
    @State private var filterPanelOffset = CGSize.zero
    /// Reduce Motion: the toast fades instead of sliding.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filterPanelStart = CGSize.zero

    var body: some View {
        CanvasView(session: session)
            .overlay(alignment: .leading) {
                if session.showTools, !session.interfaceHidden {
                    // Between the chips at the top and the omnibar at the bottom; when the window is too low for every
                    // tool, the palette scrolls instead of hiding its last tools under the omnibar (COMFORT.md, 84b8c3b).
                    ViewThatFits(in: .vertical) {
                        ToolPalette(session: session)
                        ScrollView(.vertical, showsIndicators: false) { ToolPalette(session: session) }
                    }
                    .padding(.top, 56)
                    .padding(.bottom, showOmnibar ? 84 : 16)
                    .padding(.leading, 12)
                }
            }
            .overlay(alignment: .topLeading) {
                if !session.interfaceHidden {
                    GeometryReader { geo in
                        // Never under the AI, Tools, Layers and Export chips at the top right.
                        TitleChip(session: session)
                            .frame(maxWidth: max(120, geo.size.width - 84 - chromeWidth - 24), alignment: .leading)
                            .padding(.leading, 84)  // clear of the window buttons
                            .padding(.top, 10)
                    }
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if !session.interfaceHidden {
                    // Between the tool palette and the side panel, so a long row scrolls there instead of running
                    // under either (seen in Swedish at the smallest window).
                    ToolOptionsBar(session: session)
                        .padding(.top, 48)
                        .padding(.leading, session.showTools ? 92 : 0)
                        .padding(.trailing, session.showLayersPanel && !session.classicLayout ? 352 : 0)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if session.showNavigator, !session.interfaceHidden {
                    NavigatorView(session: session, canvas: session.canvas).padding(12)
                }
            }
            .overlay {
                if showSelectionBar, !session.interfaceHidden {
                    GeometryReader { geo in SelectionBar(session: session, viewSize: geo.size) }
                }
            }
            .overlay(alignment: .bottom) {
                if showOmnibar, !session.interfaceHidden, session.liquify == nil, session.transformSession == nil, session.cropSession == nil,
                   !session.isPaletteOpen {
                    Omnibar(session: session).padding(.bottom, 16)
                        .padding(.trailing, session.showLayersPanel && !session.classicLayout ? 352 : 0)   // not under the side panel
                }
            }
            .overlay(alignment: .topTrailing) {
                if !session.interfaceHidden {
                    VStack(alignment: .trailing, spacing: 10) {
                        ChromeBar(session: session)
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { chromeWidth = $0 }
                        if session.showLayersPanel && !session.classicLayout {
                            SidePanel(session: session, docked: false)
                        }
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 12)
                    .padding(.bottom, 12)
                }
            }
            .overlay(alignment: .top) {
                if session.isPaletteOpen {
                    ZStack(alignment: .top) {
                        Color.black.opacity(0.35)
                            .onTapGesture { session.isPaletteOpen = false }
                        CommandPalette(session: session).padding(.top, 110)
                    }
                    .ignoresSafeArea()
                }
            }
            .overlay(alignment: .topLeading) {
                // Floating, non-modal: the canvas stays visible for the live preview.
                if let item = session.filterDialog.map(FilterDialogItem.init) {
                    FilterSheet(session: session, settings: item.settings)
                        .id(item.id)
                        .panelSurface(cornerRadius: 14)
                        // The panel can be dragged by its edge, off the part of the picture being judged.
                        .offset(filterPanelOffset)
                        .gesture(DragGesture(minimumDistance: 4)
                            .onChanged { filterPanelOffset = CGSize(width: filterPanelStart.width + $0.translation.width,
                                                                    height: filterPanelStart.height + $0.translation.height) }
                            .onEnded { _ in filterPanelStart = filterPanelOffset })
                        .padding(.top, 96)
                        .padding(.leading, session.showTools ? 104 : 14)
                }
            }
            .overlay {
                // Between the chips and the omnibar, smaller when the window is low (it overlapped the omnibar at 640 × 452).
                if showsStartCard {
                    ViewThatFits(in: .vertical) {
                        StartCard(session: session, logoSide: 180)
                        StartCard(session: session, logoSide: 96)
                        StartCard(session: session, logoSide: 0)
                    }
                    .padding(.top, 56)
                    .padding(.bottom, showOmnibar ? 84 : 16)
                }
            }
            .overlay(alignment: .top) {
                // Brief, non-blocking feedback ("nothing to straighten" and the like).
                if let toast = session.toast {
                    HStack(spacing: 10) {
                        Text(toast)
                        if session.toastUndo != nil {
                            Button(LocalizedStringKey(session.toastActionTitle)) { session.undoToast() }
                                .buttonStyle(.link)
                        }
                    }
                        .font(.callout)
                        .padding(.horizontal, 14)
                        .frame(height: 30)
                        .panelSurface(cornerRadius: 15)
                        .padding(.top, 96)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .id(toast)
                        .accessibilityAddTraits(.isStaticText)
                }
            }
            .animation(.snappy, value: session.toast)
            .ignoresSafeArea(.container, edges: .top)
            .safeAreaInset(edge: .trailing, spacing: 0) {
                if session.classicLayout, !session.interfaceHidden {
                    SidePanel(session: session, docked: true).ignoresSafeArea(.container, edges: .top)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            // A slider held still mid-drag is still one drag (EditorSession.holdLiveEdit).
            .environment(\.liveGesture, { [weak session] held in session?.holdLiveEdit(held) })
            .sheet(item: Binding(get: { session.selectionDialog.map(SelectionDialogItem.init) },
                                 set: { session.selectionDialog = $0?.id })) { item in
                SelectionModifySheet(session: session, command: item.id)
            }
            .sheet(isPresented: $session.isRotateSheetPresented) {
                RotateCanvasSheet(session: session)
            }
            .sheet(isPresented: $session.isStrokeSheetPresented) {
                StrokeSheet(session: session)
            }
            .sheet(isPresented: $session.isExportSheetPresented) {
                ExportSheet(session: session)
            }
            .sheet(isPresented: $session.isCanvasSizePresented) {
                CanvasSizeSheet(session: session)
            }
            #if GLIMMER_PSD
            .sheet(isPresented: $session.isImportReportPresented) {
                ImportReportSheet(session: session)
            }
            .sheet(isPresented: $session.isPSDExportPresented) {
                PSDExportSheet(session: session)
            }
            #endif
            #if GLIMMER_RAW
            .sheet(isPresented: $session.isRawDevelopPresented) {
                RawDevelopSheet(session: session)
            }
            #endif
            .sheet(isPresented: $session.isImageSizePresented) {
                ImageSizeSheet(session: session)
            }
            .sheet(isPresented: $session.isLayerStylePresented) {
                LayerStyleSheet(session: session)
            }
            .sheet(isPresented: $session.isBatchSheetPresented) {
                BatchSheet(session: session)
            }
            .onChange(of: session.document.diskNotice) { _, notice in
                guard let notice else { return }
                session.document.diskNotice = nil
                session.errorMessage = notice
            }
            .alert("Glimmer", isPresented: Binding(
                get: { session.errorMessage != nil },
                set: { if !$0 { session.errorMessage = nil } }
            )) {
                Button("OK") { session.errorMessage = nil }
            } message: {
                Text(session.errorMessage ?? "")
            }
            #if GLIMMER_HEAL
            .alert(Text("This is a large area to heal"), isPresented: Binding(
                get: { session.healWarning != nil },
                set: { if !$0 { session.healWarning = nil } }
            )) {
                Button("Fill Anyway") {
                    session.healWarning = nil
                    session.ai.healSelection(allowLarge: true)
                }
                Button("Cancel", role: .cancel) { session.healWarning = nil }
            } message: {
                Text("\(session.healWarning ?? "")\n\nGenerative Fill (AI ▸ Generative Fill…) can replace larger areas.")
            }
            #endif
            .modifier(AIQuestions(session: session))
            .modifier(WindowImageDrop(session: session))
            .modifier(AliasShortcuts(session: session))
            .alert(Text("Rasterize text?"), isPresented: Binding(
                get: { session.rasterizeTextConfirmation != nil },
                set: { if !$0 { session.rasterizeTextConfirmation = nil } }
            ), presenting: session.rasterizeTextConfirmation) { count in
                Button("Rasterize", role: .destructive) { session.commitTransform(confirmed: true) }
                Button("Cancel", role: .cancel) {}
            } message: { count in
                count == 1
                    ? Text("Distort and perspective can't keep text editable: the text layer becomes pixels and can't be edited as text anymore. Undo brings the text back.")
                    : Text("Distort and perspective can't keep text editable: \(count) text layers become pixels and can't be edited as text anymore. Undo brings the text back.")
            }
            .alert(Text("\(session.offlineSibling?.displayName ?? "") is not running."), isPresented: Binding(
                get: { session.offlineSibling != nil },
                set: { if !$0 { session.offlineSibling = nil } }
            ), presenting: session.offlineSibling) { app in
                Button("Open \(app.displayName)") { AIController.launch(app, session: session) }
                Button("Cancel", role: .cancel) {}
            } message: { app in
                Text("The assistant needs \(app.displayName) for this. Open it, then ask again.")
            }
            // The smallest window that still holds the chips (as icons), the tools and the options bar without
            // cutting anything off (COMFORT.md, Drömmer 84b8c3b: a row that doesn't fit hides its buttons from AX too).
            .frame(minWidth: 640, minHeight: 420)
            .preferredColorScheme(.dark)
            .tint(Theme.accentFill)  // prominent buttons carry white text
            .focusedSceneValue(\.editorSession, session)
            .onAppear {
                session.undoManager = undoManager
                session.watchCloseButton()   // paid results outside the image are said before the window closes
                // Only a session that has a window is offered to agents.
                AgentRegistry.shared.register(session)
                DocumentOpener.shared.claimLink(for: session)
                #if GLIMMER_PSD
                DocumentOpener.shared.claimImportReport(for: session)
                #endif
            }
            .onDisappear { AgentRegistry.shared.unregister(session) }
            .onChange(of: activeState) { _, state in if state == .key { AgentRegistry.shared.markFront(session) } }
            .onChange(of: undoManager) { _, manager in session.undoManager = manager }
    }
}

extension DocumentView {
    /// An untouched, empty document greets you like the web app does.
    fileprivate var showsStartCard: Bool {
        !session.startCardDismissed && session.document.history.isEmpty && session.state.textureTileIDs.isEmpty
            && session.state.allLayers.count <= 1 && session.editingText == nil
    }
}

/// Logo, a line of guidance and the two ways in.
private struct StartCard: View {
    let session: EditorSession
    /// 180 normally; smaller, or none (0), in a low window.
    var logoSide: CGFloat = 180

    var body: some View {
        VStack(spacing: logoSide >= 180 ? 20 : 14) {
            if logoSide > 0 {
                Image("GlimmerLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: logoSide, height: logoSide)
                    .clipShape(.rect(cornerRadius: logoSide * 0.22, style: .continuous))
                    .background(GlowPulse(color: NSColor(red: 0.77, green: 0.36, blue: 1, alpha: 1), strength: 0.35, radius: logoSide * 0.13, cornerRadius: logoSide * 0.22))
                    .accessibilityLabel("Glimmer")
            }
            Text("Drop a file anywhere, paste from your clipboard, or open one — or just describe an image in the bar below and AI generates it.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.muted)
                .frame(maxWidth: 380)
            HStack(spacing: 12) {
                Button("Open Image") { DocumentOpener.shared.showOpenPanel() }
                    .buttonStyle(.borderedProminent)
                Button("⌘K Commands") { session.isPaletteOpen = true }
                Button("Start Blank") { session.startCardDismissed = true }
            }
            .controlSize(.large)
        }
        .padding(logoSide >= 180 ? 36 : 24)
        .fixedSize(horizontal: false, vertical: true)
        .panelSurface(cornerRadius: 16)
    }
}

/// The buttons along the top right, as in the web app: AI, Tools, Layers, Export, ⌘K.
private struct ChromeBar: View {
    @Bindable var session: EditorSession

    var body: some View {
        // In a narrow window the chips keep their icons and drop their titles rather than being cut off, which hid
        // them from VoiceOver and tests too (COMFORT.md, Drömmer 84b8c3b). The titles stay as accessibility labels.
        ViewThatFits(in: .horizontal) {
            chips(titles: true)
            chips(titles: false)
        }
    }

    private func chips(titles: Bool) -> some View {
        HStack(spacing: 8) {
            ChromeChip(title: "AI", systemImage: "sparkles", isOn: session.showLayersPanel && session.inspectorTab == .ai, showsTitle: titles) {
                toggle(.ai)
            }
            .help("Assistant and AI tools")
            ChromeChip(title: "Tools", systemImage: "wrench.and.screwdriver", isOn: session.showTools, showsTitle: titles) {
                session.showTools.toggle()
            }
            .help("Show or hide the tools")
            ChromeChip(title: "Layers", systemImage: "square.3.layers.3d",
                       isOn: session.showLayersPanel && session.inspectorTab != .ai, showsTitle: titles) {
                toggle(session.inspectorTab == .ai ? .layers : session.inspectorTab)
            }
            .help("Layers, paths, channels and history (⌥⌘L)")
            ChromeChip(title: "Export", systemImage: "square.and.arrow.down", showsTitle: titles) { session.perform(.export) }
                .help("Export the image")
            ChromeChip(title: "Command Palette", systemImage: "command", showsTitle: false) { session.isPaletteOpen = true }
                .help("Search commands or ask the assistant (⌘K)")
        }
        .fixedSize()
    }

    private func toggle(_ tab: EditorSession.InspectorTab) {
        if session.classicLayout {
            // The docked panel is always there; the chips just switch what it shows.
            session.inspectorTab = tab
            session.showLayersPanel = true
            return
        }
        let showing = session.showLayersPanel && (tab == .ai) == (session.inspectorTab == .ai)
        if showing {
            session.showLayersPanel = false
        } else {
            session.inspectorTab = tab
            session.showLayersPanel = true
        }
    }
}

/// The floating panel under the chips: the assistant, or layers/paths/channels/history.
private struct SidePanel: View {
    @Bindable var session: EditorSession
    /// Docked (classic layout): full height at the window's right edge, with every tab.
    let docked: Bool

    private var tabs: [EditorSession.InspectorTab] {
        docked ? EditorSession.InspectorTab.allCases : [.layers, .paths, .channels, .history]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if session.inspectorTab == .ai && !docked {
                    Text("ASSISTANT & AI").font(.caption.weight(.semibold)).kerning(1).foregroundStyle(Theme.muted)
                    Spacer(minLength: 8)
                } else {
                    Picker("Panel", selection: $session.inspectorTab) {
                        ForEach(tabs, id: \.self) { Text(LocalizedStringKey($0.rawValue)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                if !docked {
                    Button("Close", systemImage: "xmark") { session.showLayersPanel = false }
                        .help(commandHelp("Close", .toggleLayersPanel))
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .padding(.top, docked ? 28 : 0)  // below the window buttons' row
            Divider().overlay(Theme.edge)
            Group {
                switch session.inspectorTab {
                case .layers: LayersPanel(session: session)
                case .paths: PathsPanel(session: session)
                case .channels: ChannelsPanel(session: session)
                case .history: HistoryPanel(session: session)
                case .ai: AIPanel(session: session, ai: session.ai)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: 340)
        .modifier(SidePanelChrome(docked: docked))
    }
}

private struct SidePanelChrome: ViewModifier {
    let docked: Bool

    func body(content: Content) -> some View {
        if docked {
            content
                .background(Theme.panel)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.edge).frame(width: 1) }
        } else {
            content.frame(maxHeight: 640).panelSurface(cornerRadius: 12)
        }
    }
}

/// Logo, document name, size and zoom, top left (plus whatever is in progress).
private struct TitleChip: View {
    let session: EditorSession

    var body: some View {
        // A group named "Document status" whose parts are each read. A label on a combined
        // element replaced all of it: the name, the size and that the document is linked
        // (or has lost its link) were never spoken.
        content
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Document status")
    }

    private var content: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle").foregroundStyle(Theme.accent).accessibilityHidden(true)
            Text(session.linkedImage?.fileName ?? session.brokenLink?.link.fileName ?? session.explicitName ?? session.documentName).fontWeight(.medium).lineLimit(1)
            Text(verbatim: "\(session.state.width)×\(session.state.height)").foregroundStyle(.secondary)
            Text(session.canvas.zoom, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if session.paintsMask {
                Label("Editing mask", systemImage: "rectangle.dashed").foregroundStyle(.secondary)
            }
            if let link = session.linkedImage {
                // Whom it is for is never cut short; the hint after it gives way first in a narrow window.
                // (Seen as "For Fli…" in a picture of the bar, 2026-11-16; the accessibility read had the whole sentence.)
                HStack(spacing: 4) {
                    Label("For \(link.requester)", systemImage: "link").lineLimit(1).fixedSize()
                    // The hint gives way to what must be said about a window that was kept or brought back.
                    if !session.recovered && session.journalRoomTrouble == nil {
                        Text("– ⌘S saves back").lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                    }
                }
                .foregroundStyle(Theme.accent)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Editing \(link.fileName) for \(link.requester). Command-S saves it back.")
            }
            if let trouble = session.journalRoomTrouble {
                StatusLine(.error, "Latest steps not kept: disk full")
                    .lineLimit(1).truncationMode(.tail)
                    .help(trouble)
                    .accessibilityLabel(StatusKind.error.spoken(Text(verbatim: trouble)))
            }
            // One at a time: what could not be kept is the more pressing of the two (both together were cut to "Lates…" and "Broug…").
            if session.recovered && session.journalRoomTrouble == nil {
                // Said in words (SIBLINGS.md §6.6): this window was brought back, and its edits are not in the file yet.
                // (The whole sentence is said once over the canvas when the window comes back; here it may be cut short in a narrow window.)
                Group {
                    if session.keptFromLastTime {
                        StatusLine(.warning, "Kept from last time: not saved back yet")
                            .help("You left this file with edits that were not saved back. They were kept and are here again. They are not in the file until you save them back. Undo starts from here.")
                            .accessibilityLabel(StatusKind.warning.spoken(Text("Kept from last time. The edits are not saved back yet. Undo starts from here.")))
                    } else {
                        StatusLine(.warning, "Brought back: not saved back yet")
                            .help("Glimmer stopped while this file had edits that were not saved back. They were kept and are here again. They are not in the file until you save them back. Undo starts from here.")
                            .accessibilityLabel(StatusKind.warning.spoken(Text("Brought back after Glimmer stopped. The edits are not saved back yet. Undo starts from here.")))
                    }
                }
                .lineLimit(1).truncationMode(.tail)
            }
            if let broken = session.brokenLink {
                // What is wrong is never cut short; for whom gives way first.
                // What is wrong is never cut short; for whom is left out when there is no room (it was cut to "t" in a narrow window).
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        StatusLine(.error, "Can't save back").lineLimit(1).fixedSize()
                        Text("to \(broken.link.requester)").lineLimit(1).fixedSize()
                    }
                    StatusLine(.error, "Can't save back").lineLimit(1).fixedSize()
                }
                .help(broken.reason)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(StatusKind.error.spoken(Text("Was being edited for \(broken.link.requester). \(broken.reason)")))
            }
            if session.isExporting {
                ProgressView().controlSize(.small)
                Text("Exporting…").foregroundStyle(.secondary)
            }
            if let job = session.ai.jobs.first(where: { $0.status == .running }) {
                ProgressView().controlSize(.small)
                (Text(LocalizedStringKey(job.title)) + Text(verbatim: "…")).foregroundStyle(.secondary).lineLimit(1).layoutPriority(-2)
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .panelSurface(cornerRadius: 8)
        .allowsHitTesting(false)
    }
}

private struct ToolPalette: View {
    @Bindable var session: EditorSession

    var body: some View {
        VStack(spacing: 6) {
            LazyVGrid(columns: [GridItem(.fixed(32), spacing: 2), GridItem(.fixed(32), spacing: 2)], spacing: 2) {
                ForEach(CanvasNSView.availableTools, id: \.self) { tool in
                    Button {
                        session.tool = tool
                    } label: {
                        // A Label (shown as its icon) gives the button its name for VoiceOver;
                        // an accessibilityLabel on the plain button didn't reach it.
                        Label(LocalizedStringKey(tool.title), systemImage: tool.symbolName)
                            .labelStyle(.iconOnly)
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 32, height: 30)
                            .foregroundStyle(session.tool == tool ? Color.accentColor : .primary)
                            .background {
                                if session.tool == tool {
                                    RoundedRectangle(cornerRadius: 7).fill(Color.accentColor.opacity(0.15))
                                }
                            }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(tool.helpText)
                    .accessibilityLabel(Text(LocalizedStringKey(tool.title)))
                    .accessibilityAddTraits(session.tool == tool ? .isSelected : [])
                }
            }
            ColorSwatches(session: session)
        }
        .padding(6)
        .fixedSize()
        .panelSurface(cornerRadius: 12)
    }
}

/// Foreground/background colours (X swaps, D resets).
private struct ColorSwatches: View {
    @Bindable var session: EditorSession
    @Environment(\.self) private var environment

    var body: some View {
        ZStack(alignment: .topLeading) {
            ColorPicker("Background", selection: Binding(
                get: { session.background.swiftUI.opacity(session.backgroundOpacity) },
                set: {
                    session.background = SRGBColor($0, in: environment)
                    session.backgroundOpacity = Self.alpha(of: $0)
                }), supportsOpacity: true)
                .labelsHidden()
                .frame(width: 40, height: 24)
                .offset(x: 22, y: 18)
            ColorPicker("Foreground", selection: Binding(
                get: { session.foreground.swiftUI.opacity(session.foregroundOpacity) },
                set: {
                    session.foreground = SRGBColor($0, in: environment)
                    session.foregroundOpacity = Self.alpha(of: $0)
                }), supportsOpacity: true)
                .labelsHidden()
                .frame(width: 40, height: 24)
        }
        .frame(width: 66, height: 44, alignment: .topLeading)
        .help("Foreground and background colors (X swaps, D resets)")
        HStack(spacing: 2) {
            Button { session.swapColors() } label: { Image(systemName: "arrow.left.arrow.right").frame(width: 30, height: 20) }
                .help("Swap foreground and background (X)")
                .accessibilityLabel("Swap Colors")
            Button { session.resetColors() } label: { Image(systemName: "circle.lefthalf.filled").frame(width: 30, height: 20) }
                .help("Reset to black and white (D)")
                .accessibilityLabel("Reset Colors")
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(Theme.muted)
        Button {
            showSwatches.toggle()
        } label: {
            Image(systemName: "swatchpalette").frame(width: 32, height: 22)
        }
        .buttonStyle(.plain)
        .help("Swatches")
        .accessibilityLabel("Swatches")
        .popover(isPresented: $showSwatches, arrowEdge: .trailing) {
            SwatchesView(session: session)
        }
    }

    @State private var showSwatches = false

    static func alpha(of color: Color) -> Double {
        Double(NSColor(color).usingColorSpace(.sRGB)?.alphaComponent ?? 1)
    }
}

/// A palette of colour swatches: click sets the foreground, ⌥-click the
/// background. Saved swatches persist across documents.
private struct SwatchesView: View {
    @Bindable var session: EditorSession
    @AppStorage("swatches.saved") private var savedData = Data()

    private static let defaults: [SRGBColor] = [
        SRGBColor(0, 0, 0), SRGBColor(0.25, 0.25, 0.25), SRGBColor(0.5, 0.5, 0.5), SRGBColor(0.75, 0.75, 0.75), SRGBColor(1, 1, 1),
        SRGBColor(0.86, 0.15, 0.15), SRGBColor(0.96, 0.45, 0.1), SRGBColor(0.98, 0.8, 0.1), SRGBColor(0.35, 0.72, 0.25),
        SRGBColor(0.1, 0.6, 0.55), SRGBColor(0.15, 0.55, 0.9), SRGBColor(0.3, 0.3, 0.8), SRGBColor(0.55, 0.3, 0.75),
        SRGBColor(0.9, 0.35, 0.6), SRGBColor(0.55, 0.36, 0.2), SRGBColor(0.96, 0.87, 0.72), SRGBColor(0.75, 0.55, 0.45),
        SRGBColor(0.35, 0.45, 0.3), SRGBColor(0.2, 0.25, 0.35), SRGBColor(0.95, 0.6, 0.55),
    ]

    private var saved: [SRGBColor] { (try? JSONDecoder().decode([SRGBColor].self, from: savedData)) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Swatches").font(.headline)
            grid(Self.defaults, removable: false)
            HStack {
                Text("Saved").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Add Foreground", systemImage: "plus") {
                    var s = saved
                    if !s.contains(session.foreground) { s.append(session.foreground) }
                    savedData = (try? JSONEncoder().encode(s)) ?? savedData
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Save the foreground color")
            }
            if saved.isEmpty {
                Text("Click + to save the foreground color.").font(.caption).foregroundStyle(.secondary)
            } else {
                grid(saved, removable: true)
            }
            Text("Click: foreground · ⌥-click: background").font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 236)
    }

    static func hex(_ c: SRGBColor) -> String {
        func b(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", b(c.r), b(c.g), b(c.b))
    }

    private func grid(_ colors: [SRGBColor], removable: Bool) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 8), count: 5), spacing: 8) {
            ForEach(Array(colors.enumerated()), id: \.offset) { _, c in
                // A real button, so the keyboard reaches it; ⌥-click sets the background.
                Button {
                    if NSEvent.modifierFlags.contains(.option) { session.background = c } else { session.foreground = c }
                } label: {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(c.swiftUI)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                    .contextMenu {
                        if removable {
                            Button("Remove") {
                                let before = savedData
                                let s = saved.filter { $0 != c }
                                savedData = (try? JSONEncoder().encode(s)) ?? savedData
                                // UserDefaults, the same store @AppStorage writes, so Undo works after the popover closes.
                                session.showToast(String(localized: "Removed the swatch \(Self.hex(c))")) {
                                    UserDefaults.standard.set(before, forKey: "swatches.saved")
                                }
                            }
                        }
                    }
                    .accessibilityLabel(Text("Color \(Self.hex(c))"))
                    .accessibilityHint(Text("Sets the foreground color."))
                    .accessibilityAction(named: Text("Set as Background")) { session.background = c }
            }
        }
    }
}

extension ToolID {
    var title: String {
        switch self {
        case .move: "Move"
        case .hand: "Hand"
        case .rectangleMarquee: "Rectangular Marquee"
        case .ellipseMarquee: "Elliptical Marquee"
        case .lasso: "Lasso"
        case .polygonLasso: "Polygonal Lasso"
        case .magicWand: "Magic Wand"
        case .magicSelect: "Magic Select"
        case .brush: "Brush"
        case .eraser: "Eraser"
        case .paintBucket: "Paint Bucket"
        case .gradient: "Gradient"
        case .eyedropper: "Eyedropper"
        case .crop: "Crop"
        case .cloneStamp: "Clone Stamp"
        case .patternStamp: "Pattern Stamp"
        case .healingBrush: "Healing Brush"
        case .dodge: "Dodge"
        case .burn: "Burn"
        case .blur: "Blur"
        case .sharpen: "Sharpen"
        case .smudge: "Smudge"
        case .freeTransform: "Free Transform"
        case .type: "Type"
        case .pen: "Pen"
        case .shape: "Shape"
        }
    }

    var symbolName: String {
        switch self {
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .hand: "hand.raised"
        case .rectangleMarquee: "rectangle.dashed"
        case .ellipseMarquee: "circle.dashed"
        case .lasso: "lasso"
        case .polygonLasso: "skew"
        case .magicWand: "wand.and.stars"
        case .magicSelect: "wand.and.sparkles"
        case .brush: "paintbrush.pointed"
        case .eraser: "eraser"
        case .paintBucket: "drop.halffull"
        case .gradient: "square.bottomhalf.filled"
        case .eyedropper: "eyedropper"
        case .crop: "crop"
        case .cloneStamp: "seal"
        case .patternStamp: "square.grid.3x3.square"
        case .healingBrush: "bandage"
        case .dodge: "circle.lefthalf.filled"
        case .burn: "flame"
        case .blur: "drop.halffull"
        case .sharpen: "triangle"
        case .smudge: "hand.point.up"
        case .freeTransform: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left"
        case .type: "textformat"
        case .pen: "pencil.tip.crop.circle"
        case .shape: "square.on.circle"
        }
    }

    var helpText: String {
        if let key = shortcutKey { "\(title) (\(String(key).uppercased()))" } else { title }
    }
}

/// The AI's questions to the person, kept out of DocumentView's chain (it grew too long to type-check):
/// a paid job or plan, a model to download, and the first request to a text service.
private struct AIQuestions: ViewModifier {
    let session: EditorSession
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content
        .sheet(item: Binding(get: { session.ai.paidQuestion }, set: { session.ai.paidQuestion = $0 })) { question in
            PaidQuestionSheet(question: question) { yes in
                session.ai.paidQuestion = nil
                if yes { question.start() }
            }
        }
        .sheet(item: Binding(get: { session.ai.modelRequest }, set: { session.ai.modelRequest = $0 })) { request in
            ModelDownloadSheet(models: request.models) { downloaded in
                session.ai.modelRequest = nil
                if downloaded { request.retry?() }
            }
        }
        // A model that can't see: an alert (nothing is sent either way).
        .alert(Text(verbatim: session.textNotice?.title ?? ""), isPresented: Binding(
            get: { session.textNotice?.kind == .cantSee },
            set: { if !$0 { session.textNotice = nil } }
        ), presenting: session.textNotice) { _ in
            // Lands on the AI tab, where the model is chosen (COMFORT.md 68).
            Button("Open Settings…") { UserDefaults.standard.set("ai", forKey: SettingsView.tabKey); openSettings() }
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(verbatim: notice.message)
        }
        // A request that goes to a paid service: a sheet where Return sends nothing and Esc is Not Now.
        .sheet(item: Binding(
            get: { session.textNotice.flatMap { $0.kind == .cantSee ? nil : $0 } },
            set: { if $0 == nil { session.textNotice = nil } }
        )) { notice in
            TextNoticeSheet(notice: notice) { send in
                session.textNotice = nil
                if send { notice.proceed?() }
            }
        }
    }
}

/// Image files dropped anywhere on the window (panels, bars), not only on the canvas, become a layer in the
/// middle of the canvas; the window is outlined while it would take them (COMFORT.md 22). The canvas itself
/// places a drop where it lands.
/// Second shortcuts that a menu item can't carry (it has one), answered by the window wherever the focus
/// is, not only on the canvas: ⌘= zooms in as ⌘+ does, ⌘Y redoes, ⇧⌘A deselects (SIBLINGS.md, "Komfort":
/// shortcuts work wherever the focus is in the window). A text field keeps ⌘Y and ⇧⌘A for itself.
private struct AliasShortcuts: ViewModifier {
    let session: EditorSession

    func body(content: Content) -> some View {
        content.background {
            Group {
                Button("Zoom In") { session.perform(.zoomIn) }.keyboardShortcut("=", modifiers: .command)
                Button("Redo") { if !Self.textIsEditing { session.redo() } }.keyboardShortcut("y", modifiers: .command)
                Button("Deselect") { if !Self.textIsEditing { session.perform(.deselect) } }.keyboardShortcut("a", modifiers: [.command, .shift])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
        }
    }

    /// A text field or view is being typed in.
    @MainActor static var textIsEditing: Bool { NSApp.keyWindow?.firstResponder is NSTextView }
}

private struct WindowImageDrop: ViewModifier {
    let session: EditorSession
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                let images = urls.filter { (UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image)) ?? false }
                guard !images.isEmpty else { return false }
                session.place(urls: images)
                return true
            } isTargeted: { targeted = $0 }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3)
                        .allowsHitTesting(false)
                }
            }
    }
}

