import AppKit
import GlimmerAI
import ImageIO
import GlimmerCore
import GlimmerRender
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// What a batch does to every image.
enum BatchRecipe: Hashable {
    case convertOnly
    case autoEnhance
    case removeBackground
    case preset(String)
    case action(UUID)

    /// How it is kept between uses of Batch Process.
    var key: String {
        switch self {
        case .convertOnly: "convertOnly"
        case .autoEnhance: "autoEnhance"
        case .removeBackground: "removeBackground"
        case .preset(let id): "preset:" + id
        case .action(let id): "action:" + id.uuidString
        }
    }

    init?(key: String) {
        switch key {
        case "convertOnly": self = .convertOnly
        case "autoEnhance": self = .autoEnhance
        case "removeBackground": self = .removeBackground
        default:
            if key.hasPrefix("preset:") { self = .preset(String(key.dropFirst(7))) }
            else if key.hasPrefix("action:"), let id = UUID(uuidString: String(key.dropFirst(7))) { self = .action(id) }
            else { return nil }
        }
    }
}

/// Runs a recipe over many files and writes the results to a folder. The work
/// happens off the main thread, one file at a time, with the same headless
/// code that Shortcuts uses. Rating runs a few photos at a time.
@MainActor
@Observable
final class BatchRunner {
    struct Outcome: Identifiable {
        let id = UUID()
        let source: URL
        var output: URL?
        var error: String?
    }

    private(set) var outcomes: [Outcome] = []
    /// Whether each processed file succeeded, by file: a row looks itself up here, not through all outcomes.
    private(set) var succeeded: [URL: Bool] = [:]
    /// The outcomes that failed, as they come, for the list under the progress bar.
    private(set) var failures: [Outcome] = []
    private(set) var isRunning = false
    private(set) var done = 0
    private(set) var total = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    func start(files: [URL], recipe: BatchRecipe, options: ExportOptions, destination: URL, suffix: String) {
        guard !isRunning, !files.isEmpty else { return }
        let action: SavedAction?
        if case .action(let id) = recipe { action = SavedAction.load().first { $0.id == id } } else { action = nil }
        outcomes = []
        succeeded = [:]
        failures = []
        done = 0
        total = files.count
        isRunning = true
        task = Task { [weak self] in
            let access = destination.startAccessingSecurityScopedResource()
            defer { if access { destination.stopAccessingSecurityScopedResource() } }
            for url in files {
                if Task.isCancelled { break }
                // Stop reaches the file being processed, not only the next one.
                let result: Result<URL, Error> = await imageWork {
                    Result { try Self.process(url, recipe: recipe, action: action, options: options,
                                              destination: destination, suffix: suffix) }
                }
                guard let self else { return }
                switch result {
                case .success(let out):
                    self.outcomes.append(Outcome(source: url, output: out))
                    self.succeeded[url] = true
                case .failure(let error):
                    let failed = Outcome(source: url, error: (error as? HeadlessEditor.Failure)?.message ?? error.localizedDescription)
                    self.outcomes.append(failed)
                    self.failures.append(failed)
                    self.succeeded[url] = false
                }
                self.done += 1
            }
            self?.isRunning = false
        }
    }

    func cancel() { task?.cancel() }

    // MARK: Rating

    private(set) var ratings: [URL: PhotoQuality.Rating] = [:]
    /// Files that couldn't be read for rating: shown as such, kept by Keep, tried again by Rate Photos (COMFORT.md 69).
    private(set) var unreadable: Set<URL> = []
    private(set) var isRating = false
    private(set) var rated = 0

    /// How many photos are rated at the same time.
    static let ratingWidth = 4

