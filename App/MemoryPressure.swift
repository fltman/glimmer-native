import Dispatch
import Foundation

/// The system's memory pressure, passed on to whatever can give memory back (2026-11-26: with swap near full, a
/// large document kept every composite tile it had shown and up to an eighth of the Mac's memory of encoded layers).
///
/// A warning drops what is cheap to rebuild: composite tiles away from the view, pooled textures, what is kept for
/// layers that are gone, the encoded layers kept between autosaves (and keeping new ones until pressure is normal
/// again), a Navigator image nobody sees. Critical also drops tiles just outside the view, what is kept for hidden
/// layers, and the AI's depth map. Pixels, undo and anything unsaved are never touched: everything dropped is
/// rebuilt from the document when it is needed, and looks the same.
@MainActor
final class MemoryPressure {
    enum Level: String { case normal, warning, critical }

    static let shared = MemoryPressure()
    /// Posted on the main thread with `userInfo["level"]` (a `Level` raw value).
    static let changed = Notification.Name("GlimmerMemoryPressure")

    private(set) var level: Level = .normal
    /// Bytes given back by the handlers of the last `post`: textures and encoded layers (Debug route, log).
    var freedBytes = 0

    private let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)

    private init() {
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let event = self.source.data
                self.post(event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal)
            }
        }
        source.activate()
    }

    /// Starts listening (at launch).
    func start() {}

    /// What a real event does; also the Debug route `POST /api/v1/debug/memory-pressure`.
    @discardableResult
    func post(_ level: Level) -> Int {
        self.level = level
        freedBytes = 0
        NotificationCenter.default.post(name: Self.changed, object: nil, userInfo: ["level": level.rawValue])
        return freedBytes
    }

    /// The level a notification carries.
    nonisolated static func level(of note: Notification) -> Level {
        (note.userInfo?["level"] as? String).flatMap(Level.init(rawValue:)) ?? .normal
    }
}
