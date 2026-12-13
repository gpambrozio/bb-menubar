import BBConnectKit
import Foundation
import Testing
@testable import BBIconCore

/// The rows the remote design's tables word, word for word: the kit names no
/// app, and these name bb Icon. Every other failure is the kit's own message.
struct ConnectWordingTests {
    @Test("a pairing answer that cannot be read is the design's pairing-table row")
    func unreadableAnswer() {
        #expect(ConnectWording.text(for: ConnectPairingError.unreadableAnswer)
            == "getbb.app answered in a way bb Icon cannot read. It may have paired anyway: "
            + "if a new device is listed at getbb.app/dashboard, remove it there.")
    }

    @Test("every other pairing failure is the kit's message", arguments: [
        ConnectPairingError.emptyInput, .missingCode, .unreadableInput, .foreignApex("https://evil.example"),
        .machineLimit, .alreadyUsed, .expired, .unreachable("HTTP 502"), .refused,
    ])
    func otherPairingFailures(error: ConnectPairingError) {
        #expect(ConnectWording.text(for: error) == error.message)
    }

    @Test("a refused desktop session is the revoked row, and any other failure a live-updates one")
    func sessionFailures() {
        #expect(ConnectWording.text(for: ConnectSessionError.revoked(handle: "mini"))
            == "bb Connect no longer accepts bb Icon's pairing with mini. Pair again, or forget it.")
        #expect(ConnectWording.text(for: ConnectSessionError.failed("HTTP 503"))
            == "bb live updates: could not start a session with getbb.app: HTTP 503")
    }

    @Test("each probe finding is the design's error row")
    func findings() {
        #expect(ConnectWording.message(for: .revoked, handle: "mini")
            == "bb Connect no longer accepts bb Icon's pairing with mini. Pair again, or forget it.")
        #expect(ConnectWording.message(for: .offline, handle: "mini")
            == "mini is offline — the Mac running it may be asleep or bb may be closed there.")
        #expect(ConnectWording.message(for: .unreachable("HTTP 502"), handle: "mini")
            == "getbb.app could not be reached: HTTP 502")
        #expect(ConnectWording.message(for: .unreadable("missing servers"), handle: "mini")
            == "getbb.app sent something bb Icon cannot read at /api/connect/servers: missing servers")
        #expect(ConnectWording.message(for: .live, handle: "mini") == nil)
    }

    @Test("anything else is errorText's")
    func otherErrors() {
        #expect(ConnectWording.text(for: SinglePairingStoreError.unreadable) == SinglePairingStoreError.unreadable.message)
        #expect(ConnectWording.text(for: URLError(.timedOut)) == errorText(URLError(.timedOut)))
    }

    // MARK: - Desktop sessions for a dial

    private static func pairing() throws -> Pairing {
        try Pairing(
            serverURL: try #require(URL(string: "https://mini.getbb.app")),
            handle: "mini", machineId: "m-test", credential: "cred-test"
        )
    }

    private static func dialFailure(status: Int) async throws -> String? {
        let http = FakeHTTPClient(["/api/connect/desktop-session": (status, Data())])
        do {
            _ = try await ConnectWording.dialHeaders(pairing: try pairing(), http: http)
            return nil
        } catch {
            return errorText(error)
        }
    }

    @Test("a dial's desktop session that fails is reported in bb Icon's words")
    func dialHeadersWordsFailures() async throws {
        #expect(try await Self.dialFailure(status: 401)
            == "bb Connect no longer accepts bb Icon's pairing with mini. Pair again, or forget it.")
        #expect(try await Self.dialFailure(status: 503)
            == "bb live updates: could not start a session with getbb.app: HTTP 503")
    }

    @Test("a dial's desktop session that is minted is the kit's cookie header")
    func dialHeadersPassesTheCookie() async throws {
        let body = #"{"cookie":{"name":"__Secure-bb-connect.desktop_session","value":"session-test","domain":".getbb.app"}}"#
        let http = FakeHTTPClient(["/api/connect/desktop-session": (200, Data(body.utf8))])
        let headers = try await ConnectWording.dialHeaders(pairing: try Self.pairing(), http: http)
        #expect(headers == ["Cookie": "__Secure-bb-connect.desktop_session=session-test"])
    }
}
