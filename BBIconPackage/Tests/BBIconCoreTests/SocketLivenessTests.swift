import Clocks
import Foundation
import Testing
@testable import BBIconCore

/// An open `/ws` can die without a close or an error reaching the session:
/// on 2026-12-09 a relay drop left bb Icon's socket `CLOSED` in the kernel
/// while `URLSession` kept its receive pending, and the tray stayed
/// `connected` on a snapshot with a running thread for good. The session now
/// pings bb every 30 s and treats 45 s without any frame as a lost socket.
///
/// These run the realtime session into a real `ThreadStore` and
/// `TrayViewModelBuilder`, so what they check is what the menu bar draws.
@MainActor
struct SocketLivenessTests {
    /// bb's answer to the snapshot fetch, which a test changes by hand.
    @MainActor
    final class Server {
        var threads: [ThreadRow]
        private(set) var fetches = 0
        init(threads: [ThreadRow]) { self.threads = threads }
        func fetch() -> BBSnapshot {
            fetches += 1
            return BBSnapshot(threads: threads, projects: [], truncated: false, decodeFailures: [])
        }
    }

    @MainActor
    struct Harness {
        let clock = TestClock()
        let factory = FakeTransportFactory()
        let store = ThreadStore()
        let server: Server
        let session: RealtimeSession

        init(threads: [ThreadRow]) throws {
            let url = try #require(URL(string: "https://h.getbb.app"))
            let server = Server(threads: threads)
            let store = self.store
            self.server = server
            session = RealtimeSession(
                serverURL: url,
                makeTransport: factory.make,
                fetch: { @MainActor [server] in server.fetch() },
                onStatus: { store.setStatus($0) },
                onSnapshot: { store.apply($0) },
                onError: { store.setError(.fetch, $0) },
                clock: clock
            )
        }

        var tray: TrayViewModel { TrayViewModelBuilder.build(store.state) }

        func transportAt(_ index: Int) throws -> FakeTransport {
            try #require(factory.transports.indices.contains(index) ? factory.transports[index] : nil)
        }

        /// Starts, opens the first transport, and waits for its fetch to land.
        func startConnected() async throws -> FakeTransport {
            session.start()
            let socket = try #require(factory.last)
            socket.simulateOpen()
            await settle(until: { store.state.status == .connected })
            try #require(store.state.status == .connected)
            return socket
        }

        /// Moves the clock on and lets every timer it fired run.
        func advance(_ duration: Duration) async {
            await clock.advance(by: duration)
            await settle()
        }
    }

    static let running = thread("thr_first_mate", status: .active)
    static let finished = thread("thr_first_mate", status: .idle, lastReadAt: 3, latestAttentionAt: 2)
    static let pong = #"{"type":"pong"}"#
    static let ping = #"{"type":"ping"}"#

    static func pings(_ socket: FakeTransport) -> Int {
        socket.sentText.filter { $0 == ping }.count
    }

    @Test("defaults: a ping every 30 s, and 45 s of silence loses the socket")
    func defaults() {
        #expect(RealtimeSession.defaultPingInterval == .seconds(30))
        #expect(RealtimeSession.defaultSilenceTimeout == .seconds(45))
        #expect(RealtimeSession.pingMessage == Self.ping)
    }

    @Test("a socket that goes silent is dropped after 45 s, reconnected, and re-fetched")
    func silentSocketIsReplaced() async throws {
        let h = try Harness(threads: [Self.running])
        let socket = try await h.startConnected()
        #expect(h.tray.icon == .working)

        // bb's thread finishes, and the socket that should announce it is
        // dead: no frame, no close, no error, not even a pong.
        h.server.threads = [Self.finished]
        await h.advance(.seconds(30))
        #expect(Self.pings(socket) == 1)
        await h.advance(.seconds(14))
        #expect(h.store.state.status == .connected)
        #expect(socket.closedWith == nil)

        await h.advance(.seconds(1))
        // Lost: closed so its late callbacks cannot land, and nothing it
        // fetched is shown any more.
        #expect(socket.closedWith?.code == 1001)
        #expect(h.store.state.status == .reconnecting)
        #expect(h.tray.icon == .done)
        #expect(h.tray.isDimmed)

        await h.advance(RealtimeSession.initialBackoff)
        await settle(until: { h.factory.transports.count == 2 })
        let replacement = try #require(h.factory.last)
        #expect(replacement !== socket)
        replacement.simulateOpen()
        await settle(until: { h.store.state.status == .connected })
        #expect(h.server.fetches == 2)
        #expect(h.tray.icon == .done)
        #expect(h.tray.isDimmed == false)

        // The dead socket's late callbacks are ignored.
        socket.simulateText(RealtimeSessionTests.threadChanged)
        socket.simulateClose()
        await settle()
        #expect(h.store.state.status == .connected)
        #expect(h.factory.transports.count == 2)
        h.session.stop()
    }

