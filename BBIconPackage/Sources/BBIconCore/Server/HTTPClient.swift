import Foundation

/// One HTTP round trip, injected so `BBAPI` is tested against a table of
/// answers instead of a running bb.
public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// The production client. Ephemeral, so nothing about bb is written to disk,
/// and never answered from a cache: every fetch is a re-read after bb said
/// something changed. bb is on loopback, so a request that takes 10 s is a
/// hung server, not a slow network.
///
/// The request timeout only bounds the wait between bytes, so a server that
/// trickles its answer could hold one request open indefinitely. The
/// resource timeout bounds each request as a whole at 30 s.
///
/// Cookies are neither stored nor sent: every request carries exactly the
/// headers its caller set.
///
/// Redirects are never followed. bb's API does not redirect, and a followed
/// redirect carries the request's headers — a remote bb's
/// `x-bb-connect-machine` credential among them — to whatever host the
/// `Location` names. A 3xx is handed back as the answer instead, and each
/// caller classifies it like any other refusal.
///
/// A loopback URL never goes through a proxy (see `LoopbackDial`); every
/// other one — the relay, getbb.app — uses the system's proxy settings.
public struct URLSessionHTTPClient: HTTPClient {
    private let session: URLSession
    /// `session`, with every proxy turned off, for loopback URLs.
    private let loopbackSession: URLSession

    public init() {
        self.init(configuration: Self.defaultConfiguration())
    }

    /// Tests pass `defaultConfiguration()` with a stub `URLProtocol` added.
    init(configuration: URLSessionConfiguration) {
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
        // A session's `configuration` is a copy, so this changes neither
        // `session` nor the caller's.
        let direct = session.configuration
        LoopbackDial.turnOffProxies(direct)
        loopbackSession = URLSession(configuration: direct, delegate: RedirectRefusal(), delegateQueue: nil)
    }

    static func defaultConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        // No cookie store. The relay's desktop session is minted over this
        // client and belongs on one `/ws` upgrade only; a `Set-Cookie` that
        // came with it must not be kept and replayed on every later request.
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        return configuration
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let session = request.url.map(LoopbackDial.isRequired) == true ? loopbackSession : session
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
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

/// Declines every redirect, so `URLSession` returns the 3xx itself. Stateless,
/// so `Sendable` as checked, not `@unchecked`.
final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
