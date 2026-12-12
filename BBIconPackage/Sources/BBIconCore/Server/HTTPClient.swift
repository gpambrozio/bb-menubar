import BBConnectKit
import Foundation

/// The production HTTP client: BBConnectKit's `URLSessionHTTPClient` —
/// ephemeral, never answered from a cache, no cookies stored or sent, a 10 s
/// request and 30 s resource timeout, and no redirect ever followed (a
/// followed redirect would carry a remote bb's `x-bb-connect-machine`
/// credential, or the local access token, to whatever host `Location`
/// names) — twice: one with the system's proxy settings, for the relay and
/// getbb.app, and one with every proxy turned off, for a loopback URL (see
/// `LoopbackDial`).
public struct DirectLoopbackHTTPClient: HTTPClient {
    private let client: URLSessionHTTPClient
    /// `client`, with every proxy turned off, for loopback URLs.
    private let loopbackClient: URLSessionHTTPClient

    public init() {
        self.init(baseConfiguration: URLSessionHTTPClient.defaultConfiguration)
    }

    /// `baseConfiguration` is called once per client, so turning proxies off
    /// for the loopback one changes neither the other nor the caller's.
    /// Tests pass `defaultConfiguration()` with a stub `URLProtocol` or a
    /// proxy added.
    init(baseConfiguration: () -> URLSessionConfiguration) {
        client = URLSessionHTTPClient(configuration: baseConfiguration())
        let direct = baseConfiguration()
        LoopbackDial.turnOffProxies(direct)
        loopbackClient = URLSessionHTTPClient(configuration: direct)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let loopback = request.url.map(LoopbackDial.isRequired) == true
        return try await (loopback ? loopbackClient : client).send(request)
    }
}

/// A loopback URL is always dialled directly, never through a proxy.
///
/// bb's local access token rides on every HTTP request and `/ws` upgrade to a
/// loopback bb (`ServerTarget.headers`), in plain HTTP. A system proxy, or a
/// PAC file, that does not exempt the address would be handed it: macOS
/// exempts 127.0.0.1 and ::1 by itself, but not the rest of 127.0.0.0/8 that
/// bb's rule accepts. So both transports turn every proxy off for exactly the
/// URLs the token may be sent to — the same `LocalAccessToken.isLoopback` —
/// and leave every other URL (a remote bb through the relay, getbb.app) to
/// the system's settings.
enum LoopbackDial {
    static func isRequired(for url: URL) -> Bool {
        LocalAccessToken.isLoopback(url)
    }

    /// Replaces the system's proxy settings, PAC and discovery included,
    /// with none at all. A `connectionProxyDictionary` that is set is used
    /// instead of the system's, never merged with it.
    static func turnOffProxies(_ configuration: URLSessionConfiguration) {
        configuration.connectionProxyDictionary = [
            kCFNetworkProxiesHTTPEnable as String: 0,
            kCFNetworkProxiesHTTPSEnable as String: 0,
            kCFNetworkProxiesSOCKSEnable as String: 0,
            kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
            kCFNetworkProxiesProxyAutoDiscoveryEnable as String: 0,
        ]
    }
}
