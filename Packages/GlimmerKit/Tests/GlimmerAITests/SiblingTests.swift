import Foundation
@testable import GlimmerAI
import GlimmerCore
import Testing

/// A made-up Jämmer behind a URLProtocol: no sockets, no real app. Flimmer isn't running.
final class FakeJammer: URLProtocol, @unchecked Sendable {
    struct Seen: Sendable { var method: String; var url: URL; var headers: [String: String]; var body: Data? }
    nonisolated(unsafe) static var seen: [Seen] = []
    nonisolated(unsafe) static var running = true
    nonisolated(unsafe) static var statusBundleID: String?
    /// How many of Episode 7's waveform answers come first as not ready: "building", then all zeros.
    nonisolated(unsafe) static var waveformNotReady = 0
    /// Episode 7's waveform: zero in every column, every time (a silent or unread sound).
    nonisolated(unsafe) static var waveformSilent = false
    static let lock = NSLock()

    static func reset(running: Bool = true, bundleID: String? = nil, waveformNotReady: Int = 0, waveformSilent: Bool = false) {
        lock.withLock { seen = []; self.running = running; statusBundleID = bundleID
                        self.waveformNotReady = waveformNotReady; self.waveformSilent = waveformSilent }
    }
    static var requests: [Seen] { lock.withLock { seen } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open(); var data = Data(); var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: 4096); if n <= 0 { break }; data.append(buf, count: n) }
            stream.close(); body = data
        }
        let isRunning = Self.lock.withLock {
            Self.seen.append(Seen(method: request.httpMethod ?? "GET", url: url, headers: request.allHTTPHeaderFields ?? [:], body: body))
            return Self.running
        }
        guard isRunning, url.port == 9003 else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return
        }
        let (status, json) = Self.answer(request.httpMethod ?? "GET", url)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func answer(_ method: String, _ url: URL) -> (Int, Any) {
        switch (method, url.path) {
        case ("GET", "/api/v1/status"):
            var app: [String: Any] = ["name": "Jammer", "version": "0.1.0"]
            if let id = lock.withLock({ statusBundleID }) { app["bundleID"] = id }
            return (200, ["app": app])
        case ("GET", "/api/v1/operations"):
            let start: [String: Any] = ["type": "number", "x-in": "query"]
            let id: [String: Any] = ["type": "string", "x-in": "path"]
            return (200, ["operations": [
                ["name": "gain", "description": "Change the level.", "paid": false, "undoable": true, "startsJob": false,
                 "params": ["type": "object", "properties": ["db": ["type": "number"]], "required": ["db"]]],
                ["name": "echo", "description": "Add an echo.", "paid": false, "undoable": true, "startsJob": false,
                 "params": ["type": "object", "properties": ["delay": ["type": "number"]], "required": [String]()]],
                ["name": "analysis", "description": "Measure loudness.", "paid": false, "undoable": false, "startsJob": false,
                 "params": ["type": "object", "properties": ["id": id, "start": start], "required": ["id"]],
                 "call": ["method": "GET", "path": "/api/v1/documents/{id}/analysis"]],
                ["name": "restore", "description": "Clean up the sound.", "paid": false, "undoable": true, "startsJob": true,
                 "params": ["type": "object", "properties": ["id": id, "strength": ["type": "number"]], "required": ["id"]],
                 "call": ["method": "POST", "path": "/api/v1/documents/{id}/restore"]],
                ["name": "studio_voice", "description": "Cloud voice.", "paid": true, "undoable": true, "startsJob": true,
                 "params": ["type": "object", "properties": [:], "required": [String]()]],
                ["name": "bad name!", "description": "Malformed."],
            ]])
        case ("GET", "/api/v1/documents"):
            return (200, ["documents": [["id": "D2", "name": "Intro", "duration": 3.0], ["id": "D1", "name": "Episode 7", "duration": 42.5, "frontmost": true]]])
        case ("POST", "/api/v1/documents/D1/steps"), ("POST", "/api/v1/documents/D2/steps"):
            return (200, ["results": [["index": 0, "status": "done"]]])
        case ("GET", "/api/v1/documents/D1/analysis"): return (200, ["analysis": ["lufs": -16]])
        case ("POST", "/api/v1/documents/D1/restore"): return (202, ["job": ["id": "J1", "status": "running"]])
        case ("GET", "/api/v1/jobs/J1"): return (200, ["job": ["id": "J1", "status": "done", "result": ["ok": true]]])
        // A stopped job in the series' spelling and in the one from before 2026-11-17, and a status no version knows.
        case ("GET", "/api/v1/jobs/STOPPED"): return (200, ["job": ["id": "STOPPED", "status": "canceled"]])
        case ("GET", "/api/v1/jobs/STOPPED-OLD"): return (200, ["job": ["id": "STOPPED-OLD", "status": "cancelled"]])
        case ("GET", "/api/v1/jobs/STRANGE"): return (200, ["job": ["id": "STRANGE", "status": "paused"]])
        case ("GET", "/api/v1/jobs/SILENT"): return (200, ["job": ["id": "SILENT"]])
        case ("GET", "/api/v1/jobs/WAITING"): return (200, ["job": ["id": "WAITING", "status": "queued"]])
        case ("DELETE", "/api/v1/jobs/WAITING"): return (200, ["job": ["id": "WAITING", "status": "canceled"]])
        case ("GET", "/api/v1/documents/D1/waveform"):
            let width = Int(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "width" }?.value ?? "4") ?? 4
            let (notReady, silent) = lock.withLock { () -> (Int, Bool) in
                let n = waveformNotReady; if n > 0 { waveformNotReady -= 1 }; return (n, waveformSilent) }
            if notReady > 1 { return (202, ["status": "building"]) }
            if notReady == 1 || silent {
                let zeros = (0..<width).map { _ in [0.0, 0.0] }
                return (200, ["waveform": ["width": width, "tracks": [["name": "Voice", "channels": [zeros, zeros]]]]])
            }
            let left = (0..<width).map { i in [-0.1 * Double(i % 5), 0.1 * Double(i % 5)] }
            let right = (0..<width).map { _ in [-0.05, 0.05] }
            return (200, ["waveform": ["width": width, "tracks": [["name": "Voice", "channels": [left, right]]]]])
        default: return (404, ["error": ["code": "not_found", "message": "No such path: \(url.path)."]])
        }
    }

    /// `fake`: the stand-in that answers every request (FakeDrommer for Drömmer's own test).
    static func client(kind: AppIdentity.BuildKind = .release, fake: AnyClass = FakeJammer.self) -> SiblingClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [fake]
        return SiblingClient(session: URLSession(configuration: config), kind: kind)
    }
}

