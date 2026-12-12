import BBConnectKit
import Foundation

/// bb Icon's words for what BBConnectKit reports. The kit names no app
/// ("this device", "this app"), but the remote design's tables name the
/// rows word for word, "bb Icon" in them, and say a failed desktop session
/// is a `bb live updates:` failure like any other dial. Everything else is
/// the kit's own message, through `errorText`.
public enum ConnectWording {
    /// The sentence for a failure from the kit — a pairing, a desktop
    /// session, the Keychain — or anything else.
    public static func text(for error: any Error) -> String {
        switch error {
        case ConnectPairingError.unreadableAnswer:
            "getbb.app answered in a way bb Icon cannot read. It may have paired anyway: "
                + "if a new device is listed at getbb.app/dashboard, remove it there."
        case ConnectSessionError.revoked(let handle):
            revoked(handle: handle)
        case ConnectSessionError.failed(let detail):
            "bb live updates: could not start a session with getbb.app: \(detail)"
        default:
            errorText(error)
        }
    }

    /// The `.fetch` row for a relay probe's finding, or nil for `.live`,
    /// which leaves the session's own error to show.
    public static func message(for finding: ConnectHealthFinding, handle: String) -> String? {
        switch finding {
        case .revoked:
            revoked(handle: handle)
        case .unreadable(let detail):
            "getbb.app sent something bb Icon cannot read at /api/connect/servers: \(detail)"
        case .offline, .unreachable, .live:
            finding.message(handle: handle)
        }
    }

    /// What a revoked pairing says, from the probe or a refused desktop
    /// session alike.
    public static func revoked(handle: String) -> String {
        "bb Connect no longer accepts bb Icon's pairing with \(handle). Pair again, or forget it."
    }

    /// A desktop session for a `/ws` dial, its failure worded as above, so
    /// `RealtimeSession` reports it as it reports any dial that failed
    /// before it opened.
    static func dialHeaders(pairing: Pairing, http: any HTTPClient) async throws -> [String: String] {
        do {
            return try await ConnectSession.dialHeaders(pairing: pairing, http: http)
        } catch {
            throw Worded(message: text(for: error))
        }
    }

    struct Worded: MessageError, Equatable {
        let message: String
    }
}
