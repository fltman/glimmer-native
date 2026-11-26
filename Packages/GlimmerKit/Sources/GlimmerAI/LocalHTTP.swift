import Foundation

/// The URLSession for servers on this Mac (127.0.0.1: the siblings, Ollama, MLX): ephemeral, with no cache at all.
/// URLSession's shared cache keeps a 301 or 308 for good, also for 127.0.0.1, so a server started again elsewhere is
/// never asked again: a sibling's test went to a dead port that way (COMFORT.md, 2026-11-26).
public enum LocalHTTP {
    public static func configuration(timeout: TimeInterval = 120) -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.connectionProxyDictionary = [:]
        c.timeoutIntervalForRequest = timeout
        return c
    }

    public static let session = URLSession(configuration: configuration())
}