/// Until `condition` holds, in cancellable steps: the suite's time limit is the only bound, so a slow Mac waits
/// longer instead of failing, and an event that never comes fails on the limit instead of hanging.
func waitUntil(_ condition: @autoclosure () async -> Bool) async throws {
    while !(await condition()) { try await Task.sleep(for: .milliseconds(2)) }
}

@Suite(.serialized, .timeLimit(.minutes(2))) struct SiblingClientTests {
    @Test func findsJammerAndNotFlimmer() async {
        FakeJammer.reset()
        let client = FakeJammer.client()
        #expect(await client.running() == [.jammer])
        #expect(await client.port(.jammer) == 9003)
        #expect(await client.port(.flimmer) == nil)
        // Every request looks like an outside agent's, with X-Sibling and no Origin.
        for r in FakeJammer.requests {
            #expect(r.headers["X-Sibling"] == "glimmer")
            #expect(r.headers["Origin"] == nil)
        }
    }

    @Test func aSiblingOfTheOtherBuildIsNotUsed() async {
        // These tests run as a release-style host, so a debug Jämmer on the port doesn't count.
        FakeJammer.reset(bundleID: "com.brattoo.jammer.debug")
        #expect(await FakeJammer.client().port(.jammer) == nil)
        FakeJammer.reset(bundleID: "com.brattoo.jammer")
        #expect(await FakeJammer.client().port(.jammer) == 9003)
    }

    /// Guests talk only to guests (SIBLINGS.md §5): a guest Glimmer finds only Jämmer's guest, never its
    /// Debug or release build, and not a Jämmer that doesn't say which copy it is; Debug and release never find a guest.
    @Test func aGuestFindsOnlyTheSiblingsGuestAndNoOneElseFindsAGuest() async {
        for (kind, accepted) in [(AppIdentity.BuildKind.guest, "com.brattoo.jammer.debug.guest"),
                                 (.debug, "com.brattoo.jammer.debug"), (.release, "com.brattoo.jammer")] {
            for running in ["com.brattoo.jammer", "com.brattoo.jammer.debug", "com.brattoo.jammer.debug.guest"] {
                FakeJammer.reset(bundleID: running)
                let found = await FakeJammer.client(kind: kind).port(.jammer)
                #expect((found != nil) == (running == accepted), "a \(kind) Glimmer with \(running) on the port")
            }
        }
        // A Jämmer that doesn't say which copy it is: a guest doesn't take it (no fallback); the others keep finding it.
        FakeJammer.reset(bundleID: nil)
        #expect(await FakeJammer.client(kind: .guest).port(.jammer) == nil)
        #expect(await FakeJammer.client(kind: .debug).port(.jammer) == 9003)
        // And the guest says that the guest copy is what's missing.
        await #expect(throws: SiblingError.self) { _ = try await FakeJammer.client(kind: .guest).perform(tool: "jammer_gain", params: [:]) }
    }

    @Test func operationsBecomeToolsNamedAfterTheApp() async throws {
        FakeJammer.reset()
        let client = FakeJammer.client()
        let ops = try await client.operations(.jammer)
        #expect(ops.map(\.name) == ["gain", "echo", "analysis", "restore", "studio_voice"])
        let (tools, context) = await client.toolbox()
        #expect(tools.map(\.toolName) == ["jammer_gain", "jammer_echo", "jammer_analysis", "jammer_restore"], "paid ops are left out")
        #expect(context?.contains("Jämmer") == true && context?.contains("“Episode 7” (id D1, 42.5 s)") == true)
        for tool in tools {
            #expect(tool.toolName.range(of: "^[a-zA-Z0-9_-]{1,64}$", options: .regularExpression) != nil)
            let schema = try #require(tool.toolSchema["function"] as? [String: Any])
            let params = try #require(schema["parameters"] as? [String: Any])
            let props = try #require(params["properties"] as? [String: Any])
            #expect(props.values.allSatisfy { ($0 as? [String: Any])?["x-in"] == nil }, "x-in stays out of the tool schema")
            #expect((props["document"] != nil) == (props["id"] == nil))
            #expect((schema["description"] as? String)?.hasPrefix("In Jämmer") == true)
        }
    }

    @Test func stepsGoThroughStepsWithTheAgentHeader() async throws {
        FakeJammer.reset()
        let client = FakeJammer.client()
        _ = try await client.perform(tool: "jammer_echo", params: ["delay": .number(0.3), "rationale": .string("Space."), "document": .string("Intro")])
        let post = try #require(FakeJammer.requests.last { $0.method == "POST" })
        #expect(post.url.path == "/api/v1/documents/D2/steps")
        #expect(post.headers["X-Jammer-Agent"] == "1" && post.headers["X-Sibling"] == "glimmer")
        let body = try #require(try JSONSerialization.jsonObject(with: post.body ?? Data()) as? [String: Any])
        let step = try #require((body["steps"] as? [[String: Any]])?.first)
        #expect(step["op"] as? String == "echo" && (step["params"] as? [String: Any])?["delay"] as? Double == 0.3)
        #expect((step["params"] as? [String: Any])?["rationale"] == nil && body["allowPaid"] as? Bool == false)
    }

    @Test func callsPlaceParamsByXIn() async throws {
        FakeJammer.reset()
        let client = FakeJammer.client()
        let result = try await client.perform(tool: "jammer_analysis", params: ["start": .number(1)])
        #expect(result.object?["analysis"]?.object?["lufs"]?.number == -16)
        let get = try #require(FakeJammer.requests.last { $0.url.path.hasSuffix("/analysis") })
        #expect(get.url.path == "/api/v1/documents/D1/analysis" && get.url.query == "start=1")
    }

    @Test func jobsAreFollowedToTheEnd() async throws {
        FakeJammer.reset()
        let client = FakeJammer.client()
        let result = try await client.perform(tool: "jammer_restore", params: ["strength": .number(0.5)])
        #expect(result.object?["ok"]?.bool == true)
        let post = try #require(FakeJammer.requests.last { $0.method == "POST" })
        let body = try #require(try JSONSerialization.jsonObject(with: post.body ?? Data()) as? [String: Any])
        #expect(body["strength"] as? Double == 0.5)
    }

    /// SIBLINGS.md §2: a stopped job ends the wait in either spelling, and a status that is not one of the five
    /// ends it with an error. (Jämmer began to write "canceled" on 2026-11-17; a reader that knew only
    /// "cancelled" would have waited for ever.)
    @Test func aStoppedOrUnknownJobEndsTheWait() async throws {
        FakeJammer.reset()
        let client = FakeJammer.client()
        for id in ["STOPPED", "STOPPED-OLD"] {
            await #expect(throws: CancellationError.self) { try await client.follow(.jammer, job: id, interval: .milliseconds(5)) }
        }
        for (id, word) in [("STRANGE", "paused"), ("SILENT", "none")] {
            do {
                _ = try await client.follow(.jammer, job: id, interval: .milliseconds(5))
                Issue.record("\(id): the wait went on")
            } catch let error as SiblingError {
                #expect(error.errorDescription?.contains("a status Glimmer does not know (\(word))") == true, "\(error.errorDescription ?? "")")
            }
        }
        // A job that is only queued is still waited for: asked again and again until the caller gives up.
        // Asked three times (however busy the Mac is), then given up.
        let waiting = Task { try await client.follow(.jammer, job: "WAITING", interval: .milliseconds(5)) }
        try await waitUntil(FakeJammer.requests.filter { $0.url.path.hasSuffix("/jobs/WAITING") }.count >= 3)
        waiting.cancel()
        // Given up by the caller: the wait ends (as a cancellation, or as the cancelled request's own error).
        await #expect(throws: (any Error).self) { try await waiting.value }
        // And the sibling is told to stop: the DELETE arrives, though the task that waited was cancelled (b38eab2).
        // Waited for as long as it takes; a DELETE that never comes fails on the suite's time limit.
        try await waitUntil(FakeJammer.requests.contains { $0.method == "DELETE" && $0.url.path == "/api/v1/jobs/WAITING" })
    }

    @Test func refusalsAndErrors() async throws {
        FakeJammer.reset()
        let client = FakeJammer.client()
        await #expect(throws: SiblingError.paid("jammer_studio_voice")) { try await client.perform(tool: "jammer_studio_voice", params: [:]) }
        await #expect(throws: SiblingError.unknownOperation("jammer_teleport")) { try await client.perform(tool: "jammer_teleport", params: [:]) }
        await #expect(throws: SiblingError.noDocument(.jammer, "Outro")) { try await client.perform(tool: "jammer_gain", params: ["db": .number(3), "document": .string("Outro")]) }
        await #expect(throws: SiblingError.notRunning(.flimmer)) { try await client.perform(tool: "flimmer_cut", params: [:]) }
    }

    @Test func notRunningAfterTheAppQuits() async throws {
        FakeJammer.reset()
        let client = FakeJammer.client()
        _ = try await client.operations(.jammer)
        FakeJammer.reset(running: false)
        await #expect(throws: SiblingError.notRunning(.jammer)) { try await client.perform(tool: "jammer_gain", params: ["db": .number(3)]) }
    }

    @Test func waveformFromJammer() async throws {
        FakeJammer.reset()
        let client = FakeJammer.client()
        let wave = try await client.waveform(.jammer, document: nil, columns: 10)
        #expect(wave.documentName == "Episode 7" && wave.amplitudes.count == 10)
        // The louder channel wins per column.
        #expect(wave.amplitudes[0] == 0.05 && abs(wave.amplitudes[4] - 0.4) < 1e-9)
        #expect(FakeJammer.requests.last?.url.query == "width=10")
    }

    /// The series film's cover (2026-11-30): Jämmer answered a waveform of zeros and Glimmer drew a flat line.
    /// Still being made, then zeros, then the sound: asked for again until it has one.
    @Test func waveformNotReadyIsAskedForAgain() async throws {
        FakeJammer.reset(waveformNotReady: 2)
        let client = FakeJammer.client()
        await client.setWaveformWaits([.milliseconds(1), .milliseconds(1), .milliseconds(1)])
        let wave = try await client.waveform(.jammer, document: nil, columns: 10)
        #expect(abs(wave.amplitudes[4] - 0.4) < 1e-9)
        #expect(FakeJammer.requests.filter { $0.url.path.hasSuffix("/waveform") }.count == 3)
    }

    /// Zeros in every column after every try: the step fails with the reason, and no flat line is drawn.
    @Test func silentWaveformFailsWithTheReason() async throws {
        FakeJammer.reset(waveformSilent: true)
        let client = FakeJammer.client()
        await client.setWaveformWaits([.milliseconds(1), .milliseconds(1)])
        do {
            _ = try await client.waveform(.jammer, document: nil, columns: 10)
            Issue.record("a silent waveform was accepted")
        } catch let error as SiblingError {
            #expect(error.errorDescription?.contains("silent in every column") == true)
            #expect(error.errorDescription?.contains("Episode 7") == true)
        }
        #expect(FakeJammer.requests.filter { $0.url.path.hasSuffix("/waveform") }.count == 3)
    }
}

