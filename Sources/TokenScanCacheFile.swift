import Darwin
import Foundation

enum TokenScanLock {
    static let filename = ".token-usage-scan.lock"

    /// The GUI and command-line exporter share this lock. Waiting suspends the task,
    /// and the kernel releases the descriptor if a scanner exits mid-refresh.
    static func acquire(in directory: URL) async -> CInt? {
        do { try KeychainStore.ensureDirectory(at: directory, mode: 0o700) } catch { return nil }
        let path = directory.appendingPathComponent(filename).path
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return nil }
        while !Task.isCancelled {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
            if errno == EINTR { continue }
            guard errno == EWOULDBLOCK else { break }
            do { try await Task.sleep(nanoseconds: 50_000_000) } catch { break }
        }
        close(fd)
        return nil
    }
}

/// The v4 scan cache is an ordinary JSON object. Index its file records without
/// constructing the nested message arrays for every log at once.
struct ScanCacheRecords<Record: Codable> {
    private enum Entry {
        case original(Range<Int>)
        case replacement(Data)
        case unsaved(Record)
    }

    private let source: Data
    private var entries: [String: Entry]
    private(set) var changed = false

    init() {
        source = Data()
        entries = [:]
    }

    init(source: Data, bounds: Range<Int>) throws {
        self.source = source
        entries = try ScanCacheJSON.members(in: source, bounds: bounds).mapValues(Entry.original)
    }

    mutating func prune(keeping paths: Set<String>) {
        for key in entries.keys where !paths.contains(key) {
            entries.removeValue(forKey: key)
            changed = true
        }
    }

    subscript(path: String) -> Record? {
        get { decode(Record.self, for: path) }
        set {
            changed = true
            entries[path] = newValue.map { value in
                if let bytes = try? JSONEncoder().encode(value) { return .replacement(bytes) }
                return .unsaved(value)
            }
        }
    }

    func decode<T: Decodable>(_ type: T.Type, for path: String) -> T? {
        guard let entry = entries[path] else { return nil }
        switch entry {
        case .original(let range): return try? JSONDecoder().decode(type, from: source[range])
        case .replacement(let bytes): return try? JSONDecoder().decode(type, from: bytes)
        case .unsaved(let value): return value as? T
        }
    }

    func forEach<T: Decodable>(_ type: T.Type, _ body: (String, T) -> Void) {
        for path in entries.keys {
            autoreleasepool {
                if let record = decode(type, for: path) { body(path, record) }
            }
        }
    }

    func write(to file: FileHandle) throws {
        let encoder = JSONEncoder()
        var first = true
        for (path, entry) in entries {
            if !first { try file.write(contentsOf: Data([44])) }
            first = false
            var key = try encoder.encode(path)
            key.append(58)
            try file.write(contentsOf: key)
            switch entry {
            case .original(let range): try file.write(contentsOf: source[range])
            case .replacement(let bytes): try file.write(contentsOf: bytes)
            case .unsaved(let value): try file.write(contentsOf: encoder.encode(value))
            }
        }
    }
}

enum ScanCacheJSON {
    enum Invalid: Error { case object, value, key }

    /// Locates members in a single object. Foundation decodes keys and all actual
    /// record values. Quoted delimiters and escaped backslashes never terminate a value.
    static func members(in data: Data, bounds: Range<Int>) throws -> [String: Range<Int>] {
        guard bounds.lowerBound >= 0, bounds.upperBound <= data.count else { throw Invalid.object }
        return try data.withUnsafeBytes { raw -> [String: Range<Int>] in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = bounds.lowerBound
            let end = bounds.upperBound
            func whitespace(_ byte: UInt8) -> Bool {
                byte == 32 || byte == 10 || byte == 13 || byte == 9
            }
            func skipSpaces() {
                while i < end && whitespace(bytes[i]) { i += 1 }
            }
            func skipString() throws {
                guard i < end && bytes[i] == 34 else { throw Invalid.key }
                i += 1
                while i < end {
                    let byte = bytes[i]
                    i += 1
                    if byte == 34 { return }
                    if byte == 92 { i += 1 }
                }
                throw Invalid.value
            }
            func skipValue() throws {
                guard i < end else { throw Invalid.value }
                switch bytes[i] {
                case 34: try skipString()
                case 123, 91:
                    var depth = 1
                    i += 1
                    while i < end {
                        switch bytes[i] {
                        case 34:
                            try skipString()
                            continue
                        case 123, 91: depth += 1
                        case 125, 93: depth -= 1
                        default: break
                        }
                        i += 1
                        if depth == 0 { return }
                    }
                    throw Invalid.value
                default:
                    let start = i
                    while i < end && bytes[i] != 44 && bytes[i] != 125 && !whitespace(bytes[i]) { i += 1 }
                    guard i > start else { throw Invalid.value }
                }
            }

            skipSpaces()
            guard i < end && bytes[i] == 123 else { throw Invalid.object }
            i += 1
            skipSpaces()
            var members: [String: Range<Int>] = [:]
            let decoder = JSONDecoder()
            while i < end && bytes[i] != 125 {
                let start = i
                try skipString()
                let key = try decoder.decode(String.self, from: data[start..<i])
                skipSpaces()
                guard i < end && bytes[i] == 58 else { throw Invalid.object }
                i += 1
                skipSpaces()
                let valueStart = i
                try skipValue()
                members[key] = valueStart..<i
                skipSpaces()
                guard i < end else { throw Invalid.object }
                if bytes[i] == 125 { break }
                guard bytes[i] == 44 else { throw Invalid.object }
                i += 1
                skipSpaces()
                guard i < end && bytes[i] != 125 else { throw Invalid.object }
            }
            guard i < end && bytes[i] == 125 else { throw Invalid.object }
            i += 1
            skipSpaces()
            guard i == end else { throw Invalid.object }
            return members
        }
    }

    /// Publish a fully written snapshot with the same 0600 and atomic-replace
    /// guarantees as the other local archives, without building a cache-sized Data.
    static func replace(_ url: URL, writing body: (FileHandle) throws -> Void) throws {
        let folder = url.deletingLastPathComponent()
        try KeychainStore.ensureDirectory(at: folder, mode: 0o700)
        let temporary = folder.appendingPathComponent(".token-cache-\(UUID().uuidString).tmp")
        let fd = open(temporary.path, O_CREAT | O_EXCL | O_CLOEXEC | O_WRONLY, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer {
            try? file.close()
            try? FileManager.default.removeItem(at: temporary)
        }
        guard fchmod(fd, 0o600) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try body(file)
        try file.synchronize()
        try file.close()
        guard rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
