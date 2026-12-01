import Foundation
import Observation
import Testing
@testable import GlimmerAI

/// A key saved or removed in Settings is seen at once by an open window (Flimmer's keyreload, 2026-12-01: there a key
/// added in Settings wasn't seen by an open project until it was reopened). Keys here are made up and kept in memory.
@MainActor
struct KeyChangesTests {
    /// What a view showing "needs a key" does: reads the key through `KeyChanges`, under Observation.
    private func watch(_ keys: ProviderKeys, _ slug: String, changed: @escaping @Sendable () -> Void) -> Bool {
        withObservationTracking {
            _ = KeyChanges.shared.generation
            return ((try? keys.key(for: slug)) ?? nil) != nil
        } onChange: { changed() }
    }

    @Test func savingAndRemovingAKeyTellsAViewThatShowsIt() throws {
        let memory = MemorySecrets()
        let keys = ProviderKeys { MemorySecretStore(secrets: memory, account: $0) }
        let told = Counter()

        #expect(watch(keys, "mistral") { told.add() } == false)
        try keys.store(for: "mistral").write("stub-not-a-key")
        #expect(told.value == 1)

        #expect(watch(keys, "mistral") { told.add() } == true)
        try keys.store(for: "mistral").delete()
        #expect(told.value == 2)
        #expect(watch(keys, "mistral") {} == false)
    }

    @Test func readingAKeyTellsNobody() throws {
        let keys = ProviderKeys { _ in InMemorySecretStore("stub-not-a-key") }
        let told = Counter()
        _ = watch(keys, "openai") { told.add() }
        _ = try keys.store(for: "openai").read()
        _ = try keys.key(for: "openai")
        #expect(told.value == 0)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func add() { lock.withLock { n += 1 } }
}

/// The banner names the chosen service that has no key, and nothing when the chosen services have theirs.
struct MissingKeysTests {
    let openRouter = AIProvider.openRouter
    let fal = AIProvider.named("fal")!
    let ollama = AIProvider.named("ollama")!

    @Test func oneServiceForBothWithoutAKeyIsNamedOnce() {
        let m = MissingKeys(text: openRouter, image: openRouter) { _ in false }
        #expect(m.services.map(\.slug) == ["openrouter"])
        #expect(m.text == openRouter && m.image == openRouter)
    }

    @Test func thePictureServiceIsNamedWhenOnlyItLacksAKey() {
        let m = MissingKeys(text: openRouter, image: fal) { $0 == "openrouter" }
        #expect(m.text == nil)
        #expect(m.services.map(\.name) == ["fal.ai"])
    }

    @Test func twoServicesWithoutKeysAreBothNamedTextFirst() {
        let m = MissingKeys(text: openRouter, image: fal) { _ in false }
        #expect(m.services.map(\.slug) == ["openrouter", "fal"])
    }

    @Test func aLocalServerNeedsNoKeyAndChosenServicesWithKeysSayNothing() {
        #expect(MissingKeys(text: ollama, image: fal) { $0 == "fal" }.isEmpty)
        #expect(MissingKeys(text: openRouter, image: openRouter) { _ in true }.isEmpty)
        #expect(MissingKeys(text: ollama, image: fal) { _ in false }.services.map(\.slug) == ["fal"])
    }
}