    @Test("the replacement gets a full silence window of its own")
    func replacementGetsItsOwnWindow() async throws {
        let h = try Harness(threads: [Self.finished])
        _ = try await h.startConnected()
        await h.advance(.seconds(45))
        #expect(h.store.state.status == .reconnecting)
        await h.advance(RealtimeSession.initialBackoff)
        await settle(until: { h.factory.transports.count == 2 })
        let replacement = try #require(h.factory.last)
        replacement.simulateOpen()
        await settle(until: { h.store.state.status == .connected })

        await h.advance(.seconds(44))
        #expect(h.store.state.status == .connected)
        #expect(replacement.closedWith == nil)
        await h.advance(.seconds(1))
        #expect(h.store.state.status == .reconnecting)
        h.session.stop()
    }

    @Test("a socket that answers every ping is never dropped")
    func pongsKeepTheSocket() async throws {
        let h = try Harness(threads: [Self.finished])
        let socket = try await h.startConnected()
        for round in 1...20 {
            await h.advance(.seconds(30))
            #expect(Self.pings(socket) == round)
            socket.simulateText(Self.pong)
            await settle()
        }
        #expect(socket.closedWith == nil)
        #expect(h.factory.transports.count == 1)
        #expect(h.store.state.status == .connected)
        // Pongs are not invalidations: they cost no fetch.
        #expect(h.server.fetches == 1)
        h.session.stop()
    }

    @Test("invalidations, or any other frame, keep a socket alive without pongs")
    func framesKeepTheSocket() async throws {
        let h = try Harness(threads: [Self.running])
        let socket = try await h.startConnected()
        let frames: [() -> Void] = [
            { socket.simulateText(RealtimeSessionTests.threadChanged) },
            { socket.simulateText("not json") },
            { socket.simulateBinary([1, 2, 3]) },
            { socket.simulateText(#"{"type":"something-new"}"#) },
        ]
        for round in 0..<12 {
            await h.advance(.seconds(40))
            frames[round % frames.count]()
            await settle()
        }
        #expect(socket.closedWith == nil)
        #expect(h.factory.transports.count == 1)
        #expect(h.store.state.status == .connected)
        h.session.stop()
    }

    @Test("a close stops the pings and the silence deadline of the socket it ends")
    func closeStopsTheTimers() async throws {
        let h = try Harness(threads: [Self.finished])
        let socket = try await h.startConnected()
        await h.advance(.seconds(30))
        #expect(Self.pings(socket) == 1)
        socket.simulateClose()
        await settle()
        #expect(h.store.state.status == .reconnecting)
        let sentAtClose = socket.sent.count

        // A re-dial that never opens: no pings go anywhere, and no silence
        // deadline fires on a socket that is not open, so it is left to dial.
        await h.advance(.seconds(300))
        #expect(socket.sent.count == sentAtClose)
        #expect(h.factory.transports.count == 2)
        let redial = try h.transportAt(1)
        #expect(redial.sent.isEmpty)
        #expect(redial.closedWith == nil)
        #expect(h.store.state.status == .reconnecting)
        h.session.stop()
    }

    @Test("a closed socket's ping and deadline never reach the socket that replaces it")
    func oldTimersDoNotReachTheReplacement() async throws {
        let h = try Harness(threads: [Self.finished])
        let socket = try await h.startConnected()
        // Closed 10 s in: its ping was due at 30 s and its deadline at 45 s.
        await h.advance(.seconds(10))
        socket.simulateClose()
        await settle()
        await h.advance(RealtimeSession.initialBackoff)
        await settle(until: { h.factory.transports.count == 2 })
        let replacement = try h.transportAt(1)
        replacement.simulateOpen()
        await settle(until: { h.store.state.status == .connected })

        // It opened at 11 s. At 40 s the old ping (30 s) is past and its own
        // (41 s) is not due: nothing has been sent.
        await h.advance(.seconds(29))
        #expect(Self.pings(replacement) == 0)
        // At 46 s the old deadline (45 s) is past too. The replacement has
        // sent its own one ping, and its own deadline (56 s) still holds.
        await h.advance(.seconds(6))
        #expect(Self.pings(replacement) == 1)
        #expect(replacement.closedWith == nil)
        #expect(h.store.state.status == .connected)
        h.session.stop()
    }

    @Test("stop cancels the pings and the silence deadline")
    func stopStopsTheTimers() async throws {
        let h = try Harness(threads: [Self.finished])
        let socket = try await h.startConnected()
        h.session.stop()
        let sentAtStop = socket.sent.count
        let statusAtStop = h.store.state.status
        await h.advance(.seconds(300))
        #expect(socket.sent.count == sentAtStop)
        #expect(Self.pings(socket) == 0)
        #expect(h.factory.transports.count == 1)
        #expect(h.store.state.status == statusAtStop)
    }

    @Test("control: a change announced over a live socket clears Working at once")
    func liveSocketRecovers() async throws {
        let h = try Harness(threads: [Self.running])
        let socket = try await h.startConnected()
        #expect(h.tray.icon == .working)

        h.server.threads = [Self.finished]
        socket.simulateText(#"{"type":"changed","entity":"thread","id":"thr_first_mate","changes":["status"]}"#)
        await settle()
        await h.advance(.seconds(1))
        await settle(until: { h.server.fetches == 2 })

        #expect(h.server.fetches == 2)
        #expect(h.tray.icon == .done)
        #expect(h.factory.transports.count == 1)
        h.session.stop()
    }
}
