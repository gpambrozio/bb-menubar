import BBConnectKit
import Clocks
import Foundation
import Testing
@testable import BBIconCore

/// bb's local access token on the way out: to this Mac's loopback bb only,
/// on every request and `/ws` upgrade, never to a remote bb, and out of every
/// error row. The values are fakes.
@MainActor
struct ServerConnectionLocalAccessTests {
    typealias Harness = ServerConnectionTests.Harness
    static let portA = ServerConnectionTests.portA
    static let portB = ServerConnectionTests.portB
    static let remote = ServerConnectionTests.remote

    static let secret = "secret-test"
    static let bearer = "Bearer bbl_secret-test"

    static func token(_ secret: String = secret) throws -> LocalAccessToken {
        try #require(try LocalAccessToken.parse(Data(secret.utf8)))
    }

    static func access(_ secret: String = secret) throws -> LocalAccess {
        .token(try token(secret))
    }

    /// Counts `onLocalFailure` calls.
    @MainActor
    final class Rechecks {
        private(set) var count = 0
        func hit() { count += 1 }
    }

    static func authorizations(_ h: Harness, server: String) -> [String?] {
        h.http.headers.filter { $0.key.hasPrefix("\(server) ") }.map { $0.headers["Authorization"] }
    }

    @Test("a local bb's token rides on every request and on the /ws upgrade")
    func tokenOnLocal() async throws {
        let h = Harness()
        h.connection.apply(try h.running(Self.portA, access: try Self.access()))
        let transport = try #require(h.factory.last)
        #expect(transport.request.headers == ["Authorization": Self.bearer])
        transport.simulateOpen()
        await eventually { h.store.state.status == .connected }
        await h.connection.openThread("thr_\(Self.portA)", prepare: { true }).value

        let sent = Self.authorizations(h, server: String(Self.portA))
        #expect(h.http.asked.contains("\(Self.portA) /api/v1/threads/thr_\(Self.portA)/open"))
        #expect(sent.count >= 3, "projects, a thread page, and the open request")
        #expect(sent.allSatisfy { $0 == Self.bearer })
    }

    @Test("with no token file, nothing is sent, as before bb 0.52.0")
    func noTokenNoHeader() async throws {
        let h = Harness()
        let transport = try await h.connect(Self.portA)
        #expect(transport.request.headers.isEmpty)
        #expect(h.http.headers.allSatisfy { $0.headers["Authorization"] == nil })
    }

    @Test(
        "a runtime file naming a host that is not loopback gets no token",
        arguments: ["192.168.1.5", "bb.example", "localhost.example", "[::ffff:10.0.0.1]", "[::127.0.0.1]"]
    )
    func noTokenOffLoopback(host: String) async throws {
        let h = Harness()
        h.connection.apply(try h.running(Self.portA, host: host, access: try Self.access()))
        let transport = try #require(h.factory.last)
        #expect(transport.request.headers.isEmpty)
        transport.simulateOpen()
        await eventually { h.store.state.status == .connected }
        #expect(!h.http.headers.isEmpty)
        #expect(h.http.headers.allSatisfy { $0.headers["Authorization"] == nil })
    }

    @Test("a loopback name or address gets the token", arguments: ["localhost", "127.0.0.1", "127.1.2.3", "[::1]", "[::ffff:127.0.0.1]"])
    func tokenOnEveryLoopbackForm(host: String) async throws {
        let h = Harness()
        h.connection.apply(try h.running(Self.portA, host: host, access: try Self.access()))
        #expect(try #require(h.factory.last).request.headers == ["Authorization": Self.bearer])
    }

    @Test("the remote bb never gets the local token, before or after a local bb with one")
    func noTokenOnRemote() async throws {
        let h = Harness()
        h.connection.setPairing(try h.pairing())
        h.connection.apply(try h.running(Self.portA, access: try Self.access()))
        try #require(h.factory.last).simulateOpen()
        await eventually { h.store.state.status == .connected }
        try #require(Self.authorizations(h, server: String(Self.portA)).allSatisfy { $0 == Self.bearer })

        h.connection.apply(.notRunning(error: nil))
        let remote = try await h.dialled(1)
        remote.simulateOpen()
        await eventually { h.store.state.status == .connected }
        try #require(h.threadIds == ["thr_\(Self.remote)"])
        await h.connection.openThread("thr_\(Self.remote)", prepare: { true }).value

        #expect(remote.request.headers["Authorization"] == nil)
        let toRemote = h.http.headers.filter { $0.key.hasPrefix("\(Self.remote) ") }
        #expect(toRemote.map(\.key).contains("\(Self.remote) /api/connect/desktop-session"))
        #expect(toRemote.map(\.key).contains("\(Self.remote) /api/v1/projects"))
        #expect(toRemote.allSatisfy { $0.headers["Authorization"] == nil })
        #expect(!toRemote.contains { $0.headers.values.contains { $0.contains(Self.secret) } })
    }

    @Test("a new token reconnects with it; the same token again does not")
    func tokenChangeReconnects() async throws {
        let h = Harness()
        h.connection.apply(try h.running(Self.portA, access: try Self.access()))
        let old = try #require(h.factory.last)
        old.simulateOpen()
        await eventually { h.store.state.status == .connected }

        h.connection.apply(try h.running(Self.portA, access: try Self.access()))
        #expect(h.factory.transports.count == 1, "the same token is the same server")

        h.connection.apply(try h.running(Self.portA, access: try Self.access("renewed-test")))
        #expect(old.closedWith?.code == 1000)
        #expect(h.factory.transports.count == 2)
        #expect(try h.transport(1).request.headers == ["Authorization": "Bearer bbl_renewed-test"])

        h.connection.apply(try h.running(Self.portA))
        #expect(h.factory.transports.count == 3, "a token that went away is a change too")
        #expect(try h.transport(2).request.headers.isEmpty)
    }

