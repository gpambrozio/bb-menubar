import Foundation
import Testing
@testable import BBIconCore

/// The token as bb 0.52.0 writes and reads it, and the loopback rule its CLI
/// sends it under. Every value here is a fake.
struct LocalAccessTokenTests {
    static func parse(_ text: String) throws -> LocalAccessToken? {
        try LocalAccessToken.parse(Data(text.utf8))
    }

    @Test("the file's contents, trimmed, become bbl_<secret>, sent as a bearer token")
    func parsesAsBBDoes() throws {
        // bb writes the secret with a trailing newline.
        let token = try #require(try Self.parse("secret-test\n"))
        #expect(token.value == "bbl_secret-test")
        #expect(token.authorization == "Bearer bbl_secret-test")
        #expect(LocalAccessToken.headerName == "Authorization")
        #expect(try Self.parse("  secret-test \r\n") == token)
    }

    @Test("an empty file is no token, as bb reads it", arguments: ["", "\n", "  \t\n"])
    func emptyIsNoToken(text: String) throws {
        #expect(try Self.parse(text) == nil)
    }

    @Test("a secret that would split or corrupt the header is refused", arguments: ["two words", "line\nbreak", "café"])
    func refusesUnsafe(text: String) {
        #expect(throws: LocalAccessTokenError.malformed) { try Self.parse(text) }
    }

    @Test("bytes that are not UTF-8 are refused")
    func refusesNonUTF8() {
        #expect(throws: LocalAccessTokenError.malformed) { try LocalAccessToken.parse(Data([0xFF, 0xFE, 0x41])) }
    }

    @Test("every rendering redacts the token")
    func redacted() throws {
        let token = try #require(try Self.parse("secret-test"))
        let info = RuntimeInfo(pid: 1, serverURL: try #require(URL(string: "http://127.0.0.1:1")), version: nil, localAccess: .token(token))
        var dumped = ""
        dump(info, to: &dumped)
        for rendering in [
            String(describing: token), String(reflecting: token), String(describing: info), String(reflecting: info),
            String(describing: RuntimeResolution.running(info)), dumped,
            "\(Mirror(reflecting: token).children.map { "\($0.value)" })",
        ] {
            #expect(!rendering.contains("secret-test"), "\(rendering)")
        }
        #expect(String(describing: token) == "LocalAccessToken(\(Pairing.redacted))")
    }

    @Test("scrubbing removes the secret wherever it appears")
    func scrubs() throws {
        let token = try #require(try Self.parse("secret-test"))
        #expect(token.scrubbed(from: "a Bearer bbl_secret-test b secret-test") == "a Bearer bbl_\(Pairing.redacted) b \(Pairing.redacted)")
    }

    @Test(
        "loopback is bb's isLoopbackHostname: localhost, 127.0.0.0/8, ::1",
        arguments: [
            ("http://localhost:38886", true), ("http://LOCALHOST:38886", true), ("http://127.0.0.1:38886", true),
            ("http://127.255.0.9", true), ("http://[::1]:38886", true), ("http://[0:0:0:0:0:0:0:1]:1", true),
            ("http://128.0.0.1", false), ("http://10.0.0.1:38886", false), ("http://192.168.1.5", false),
            ("http://[::2]", false), ("http://[::ffff:127.0.0.1]", false), ("http://localhost.example", false),
            ("http://bb.example", false), ("https://mini.getbb.app", false), ("http://0.0.0.0:38886", false),
        ]
    )
    func loopback(url: String, expected: Bool) throws {
        #expect(LocalAccessToken.isLoopback(try #require(URL(string: url))) == expected)
    }

    @Test("the watch passes the token file and its temp, nothing else")
    func tokenFileEvent() {
        #expect(LocalAccessToken.fileName == "local-access-token")
        #expect(LocalAccessToken.isTokenFileEvent("/Users/x/.bb/local-access-token"))
        #expect(LocalAccessToken.isTokenFileEvent("/Users/x/.bb/local-access-token.0a1b2c.tmp"))
        #expect(!LocalAccessToken.isTokenFileEvent("/Users/x/.bb/access-signing-key"))
        #expect(RuntimeFile.isWatchedFileEvent("/Users/x/.bb/local-access-token"))
        #expect(RuntimeFile.isWatchedFileEvent("/Users/x/.bb/bb-app-runtime.json"))
        #expect(!RuntimeFile.isWatchedFileEvent("/Users/x/.bb/bb.db-wal"))
    }

    @Test("loading names what is wrong without quoting the file")
    func load() throws {
        #expect(LocalAccess.load { nil } == .absent)
        #expect(LocalAccess.load { Data("\n".utf8) } == .absent)
        #expect(LocalAccess.load { Data("secret-test".utf8) } == .token(try #require(try Self.parse("secret-test"))))
        let unsafe = LocalAccess.load { Data("secret test".utf8) }
        #expect(unsafe == .unusable(LocalAccessTokenError.malformed.message))
        #expect(unsafe.problem?.contains("secret") == false)
        let denied = LocalAccess.load { throw CocoaError(.fileReadNoPermission) }
        #expect(denied.problem == LocalAccessTokenError.unreadable(errorText(CocoaError(.fileReadNoPermission))).message)
        #expect(denied.token == nil)
        #expect(LocalAccessTokenError.malformed.message
            == "bb's local access token could not be read: it is not one line of visible ASCII characters. bb Icon sends none, so bb refuses it if sign-in is required")
    }

    @Test("a missing file reads as nil; one that cannot be read throws")
    func contentsIfPresent() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "bbicon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try RuntimeFile.contentsIfPresent(atPath: dir.appending(path: "missing").path) == nil)
        let present = dir.appending(path: "present")
        try Data("x".utf8).write(to: present)
        #expect(try RuntimeFile.contentsIfPresent(atPath: present.path) == Data("x".utf8))
        #expect(throws: (any Error).self) { try RuntimeFile.contentsIfPresent(atPath: dir.path) }
    }
}
