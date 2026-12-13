import BBConnectKit
import Foundation
import Testing
@testable import BBIconCore

/// What reaches a proxy when bb's local access token is sent to a loopback bb.
///
/// A system proxy (or a PAC file) with no exception for 127.1.2.3 is
/// stood in for by a configuration that names a fake proxy on 127.0.0.1 for
/// HTTP and HTTPS, with an empty exception list. 127.1.2.3 is in bb's
/// 127.0.0.0/8 but has no address on this Mac, so a direct dial times out and
/// only a proxied one gets anywhere. macOS bypasses a proxy for 127.0.0.1 and
/// ::1 by itself, so those would show nothing. Every value is a fake, and
/// nothing leaves the Mac: the "remote" host is answered by the fake proxy.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LoopbackProxyBypassTests {
    static let bearer = "Bearer bbl_secret-test"
    static let loopbackPort = 61234

    static func proxied(through proxyPort: UInt16) -> URLSessionConfiguration {
        let configuration = URLSessionHTTPClient.defaultConfiguration()
        // A direct dial to 127.1.2.3 waits for its timeout, so keep it short.
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        configuration.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: 1,
            kCFNetworkProxiesHTTPProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPPort as String: Int(proxyPort),
            kCFNetworkProxiesHTTPSEnable as String: 1,
            kCFNetworkProxiesHTTPSProxy as String: "127.0.0.1",
            kCFNetworkProxiesHTTPSPort as String: Int(proxyPort),
            kCFNetworkProxiesExceptionsList as String: [String](),
        ]
        return configuration
    }

    static func request(_ url: String) throws -> URLRequest {
        var request = URLRequest(url: try #require(URL(string: url)))
        request.setValue(bearer, forHTTPHeaderField: "Authorization")
        return request
    }

    /// Without the bypass, the setup hands the bearer to the proxy: what the
    /// tests below must not see.
    @Test("the setup does route 127.1.2.3 through the proxy, bearer and all, for a plain session")
    func setupProxiesLoopback() async throws {
        let proxy = try LoopbackHTTPServer(status: 200, reason: "OK", body: "{}")
        defer { proxy.stop() }
        let session = URLSession(configuration: Self.proxied(through: try await proxy.start()))
        defer { session.invalidateAndCancel() }
        _ = try await session.data(for: try Self.request("http://127.1.2.3:\(Self.loopbackPort)/api/v1/projects"))
        let head = try #require(proxy.requestHeads.first)
        #expect(head.hasPrefix("GET http://127.1.2.3:\(Self.loopbackPort)/api/v1/projects HTTP/1.1"))
        #expect(head.headerValue("Authorization") == Self.bearer)
    }

    @Test("the HTTP client dials a loopback bb directly, so the proxy never sees its request")
    func httpBypassesProxy() async throws {
        let proxy = try LoopbackHTTPServer(status: 200, reason: "OK", body: "{}")
        defer { proxy.stop() }
        let port = try await proxy.start()
        let client = DirectLoopbackHTTPClient(baseConfiguration: { Self.proxied(through: port) })
        do {
            _ = try await client.send(try Self.request("http://127.1.2.3:\(Self.loopbackPort)/api/v1/projects"))
            Issue.record("nothing listens on 127.1.2.3, so only a proxy could have answered")
        } catch {
            #expect(error is URLError)
        }
        #expect(proxy.requestHeads.isEmpty)
    }

    @Test("the HTTP client still uses the proxy for any other host")
    func httpKeepsProxyElsewhere() async throws {
        let proxy = try LoopbackHTTPServer(status: 200, reason: "OK", body: "{}")
        defer { proxy.stop() }
        let port = try await proxy.start()
        let client = DirectLoopbackHTTPClient(baseConfiguration: { Self.proxied(through: port) })
        var request = URLRequest(url: try #require(URL(string: "http://bb.invalid/api/connect/servers")))
        request.setValue("cred-test", forHTTPHeaderField: "x-bb-connect-machine")
        let (_, response) = try await client.send(request)
        #expect(response.statusCode == 200)
        #expect(try #require(proxy.requestHeads.first).hasPrefix("GET http://bb.invalid/api/connect/servers HTTP/1.1"))
    }

    /// The setup sends a plain session's upgrade, bearer and all, to the
    /// proxy. Not for 127.1.2.3 itself: on macOS 27, seen 2026-12-10, a
    /// `URLSessionWebSocketTask` already dials all of 127.0.0.0/8 directly
    /// whatever the proxy settings, unlike a data task. That is the system's
    /// choice, not a promise, so the transport turns proxies off for a
    /// loopback dial anyway (`productionConfigurations`), and the wire test
    /// below holds for whichever reason applies.
    @Test("the setup does route an upgrade through the proxy, bearer and all, for a plain session")
    func setupProxiesUpgrades() async throws {
        let proxy = try LoopbackHTTPServer(status: 502, reason: "Bad Gateway")
        defer { proxy.stop() }
        let session = URLSession(configuration: Self.proxied(through: try await proxy.start()))
        defer { session.invalidateAndCancel() }
        // Private and unrouted here: nothing answers it but the proxy.
        let task = session.webSocketTask(with: try Self.request("ws://10.255.255.1:\(Self.loopbackPort)/ws"))
        task.resume()
        defer { task.cancel() }
        await eventually { !proxy.requestHeads.isEmpty }
        let head = try #require(proxy.requestHeads.first)
        #expect(head.hasPrefix("GET ws://10.255.255.1:\(Self.loopbackPort)/ws HTTP/1.1"))
        #expect(head.headerValue("Authorization") == Self.bearer)
    }

    @Test("the WebSocket transport dials a loopback bb's upgrade directly, so the proxy never sees it")
    func upgradeBypassesProxy() async throws {
        let proxy = try LoopbackHTTPServer(status: 502, reason: "Bad Gateway")
        defer { proxy.stop() }
        let port = try await proxy.start()
        let url = try #require(URL(string: "ws://127.1.2.3:\(Self.loopbackPort)/ws"))
        let transport = URLSessionWebSocketTransport(
            request: TransportRequest(url: url, headers: ["Authorization": Self.bearer]),
            baseConfiguration: { Self.proxied(through: port) }
        )
        var failure: String?
        transport.onError = { if failure == nil { failure = $0 } }
        transport.connect()
        defer { transport.close(code: 1000, reason: "test") }
        await eventually { failure != nil }
        #expect(failure != nil)
        #expect(proxy.requestHeads.isEmpty)
    }

    @Test("the WebSocket transport still uses the proxy for any other host")
    func upgradeKeepsProxyElsewhere() async throws {
        let proxy = try LoopbackHTTPServer(status: 502, reason: "Bad Gateway")
        defer { proxy.stop() }
        let port = try await proxy.start()
        let url = try #require(URL(string: "ws://bb.invalid/ws"))
        let transport = URLSessionWebSocketTransport(
            request: TransportRequest(url: url, headers: ["Cookie": "session-test"]),
            baseConfiguration: { Self.proxied(through: port) }
        )
        transport.connect()
        defer { transport.close(code: 1000, reason: "test") }
        await eventually { !proxy.requestHeads.isEmpty }
        #expect(try #require(proxy.requestHeads.first).contains("bb.invalid"))
    }

    @Test("the production configurations: proxies off for a loopback dial, the system's for any other")
    func productionConfigurations() throws {
        let off: [String: Int] = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0, "ProxyAutoConfigEnable": 0, "ProxyAutoDiscoveryEnable": 0,
        ]
        // The session `connect()` creates, not the helper: a dial that
        // stopped using `dialConfiguration()` fails here. Port 1 on hosts
        // that answer nothing (or nothing here); each is closed at once.
        func dialledConfiguration(_ url: String) throws -> URLSessionConfiguration? {
            let transport = URLSessionWebSocketTransport(request: TransportRequest(url: try #require(URL(string: url))))
            transport.connect()
            defer { transport.close(code: 1000, reason: "test") }
            return transport.session?.configuration
        }
        for loopback in ["ws://127.1.2.3:1/ws", "ws://localhost:1/ws", "ws://[::1]:1/ws", "ws://[::ffff:127.0.0.1]:1/ws"] {
            let configuration = try #require(try dialledConfiguration(loopback), "\(loopback)")
            #expect(configuration.connectionProxyDictionary as? [String: Int] == off, "\(loopback)")
        }
        for elsewhere in ["wss://bb.invalid/ws", "ws://192.168.1.5:1/ws"] {
            let configuration = try #require(try dialledConfiguration(elsewhere), "\(elsewhere)")
            #expect(configuration.connectionProxyDictionary == nil, "\(elsewhere)")
        }
    }
}