    /// Rates the photos on this Mac (aesthetics and sharpness), a few at a time.
    func rate(_ files: [URL]) {
        guard !isRating, !isRunning else { return }
        // Unreadable files are tried again: a file still being copied may read now.
        let todo = files.filter { ratings[$0] == nil }
        guard !todo.isEmpty else { return }
        isRating = true
        rated = 0
        task = Task { [weak self] in
            await withTaskGroup(of: (URL, PhotoQuality.Rating?).self) { group in
                var next = todo.makeIterator()
                for _ in 0..<Self.ratingWidth {
                    guard let url = next.next() else { break }
                    group.addTask(priority: .userInitiated) { (url, Self.thumbnail(url).map(PhotoQuality.rate)) }
                }
                while let (url, rating) = await group.next() {
                    guard let self, !Task.isCancelled else { group.cancelAll(); break }
                    if let rating { self.ratings[url] = rating; self.unreadable.remove(url) } else { self.unreadable.insert(url) }
                    self.rated += 1
                    if let url = next.next() {
                        group.addTask(priority: .userInitiated) { (url, Self.thumbnail(url).map(PhotoQuality.rate)) }
                    }
                }
            }
            self?.isRating = false
        }
    }

    /// A ~1024-pixel copy straight from the file (much faster than decoding it all).
    nonisolated static func thumbnail(_ url: URL) -> CGImage? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1024,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary)
    }

    nonisolated static func process(_ url: URL, recipe: BatchRecipe, action: SavedAction?, options: ExportOptions,
                                    destination: URL, suffix: String) throws -> URL {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var state = try HeadlessEditor.document(contentsOf: url)
        switch recipe {
        case .convertOnly: break
        case .autoEnhance: state = try HeadlessEditor.autoEnhance(state)
        case .removeBackground: state = try HeadlessEditor.removeBackground(state)
        case .preset(let id):
            guard let preset = Preset.all.first(where: { $0.id == id }) else {
                throw HeadlessEditor.Failure(message: "That preset no longer exists.")
            }
            state = try HeadlessEditor.applyPreset(preset, to: state)
        case .action:
            guard let action else { throw HeadlessEditor.Failure(message: "That action no longer exists.") }
            state = try HeadlessEditor.run(action, on: state)
        }
        let image = try ImageExporter.convert(try ImageExporter.flatten(state, context: HeadlessEditor.metal), options: options)
        let data = try ImageExporter.encode(image, options: options)
        // The suffix is typed by the person: the name is made safe as a whole (SafeFileName).
        let out = uniqueURL(in: destination, base: SafeFileName.make(url.deletingPathExtension().lastPathComponent + suffix,
                                                                     fallback: url.deletingPathExtension().lastPathComponent),
                            ext: options.format == .jpeg ? "jpg" : options.format.contentType.preferredFilenameExtension ?? options.format.rawValue)
        try data.write(to: out, options: .atomic)
        return out
    }

    /// `base.ext` in `folder`, numbered if that name is taken.
    nonisolated static func uniqueURL(in folder: URL, base: String, ext: String) -> URL {
        var candidate = folder.appending(path: "\(base).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = folder.appending(path: "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}

struct BatchSheet: View {
    @Bindable var session: EditorSession
    @Environment(\.dismiss) private var dismiss
    @State private var files: [URL] = []
    @State private var recipe: BatchRecipe = .autoEnhance
    @State private var options = ExportOptions(format: .jpeg)
    @State private var destination: URL?
    @State private var suffix = ""
    @State private var runner = BatchRunner()
    @State private var isTargeted = false
    /// A dropped or chosen folder is being read (off the main thread).
    @State private var isAdding = false
    /// Files selected in the list, for ⌫.
    @State private var selectedFiles: Set<URL> = []
    /// The file Quick Look shows (Space), nil when it is closed.
    @State private var quickLookURL: URL?

    /// What Batch Process keeps between uses: the recipe, the format and quality, the suffix and the
    /// destination folder (a security-scoped bookmark, as the sandbox requires).
    static let recipeKey = "batch.recipe", formatKey = "batch.format", qualityKey = "batch.quality",
               suffixKey = "batch.suffix", destinationKey = "batch.destination"

    private func loadRemembered() {
        let d = UserDefaults.standard
        if let key = d.string(forKey: Self.recipeKey), let r = BatchRecipe(key: key) { recipe = r }
        if let f = d.string(forKey: Self.formatKey).flatMap(ExportOptions.Format.init(rawValue:)) { options.format = f }
        if d.object(forKey: Self.qualityKey) != nil { options.quality = d.double(forKey: Self.qualityKey) }
        suffix = d.string(forKey: Self.suffixKey) ?? suffix
        if let data = d.data(forKey: Self.destinationKey) {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
               FileManager.default.fileExists(atPath: url.path) { destination = url }
        }
    }

    private func remember() {
        let d = UserDefaults.standard
        d.set(recipe.key, forKey: Self.recipeKey)
        d.set(options.format.rawValue, forKey: Self.formatKey)
        d.set(options.quality, forKey: Self.qualityKey)
        d.set(suffix, forKey: Self.suffixKey)
        if let destination, let data = try? destination.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            d.set(data, forKey: Self.destinationKey)
        }
    }

    /// Why Process can't start now, said beside it rather than only greying it.
    private var processBlocker: String? {
        if files.isEmpty { return String(localized: "Add images first.") }
        if destination == nil { return String(localized: "Choose a folder for the results.") }
        if isAdding { return String(localized: "Still reading the folder…") }
        if runner.isRating { return String(localized: "Wait for the rating to finish, or stop it.") }
        return nil
    }

    static let imageTypes: [UTType] = [.image, UTType(exportedAs: "com.brattoo.glimmer.document")]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    fileList
                    HStack {
                        Button("Add Images…", systemImage: "plus") { addFiles() }
                        if !files.isEmpty {
                            Button("Clear") { files = [] }
                        }
                        Spacer()
                        if isAdding { ProgressView().controlSize(.small) }
                        Text("\(files.count) images").foregroundStyle(.secondary).monospacedDigit()
                    }
                    if !files.isEmpty { BatchRatingBar(runner: runner, files: $files) }
                } header: {
                    Text("Images")
                }
                Section {
                    Picker("Apply", selection: $recipe) {
                        Text("Auto Enhance").tag(BatchRecipe.autoEnhance)
                        Text("Remove Background").tag(BatchRecipe.removeBackground)
                        Text("Nothing (convert only)").tag(BatchRecipe.convertOnly)
                        Divider()
                        ForEach(Preset.all, id: \.id) { p in Text(LocalizedStringKey(p.name)).tag(BatchRecipe.preset(p.id)) }
                        if !session.ai.savedActions.isEmpty {
                            Divider()
                            ForEach(session.ai.savedActions) { a in Text(a.name).tag(BatchRecipe.action(a.id)) }
                        }
                    }
                    if case .action = recipe {
                        Text("Steps that need the window or a paid AI job are not run in a batch.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    if recipe == .removeBackground, !options.format.supportsAlpha {
                        Text("JPEG has no transparency: the background turns white. Choose PNG, HEIC or WebP to keep it.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Recipe")
                }
                Section {
                    Picker("Format", selection: $options.format) {
                        ForEach(ExportOptions.Format.allCases) { Text(LocalizedStringKey($0.title)).tag($0) }
                    }
                    if options.format.hasQuality {
                        LabeledContent("Quality") {
                            HStack {
                                Slider(value: $options.quality, in: 0.1...1)
                                    .accessibilityValue(Text(options.quality, format: .percent.precision(.fractionLength(0))))
                                Text(options.quality, format: .percent.precision(.fractionLength(0)))
                                    .monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                    ExportLimitsFields(options: $options)
                    LabeledContent("Save to") {
                        HStack {
                            Text(destination?.lastPathComponent ?? String(localized: "Choose a folder"))
                                .foregroundStyle(destination == nil ? .secondary : .primary)
                                .lineLimit(1).truncationMode(.middle)
                            Button("Choose…") { chooseDestination() }
                        }
                        // A folder dropped from the Finder is chosen as well as one picked in the panel (COMFORT.md 71).
                        .dropDestination(for: URL.self) { urls, _ in
                            guard let folder = urls.first(where: { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true })
                            else { return false }
                            destination = folder
                            return true
                        }
                    }
                    TextField("Name suffix", text: $suffix, prompt: Text("e.g. -edited"))
                        .followsAccessibilityValue($suffix)
                } header: {
                    Text("Output")
                }
                if runner.total > 0 { BatchProgressSection(runner: runner) }
            }
            .formStyle(.grouped)

            HStack {
                if !runner.isRunning, runner.done > 0, let destination {
                    Button("Show in Finder") {
                        let written = runner.outcomes.compactMap(\.output)
                        NSWorkspace.shared.activateFileViewerSelecting(written.isEmpty ? [destination] : written)
                    }
                }
                Spacer()
                if runner.isRunning {
                    Button("Stop") { runner.cancel() }
                        .keyboardShortcut(.cancelAction)   // Esc stops a running batch (COMFORT.md 42)
                } else {
                    Button("Close", role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                if let processBlocker, !runner.isRunning {
                    Text(verbatim: processBlocker).font(.callout).foregroundStyle(.secondary)
                }
                Button("Process \(files.count) Images") {
                    guard let destination else { return }
                    remember()
                    runner.start(files: files, recipe: recipe, options: options, destination: destination, suffix: suffix)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(processBlocker != nil || runner.isRunning)
                .help(Text(verbatim: processBlocker ?? ""))
            }
            .padding()
        }
        .frame(width: 520, height: 660)
        .onAppear(perform: loadRemembered)
        .onDisappear(perform: remember)
    }

    private var fileList: some View {
        ZStack {
            if files.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "photo.stack").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Drop images or folders here").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                List(selection: $selectedFiles) {
                    // Each row is its own view: a new rating or result redraws the rows on screen, not the whole list.
                    ForEach(files, id: \.self) { url in
                        BatchFileRow(url: url, runner: runner)
                            .contextMenu {
                                Button("Remove from List") { files.removeAll { $0 == url }; selectedFiles.remove(url) }
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                    }
                    .onDelete { files.remove(atOffsets: $0) }
                }
                // Space shows the selected file in Quick Look, as in the Finder (COMFORT.md 34).
                .onKeyPress(.space) {
                    guard let first = files.first(where: { selectedFiles.contains($0) }) else { return .ignored }
                    quickLookURL = first
                    return .handled
                }
                .quickLookPreview($quickLookURL, in: files)
                // ⌫ removes the selected files from the list (the files themselves stay where they are).
                .onDeleteCommand {
                    files.removeAll { selectedFiles.contains($0) }
                    selectedFiles = []
                }
                .frame(minHeight: 110, maxHeight: 160)
            }
        }
        .overlay { if isTargeted { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent, lineWidth: 2) } }
        .dropDestination(for: URL.self) { urls, _ in
            add(urls)
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private func addFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = Self.imageTypes
        panel.prompt = String(localized: "Add")
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    /// Adds image files, looking one level into folders. A folder is read off the main thread, so a very
    /// large one does not stop the window; each file is added once.
    private func add(_ urls: [URL]) {
        isAdding = true
        Task {
            let found = await imageWork(priority: .userInitiated) { BatchFiles.images(in: urls) }
            files = BatchFiles.merge(files, with: found)
            isAdding = false
        }
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Save Here")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        destination = url
    }
}

/// One file in the batch list: its name, its rating once rated, and whether it was processed.
private struct BatchFileRow: View {
    let url: URL
    let runner: BatchRunner

    var body: some View {
        HStack {
            Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
            Spacer()
            if let r = runner.ratings[url] {
                if r.isBlurry { BatchBadge(text: "Blurry") }   // a property of the photo, not a state
                if r.isUtility { BatchBadge(text: "Document") }
                Text(String(repeating: "★", count: r.stars) + String(repeating: "☆", count: 5 - r.stars))
                    .font(.caption).foregroundStyle(Theme.accent)
                    .help("Aesthetics \(String(format: "%.2f", r.aesthetics)), sharpness \(Int(r.sharpness * 100)) %")
            }
            if runner.unreadable.contains(url) {
                StatusLine(.warning, "Can't read").font(.caption)
                    .help("Glimmer couldn't read this file to rate it. Rate Photos tries again; Keep leaves it in the list.")
            }
            if let ok = runner.succeeded[url] {
                StatusSymbol(ok ? .success : .error)
                    .accessibilityLabel(ok ? StatusKind.success.spokenName : StatusKind.error.spokenName)
            }
        }
    }
}

private struct BatchBadge: View {
    let text: LocalizedStringKey

    var body: some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.6)))
    }
}

