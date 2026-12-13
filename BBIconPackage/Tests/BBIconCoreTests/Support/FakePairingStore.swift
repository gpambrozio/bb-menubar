import BBConnectKit
import BBIconCore
import Foundation

/// An in-memory `SinglePairingStore` that records what was asked of it and
/// can be told to fail, so everything above the Keychain is tested without
/// it. `OnePairingStoreTests` runs the same contract against this fake and
/// the real store, so the two cannot drift apart.
///
/// A class under a lock rather than an actor, because `SinglePairingStore`
/// is synchronous.
final class FakePairingStore: SinglePairingStore, @unchecked Sendable {
    struct Failure: MessageError, Equatable {
        let message: String
    }

    private let lock = NSLock()
    private var stored: Pairing?
    private var loadFailure: Failure?
    private var saveFailure: Failure?
    private var deleteFailure: Failure?
    private var saveCount = 0
    private var deleteCount = 0
    private var displaced: [String] = []
    private var maybeDisplaced: [String] = []

    init(_ pairing: Pairing? = nil) {
        stored = pairing
    }

    /// What is stored now, without going through `load()`.
    var pairing: Pairing? { lock.withLock { stored } }
    var saves: Int { lock.withLock { saveCount } }
    var deletes: Int { lock.withLock { deleteCount } }

    /// Makes every later call of that kind throw `message`, until cleared
    /// with `nil`.
    func failLoad(_ message: String?) { lock.withLock { loadFailure = message.map(Failure.init) } }
    func failSave(_ message: String?) { lock.withLock { saveFailure = message.map(Failure.init) } }
    func failDelete(_ message: String?) { lock.withLock { deleteFailure = message.map(Failure.init) } }
    /// Makes the next successful load report `handles` as removed.
    func displaceOnNextLoad(_ handles: [String], maybe: [String] = []) {
        lock.withLock {
            displaced = handles
            maybeDisplaced = maybe
        }
    }

    func loadNamingDisplaced() throws -> LoadedPairing {
        let pairing = try load()
        let (sure, maybe) = lock.withLock {
            defer {
                displaced = []
                maybeDisplaced = []
            }
            return (displaced, maybeDisplaced)
        }
        return LoadedPairing(pairing: pairing, displaced: sure, maybeDisplaced: maybe)
    }

    func load() throws -> Pairing? {
        try lock.withLock {
            if let loadFailure { throw loadFailure }
            return stored
        }
    }

    func save(_ pairing: Pairing) throws {
        try lock.withLock {
            saveCount += 1
            if let saveFailure { throw saveFailure }
            stored = pairing
        }
    }

    func delete() throws {
        try lock.withLock {
            deleteCount += 1
            if let deleteFailure { throw deleteFailure }
            stored = nil
        }
    }
}
