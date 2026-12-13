import BBConnectKit
import Foundation

/// What bb.app says about itself in its runtime file — the process that wrote
/// it and the server it serves — and the local access token beside it, read
/// with it (see `LocalAccessToken`).
public struct RuntimeInfo: Equatable, Sendable {
    public let pid: Int32
    public let serverURL: URL
    public let version: String?
    /// `.absent` as parsed: `RuntimeSession` fills it in from the token
    /// file, which it reads alongside.
    public let localAccess: LocalAccess

    public init(pid: Int32, serverURL: URL, version: String?, localAccess: LocalAccess = .absent) {
        self.pid = pid
        self.serverURL = serverURL
        self.version = version
        self.localAccess = localAccess
    }

    /// The same, with `localAccess` replaced.
    func with(_ localAccess: LocalAccess) -> RuntimeInfo {
        RuntimeInfo(pid: pid, serverURL: serverURL, version: version, localAccess: localAccess)
    }
}

/// Why one of bb's files was not read. Never quotes the file's contents.
public enum DataFileError: MessageError, Equatable {
    /// Not a regular file: a directory, a FIFO, a device.
    case notRegularFile
    /// Larger than any file bb writes there.
    case tooLarge(limit: Int)
    /// The system's reason, for example a lack of permission.
    case unreadable(String)

    public var message: String {
        switch self {
        case .notRegularFile: "it is not a regular file"
        case .tooLarge(let limit): "it is larger than \(limit) bytes"
        case .unreadable(let reason): reason
        }
    }
}

public enum RuntimeFileError: MessageError {
    /// The file was read but does not say where bb is. The detail names the field.
    case malformed(String)
    /// The file exists but could not be read, for example for lack of permission.
    case unreadable(String)

    public var message: String {
        switch self {
        case .malformed(let detail), .unreadable(let detail):
            "bb's runtime file could not be read: \(detail)"
        }
    }
}

/// `~/.bb/bb-app-runtime.json`, which bb.app writes while it runs:
///
///     { "entryPath": "…/bb-app-bridge.mjs", "pid": 16746,
///       "serverUrl": "http://127.0.0.1:38886", "startedAt": "…",
///       "surface": "desktop", "version": "0.52.0" }
///
/// Only `pid` and `serverUrl` are required. Every other field is ignored, so
/// a bb that adds one does not break discovery.
public enum RuntimeFile {
    public static let fileName = "bb-app-runtime.json"

    public static func directory(home: String) -> String {
        home + "/.bb"
    }

    /// Whether a watch event under `directory(home:)` can mean the runtime
    /// file changed. The prefix, rather than the exact name, also passes the
    /// temp file of an atomic write, whose rename is the event that matters.
    public static func isRuntimeFileEvent(_ path: String) -> Bool {
        (path as NSString).lastPathComponent.hasPrefix("bb-app-runtime")
    }

    /// Whether a watch event under `directory(home:)` is for one of the two
    /// files read there: the runtime file or bb's local access token.
    public static func isWatchedFileEvent(_ path: String) -> Bool {
        isRuntimeFileEvent(path) || LocalAccessToken.isTokenFileEvent(path)
    }

    /// The most `contentsIfPresent` reads of the runtime file. bb's is a few
    /// hundred bytes.
    public static let sizeLimit = 1 << 20

    /// The bytes of the file at `path`, or nil when it does not exist. Only a
    /// regular file of at most `limit` bytes is read: anything else throws a
    /// `DataFileError` naming why, without quoting what the file holds, so a
    /// FIFO cannot leave the read waiting forever and a huge file is never
    /// loaded whole. Any other failure, permissions among them, throws too.
    /// Blocking: call it off the main thread.
    public static func contentsIfPresent(atPath path: String, limit: Int) throws(DataFileError) -> Data? {
        // Non-blocking, so opening a FIFO returns at once rather than waiting
        // for a writer; `fstat` then refuses it.
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        if descriptor < 0 {
            let code = errno
            if code == ENOENT { return nil }
            throw .unreadable(String(cString: strerror(code)))
        }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw .unreadable(String(cString: strerror(errno))) }
        guard status.st_mode & S_IFMT == S_IFREG else { throw .notRegularFile }
        guard status.st_size <= Int64(limit) else { throw .tooLarge(limit: limit) }
        // The size was checked before reading, but the file can grow while it
        // is read: stop one byte past the limit, whatever `fstat` said.
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count <= limit {
            let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if count < 0 {
                let code = errno
                if code == EINTR { continue }
                throw .unreadable(String(cString: strerror(code)))
            }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard data.count <= limit else { throw .tooLarge(limit: limit) }
        return data
    }

    private static let pidRange = "from 1 to \(Int32.max)"

