import BBConnectKit
import Foundation
import Testing
@testable import BBIconCore

/// Against the bb this Mac is running, found through its runtime file, with
/// the local access token beside it. Opt-in, because it needs bb running and
/// reads the user's real threads:
///
///     BB_ICON_LIVE=1 swift test --package-path BBIconPackage --filter LiveBBTests
///
/// To check a bb other than the one this Mac runs (a throwaway bb of a newer
/// release, started with its own data directory and port), name its runtime
/// file in `BB_ICON_LIVE_RUNTIME_FILE`; its `local-access-token` is read from
/// the same directory. With `BB_ICON_LIVE_SIGN_IN_REQUIRED=1` the bb is
/// expected to require sign-in, and the tests also check that it refuses bb
/// Icon without the token. Turn that on only in a throwaway bb.
///
/// It never calls `openThread`: that would navigate the user's bb window.
/// It never prints the token.
@MainActor
struct LiveBBTests {
    nonisolated static var enabled: Bool { ProcessInfo.processInfo.environment["BB_ICON_LIVE"] == "1" }
    nonisolated static var signInRequired: Bool {
        enabled && ProcessInfo.processInfo.environment["BB_ICON_LIVE_SIGN_IN_REQUIRED"] == "1"
    }

    static var runtimeFile: URL {
        ProcessInfo.processInfo.environment["BB_ICON_LIVE_RUNTIME_FILE"]
            .map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: RuntimeFile.directory(home: NSHomeDirectory()))
            .appending(path: RuntimeFile.fileName)
    }

    static var tokenFile: URL {
        runtimeFile.deletingLastPathComponent().appending(path: LocalAccessToken.fileName)
    }

    /// The runtime file and the token, read as `RuntimeSession` reads them.
    static func local() throws -> ServerTarget {
        let info = try RuntimeFile.parse(Data(contentsOf: runtimeFile))
        let access = LocalAccess.load { try RuntimeFile.contentsIfPresent(atPath: tokenFile.path, limit: LocalAccessToken.sizeLimit) }
        try #require(access.problem == nil, "\(access.problem ?? "")")
        return .local(info.serverURL, token: access.token)
    }

    /// The production chain — `RuntimeSession` reading the two files,
    /// `ServerConnection` over `URLSession` HTTP and `/ws` — run until it
    /// reports `connected` or `timeout` passes. Returns the state it reached,
    /// taken before stopping, since a stop clears the `.fetch` row.
    static func runChain(readToken: Bool, timeout: Duration = .seconds(20)) async throws -> BBState {
        let store = ThreadStore()
        let connection = ServerConnection(
            store: store,
            http: DirectLoopbackHTTPClient(),
            makeTransport: { URLSessionWebSocketTransport(request: $0) }
        )
        let runtimePath = runtimeFile.path
        let tokenPath = tokenFile.path
        let session = RuntimeSession(
            readFile: { try RuntimeFile.contentsIfPresent(atPath: runtimePath, limit: RuntimeFile.sizeLimit) },
            readAccessToken: { readToken ? try RuntimeFile.contentsIfPresent(atPath: tokenPath, limit: LocalAccessToken.sizeLimit) : nil },
            isProcessAlive: { pid in kill(pid, 0) == 0 || errno == EPERM },
            // A throwaway bb is not bb.app; the pid is the check that matters.
            isAppRunning: { true },
            watch: { _ in {} },
            onChange: { connection.apply($0) }
        )
        connection.onLocalFailure = { [weak session] in session?.refresh() }
        session.start()
        _ = await eventually(timeout: timeout) { store.state.status == .connected }
        let state = store.state
        session.stop()
        connection.stop()
        return state
    }

    @Test("the running bb's snapshot decodes whole", .enabled(if: enabled))
    func liveSnapshotDecodes() async throws {
        let target = try Self.local()
        let snapshot = try await BBAPI(serverURL: target.url, headers: target.headers, http: DirectLoopbackHTTPClient()).fetchSnapshot()
        #expect(snapshot.decodeFailures.isEmpty)
        #expect(!snapshot.truncated)
    }

    @Test("the production chain connects to the running bb, live updates and all", .enabled(if: enabled))
    func liveChainConnects() async throws {
        let state = try await Self.runChain(readToken: true)
        #expect(state.status == .connected)
        #expect(state.errors.isEmpty)
    }

    @Test("a bb that requires sign-in sends the token on loopback", .enabled(if: signInRequired))
    func liveTokenIsSent() async throws {
        let target = try Self.local()
        #expect(LocalAccessToken.isLoopback(target.url))
        guard case .local(_, let token) = target else { throw MessageText("not a local target") }
        #expect(token != nil, "bb 0.52.0 writes its token at start")
        #expect(target.headers.keys.sorted() == ["Authorization"])
    }

    @Test("a bb that requires sign-in refuses bb Icon without the token", .enabled(if: signInRequired))
    func liveRefusedWithoutToken() async throws {
        let url = try Self.local().url
        await #expect(throws: BBAPIError.authenticationRequired) {
            _ = try await BBAPI(serverURL: url, http: DirectLoopbackHTTPClient()).fetchSnapshot()
        }
        let state = try await Self.runChain(readToken: false, timeout: .seconds(5))
        #expect(state.status != .connected)
        // No token was read, so the row cannot carry one.
        #expect(state.errors == ["bb live updates: the server refused the connection (HTTP 401)"])
    }

    struct MessageText: MessageError {
        let message: String
        init(_ message: String) { self.message = message }
    }
}
