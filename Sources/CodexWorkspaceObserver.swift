import Darwin
import Foundation

/// Keep inactive desktop profiles ready for a normal launch or an in-app account
/// change. Pulsar's own switch also flushes synchronously before reopening Codex.
final class CodexWorkspaceObserver {
    private struct Stamp: Equatable {
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanos: Int

        init?(_ url: URL) {
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            inode = info.st_ino
            size = info.st_size
            seconds = info.st_mtimespec.tv_sec
            nanos = info.st_mtimespec.tv_nsec
        }
    }

    private let home: URL
    private let files: [URL]
    private let timer: DispatchSourceTimer
    private var observed: [Stamp?]?
    private var reportedFailure = false

    init(home: URL = CodexSharedWorkspace.configuredHome()) {
        self.home = home
        let settings = CodexSidebarLayout.database(in: home).path
        let catalog = home.appendingPathComponent("state_5.sqlite").path
        self.files = [settings, settings + "-wal", catalog, catalog + "-wal"].map { URL(fileURLWithPath: $0) }
        timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "com.rory.roryorbit.workspace", qos: .utility))
        timer.setEventHandler { [weak self] in self?.refresh() }
        timer.schedule(deadline: .now(), repeating: .seconds(2), leeway: .milliseconds(250))
        timer.resume()
    }

    private func refresh() {
        guard CodexSharedWorkspace.isEnabled(home) else {
            observed = nil
            return
        }
        let stamps = files.map(Stamp.init)
        guard stamps != observed else { return }
        do {
            let result = try CodexSharedWorkspace.synchronize(home: home)
            // Retry a partially loaded catalog on the next tick even if its stamps look the same.
            if result.owners > 0 { observed = stamps }
            reportedFailure = false
        } catch {
            if !reportedFailure {
                NSLog("Pulsar: local sidebar sync deferred (%ld)", (error as NSError).code)
                reportedFailure = true
            }
        }
    }

    deinit { timer.cancel() }
}
