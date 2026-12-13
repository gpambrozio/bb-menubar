import BBConnectKit
import Foundation
import Security
import Testing
@testable import BBIconCore

/// bb Icon's one pairing per Mac on top of the kit's store of one per handle.
/// The contract runs against the fake `PairingController`'s tests use, the
/// adapter over a fake kit store, and the adapter over the real Keychain.
/// Each Keychain test uses its own service name, never the app's, and deletes
/// its items before it returns.
@Suite(.serialized)
struct OnePairingStoreTests {
    private static func pairing(_ handle: String, machineId: String? = nil) throws -> Pairing {
        try Pairing(
            serverURL: try #require(URL(string: "https://\(handle).getbb.app")),
            handle: handle,
            machineId: machineId ?? "m-\(handle)",
            credential: "cred-test-\(handle)"
        )
    }

    private static func testService() -> String {
        "br.eng.gustavo.bb-menubar.connect.test.\(UUID().uuidString)"
    }

    /// Empty, save, replace, delete, delete again.
    private static func exerciseContract(_ store: any SinglePairingStore) throws {
        #expect(try store.load() == nil)
        let first = try pairing("mini")
        try store.save(first)
        #expect(try store.load() == first)
        let second = try pairing("studio")
        try store.save(second)
        #expect(try store.load() == second)
        try store.delete()
        #expect(try store.load() == nil)
        // Forgetting what is already gone is not an error.
        try store.delete()
    }

    /// Deletes every item of `service`, whatever its account.
    private static func clean(_ service: String) {
        SecItemDelete([
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ] as CFDictionary)
    }

