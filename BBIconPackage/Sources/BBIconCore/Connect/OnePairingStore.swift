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

/// What is stored is not one pairing this version can use. Only ever met at
/// load, when there is no pairing in memory and the menu offers **Connect to
/// a remote bb…** rather than Forget; pairing again removes every item.
public enum SinglePairingStoreError: MessageError, Equatable, Sendable {
    /// An item is stored but is not a pairing this version can read.
    case unreadable
    /// More than one pairing is stored, by handle, and nothing says which
    /// was chosen last. bb Icon's own save never leaves two; moving 0.2.5's
    /// item that was cut off before the others were removed can.
    case several([String])

    public var message: String {
        switch self {
        case .unreadable:
            "bb Icon's bb Connect pairing in the Keychain cannot be read. Connect to a remote bb again to replace it."
        case .several(let handles):
            "bb Icon has more than one bb Connect pairing in the Keychain (\(handles.joined(separator: ", "))) "
                + "and cannot tell which to watch. Connect to a remote bb again to replace them."
        }
    }
}

/// One pairing per Mac, on top of BBConnectKit's store of one pairing per
/// handle: a save removes every other item first, a load returns the one
/// there is, and a delete removes them all. Removing lists the items by
/// account alone (`PairingStore.handles()`) and reads no secret, so an item
/// this build may not read can still be replaced or forgotten.
///
/// The production store (`keychain()`) is `KeychainPairingStore` in
/// bb Icon's own service, `br.eng.gustavo.bb-menubar.connect`: generic
/// passwords in the login (file-based) keychain, which an unsigned build can
/// use and which ignores `kSecAttrAccessible`, so an item is never synced
/// but does migrate to a new Mac with Migration Assistant. Up to 0.2.5,
/// bb Icon kept its pairing in that service under the fixed account
/// `pairing`; every load first moves such an item to its handle's account
/// (`migrateSingleAccountItem`). The pairing it holds wins over any other
/// item: 0.2.5 never sees a later version's items, so one it saved after a
/// downgrade is the pairing chosen last. An item under `pairing` that does
/// not read as a pairing stays, and is named as unreadable like any other.
public struct OnePairingStore: SinglePairingStore {
    public static let service = "br.eng.gustavo.bb-menubar.connect"

    private let store: any PairingStore
    private let moveOldItem: @Sendable () throws -> Pairing?

    /// `moveOldItem` runs before every load, and returns the pairing the old
    /// item holds, if any.
    public init(store: any PairingStore, moveOldItem: @escaping @Sendable () throws -> Pairing? = { nil }) {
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

    /// The pairing there is. The old item's pairing, when there is one,
    /// is it, and every other item is removed. Otherwise more than one
    /// pairing is named rather than chosen between: dialling the wrong server
    /// is worse than asking to pair again. An unreadable item is named only
    /// when there is no pairing to use.
    public func load() throws -> Pairing? {
        if let moved = try moveOldItem() {
            try removeAll(except: moved.handle)
            return moved
        }
        let stored = try store.loadAll()
        if stored.pairings.count > 1 { throw SinglePairingStoreError.several(stored.pairings.map(\.handle)) }
        if let pairing = stored.pairings.first { return pairing }
        if !stored.unreadableHandles.isEmpty { throw SinglePairingStoreError.unreadable }
        return nil
    }

    /// Removes every other item, readable or not, then stores `pairing`.
    /// Removing first means a failure leaves no older pairing to be loaded
    /// in its place; a save that fails leaves no pairing at all, which the
    /// thrown error names.
    public func save(_ pairing: Pairing) throws {
        try removeAll(except: pairing.handle)
        try store.save(pairing)
    }

    public func delete() throws {
        try removeAll(except: nil)
    }

    /// Removes every item but `kept`'s, listing them without reading any.
    private func removeAll(except kept: String?) throws {
        for handle in try store.handles() where handle != kept {
            try store.delete(handle: handle)
        }
    }
}