@Suite struct SiblingPlanningTests {
    /// Drömmer, the fourth app (SIBLINGS.md §1, 2026-11-25): its row of the table, and its guest accepted as the
    /// sender of a file to edit (§6), which Drömmer's first "Edit in Glimmer" lacked: the file opened unlinked.
    @Test func drommerIsASiblingByTheTable() {
        let app = SiblingApp.drommer
        #expect(app.appName == "Drommer" && app.displayName == "Drömmer")
        #expect(app.ports == [9004] + Array(9401...9419))
        #expect(app.agentHeader == "X-Drommer-Agent")
        #expect(app.accepts(bundleID: "com.brattoo.drommer.debug.guest", kind: .guest))
        #expect(!app.accepts(bundleID: "com.brattoo.drommer.debug", kind: .guest))
        #expect(SiblingApp.split(tool: "drommer_add_slide")! == (.drommer, "add_slide"))
        let ports = SiblingApp.allCases.flatMap(\.ports)
        #expect(Set(ports).count == ports.count, "no two siblings share a port")
    }

    @Test func debugBuildsPairWithDebugBuilds() {
        #expect(SiblingApp.jammer.bundleID(debug: true) == "com.brattoo.jammer.debug")
        #expect(SiblingApp.flimmer.bundleID(debug: false) == "com.brattoo.flimmer")
        #expect(!AppIdentity.isDebugBuild, "the test host isn't a debug Glimmer")
    }

