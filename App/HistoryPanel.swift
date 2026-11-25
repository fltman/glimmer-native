import SwiftUI

/// Every undoable step since the document was opened. Clicking a step undoes
/// or redoes to it; later steps stay redoable until the next edit.
struct HistoryPanel: View {
    let session: EditorSession

    var body: some View {
        let document = session.document
        ScrollViewReader { proxy in
            // ↑↓ step through the history, as a click on a row does (COMFORT.md 34).
            List(selection: Binding(get: { document.historyIndex }, set: { i in
                guard let i, i != document.historyIndex else { return }
                session.commitLiveEdit()
                session.document.jumpToHistory(i, undoManager: session.undoManager)
            })) {
                row("Open", systemImage: "doc", index: 0, current: document.historyIndex == 0, future: false)
                ForEach(Array(document.history.enumerated()), id: \.offset) { i, name in
                    row(name, systemImage: "arrow.uturn.backward.circle", index: i + 1,
                        current: document.historyIndex == i + 1, future: i + 1 > document.historyIndex)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            // The current step stays in view: after a new step, and after Undo and Redo too (⌘Z far back
            // used to leave the highlighted row out of sight), and when the panel opens.
            .onChange(of: document.history.count) { proxy.scrollTo(document.history.count, anchor: .bottom) }
            .onChange(of: document.historyIndex) { _, i in proxy.scrollTo(i) }
            .onAppear { proxy.scrollTo(document.historyIndex) }
        }
        Text(document.stepsOnDisk > 0
             ? "Keeps the last \(GlimmerDocument.historyLimit) steps; \(document.stepsOnDisk) older ones are on disk. Change it in Settings › Performance."
             : "Keeps the last \(GlimmerDocument.historyLimit) steps. Change it in Settings › Performance.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(8)
    }

    private func row(_ name: String, systemImage: String, index: Int, current: Bool, future: Bool) -> some View {
        Button {
            session.commitLiveEdit()
            session.document.jumpToHistory(index, undoManager: session.undoManager)
        } label: {
            Label(LocalizedStringKey(name), systemImage: systemImage)
                .foregroundStyle(future ? .tertiary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hoverHighlight(cornerRadius: 4)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(current ? Color.accentColor.opacity(0.2) : Color.clear)
        .id(index)
        .tag(index)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityHint(future ? "Redo to this step" : "Undo to this step")
        // The same as a click, in words, plus the Edit menu's Undo and Redo.
        .contextMenu {
            Button(future ? "Redo to This Step" : "Undo to This Step") {
                session.commitLiveEdit()
                session.document.jumpToHistory(index, undoManager: session.undoManager)
            }
            .disabled(current)
            Divider()
            Button("Undo") { session.undo() }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(session.undoManager?.canUndo != true)
            Button("Redo") { session.redo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(session.undoManager?.canRedo != true)
        }
    }
}