    /// Puts `data` in an item directly, as bb Icon 0.2.5 or something else
    /// might have.
    private static func plant(_ data: String, service: String, account: String) throws {
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(data.utf8),
        ]
        try #require(SecItemAdd(add as CFDictionary, nil) == errSecSuccess)
    }

    /// Every account of `service`.
    private static func accounts(_ service: String) -> Set<String> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return [] }
        return Set((result as? [[String: Any]] ?? []).compactMap { $0[kSecAttrAccount as String] as? String })
    }

    // MARK: - The contract

    @Test("the fake keeps the store contract")
    func fakeKeepsContract() throws {
        try Self.exerciseContract(FakePairingStore())
    }

    @Test("the adapter keeps the store contract over the kit's store")
    func adapterKeepsContract() throws {
        try Self.exerciseContract(OnePairingStore(store: FakeHandlePairingStore()))
    }

    @Test("the Keychain store keeps the store contract")
    func keychainKeepsContract() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        try Self.exerciseContract(OnePairingStore.keychain(service: service))
    }

    // MARK: - One pairing per Mac

    @Test("a save removes every other item, readable or not, first")
    func saveRemovesOthers() throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini"), try Self.pairing("studio")], unreadable: ["pairing"])
        try OnePairingStore(store: kit).save(try Self.pairing("studio"))
        #expect(kit.contents == StoredPairings(pairings: [try Self.pairing("studio")]))
        #expect(Set(kit.deletedHandles) == ["mini", "pairing"])
    }

    @Test("a save whose cleanup fails stores nothing, so no older pairing loads in its place")
    func saveStopsAtFailedCleanup() throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini")])
        kit.failDelete("denied")
        #expect(throws: FakeHandlePairingStore.Failure(message: "denied")) {
            try OnePairingStore(store: kit).save(try Self.pairing("studio"))
        }
        #expect(kit.contents == StoredPairings(pairings: [try Self.pairing("mini")]))
    }

    @Test("a delete removes every item")
    func deleteRemovesAll() throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini"), try Self.pairing("studio")], unreadable: ["x"])
        try OnePairingStore(store: kit).delete()
        #expect(kit.contents == StoredPairings())
    }

    /// An unreadable item beside a pairing may be the one chosen last
    /// (0.2.5's, damaged since): the pairing is not dialled in its place.
    @Test("an unreadable item alone is named; beside a pairing, both are named and kept")
    func unreadableItems() throws {
        #expect(throws: SinglePairingStoreError.unreadable) {
            try OnePairingStore(store: FakeHandlePairingStore(unreadable: ["mini"])).load()
        }
        let both = FakeHandlePairingStore([try Self.pairing("studio")], unreadable: ["mini"])
        #expect(throws: SinglePairingStoreError.several(readable: ["studio"], unreadable: ["mini"])) {
            try OnePairingStore(store: both).load()
        }
        #expect(both.contents == StoredPairings(pairings: [try Self.pairing("studio")], unreadableHandles: ["mini"]))
    }

    @Test("the old item is moved before every load, and its failure is the load's")
    func movesOldItemFirst() throws {
        let kit = FakeHandlePairingStore()
        let moved = try Self.pairing("mini")
        let store = OnePairingStore(store: kit) {
            try kit.save(moved)
            return moved
        }
        #expect(try store.load() == moved)
        let failing = OnePairingStore(store: kit) { throw FakeHandlePairingStore.Failure(message: "locked") }
        #expect(throws: FakeHandlePairingStore.Failure(message: "locked")) { try failing.load() }
    }

    @Test("the old item's pairing wins, and every other item is removed")
    func movedOldItemWins() throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini")], unreadable: ["x"])
        let studio = try Self.pairing("studio")
        let store = OnePairingStore(store: kit) {
            try kit.save(studio)
            return studio
        }
        #expect(try store.loadNamingDisplaced() == LoadedPairing(pairing: studio, displaced: ["mini", "x"]))
        #expect(kit.contents == StoredPairings(pairings: [studio]))
        // Named once: the next load has nothing left to remove.
        #expect(try store.loadNamingDisplaced() == LoadedPairing(pairing: studio, displaced: []))
    }

    /// Pairing the same server again from 0.2.5 makes another device for the
    /// same handle; the move saves over the later version's, which is still
    /// listed at getbb.app. A copy of the same device (a move cut off before
    /// it deleted the old item, run again) is no new device.
    @Test("a pairing the move saved over is displaced only when it was another device", arguments: [
        ("m-mini-0.2.6", ["mini"]),
        ("m-mini-0.2.5", []),
    ] as [(String, [String])])
    func moveOverSameHandle(storedMachine: String, expected: [String]) throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini", machineId: storedMachine)])
        let moved = try Self.pairing("mini", machineId: "m-mini-0.2.5")
        let store = OnePairingStore(
            store: kit,
            moveOldItem: {
                try kit.save(moved)
                return moved
            },
            oldItem: { moved },
            item: { kit.pairing(handle: $0) }
        )
        #expect(try store.loadNamingDisplaced() == LoadedPairing(pairing: moved, displaced: expected))
        #expect(kit.contents == StoredPairings(pairings: [moved]))
    }

    /// The item the move saves over may be there but unreadable (refused, or
    /// damaged): its device is unknown, so it is named as maybe displaced.
    /// An absent one is named as nothing.
    @Test("a destination the move saves over unread is maybe displaced; an absent one is nothing", arguments: [
        (true, ["mini"]),
        (false, []),
    ] as [(Bool, [String])])
    func moveOverUnknownDestination(present: Bool, expected: [String]) throws {
        let kit = FakeHandlePairingStore(present ? [try Self.pairing("mini", machineId: "m-mini-0.2.6")] : [])
        let moved = try Self.pairing("mini", machineId: "m-mini-0.2.5")
        let store = OnePairingStore(
            store: kit,
            moveOldItem: {
                try kit.save(moved)
                return moved
            },
            oldItem: { moved },
            item: { handle in
                guard kit.pairing(handle: handle) == nil else { throw FakeHandlePairingStore.Failure(message: "denied") }
                return nil
            }
        )
        #expect(try store.loadNamingDisplaced() == LoadedPairing(pairing: moved, displaced: [], maybeDisplaced: expected))
    }

    /// After a downgrade the later version's item may be one this build may
    /// not read. It is removed by handle and named; nothing reads it.
    @Test("an item this build may not read does not stop 0.2.5's pairing from loading")
    func moveDespiteUnreadableObsoleteItem() throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini")])
        kit.failRead("denied")
        let studio = try Self.pairing("studio")
        let store = OnePairingStore(
            store: kit,
            moveOldItem: {
                try kit.save(studio)
                return studio
            },
            oldItem: { studio },
            item: { handle in
                guard handle != "mini" else { throw FakeHandlePairingStore.Failure(message: "denied") }
                return kit.pairing(handle: handle)
            }
        )
        #expect(try store.loadNamingDisplaced() == LoadedPairing(pairing: studio, displaced: ["mini"]))
        #expect(kit.contents == StoredPairings(pairings: [studio]))
        #expect(kit.loadAllCalls == 0)
    }

    @Test("an ordinary load reads the store once")
    func ordinaryLoadReadsOnce() throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini")])
        let store = OnePairingStore(store: kit, moveOldItem: { nil }, oldItem: { nil }, item: { kit.pairing(handle: $0) })
        #expect(try store.load() == Self.pairing("mini"))
        #expect(kit.loadAllCalls == 1)
    }

    /// A move cut off after it saved, before the others were removed, leaves
    /// two pairings and no old item: neither is dialled.
    @Test("two pairings and no old item are named, not chosen between")
    func severalPairingsAreNamed() throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini"), try Self.pairing("studio")], unreadable: ["x"])
        #expect(throws: SinglePairingStoreError.several(readable: ["mini", "studio"], unreadable: ["x"])) {
            try OnePairingStore(store: kit).load()
        }
        // Both are kept until the user pairs again.
        #expect(kit.contents.pairings.count == 2)
        // Pairing again leaves one.
        try OnePairingStore(store: kit).save(try Self.pairing("studio"))
        #expect(try OnePairingStore(store: kit).load() == Self.pairing("studio"))
    }

    @Test("a save and a delete read no item's secret")
    func cleanupReadsNoSecret() throws {
        let kit = FakeHandlePairingStore([try Self.pairing("mini")], unreadable: ["x"])
        kit.failRead("denied")
        try OnePairingStore(store: kit).save(try Self.pairing("studio"))
        #expect(kit.contents == StoredPairings(pairings: [try Self.pairing("studio")]))
        try OnePairingStore(store: kit).delete()
        #expect(kit.contents == StoredPairings())
    }

    @Test("an unreadable item points to pairing again, not to Forget")
    func unreadableMessage() {
        #expect(SinglePairingStoreError.unreadable.message
            == "bb Icon's bb Connect pairing in the Keychain cannot be read. Connect to a remote bb again to replace it.")
        #expect(SinglePairingStoreError.several(readable: ["mini", "studio"], unreadable: []).message
            == "bb Icon has more than one bb Connect pairing in the Keychain (mini, studio) and cannot tell which to watch. "
            + "Connect to a remote bb again to replace them.")
        #expect(SinglePairingStoreError.several(readable: ["mini"], unreadable: ["pairing"]).message
            == "bb Icon has more than one bb Connect pairing in the Keychain (mini; unreadable: pairing) and cannot tell which to watch. "
            + "Connect to a remote bb again to replace them.")
    }

    // MARK: - The Keychain, and bb Icon 0.2.5's item

    @Test("0.2.5's item, under the fixed account, is moved to its handle and read")
    func keychainMovesOldItem() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        try Self.plant(
            #"{"serverURL":"https://mini.getbb.app","handle":"mini","machineId":"m-mini","credential":"cred-test-mini"}"#,
            service: service, account: "pairing"
        )
        let store = OnePairingStore.keychain(service: service)
        #expect(try store.load() == Self.pairing("mini"))
        #expect(Self.accounts(service) == ["mini"])
        #expect(try store.load() == Self.pairing("mini"))
    }

    @Test("a server whose handle is the old account's name keeps its pairing")
    func keychainKeepsPairingNamedLikeTheOldAccount() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        try Self.plant(
            #"{"serverURL":"https://pairing.getbb.app","handle":"pairing","machineId":"m-pairing","credential":"cred-test-pairing"}"#,
            service: service, account: "pairing"
        )
        let store = OnePairingStore.keychain(service: service)
        #expect(try store.load() == Self.pairing("pairing"))
        #expect(try store.load() == Self.pairing("pairing"))
    }

    /// 0.2.6 pairs with mini; a downgrade to 0.2.5, which sees only its
    /// fixed account, pairs with studio; the upgrade must watch studio.
    @Test("after a downgrade and an upgrade, the pairing 0.2.5 saved last is the one kept")
    func keychainDowngradeThenUpgrade() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        let store = OnePairingStore.keychain(service: service)
        try store.save(try Self.pairing("mini"))
        try Self.plant(
            #"{"serverURL":"https://studio.getbb.app","handle":"studio","machineId":"m-studio","credential":"cred-test-studio"}"#,
            service: service, account: "pairing"
        )
        #expect(try store.loadNamingDisplaced() == LoadedPairing(pairing: try Self.pairing("studio"), displaced: ["mini"]))
        #expect(Self.accounts(service) == ["studio"])
        #expect(try store.loadNamingDisplaced() == LoadedPairing(pairing: try Self.pairing("studio"), displaced: []))
    }

    /// 0.2.6 pairs with mini; 0.2.5 pairs with mini again, another device.
    @Test("after a downgrade, 0.2.5's new device for the same server displaces the later one", arguments: [
        ("m-mini-2", ["mini"]),
        ("m-mini", []),
    ] as [(String, [String])])
    func keychainDowngradeSameHandle(oldMachine: String, expected: [String]) throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        let store = OnePairingStore.keychain(service: service)
        try store.save(try Self.pairing("mini"))
        try Self.plant(
            #"{"serverURL":"https://mini.getbb.app","handle":"mini","machineId":"\#(oldMachine)","credential":"cred-test-mini-2"}"#,
            service: service, account: "pairing"
        )
        let moved = try Self.pairing("mini", machineId: oldMachine)
        let loaded = try store.loadNamingDisplaced()
        #expect(loaded.displaced == expected)
        #expect(loaded.pairing?.machineId == moved.machineId)
        #expect(Self.accounts(service) == ["mini"])
    }

    /// As above, but the later version's item for mini has been damaged: the
    /// move saves over it, and the device it was cannot be known.
    @Test("after a downgrade, 0.2.5's device saved over an unreadable item for the same server is maybe displaced")
    func keychainDowngradeOverUnreadableSameHandle() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        let store = OnePairingStore.keychain(service: service)
        try Self.plant("not a pairing", service: service, account: "mini")
        try Self.plant(
            #"{"serverURL":"https://mini.getbb.app","handle":"mini","machineId":"m-mini-2","credential":"cred-test-mini"}"#,
            service: service, account: "pairing"
        )
        let loaded = try store.loadNamingDisplaced()
        #expect(loaded == LoadedPairing(pairing: try Self.pairing("mini", machineId: "m-mini-2"), displaced: [], maybeDisplaced: ["mini"]))
        #expect(Self.accounts(service) == ["mini"])
    }

    /// As above, but 0.2.5's item has been damaged since: which pairing was
    /// chosen last cannot be read, so neither is watched, and both stay.
    @Test("after a downgrade, a damaged 0.2.5 item beside a later pairing is named, and both are kept")
    func keychainDamagedOldItemBesideLaterPairing() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        let store = OnePairingStore.keychain(service: service)
        try store.save(try Self.pairing("mini"))
        try Self.plant(#"{"credential":"cred-test-garbled""#, service: service, account: "pairing")
        #expect(throws: SinglePairingStoreError.several(readable: ["mini"], unreadable: ["pairing"])) { try store.load() }
        #expect(Self.accounts(service) == ["mini", "pairing"])
        // Pairing again leaves one.
        try store.save(try Self.pairing("studio"))
        #expect(Self.accounts(service) == ["studio"])
    }

    /// A server named `pairing` is stored under the old fixed account. Damage
    /// to its item must reach the same recovery row as any other's, not be
    /// taken for 0.2.5's item and deleted.
    @Test("a damaged item of a server named like the old account is named, not dropped")
    func keychainDamagedPairingNamedLikeTheOldAccount() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        let store = OnePairingStore.keychain(service: service)
        try store.save(try Self.pairing("pairing"))
        let damage: [String: Any] = [kSecValueData as String: Data(#"{"credential":"cred-test-garbled""#.utf8)]
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "pairing",
        ]
        try #require(SecItemUpdate(item as CFDictionary, damage as CFDictionary) == errSecSuccess)
        #expect(throws: SinglePairingStoreError.unreadable) { try store.load() }
        #expect(Self.accounts(service) == ["pairing"])
        try store.save(try Self.pairing("studio"))
        #expect(Self.accounts(service) == ["studio"])
    }

    @Test("a save leaves one item, under the new pairing's handle")
    func keychainSaveLeavesOneItem() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        try Self.plant("not a pairing", service: service, account: "mini")
        let store = OnePairingStore.keychain(service: service)
        #expect(throws: SinglePairingStoreError.unreadable) { try store.load() }
        try store.save(try Self.pairing("studio"))
        #expect(Self.accounts(service) == ["studio"])
        #expect(try store.load() == Self.pairing("studio"))
    }

    @Test("an item naming a server outside getbb.app is unreadable, not trusted")
    func keychainForeignServer() throws {
        let service = Self.testService()
        defer { Self.clean(service) }
        try Self.plant(
            #"{"serverURL":"https://evil.example","handle":"mini","machineId":"m-mini","credential":"cred-test-mini"}"#,
            service: service, account: "mini"
        )
        #expect(throws: SinglePairingStoreError.unreadable) { try OnePairingStore.keychain(service: service).load() }
    }
}