    @Test func theBestInstalledCopyIsChosen() {
        let old = Date(timeIntervalSince1970: 1_000), new = Date(timeIntervalSince1970: 2_000)
        // The highest build wins, even over /Applications: a stale copy broke a cold start.
        #expect(SiblingApp.bestCopy([("/home/x/actions-runner/Debug/Jammer.app", "2", new), ("/home/x/build/Jammer.app", "7", old)]) == 1)
        #expect(SiblingApp.bestCopy([("/home/x/build/Jammer.app", "9", old), ("/Applications/Jammer.app", "3", new)]) == 0)
        // Builds compare as numbers, missing parts as 0.
        #expect(SiblingApp.bestCopy([("/a/Jammer.app", "1.10", old), ("/b/Jammer.app", "1.9", new)]) == 0)
        #expect(SiblingApp.bestCopy([("/a/Jammer.app", "10", old), ("/b/Jammer.app", "9.9", new)]) == 0)
        // Same build: /Applications, then the most recently built.
        #expect(SiblingApp.bestCopy([("/home/x/Jammer.app", "5", new), ("/Applications/Jammer.app", "5", old)]) == 1)
        #expect(SiblingApp.bestCopy([("/a/Jammer.app", "5", old), ("/b/Jammer.app", "5.0", new)]) == 1)
        #expect(SiblingApp.bestCopy([]) == nil)
    }

