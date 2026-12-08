import Darwin
import Foundation

func verifyTokenScanCacheRecovery(_ expect: (Bool, String) -> Void) async throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    let reports = root.appendingPathComponent("support", isDirectory: true)
    let sessions = root.appendingPathComponent(".codex/sessions/星{\"quoted\"}", isDirectory: true)
    try KeychainStore.ensureDirectory(at: reports, mode: 0o700)
    try KeychainStore.ensureDirectory(at: sessions, mode: 0o700)
    let log = sessions.appendingPathComponent("rollout-check.jsonl")
    let cacheURL = reports.appendingPathComponent("token-scan-cache.json")
    let now = Formatters.parseRFC3339("2026-11-21T11:00:00Z")!
    func engine() -> TokenUsageEngine {
        TokenUsageEngine(homeDirectoryURL: root, appSupportURL: reports, legacyTokenMonitorDirURL: root.appendingPathComponent("none"))
    }
    func usage(_ input: Int, _ output: Int) -> String {
        #"{"type":"event_msg","timestamp":"2026-11-21T01:01:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(input),"output_tokens":\#(output)}}}}"#
    }
    func tokens() async -> Int64 {
        let snap = await engine().scanAndExportArchive(now: now)
        return snap.summary(for: .allTime).totals.totalTokens
    }
    func replaceKeepingStamp(_ file: URL, with content: Data) throws {
        var before = stat(), after = stat()
        guard stat(file.path, &before) == 0 else { throw CocoaError(.fileReadUnknown) }
        try content.write(to: file, options: .atomic)
        let times = [before.st_atimespec, before.st_mtimespec]
        guard utimensat(AT_FDCWD, file.path, times, 0) == 0, stat(file.path, &after) == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
        expect(before.st_ino != after.st_ino && before.st_size == after.st_size &&
               before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec &&
               before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec, "Rotation fixture preserves the exact timestamp and length")
    }
    // The multibyte character straddles a 512 KiB read boundary. The second
    // event ends mid-object and is completed by a later write without a newline.
    let opening = #"{"type":"session_meta","payload":{"cwd":"/fixture/"#
    let padding = String(repeating: "x", count: 512 * 1024 - opening.utf8.count - 1)
    let metadata = opening + padding + "星\"}}\r\n"
    let first = usage(100, 20)
    let second = usage(180, 40)
    let partial = Data((metadata + first + "\n" + String(second.dropLast(2))).utf8)
    try partial.write(to: log)
    _ = await tokens()
    let seeded = try JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as? [String: Any]
    guard let originalFiles = seeded?["files"] as? [String: [String: Any]], originalFiles.count == 1,
          let key = originalFiles.keys.first, let stamp = originalFiles[key]?["mtime"] else { throw CocoaError(.fileReadCorruptFile) }
    let bad: [String: Any] = ["mtime": stamp, "size": partial.count, "byteOffset": partial.count, "buckets": "broken"]
    let v4: [String: Any] = ["version": 4, "files": [key: bad], "sqliteCaches": [:]]
    try JSONSerialization.data(withJSONObject: v4).write(to: cacheURL)

    expect(await tokens() == 120, "Invalid matching-stamp v4 body is rebuilt from its source")
    let rebuilt = try JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as? [String: Any]
    let entries = rebuilt?["files"] as? [String: [String: Any]]
    let file = entries?[key]
    expect(file?["byteOffset"] as? Int == (metadata + first + "\n").utf8.count, "Incomplete record leaves the offset at its first byte")
    expect(file?["resumeFingerprint"] is String, "Incremental scans remember their source")
    let writer = try FileHandle(forWritingTo: log)
    try writer.seekToEnd()
    try writer.write(contentsOf: Data(second.suffix(2).utf8))
    try writer.close()
    expect(await tokens() == 220, "Restart consumes a completed final record without a newline")
    let stable = try Data(contentsOf: cacheURL)
    expect(await tokens() == 220, "Restart does not replay already counted messages")
    expect(try Data(contentsOf: cacheURL) == stable, "Unchanged input keeps the existing v4 cache")

    let complete = metadata + first + "\n" + second
    let replacement = complete.replacingOccurrences(of: #""input_tokens":180"#, with: #""input_tokens":360"#)
    expect(replacement.utf8.count == complete.utf8.count, "Replacement fixture has the same size")
    try replaceKeepingStamp(log, with: Data(replacement.utf8))
    expect(await tokens() == 400, "A same-size, same-timestamp replacement is counted from its own beginning")

    let regrown = try FileHandle(forWritingTo: log)
    try regrown.truncate(atOffset: 0)
    let other = metadata + usage(200, 42) + "\n" + String(repeating: " ", count: 1024) + "\n"
    try regrown.write(contentsOf: Data(other.utf8))
    try regrown.close()
    expect(await tokens() == 242, "Truncating and regrowing an inode clears stale accumulated values")

    let beforeFailure = try Data(contentsOf: cacheURL)
    do {
        try ScanCacheJSON.replace(cacheURL) { handle in
            try handle.write(contentsOf: Data("interrupted".utf8))
            throw CocoaError(.fileWriteUnknown)
        }
        expect(false, "An interrupted write must fail")
    } catch {}
    expect(try Data(contentsOf: cacheURL) == beforeFailure, "Interrupted publish preserves the previous complete cache")
    expect(try fm.contentsOfDirectory(atPath: reports.path).allSatisfy { !$0.hasPrefix(".token-cache-") }, "Temporary cache is removed after interruption")

    // An independently launched writer holds the same descriptor lock as the CLI.
    // The waiting scan must observe input added after it started, even if the holder dies.
    let marker = reports.appendingPathComponent("lock-held")
    let holder = Process()
    holder.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    holder.arguments = ["-c", """
    import fcntl, pathlib, sys, time
    with open(sys.argv[1], 'rb+') as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        pathlib.Path(sys.argv[2]).touch()
        time.sleep(15)
    """, reports.appendingPathComponent(TokenScanLock.filename).path, marker.path]
    try holder.run()
    defer { if holder.isRunning { holder.terminate() } }
    let deadline = ProcessInfo.processInfo.systemUptime + 5
    while !fm.fileExists(atPath: marker.path), holder.isRunning, ProcessInfo.processInfo.systemUptime < deadline {
        try await Task.sleep(nanoseconds: 20_000_000)
    }
    guard fm.fileExists(atPath: marker.path) else { throw CocoaError(.fileReadUnknown) }
    let waiting = Task { await tokens() }
    try await Task.sleep(nanoseconds: 150_000_000)
    try Data((metadata + usage(380, 42) + "\n").utf8).write(to: log, options: .atomic)
    holder.terminate()
    expect(await waiting.value == 422, "Waiting scan acquires the process lock before reading sources")
    expect(await tokens() == 422, "A terminated writer leaves no stale lock or duplicate result")

    let claudeDir = root.appendingPathComponent(".claude/projects/fixture", isDirectory: true)
    try KeychainStore.ensureDirectory(at: claudeDir, mode: 0o700)
    let transcript = claudeDir.appendingPathComponent("session.jsonl")
    let record = #"{"type":"assistant","timestamp":"2026-11-21T01:01:00Z","message":{"id":"msg_fixture","model":"claude-sonnet-4","usage":{"input_tokens":100,"output_tokens":20}}}"#
    try Data(record.utf8).write(to: transcript)
    expect(await tokens() == 542, "A complete Claude record without a terminating newline is counted")
    try replaceKeepingStamp(transcript, with: Data(record.replacingOccurrences(of: "100", with: "200").utf8))
    expect(await tokens() == 642, "A same-size Claude log rotation updates the globally deduplicated messages")

    // Another source can cause a cache rewrite after a legacy row was inspected.
    // Its unverified row must keep the original cutoff across that publication.
    guard var legacy = try JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as? [String: Any],
          var legacyFiles = legacy["files"] as? [String: [String: Any]],
          var legacyCodex = legacyFiles[key] else { throw CocoaError(.fileReadCorruptFile) }
    legacyCodex.removeValue(forKey: "resumeFingerprint")
    legacyCodex["buckets"] = []
    legacyFiles[key] = legacyCodex
    legacy["files"] = legacyFiles
    let cutoff = Date().timeIntervalSince1970 - 60
    legacy["legacyValidationTime"] = cutoff
    try JSONSerialization.data(withJSONObject: legacy).write(to: cacheURL, options: .atomic)
    expect(await tokens() == 642, "A newer container does not hide a legacy source replaced since its original checkpoint")
    let rewritten = try JSONSerialization.jsonObject(with: Data(contentsOf: cacheURL)) as? [String: Any]
    expect(rewritten?["legacyValidationTime"] as? Double == cutoff, "Rewrites preserve the legacy validation cutoff")
}
