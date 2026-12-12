import BBConnectKit
import Foundation

/// An in-memory BBConnectKit `PairingStore` — one pairing per handle, plus
/// unreadable items by handle — that records deletes and can be told to fail
/// a delete, for testing `OnePairingStore` on top of it without the
/// Keychain.
final class FakeHandlePairingStore: PairingStore, @unchecked Sendable {
    struct Failure: MessageError, Equatable {
        let message: String
    }

    private let lock = NSLock()
    private var stored: [String: Pairing] = [:]
    private var unreadable: Set<String> = []
    private var deleteFailure: Failure?
    private var deleted: [String] = []

    init(_ pairings: [Pairing] = [], unreadable: [String] = []) {
        for pairing in pairings { stored[pairing.handle] = pairing }
        self.unreadable = Set(unreadable)
    }

    var deletedHandles: [String] { lock.withLock { deleted } }
    var contents: StoredPairings { (try? loadAll()) ?? StoredPairings() }

    func failDelete(_ message: String?) { lock.withLock { deleteFailure = message.map(Failure.init) } }

    func loadAll() throws -> StoredPairings {
        lock.withLock {
            StoredPairings(pairings: stored.values.sorted { $0.handle < $1.handle }, unreadableHandles: unreadable.sorted())
        }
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
