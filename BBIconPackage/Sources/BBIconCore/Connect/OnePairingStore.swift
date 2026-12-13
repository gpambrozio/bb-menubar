import BBConnectKit
import Foundation
import Security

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
    /// `load()`, and the handles of the pairings it removed to keep one: each
    /// is still a device at getbb.app. Defaults to `load()` removing none.
    func loadNamingDisplaced() throws -> LoadedPairing
}

public extension SinglePairingStore {
    func loadNamingDisplaced() throws -> LoadedPairing {
        LoadedPairing(pairing: try load(), displaced: [])
    }
}

/// What a load found, and what it removed.
public struct LoadedPairing: Equatable, Sendable {
    public let pairing: Pairing?
    /// The handle of every item the load removed to keep one pairing, each a
    /// device getbb.app still lists.
    public let displaced: [String]
    /// Handles whose item the load saved over without being able to read it
    /// first: an earlier device may still be listed, or it may have been the
    /// same one.
    public let maybeDisplaced: [String]

    public init(pairing: Pairing?, displaced: [String], maybeDisplaced: [String] = []) {
        self.pairing = pairing
        self.displaced = displaced
        self.maybeDisplaced = maybeDisplaced
    }
}

/// What is stored is not one pairing this version can use. Only ever met at
/// load, when there is no pairing in memory and the menu offers **Connect to
/// a remote bb…** rather than Forget; pairing again removes every item.
public enum SinglePairingStoreError: MessageError, Equatable, Sendable {
    private static func list(readable: [String], unreadable: [String]) -> String {
        let named = readable.joined(separator: ", ")
        guard !unreadable.isEmpty else { return named }
        let unread = "unreadable: " + unreadable.joined(separator: ", ")
        return named.isEmpty ? unread : named + "; " + unread
    }

    /// An item is stored but is not a pairing this version can read.
    case unreadable
    /// More than one item is stored, at least one of them a pairing, and
    /// nothing says which was chosen last: by handle, the readable ones and
    /// the unreadable ones. bb Icon's own save never leaves two. Moving
    /// 0.2.5's item, cut off before the others were removed, can; so can
    /// 0.2.5's item that has since been damaged, beside a later version's.
    case several(readable: [String], unreadable: [String])

    public var message: String {
        switch self {
        case .unreadable:
            "bb Icon's bb Connect pairing in the Keychain cannot be read. Connect to a remote bb again to replace it."
        case .several(let readable, let unreadable):
            "bb Icon has more than one bb Connect pairing in the Keychain (\(Self.list(readable: readable, unreadable: unreadable))) "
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

    /// 0.2.5's fixed account.
    static let oldAccount = "pairing"

    private let store: any PairingStore
    private let oldItem: @Sendable () throws -> Pairing?
    private let item: @Sendable (String) throws -> Pairing?
    private let moveOldItem: @Sendable () throws -> Pairing?

    /// `oldItem` reads the old item alone, without moving it: its pairing, or
    /// nil when there is none or it does not read as one. `item` reads the
    /// item under one handle alone: nil when there is none, and an error when
    /// there is one that cannot be read (refused, or not a pairing for that
    /// handle). `moveOldItem` runs before
    /// every load, and returns the pairing the old item holds, if any.
    public init(
        store: any PairingStore,
        moveOldItem: @escaping @Sendable () throws -> Pairing? = { nil },
        oldItem: @escaping @Sendable () throws -> Pairing? = { nil },
        item: @escaping @Sendable (String) throws -> Pairing? = { _ in nil }
    ) {
        self.store = store
        self.oldItem = oldItem
        self.item = item
        self.moveOldItem = moveOldItem
    }

    /// The Keychain store in `service`, moving an old fixed-account item.
    public static func keychain(service: String = OnePairingStore.service) -> OnePairingStore {
        let keychain = KeychainPairingStore(service: service)
        return OnePairingStore(
            store: keychain,
            moveOldItem: { try keychain.migrateSingleAccountItem(service: service) },
            oldItem: { try readItem(service: service, account: oldAccount).flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) } },
            item: { handle in
                guard let data = try readItem(service: service, account: handle) else { return nil }
                // The decoder's own error is dropped: it can quote the data.
                guard let pairing = try? JSONDecoder().decode(Pairing.self, from: data), pairing.handle == handle.lowercased() else {
                    throw SinglePairingStoreError.unreadable
                }
                return pairing
            }
        )
    }

    /// One item's data, read alone (the file-based keychain, as
    /// `KeychainPairingStore` without an access group): nil when there is
    /// none. Only what a move needs to look at first; every other read is the
    /// kit's.
    static func readItem(service: String, account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data ?? Data()
        case errSecItemNotFound: return nil
        default: throw KeychainPairingStoreError.status(status, operation: .load)
        }
    }

    public func load() throws -> Pairing? {
        try loadNamingDisplaced().pairing
    }

    /// The pairing there is. The old item's pairing, when there is one,
    /// is it, and every other item is removed, by handle without being read,
    /// and named as displaced. So is a pairing the move saved over: the same
    /// handle, another device (machine id), read alone before the move. A
    /// copy of the same device, left by a move cut off before it deleted the
    /// old item, is not named. One that is there but cannot be read is named
    /// as maybe displaced: its device is unknown. No other item
    /// is read on that path, so one this build may not read cannot stop
    /// 0.2.5's pairing from loading. Otherwise the store is read once.
    /// Otherwise a pairing beside any other item, readable or not, is named
    /// rather than chosen between, and both are kept: dialling the wrong
    /// server is worse than asking to pair again. An unreadable item alone is
    /// named as unreadable.
    public func loadNamingDisplaced() throws -> LoadedPairing {
        // What the move will save over, if anything: the item under the old
        // item's handle, unless the old item already is it.
        var overwritten: Pairing?
        var overwrittenUnknown: String?
        if let old = try oldItem(), old.handle != Self.oldAccount {
            do {
                overwritten = try item(old.handle)
            } catch {
                overwrittenUnknown = old.handle
            }
        }
        if let moved = try moveOldItem() {
            var displaced = try store.handles().filter { $0 != moved.handle }
            for handle in displaced {
                try store.delete(handle: handle)
            }
            if let overwritten, overwritten.handle == moved.handle, overwritten.machineId != moved.machineId {
                displaced.append(moved.handle)
            }
            let maybeDisplaced = overwrittenUnknown == moved.handle ? [moved.handle] : []
            return LoadedPairing(pairing: moved, displaced: displaced, maybeDisplaced: maybeDisplaced)
        }
        let stored = try store.loadAll()
        if let pairing = stored.pairings.first {
            guard stored.pairings.count == 1, stored.unreadableHandles.isEmpty else {
                throw SinglePairingStoreError.several(
                    readable: stored.pairings.map(\.handle), unreadable: stored.unreadableHandles
                )
            }
            return LoadedPairing(pairing: pairing, displaced: [])
        }
        if !stored.unreadableHandles.isEmpty { throw SinglePairingStoreError.unreadable }
        return LoadedPairing(pairing: nil, displaced: [])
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
