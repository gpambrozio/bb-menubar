import BBConnectKit
import Foundation

/// Where bb Icon's one pairing is kept between launches. Injected, so
/// everything above it is tested without the Keychain.
public protocol SinglePairingStore: Sendable {
    /// The stored pairing, or nil when there is none.
    func load() throws -> Pairing?
    /// Stores `pairing`, replacing any earlier one.
    func save(_ pairing: Pairing) throws
    /// Removes the stored pairing. Removing one that is not there is not an
    /// error.
    func delete() throws
}

/// An item is stored but is not a pairing this version can read.
public enum SinglePairingStoreError: MessageError, Equatable, Sendable {
    /// Only ever met at load, when there is no pairing in memory and the
    /// menu offers **Connect to a remote bb…** rather than Forget; pairing
    /// again saves over the item.
    case unreadable

    public var message: String {
        "bb Icon's bb Connect pairing in the Keychain cannot be read. Connect to a remote bb again to replace it."
    }
}

/// One pairing per Mac, on top of BBConnectKit's store of one pairing per
/// handle: a save removes every other item first, a load returns the one
/// there is, and a delete removes them all.
///
/// The production store (`keychain()`) is `KeychainPairingStore` in
/// bb Icon's own service, `br.eng.gustavo.bb-menubar.connect`: generic
/// passwords in the login (file-based) keychain, which an unsigned build can
/// use and which ignores `kSecAttrAccessible`, so an item is never synced
/// but does migrate to a new Mac with Migration Assistant. Up to 0.2.5,
/// bb Icon kept its pairing in that service under the fixed account
/// `pairing`; every load first moves such an item to its handle's account
/// (`migrateSingleAccountItem`), which drops one that does not read as a
/// pairing.
public struct OnePairingStore: SinglePairingStore {
    public static let service = "br.eng.gustavo.bb-menubar.connect"

    private let store: any PairingStore
    private let moveOldItem: @Sendable () throws -> Void

    /// `moveOldItem` runs before every load.
    public init(store: any PairingStore, moveOldItem: @escaping @Sendable () throws -> Void = {}) {
        self.store = store
        self.moveOldItem = moveOldItem
    }

    /// The Keychain store in `service`, moving an old fixed-account item.
    public static func keychain(service: String = OnePairingStore.service) -> OnePairingStore {
        let keychain = KeychainPairingStore(service: service)
        return OnePairingStore(store: keychain) {
            try keychain.migrateSingleAccountItem(service: service)
        }
    }

    /// The pairing there is. With more than one, which a save that failed
    /// halfway can leave, the first by handle, as the store lists them. An
    /// unreadable item is named only when there is no pairing to use.
    public func load() throws -> Pairing? {
        try moveOldItem()
        let stored = try store.loadAll()
        if let pairing = stored.pairings.first { return pairing }
        if !stored.unreadableHandles.isEmpty { throw SinglePairingStoreError.unreadable }
        return nil
    }

    /// Removes every other item, readable or not, then stores `pairing`.
    /// Removing first means a failure leaves no older pairing to be loaded
    /// in its place; a save that fails leaves no pairing at all, which the
    /// thrown error names.
    public func save(_ pairing: Pairing) throws {
        for handle in try storedHandles() where handle != pairing.handle {
            try store.delete(handle: handle)
        }
        try store.save(pairing)
    }

    public func delete() throws {
        for handle in try storedHandles() {
            try store.delete(handle: handle)
        }
    }

    private func storedHandles() throws -> [String] {
        let stored = try store.loadAll()
        return stored.pairings.map(\.handle) + stored.unreadableHandles
    }
}
