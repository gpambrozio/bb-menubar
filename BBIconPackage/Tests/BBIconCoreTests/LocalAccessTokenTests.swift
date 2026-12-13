import BBConnectKit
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
        "loopback is bb's isLoopbackHostname: localhost, 127.0.0.0/8 (IPv4-mapped too), ::1",
        arguments: [
            ("http://localhost:38886", true), ("http://LOCALHOST:38886", true), ("http://127.0.0.1:38886", true),
            ("http://127.255.0.9", true), ("http://[::1]:38886", true), ("http://[0:0:0:0:0:0:0:1]:1", true),
            // Node's BlockList checks a mapped address against its IPv4 subnet.
            ("http://[::ffff:127.0.0.1]", true), ("http://[::ffff:7f00:1]:1", true),
            ("http://[::ffff:127.255.255.255]", true), ("http://[0:0:0:0:0:ffff:7f00:1]", true),
            ("http://[::ffff:128.0.0.1]", false), ("http://[::ffff:10.0.0.1]", false),
            ("http://[::127.0.0.1]", false), ("http://[::7f00:1]", false), ("http://[::ffff:0:7f00:1]", false),
            ("http://[64:ff9b::7f00:1]", false), ("http://[::]", false),
            ("http://128.0.0.1", false), ("http://10.0.0.1:38886", false), ("http://192.168.1.5", false),
            ("http://[::2]", false), ("http://localhost.example", false), ("http://localhost.:1", false),
            ("http://bb.example", false), ("https://mini.getbb.app", false), ("http://0.0.0.0:38886", false),
            // Spellings `RuntimeFile` rewrites first (see `runtimeURLsAsTheCLIReadsThem`)
            // are not trusted as given; `0127.0.0.1` is octal, 87.0.0.1.
            ("http://127.1", false), ("http://2130706433", false), ("http://127.000.000.001", false),
            ("http://0127.0.0.1", false),
        ]
    )
    func loopback(url: String, expected: Bool) throws {
        #expect(LocalAccessToken.isLoopback(try #require(URL(string: url))) == expected)
    }

    /// Each spelling as `new URL("http://" + host + ":38886").hostname` reads
    /// it, and whether bb 0.52.0's CLI then sends the token
    /// (`isLoopbackHostname`), recorded by running both under Node 26 on
    /// 2026-12-10. nil: `new URL` refuses it, so the CLI sends nothing.
    static let cliReadings: [(host: String, hostname: String?, loopback: Bool)] = [
        ("127.0.0.1", "127.0.0.1", true), ("127.1.2.3", "127.1.2.3", true), ("LOCALHOST", "localhost", true),
        ("localhost.", "localhost.", false), ("[::1]", "[::1]", true), ("[0:0:0:0:0:0:0:1]", "[::1]", true),
        ("[::ffff:127.0.0.1]", "[::ffff:7f00:1]", true), ("[::ffff:128.0.0.1]", "[::ffff:8000:1]", false),
        ("[::127.0.0.1]", "[::7f00:1]", false),
        ("[::ffff:0127.0.0.1]", nil, false), ("[::ffff:127.0.0.01]", nil, false), ("[::ffff:127.000.0.1]", nil, false), ("127.1", "127.0.0.1", true), ("127.0.1", "127.0.0.1", true),
        ("0x7f.1", "127.0.0.1", true), ("0x7F000001", "127.0.0.1", true), ("2130706433", "127.0.0.1", true),
        ("0177.0.0.1", "127.0.0.1", true), ("017700000001", "127.0.0.1", true), ("127.0.0.1.", "127.0.0.1", true),
        ("127.000.000.001", "127.0.0.1", true), ("127.0.0.0x1", "127.0.0.1", true), ("0127.0.0.1", "87.0.0.1", false),
        ("0x80.0.0.1", "128.0.0.1", false), ("4294967295", "255.255.255.255", false), ("128.0.0.1", "128.0.0.1", false),
        ("0.0.0.0", "0.0.0.0", false), ("10.0.0.1", "10.0.0.1", false), ("bb.example", "bb.example", false),
        ("localhost.example", "localhost.example", false), ("127.0.0.1.nip.io", "127.0.0.1.nip.io", false),
        ("127.0.0.1x", "127.0.0.1x", false), ("1.2.3.4.5", nil, false), ("127.0.0.256", nil, false),
        ("4294967296", nil, false),
    ]

    @Test("a runtime file's URL gets the token exactly where bb's CLI sends it, and is dialled as the CLI reads it")
    func runtimeURLsAsTheCLIReadsThem() throws {
        for reading in Self.cliReadings {
            let json = Data(#"{"pid": 1, "serverUrl": "http://\#(reading.host):38886/"}"#.utf8)
            let url = try RuntimeFile.parse(json).serverURL
            #expect(LocalAccessToken.isLoopback(url) == reading.loopback, "\(reading.host)")
            #expect(url.port == 38886 && url.path == "/", "\(reading.host)")
            guard let hostname = reading.hostname, !hostname.hasPrefix("[") else { continue }
            // An IPv4 host is dialled as the CLI's `new URL` writes it.
            #expect(url.host(percentEncoded: false)?.lowercased() == hostname, "\(reading.host)")
        }
    }

    @Test("the WHATWG IPv4 parser: what it reads as an address, and what it does not")
    func canonicalIPv4() {
        #expect(RuntimeFile.canonicalIPv4("127.1") == "127.0.0.1")
        #expect(RuntimeFile.canonicalIPv4("0x") == "0.0.0.0")
        #expect(RuntimeFile.canonicalIPv4("1.0x") == "1.0.0.0")
        #expect(RuntimeFile.canonicalIPv4("255.255.255.255") == "255.255.255.255")
        #expect(RuntimeFile.canonicalIPv4("1.2.65535") == "1.2.255.255")
        #expect(RuntimeFile.canonicalIPv4("1.2.65536") == nil)
        #expect(RuntimeFile.canonicalIPv4("256.0.0.1") == nil)
        #expect(RuntimeFile.canonicalIPv4("+127.0.0.1") == nil)
        #expect(RuntimeFile.canonicalIPv4("127.0.0.-1") == nil)
        #expect(RuntimeFile.canonicalIPv4("09.0.0.1") == nil)
        #expect(RuntimeFile.canonicalIPv4("127.0.0.1.") == "127.0.0.1")
        #expect(RuntimeFile.canonicalIPv4(".") == nil)
        #expect(RuntimeFile.canonicalIPv4("") == nil)
        #expect(RuntimeFile.canonicalIPv4("localhost") == nil)
        #expect(RuntimeFile.canonicalIPv4("99999999999999999999999") == nil)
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

    @Test("a missing file reads as nil; only a regular file up to the limit is read, through a symlink too")
    func contentsIfPresent() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "bbicon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func read(_ name: String, limit: Int = 4) throws(DataFileError) -> Data? {
            try RuntimeFile.contentsIfPresent(atPath: dir.appending(path: name).path, limit: limit)
        }
        #expect(try read("missing") == nil)
        try Data("1234".utf8).write(to: dir.appending(path: "present"))
        #expect(try read("present") == Data("1234".utf8))
        #expect(throws: DataFileError.tooLarge(limit: 3)) { try read("present", limit: 3) }
        // bb's own reader follows a symlink, and so does this one.
        try FileManager.default.createSymbolicLink(at: dir.appending(path: "link"), withDestinationURL: dir.appending(path: "present"))
        #expect(try read("link") == Data("1234".utf8))
        try FileManager.default.createDirectory(at: dir.appending(path: "folder"), withIntermediateDirectories: false)
        #expect(throws: DataFileError.notRegularFile) { try read("folder") }
        try FileManager.default.createDirectory(at: dir.appending(path: "locked"), withIntermediateDirectories: false)
        try Data("x".utf8).write(to: dir.appending(path: "locked/file"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.appending(path: "locked").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.appending(path: "locked").path) }
        #expect(throws: DataFileError.unreadable("Permission denied")) { try read("locked/file") }
    }

    @Test("a FIFO is refused at once rather than waited on", .timeLimit(.minutes(1)))
    func fifoIsRefused() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "bbicon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fifo = dir.appending(path: LocalAccessToken.fileName).path
        try #require(mkfifo(fifo, 0o600) == 0)
        #expect(throws: DataFileError.notRegularFile) {
            try RuntimeFile.contentsIfPresent(atPath: fifo, limit: LocalAccessToken.sizeLimit)
        }
    }

    @Test("an oversized token file is named without quoting it")
    func oversizedTokenIsNamed() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "bbicon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appending(path: LocalAccessToken.fileName).path
        try Data(String(repeating: "secret-test", count: 1000).utf8).write(to: URL(fileURLWithPath: path))
        let access = LocalAccess.load { try RuntimeFile.contentsIfPresent(atPath: path, limit: LocalAccessToken.sizeLimit) }
        #expect(access.problem == "bb's local access token could not be read: it is larger than 4096 bytes. bb Icon sends none, so bb refuses it if sign-in is required")
        #expect(access.token == nil)
    }
}