    /// Throws `RuntimeFileError.malformed` naming the first field it cannot use.
    public static func parse(_ data: Data) throws -> RuntimeInfo {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw RuntimeFileError.malformed("it is not a JSON object")
        }
        return RuntimeInfo(
            pid: try pid(object["pid"]),
            serverURL: try serverURL(object["serverUrl"]),
            version: object["version"] as? String
        )
    }

    /// A pid is a `pid_t`, so anything outside `1...Int32.max` is refused
    /// rather than truncated: truncating would make `kill(pid, 0)` probe some
    /// other process, and 0 or a negative value probes a whole process group.
    private static func pid(_ value: Any?) throws -> Int32 {
        guard let value else { throw RuntimeFileError.malformed("pid is missing") }
        // JSONSerialization hands back `true` and `false` as NSNumber, and
        // `NSNumber as? Int32` accepts them as 1 and 0. A pid of `true` is
        // not a pid.
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              // Exact conversion: fails for 1.5 and for anything past Int32.
              let pid = number as? Int32,
              pid >= 1
        else {
            throw RuntimeFileError.malformed("pid is not a whole number \(pidRange)")
        }
        return pid
    }

    /// The runtime file's URL with an IPv4 host rewritten as bb's CLI reads
    /// it. bb's CLI takes a server URL through `new URL`, whose WHATWG host
    /// parser rewrites every IPv4 spelling it accepts — `127.1`, `0x7f.0.0.1`,
    /// `2130706433`, `0177.0.0.1` (octal), a trailing dot — as four decimal
    /// parts, and both tests and dials that. Foundation keeps the spelling,
    /// and the system's resolver need not read it the same way, nor as an
    /// address at all. So the URL is rewritten first, and then what
    /// `LocalAccessToken.isLoopback` tests is what is dialled.
    static func canonicalizingIPv4Host(_ url: URL) -> URL {
        guard let host = url.host(percentEncoded: false), !host.contains(":"),
              let canonical = canonicalIPv4(host.lowercased()), canonical != host,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        components.host = canonical
        return components.url ?? url
    }

    /// The WHATWG URL Standard's IPv4 parser: `host` as four decimal parts,
    /// or nil when the standard does not read it as IPv4 — a name, or a
    /// host that ends in a number but is no valid address (`127.0.0.256`,
    /// `1.2.3.4.5`), which `new URL` refuses and bb's CLI sends nothing to.
    static func canonicalIPv4(_ host: String) -> String? {
        var parts = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count > 1, parts.last == "" { parts.removeLast() }
        // "Ends in a number": only then is the host IPv4 rather than a name.
        guard let last = parts.last,
              (!last.isEmpty && last.allSatisfy({ $0.isASCII && $0.isNumber })) || ipv4Number(last) != nil,
              parts.count <= 4
        else { return nil }
        var numbers: [UInt64] = []
        for part in parts {
            guard let number = ipv4Number(part) else { return nil }
            numbers.append(number)
        }
        // Each part but the last is one byte; the last fills the bytes left.
        guard numbers.dropLast().allSatisfy({ $0 <= 255 }),
              let lastNumber = numbers.last,
              lastNumber < UInt64(1) << (8 * (5 - numbers.count))
        else { return nil }
        var address = lastNumber
        for (index, number) in numbers.dropLast().enumerated() {
            address += number << (8 * (3 - index))
        }
        return [24, 16, 8, 0].map { String((address >> UInt64($0)) & 0xff) }.joined(separator: ".")
    }

    /// One part of a WHATWG IPv4 address: `0x` hex, a leading `0` octal,
    /// otherwise decimal, and `0x` alone is 0. Nil for anything else, or a
    /// value past `UInt64`, which is no address either.
    private static func ipv4Number(_ part: String) -> UInt64? {
        guard !part.isEmpty else { return nil }
        var digits = Substring(part)
        var radix = 10
        if part.count >= 2, part.hasPrefix("0x") || part.hasPrefix("0X") {
            digits = digits.dropFirst(2)
            radix = 16
        } else if part.count >= 2, part.hasPrefix("0") {
            digits = digits.dropFirst()
            radix = 8
        }
        if digits.isEmpty { return 0 }
        // `UInt64(_:radix:)` would also take a sign.
        guard digits.allSatisfy({ $0.isASCII && ($0.hexDigitValue ?? radix) < radix }) else { return nil }
        return UInt64(digits, radix: radix)
    }

    private static func serverURL(_ value: Any?) throws -> URL {
        guard let value else { throw RuntimeFileError.malformed("serverUrl is missing") }
        guard let text = value as? String,
              let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host(percentEncoded: false),
              !host.isEmpty
        else {
            throw RuntimeFileError.malformed("serverUrl is not an http or https URL with a host")
        }
        return canonicalizingIPv4Host(url)
    }
}
