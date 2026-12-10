import Foundation

/// bb's local access token, which lets a program on this Mac through bb's
/// sign-in gate.
///
/// Since 0.52.0, bb can require sign-in on its API and `/ws` (the
/// `serverRoutes` experiment plus Settings → Devices → Require sign-in, both
/// off by default). It then trusts no request for its loopback address, and
/// programs on the server machine present the token bb keeps in
/// `<data dir>/local-access-token` (mode 0600): `Authorization: Bearer
/// bbl_<the file's contents, trimmed>`, sent only to a loopback host. That is
/// bb 0.52.0's own CLI (`resolveServerAuthorization` in
/// `apps/cli/src/server-auth.ts`, `readLocalAccessTokenSync` in
/// `packages/config/src/local-access-token.ts`), and bb Icon copies it.
///
/// bb reads the file at every start and creates it with a fresh secret only
/// when it is missing (`readOrCreateSecretFile`), so the token outlives a
/// restart unless the file was removed. A bb before 0.52 writes no file, and
/// with sign-in not required bb ignores a stale or foreign token, so sending
/// whatever the file holds is always safe for the tray.
///
/// The token is a password: it gives full owner access to this Mac's bb. It
/// lives only in memory, is sent only to a loopback host, and every rendering
/// of it — `description`, `debugDescription`, `dump`, a `Mirror` — is
/// redacted, so one that ends up in a log line, an error, or a test failure
/// does not carry it along.
public struct LocalAccessToken: Equatable, Sendable {
    public static let fileName = "local-access-token"
    /// bb 0.52.0's `LOCAL_ACCESS_TOKEN_PREFIX`.
    static let prefix = "bbl_"
    static let headerName = "Authorization"

    /// The token as bb's server compares it: `bbl_` and the file's secret.
    let value: String

    /// `value` must already be a header-safe token; `parse` is the way in.
    private init(value: String) {
        self.value = value
    }

    /// The `Authorization` header's value.
    var authorization: String { "Bearer " + value }

    /// The file's bytes as bb reads them: trimmed, and nil when nothing is
    /// left, which bb treats as no token. A secret that is not visible ASCII
    /// throws rather than being sent, since it would split or corrupt the
    /// header; the error never quotes it.
    public static func parse(_ data: Data) throws(LocalAccessTokenError) -> LocalAccessToken? {
        guard let text = String(data: data, encoding: .utf8) else { throw .malformed }
        let secret = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return nil }
        let value = prefix + secret
        guard Pairing.isHeaderToken(value) else { throw .malformed }
        return LocalAccessToken(value: value)
    }

    /// Whether a watch event under bb's data directory can mean the token
    /// file changed. The prefix also passes the temp file of bb's atomic
    /// secret writes (`<name>.<hex>.tmp`).
    public static func isTokenFileEvent(_ path: String) -> Bool {
        (path as NSString).lastPathComponent.hasPrefix(fileName)
    }

    /// bb 0.52.0's `isLoopbackHostname` (`packages/config/src/loopback.ts`):
    /// `localhost`, any address in 127.0.0.0/8, or `::1`, case and IPv6
    /// brackets aside. Nothing else — not a name that resolves to loopback, not
    /// an IPv4-mapped address — since bb's CLI sends the token to nothing else.
    public static func isLoopback(_ url: URL) -> Bool {
        guard var host = url.host(percentEncoded: false)?.lowercased() else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host == "localhost" { return true }
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            // `s_addr` is in network order: its first byte is the first octet.
            return withUnsafeBytes(of: &v4) { $0.first == 127 }
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            return withUnsafeBytes(of: &v6) { Array($0) } == Array(repeating: 0, count: 15) + [1]
        }
        return false
    }

    /// `text` without the secret in it, so with neither the token nor the
    /// header value it rides in.
    func scrubbed(from text: String) -> String {
        scrubbing(String(value.dropFirst(Self.prefix.count)), from: text)
    }
}

extension LocalAccessToken: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "LocalAccessToken(\(Pairing.redacted))" }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["value": Pairing.redacted], displayStyle: .struct)
    }
}

/// Why the token file could not be used. Never quotes the file's contents.
public enum LocalAccessTokenError: MessageError, Equatable {
    /// The file exists but could not be read.
    case unreadable(String)
    /// The file was read but is not one line of visible ASCII.
    case malformed

    public var message: String {
        let detail = switch self {
        case .unreadable(let detail): detail
        case .malformed: "it is not one line of visible ASCII characters"
        }
        return "bb's local access token could not be read: \(detail). bb Icon sends none, so bb refuses it if sign-in is required"
    }
}

/// What bb's token file held when bb's runtime file was last read.
public enum LocalAccess: Equatable, Sendable {
    /// No file, or an empty one: nothing is sent. A bb before 0.52 writes none.
    case absent
    case token(LocalAccessToken)
    /// The file exists but cannot be used. The text names why; nothing is sent.
    case unusable(String)

    var token: LocalAccessToken? {
        guard case .token(let token) = self else { return nil }
        return token
    }

    /// The error row's text, when there is one to show.
    var problem: String? {
        guard case .unusable(let message) = self else { return nil }
        return message
    }

    /// Reads the file through `read` (nil when it does not exist) and names
    /// whatever makes it unusable.
    static func load(_ read: () throws -> Data?) -> LocalAccess {
        let data: Data?
        do {
            data = try read()
        } catch {
            return .unusable(LocalAccessTokenError.unreadable(errorText(error)).message)
        }
        guard let data else { return .absent }
        do {
            return try LocalAccessToken.parse(data).map(LocalAccess.token) ?? .absent
        } catch {
            return .unusable(error.message)
        }
    }
}