    @Test("a refused token asks for bb's files again, and the token found then gets in")
    func refusedTokenRechecks() async throws {
        let h = Harness()
        let rechecks = Rechecks()
        h.connection.onLocalFailure = { rechecks.hit() }
        h.http.requireAuthorization("Bearer bbl_current-test", port: Self.portA)

        h.connection.apply(try h.running(Self.portA, access: try Self.access("stale-test")))
        try h.transport(0).simulateOpen()
        await eventually { h.store.state.errors == [BBAPIError.authenticationRequired.message] }
        #expect(h.store.state.errors == [BBAPIError.authenticationRequired.message])
        #expect(rechecks.count >= 1)

        // What `RuntimeSession` delivers when that re-read finds the token bb
        // accepts.
        h.connection.apply(try h.running(Self.portA, access: try Self.access("current-test")))
        let next = try h.transport(1)
        #expect(next.request.headers == ["Authorization": "Bearer bbl_current-test"])
        next.simulateOpen()
        await eventually { h.store.state.status == .connected }
        #expect(h.store.state.status == .connected)
        #expect(h.store.state.errors.isEmpty)
        #expect(h.threadIds == ["thr_\(Self.portA)"])
    }

    @Test("a refused /ws upgrade, or a lost socket, asks for bb's files again too")
    func refusedUpgradeRechecks() async throws {
        let h = Harness()
        let rechecks = Rechecks()
        h.connection.onLocalFailure = { rechecks.hit() }
        h.connection.apply(try h.running(Self.portA, access: try Self.access()))
        try h.transport(0).simulateError("bb refused the upgrade (HTTP 401)")
        // Once for `reconnecting`, once for the named failure: the runtime
        // session's debounce makes them one read.
        #expect(rechecks.count >= 1)

        await h.clock.advance(by: RealtimeSession.initialBackoff)
        await eventually { h.factory.transports.count == 2 }
        let second = try h.transport(1)
        second.simulateOpen()
        await eventually { h.store.state.status == .connected }
        let before = rechecks.count
        second.simulateClose()
        #expect(rechecks.count == before + 1)
    }

    @Test("a remote bb's failures never ask for this Mac's files")
    func remoteNeverRechecks() async throws {
        let h = Harness()
        let rechecks = Rechecks()
        h.connection.onLocalFailure = { rechecks.hit() }
        h.http.refuse(Self.remote)
        h.connection.setPairing(try h.pairing())
        h.connection.apply(.notRunning(error: nil))
        try await h.dialled(0).simulateOpen()
        await eventually { h.store.state.status == .reconnecting }
        await h.clock.advance(by: RealtimeSession.initialBackoff)
        try await h.dialled(1).simulateClose()
        await settle()
        #expect(rechecks.count == 0)
    }

    @Test("a token file that cannot be used is named, and nothing is sent")
    func unusableTokenNamed() async throws {
        let h = Harness()
        let problem = LocalAccessTokenError.malformed.message
        h.connection.apply(try h.running(Self.portA, access: .unusable(problem)))
        let transport = try #require(h.factory.last)
        #expect(transport.request.headers.isEmpty)
        #expect(h.store.state.errors == [problem])

        h.connection.apply(try h.running(Self.portA, access: try Self.access()))
        #expect(h.store.state.errors.isEmpty)
    }

    @Test("a close reason that echoes the token reaches the fetch row without it")
    func fetchRowScrubbed() async throws {
        let h = Harness()
        h.connection.apply(try h.running(Self.portA, access: try Self.access()))
        try h.transport(0).simulateClose(
            code: 1008,
            reason: "refused \(Self.bearer), bbl_\(Self.secret), \(Self.secret)"
        )
        let expected = "bb live updates: refused \(Pairing.redacted), bbl_\(Pairing.redacted), \(Pairing.redacted) (code 1008)"
        #expect(h.store.state.errors == [expected])
    }

    /// Fails every open request with a message that quotes the header.
    struct EchoingOpenFailure: HTTPClient {
        let inner: ServerConnectionTests.ServersHTTPClient

        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            if request.url?.path.hasSuffix("/open") == true {
                throw ServerConnectionTests.EchoingOpenFailure.Echo(
                    message: "sent \(request.value(forHTTPHeaderField: "Authorization") ?? "nothing")"
                )
            }
            return try await inner.send(request)
        }
    }

    @Test("an open failure that echoes the token reaches the open row without it")
    func openRowScrubbed() async throws {
        let store = ThreadStore()
        let factory = FakeTransportFactory()
        let connection = ServerConnection(
            store: store,
            http: EchoingOpenFailure(inner: ServerConnectionTests.ServersHTTPClient()),
            makeTransport: factory.make,
            clock: TestClock()
        )
        connection.apply(try Harness().running(Self.portA, access: try Self.access()))
        try #require(factory.last).simulateOpen()
        await eventually { store.state.status == .connected }
        await connection.openThread("thr_\(Self.portA)", prepare: { true }).value
        #expect(store.state.errors == ["sent Bearer bbl_\(Pairing.redacted)"])
    }
}
