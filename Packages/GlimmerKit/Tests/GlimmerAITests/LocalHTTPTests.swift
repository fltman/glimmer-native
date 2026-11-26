import Foundation
import Network
import Testing
@testable import GlimmerAI

/// Servers on this Mac are asked through a session with no cache (`LocalHTTP`), so a redirect is never remembered,
/// and Glimmer's own agent server tells clients not to keep its answers (COMFORT.md, 2026-11-26).
@Suite(.serialized) struct LocalHTTPTests {
    /// On 127.0.0.1: /a answers 301 to /b (cacheable for a day), /b answers 200. Records the paths asked for.
    final class RedirectServer: @unchecked Sendable {
        let listener: NWListener
        private let lock = NSLock()
        private var asked: [String] = []
        private(set) var port: UInt16 = 0

        init() async throws {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            let once = ModelDownloadTests.Once()
            port = try await withCheckedThrowingContinuation { (done: CheckedContinuation<UInt16, Error>) in
                listener.stateUpdateHandler = { [weak listener] state in
                    switch state {
                    case .ready: if once.first() { done.resume(returning: listener?.port?.rawValue ?? 0) }
                    case .failed(let e): if once.first() { done.resume(throwing: e) }
                    default: break
                    }
                }
                listener.start(queue: .global())
            }
        }

        var requests: [String] { lock.withLock { asked } }

        private func serve(_ connection: NWConnection) {
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, _, _ in
                guard let self, let data, let head = String(data: data, encoding: .utf8) else { connection.cancel(); return }
                let path = head.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                self.lock.withLock { self.asked.append(path) }
                let response = path == "/a"
                    ? "HTTP/1.1 301 Moved Permanently\r\nLocation: /b\r\nCache-Control: max-age=86400\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    : "HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\nhere"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }

        func stop() { listener.cancel() }
    }

    @Test func aRedirectFromALocalServerIsNotRemembered() async throws {
        let server = try await RedirectServer()
        defer { server.stop() }
        let a = URL(string: "http://127.0.0.1:\(server.port)/a")!
        for _ in 0..<2 {
            let (data, _) = try await LocalHTTP.session.data(from: a)
            #expect(String(decoding: data, as: UTF8.self) == "here")
        }
        #expect(server.requests == ["/a", "/b", "/a", "/b"], "the 301 is followed, and asked again the second time")
        #expect(LocalHTTP.configuration().urlCache == nil)
    }

    /// Every session against 127.0.0.1 in GlimmerAI is LocalHTTP's, and the agent server answers Cache-Control: no-store.
    @Test func localSessionsHaveNoCacheAndTheAgentServerSaysNoStore() throws {
        let sources = SiteExportTests.repo.appending(path: "Packages/GlimmerKit/Sources/GlimmerAI")
        for name in try FileManager.default.contentsOfDirectory(atPath: sources.path) where name.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appending(path: name), encoding: .utf8)
            for line in text.split(separator: "\n") where line.contains("http://127.0.0.1") && line.contains("session: URLSession") {
                #expect(line.contains("session: URLSession = LocalHTTP.session"), "\(name): \(line.prefix(120))")
            }
        }
        let siblings = try String(contentsOf: sources.appending(path: "Siblings.swift"), encoding: .utf8)
        #expect(siblings.contains("configuration: LocalHTTP.configuration(timeout: 120)"), "the siblings' session")
        let providers = try String(contentsOf: sources.appending(path: "Providers.swift"), encoding: .utf8)
        #expect(providers.contains("let session = session ?? (kind == .localServer ? LocalHTTP.session : .shared)"), "local text servers")
        let answer = String(decoding: AgentAPI.Response.json(["ok": true]).serialized, as: UTF8.self)
        #expect(answer.contains("\r\nCache-Control: no-store\r\n"))
    }
}