/// Rate the photos, then sort them or keep only the best. Its own view, so the progress of a rating
/// redraws this bar and not the sheet with its list. What needs every file (all rated? how many blurry?)
/// is worked out only when no rating is running.
private struct BatchRatingBar: View {
    let runner: BatchRunner
    @Binding var files: [URL]

    var body: some View {
        HStack {
            if runner.isRating {
                ProgressView(value: Double(runner.rated), total: Double(max(files.count, 1)))
                    .frame(width: 120)
                Text("Rating…").foregroundStyle(.secondary)
                Spacer()
                // A long rating can be stopped; what is rated so far stays.
                Button("Stop") { runner.cancel() }
            } else {
                let ratedAll = files.allSatisfy { runner.ratings[$0] != nil || runner.unreadable.contains($0) }
                if !ratedAll {
                    Button("Rate Photos", systemImage: "star.leadinghalf.filled") { runner.rate(files) }
                        .help("Scores every photo for aesthetics and sharpness on this Mac, so you can keep the best")
                } else {
                    Button("Best First", systemImage: "arrow.up.arrow.down") {
                        files.sort { (runner.ratings[$0]?.score ?? -9) > (runner.ratings[$1]?.score ?? -9) }
                    }
                    Menu("Keep") {
                        // A file that couldn't be read has no stars: Keep leaves it in the list (it is marked), never drops it unseen.
                        Button("Without Blurry Photos") { files.removeAll { runner.ratings[$0]?.isBlurry == true } }
                        Button("Without Documents and Screenshots") { files.removeAll { runner.ratings[$0]?.isUtility == true } }
                        Divider()
                        Button("4 Stars and Up") { files.removeAll { (runner.ratings[$0]?.stars ?? 5) < 4 } }
                        Button("Best Half") { keepBest(fraction: 0.5) }
                        Button("Best Quarter") { keepBest(fraction: 0.25) }
                    }
                    .fixedSize()
                }
                Spacer()
                if ratedAll {
                    let blurry = files.filter { runner.ratings[$0]?.isBlurry == true }.count
                    if blurry > 0 { Text("\(blurry) blurry").foregroundStyle(.secondary).font(.callout) }   // a count, not a state
                }
            }
        }
    }

    private func keepBest(fraction: Double) {
        let keep = max(1, Int((Double(files.count) * fraction).rounded(.up)))
        let best = Set(files.sorted { (runner.ratings[$0]?.score ?? -9) > (runner.ratings[$1]?.score ?? -9) }.prefix(keep))
        files.removeAll { !best.contains($0) && !runner.unreadable.contains($0) }
    }
}

/// The progress of a batch run and the files that failed. Its own view, so each finished file redraws
/// this section and not the sheet with its list.
private struct BatchProgressSection: View {
    let runner: BatchRunner

    var body: some View {
        Section {
            ProgressView(value: Double(runner.done), total: Double(max(runner.total, 1))) {
                Text(runner.isRunning ? "Processing \(runner.done + 1) of \(runner.total)…"
                                      : "Finished \(runner.done - runner.failures.count) of \(runner.total)")
            }
            ForEach(runner.failures) { o in
                StatusLine(.error, verbatim: "\(o.source.lastPathComponent): \(o.error ?? "")")
                    .font(.callout)
            }
        }
    }
}
