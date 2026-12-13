import BBConnectKit
import Foundation

/// An in-memory BBConnectKit `PairingStore` — one pairing per handle, plus
/// unreadable items by handle — that records deletes and can be told to fail
/// a delete, or to refuse reading any item's secret (as the Keychain may for
/// an item another build saved), for testing `OnePairingStore` on top of it
/// without the Keychain.
final class FakeHandlePairingStore: PairingStore, @unchecked Sendable {
    struct Failure: MessageError, Equatable {
        let message: String
    }

    private let lock = NSLock()
    private var stored: [String: Pairing] = [:]
    private var unreadable: Set<String> = []
    private var deleteFailure: Failure?
    private var readFailure: Failure?
    private var fullReads = 0
    private var deleted: [String] = []

    init(_ pairings: [Pairing] = [], unreadable: [String] = []) {
        for pairing in pairings { stored[pairing.handle] = pairing }
        self.unreadable = Set(unreadable)
    }

    var deletedHandles: [String] { lock.withLock { deleted } }
    /// What is stored, whether or not reading is refused.
    var contents: StoredPairings {
        lock.withLock {
            StoredPairings(pairings: stored.values.sorted { $0.handle < $1.handle }, unreadableHandles: unreadable.sorted())
        }
    }

    func failDelete(_ message: String?) { lock.withLock { deleteFailure = message.map(Failure.init) } }
    func failRead(_ message: String?) { lock.withLock { readFailure = message.map(Failure.init) } }

    /// How many times `loadAll`, which reads every item's secret, was called.
    var loadAllCalls: Int { lock.withLock { fullReads } }

    func loadAll() throws -> StoredPairings {
        if let failure = lock.withLock({ fullReads += 1; return readFailure }) { throw failure }
        return contents
    }

    /// One item's pairing, as `OnePairingStore`'s `item` reads it.
    func pairing(handle: String) -> Pairing? {
        lock.withLock { stored[handle] }
    }

    /// Accounts alone, as the Keychain lists them: never refused by
    /// `failRead`.
    func handles() throws -> [String] {
        lock.withLock { (Array(stored.keys) + unreadable).sorted() }
    }

    func save(_ pairing: Pairing) throws {
        lock.withLock {
            stored[pairing.handle] = pairing
            unreadable.remove(pairing.handle)
        }
    }

    func delete(handle: String) throws {
        try lock.withLock {
            if let deleteFailure { throw deleteFailure }
            deleted.append(handle)
            stored[handle] = nil
            unreadable.remove(handle)
        }
    }
}