    @Test func toolNamesSplit() {
        #expect(SiblingApp.split(tool: "jammer_gain")! == (.jammer, "gain"))
        #expect(SiblingApp.split(tool: "flimmer_add_title")! == (.flimmer, "add_title"))
        #expect(SiblingApp.split(tool: "jammer_") == nil && SiblingApp.split(tool: "add_waveform") == nil)
    }

    @Test func plannerAcceptsOfferedSiblingTools() throws {
        let response = OpenRouterClient.ToolResponse(text: "Louder, then the waveform.", toolCalls: [
            .init(name: "jammer_gain", arguments: #"{"db": 3, "rationale": "Louder."}"#),
            .init(name: "add_waveform", arguments: #"{"style": "bars"}"#),
            .init(name: "jammer_unoffered", arguments: "{}"),
        ], cost: nil)
        let plan = try AgentPlanner.plan(from: response, extra: ["jammer_gain"])
        #expect(plan.steps.map(\.op) == ["jammer_gain", "add_waveform"])
        #expect(plan.droppedOps == ["jammer_unoffered"])
        #expect(!plan.usesAI)
    }

    @Test func aMadeUpPlanReachesTheSiblings() throws {
        // The development hook's raw plan (no planner, no cost) keeps sibling steps.
        let plan = try AgentPlanner.parsePlan(#"{"steps": [{"op": "jammer_echo", "params": {"delay": 0.3}}, {"op": "add_waveform", "params": {}}]}"#)
        #expect(plan.steps.map(\.op) == ["jammer_echo", "add_waveform"])
    }

    @Test func siblingContextReachesThePlanner() {
        let messages = AgentPlanner.toolMessages(goal: "Make the cover", context: AgentContext(width: 100, height: 100, layerCount: 1,
                                                 hasSelection: false, activeLayerKind: "pixel", activeLayerName: "Background"),
                                                 history: [], siblingContext: "[Sibling apps: Jämmer is running.]")
        #expect((messages.last?["content"] as? String)?.contains("[Sibling apps: Jämmer is running.]") == true)
    }

    @Test func addWaveformIsAnOrdinaryFreeStep() throws {
        let op = try #require(AgentPlanner.op(named: "add_waveform"))
        #expect(!op.isAIJob)
        let schema = AgentPlanner.paramsSchema(op)
        #expect((schema["required"] as? [String])?.isEmpty == true)
    }

    @Test func waveformPathFillsTheBox() {
        let wave = SiblingWaveform(amplitudes: [0, 0.5, 1, 0.25], documentName: "Episode 7")
        let rect = CGRectLike(x0: 100, y0: 200, x1: 500, y1: 300)
        let bars = wave.path(in: rect, style: .bars)
        #expect(bars.name == "Waveform – Episode 7" && bars.subpaths.count == 4)
        let all = bars.subpaths.flatMap(\.anchors).map(\.point)
        #expect(all.map(\.y).min() == 200 && all.map(\.y).max() == 300, "the loudest bar spans the box")
        #expect(all.map(\.x).min()! >= 100 && all.map(\.x).max()! <= 500)
        // Silence keeps a sliver, so it still shows.
        let quiet = bars.subpaths[0].anchors.map(\.point.y)
        #expect(quiet.max()! - quiet.min()! >= 1)
        let wavePath = wave.path(in: rect, style: .wave)
        #expect(wavePath.subpaths.count == 1 && wavePath.subpaths[0].isClosed && wavePath.subpaths[0].anchors.count == 2 + 2 * 4)
        #expect(wavePath.asSelection.bounds(in: PixelRect(x: 0, y: 0, width: 600, height: 400)) != nil)
    }
}

/// Live against a running Jämmer with a document named "Episode 7" (GLIMMER_LIVE_SIBLINGS=1;
/// never in CI). Changes that document: an echo, which one undo in Jämmer takes back.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["GLIMMER_LIVE_SIBLINGS"] == "1"), .serialized)
struct LiveSiblingTests {
    @Test func realJammer() async throws {
        let client = SiblingClient()
        #expect(await client.running().contains(.jammer))
        let (tools, context) = await client.toolbox()
        #expect(tools.contains { $0.toolName == "jammer_echo" } && context?.contains("Episode 7") == true)
        let before = try await client.document(.jammer, "Episode 7")
        _ = try await client.perform(tool: "jammer_echo", params: ["delay": .number(0.25), "document": .string("Episode 7")])
        let wave = try await client.waveform(.jammer, document: "Episode 7", columns: 32)
        #expect(wave.amplitudes.count == 32 && wave.amplitudes.max()! > 0.1)
        print("LIVE: tools \(tools.map(\.toolName).joined(separator: ", "))")
        print("LIVE: echo on \(before.name) done; waveform peak \(wave.amplitudes.max()!)")
    }
}

/// Drömmer on its own first port (9004) and nothing else: the presentation app, added 2026-11-25.
final class FakeDrommer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        guard url.port == 9004 else { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)); return }
        let json: Any = switch url.path {
        case "/api/v1/status": ["app": ["name": "Drommer", "version": "0.1.0", "bundleID": "com.brattoo.drommer"]]
        case "/api/v1/operations": ["operations": [
            ["name": "add_slide", "description": "Add a slide.", "paid": false, "undoable": true, "startsJob": false,
             "params": ["type": "object", "properties": ["title": ["type": "string"]], "required": [String](), "additionalProperties": false]],
            ["name": "generate_deck", "description": "Write a whole deck.", "paid": true, "undoable": true, "startsJob": true,
             "params": ["type": "object", "properties": [:], "required": [String]()]],
        ]]
        case "/api/v1/documents": ["documents": [["id": "P1", "name": "Launch", "frontmost": true]]]
        default: [String: Any]()
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct DrommerDiscoveryTests {
    /// Found on 9004 by its `app.name`, and its free operations offered to the assistant as `drommer_…` tools while
    /// it runs; a paid one is left out, as for the other siblings.
    @Test func drommerIsFoundAndItsFreeOperationsBecomeTools() async {
        let client = FakeJammer.client(fake: FakeDrommer.self)
        #expect(await client.running() == [.drommer])
        #expect(await client.port(.drommer) == 9004)
        let (tools, context) = await client.toolbox()
        #expect(tools.map(\.toolName) == ["drommer_add_slide"])
        #expect(context?.contains("Drömmer (presentation app) is running") == true)
        #expect(context?.contains("“Launch”") == true)
    }
}

/// The series' table of siblings (the-apps/SIBLINGS.md §1) against `SiblingApp`, so that a new app or a moved port
/// can't drift from what Glimmer looks for. Read by path; a clone without the-apps beside it skips this test.
@Suite struct SiblingTableTests {
    static let table = URL(fileURLWithPath: ProcessInfo.processInfo.environment["THE_APPS"] ?? (NSHomeDirectory() + "/Projekt/the-apps"))
        .appendingPathComponent("SIBLINGS.md")

    @Test(.enabled(if: FileManager.default.fileExists(atPath: table.path),
                   "the-apps/SIBLINGS.md is not at ~/Projekt/the-apps (or $THE_APPS): the table can't be compared"))
    func everyRowOfTheTableIsASiblingWithItsNamePortsAndHeader() throws {
        let text = try String(contentsOf: Self.table, encoding: .utf8)
        // | Drömmer | `Drommer` | 9004 | 9401–9419 | `X-Drommer-Agent: 1` |
        let row = /^\|\s*([^|]+?)\s*\|\s*`([A-Za-z]+)`\s*\|\s*(\d+)\s*\|\s*(\d+)[–-](\d+)\s*\|\s*`([^:`]+):\s*1`\s*\|/
        var rows: [(display: String, name: String, ports: [Int], header: String)] = []
        for line in text.split(separator: "\n") {
            guard let m = try row.firstMatch(in: String(line)) else { continue }
            rows.append((String(m.1), String(m.2), [Int(m.3)!] + Array(Int(m.4)!...Int(m.5)!), String(m.6)))
        }
        #expect(rows.contains { $0.name == "Glimmer" }, "the table's format changed: Glimmer's own row wasn't read")
        let siblings = rows.filter { $0.name != "Glimmer" }
        #expect(siblings.count == SiblingApp.allCases.count, "the table has \(siblings.map(\.name)); Glimmer knows \(SiblingApp.allCases.map(\.appName))")
        for r in siblings {
            guard let app = SiblingApp.allCases.first(where: { $0.appName == r.name }) else {
                Issue.record("\(r.display) (`\(r.name)`) is in SIBLINGS.md §1 but not a SiblingApp"); continue
            }
            #expect(app.displayName == r.display)
            #expect(app.ports == r.ports, "\(r.display)'s ports")
            #expect(app.agentHeader == r.header)
        }
    }
}
