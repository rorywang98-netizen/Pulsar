import Darwin
import Foundation

/// One local sidebar for the desktop's local catalog. All scopes are projections
/// of the last edited local view. Work/cloud and remote-host entries stay in place.
enum CodexSharedWorkspace {
    typealias Object = CodexSidebarLayout.Object
    typealias Store = CodexSidebarLayout.Store
    typealias Owner = CodexSidebarLayout.Owner
    private static let scopePrefix = "electron-owner-atoms:"
    private static let groups = "sidebar-custom-sections-v3"
    private static let projectOrder = "unified-sidebar-project-order-v1"
    private static let pinnedOrder = "unified-sidebar-pinned-order-v1"
    private static let nativePinOrder = "app-server-pinned-thread-order-v1"
    private static let folds = "sidebar-collapsed-sections-v1"
    private static let preferences = "flat-project-sidebar-preferences-v1"
    private static let projectList = "sidebar-project-list-expanded-v1"
    private static let expandPrefix = "sidebar-project-expanded-v1-codex:"
    // The desktop app server reserves this section ID for pins. Modern clients
    // move the thread into it without setting the older is_pinned flag.
    private static let nativePinnedSection = "01984de2-8f74-7c91-a3b2-5c5e937cf318"
    private static let foldKeys = ["pinned", "threads", "chats"]
    private static let sortKeys = ["initialized", "mode", "chatSortMode", "projectSortMode", "pinnedSortMode"]

    static func directory(_ home: URL) -> URL {
        home.appendingPathComponent("roryorbit-sidebar-checkpoints", isDirectory: true)
    }
    static func marker(_ home: URL) -> URL { directory(home).appendingPathComponent("shared-workspace.enabled") }
    static func isEnabled(_ home: URL) -> Bool { FileManager.default.fileExists(atPath: marker(home).path) }
    static func configuredHome() -> URL {
        if let path = ProcessInfo.processInfo.environment["CODEX_HOME"], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }

    private struct Catalog {
        let projects: Set<String>
        let sections: Set<String>
        let members: [String: [String]]
        let pins: [String]

        init(settings: Store, host: Store, home: URL) throws {
            let registry = try CodexSidebarLayout.object(settings.value("global", "local-projects"))
            let maps = try CodexSidebarLayout.object(
                settings.value("global", "app-server-project-id-by-legacy-project-id-by-host"))
            projects = CodexSidebarFollow.localProjectKeys(
                registry, hostMaps: maps, localHost: CodexProjectSync.localHostKey(codexHomeURL: home),
                includePairedLocalFolders: true)
            sections = Set(try host.strings("SELECT id FROM thread_sections"))
            let columns = Set(try host.rows("PRAGMA table_info(threads)").compactMap { $0[1] })
            var sql =
                "SELECT id,thread_section_id,is_pinned FROM threads WHERE archived=0 AND (is_pinned=1 OR thread_section_id IS NOT NULL)"
            if columns.contains("attached_thread_parent_id") { sql += " AND attached_thread_parent_id IS NULL" }
            if columns.contains("thread_source") {
                sql += " AND (thread_source IS NULL OR thread_source IN ('user','agent_created_thread'))"
            }
            sql +=
                columns.contains("section_position")
                ? " ORDER BY section_position IS NULL,section_position,id" : " ORDER BY id"
            var members: [String: [String]] = [:]
            var pins: [String] = []
            for row in try host.rows(sql) {
                guard let id = row[0], UUID(uuidString: id) != nil else { continue }
                if row[2] == "1" || row[1] == nativePinnedSection { pins.append(id) }
                if let section = row[1], section != nativePinnedSection {
                    members[section, default: []].append("codex:thread:local:" + id)
                }
            }
            self.members = members
            self.pins = pins
        }
    }

    private static func array(_ db: Store, _ scope: String, _ key: String) throws -> [String] {
        guard let raw = try db.value(scope, key) else { return [] }
        return try JSONDecoder().decode([String].self, from: Data(raw.utf8))
    }
    private static func expansions(_ db: Store, _ scope: String, _ catalog: Catalog) throws -> [String: Bool] {
        var result: [String: Bool] = [:]
        for row in try db.rows("SELECT key,value FROM settings WHERE scope=? AND key GLOB ?", [scope, expandPrefix + "*"]) {
            guard let key = row[0], let value = row[1],
                catalog.projects.contains("codex:project:" + key.dropFirst(expandPrefix.count)),
                let expanded = Bool(value)
            else { continue }
            result[key] = expanded
        }
        return result
    }
    private static func fingerprint(_ view: Object) throws -> String {
        Formatters.sha256Hex(try CodexSidebarLayout.json(view))
    }

    private static func capture(_ owner: Owner, in db: Store, catalog: Catalog) throws -> Object? {
        let states = try CodexSidebarLayout.object(db.value(owner.scope, groups))
        guard let raw = states[owner.account] as? Object, let sections = raw["sections"] as? [Object] else { return nil }
        let knownHosts = Set(sections.compactMap { ($0["hostSectionIds"] as? [String: String])?["local"] })
        guard Set(catalog.members.keys).isSubset(of: knownHosts) else { return nil }  // renderer is still loading
        let view = try CodexSidebarFollow.project(
            raw, into: [:], projects: catalog.projects, liveHostSections: catalog.sections,
            sectionThreads: catalog.members)
        guard view["sections"] != nil else { return nil }
        let pinned = Set(catalog.pins.map { "codex:thread:local:" + $0 })
        let storedPins = try array(db, owner.scope, pinnedOrder)
        let visiblePins = storedPins.filter {
            catalog.projects.contains($0) || pinned.contains($0)
        }
        let knownPinIDs = Set(catalog.pins)
        let storedNativePins = try array(db, owner.scope, nativePinOrder)
        let unifiedIDs = visiblePins.filter(pinned.contains).map { String($0.dropFirst("codex:thread:local:".count)) }
        let nativePins = CodexSidebarFollow.unique(storedNativePins.filter(knownPinIDs.contains) + unifiedIDs + catalog.pins)
        let combinedPins = CodexSidebarLayout.arrange(
            visiblePins, managed: pinned, desired: nativePins.map { "codex:thread:local:" + $0 })
        let order = try array(db, owner.scope, projectOrder).filter(catalog.projects.contains)
        var snapshot: Object = [
            "view": view, projectOrder: CodexSidebarFollow.unique(order),
            pinnedOrder: CodexSidebarFollow.unique(combinedPins),
            nativePinOrder: nativePins,
            "expanded": try expansions(db, owner.scope, catalog),
        ]
        snapshot[folds] = try CodexSidebarLayout.object(db.value(owner.scope, folds)).filter {
            foldKeys.contains($0.key) && $0.value is Bool
        }
        snapshot[preferences] = try CodexSidebarLayout.object(db.value(owner.scope, preferences)).filter {
            sortKeys.contains($0.key) && ($0.value is String || $0.value is Bool)
        }
        if let bit = try db.value(owner.scope, projectList).flatMap(Bool.init) { snapshot[projectList] = bit }
        // The common host catalog can change while a different profile is active.
        // Distinguish an actual edit in this renderer from that inherited catalog update.
        var author = snapshot
        let explicit: [String: [String]] = sections.reduce(into: [:]) { result, section in
            if let host = (section["hostSectionIds"] as? [String: String])?["local"] {
                result[host, default: []] += (section["itemKeys"] as? [String] ?? []).filter(
                    CodexSidebarFollow.isLocalThread)
            }
        }
        author["view"] = try CodexSidebarFollow.project(
            raw, into: [:], projects: catalog.projects,
            liveHostSections: catalog.sections, sectionThreads: explicit)
        author[pinnedOrder] = storedPins.filter { catalog.projects.contains($0) || CodexSidebarFollow.isLocalThread($0) }
        author[nativePinOrder] = storedNativePins.filter { UUID(uuidString: $0) != nil }
        snapshot["writerMark"] = try fingerprint(author)
        return snapshot
    }

    @discardableResult
    private static func apply(_ snapshot: Object, to owner: Owner, in db: Store, catalog: Catalog) throws -> Int {
        var changed = 0
        func store(_ key: String, _ value: Any?) throws {
            let current = try db.value(owner.scope, key)
            let next = try value.map { try CodexSidebarLayout.json($0) }
            if current == next { return }
            if let current, let next {
                let parsed = try JSONSerialization.jsonObject(with: Data(current.utf8), options: [.fragmentsAllowed])
                if try CodexSidebarLayout.json(parsed) == next { return }
            }
            try db.set(owner.scope, key, next)
            changed += 1
        }
        guard let source = snapshot["view"] as? Object else { throw CocoaError(.coderInvalidValue) }
        var states = try CodexSidebarLayout.object(db.value(owner.scope, groups))
        let old = states[owner.account]
        guard old == nil || old is Object else { throw CocoaError(.coderInvalidValue) }
        let projected = try CodexSidebarFollow.project(
            source, into: old as? Object ?? [:], projects: catalog.projects,
            liveHostSections: catalog.sections, sectionThreads: catalog.members)
        guard projected["sections"] != nil else { return 0 }
        states[owner.account] = projected
        try store(groups, states)
        let actualPins = Set(catalog.pins)
        let pinKeys = Set(catalog.pins.map { "codex:thread:local:" + $0 })
        for key in [projectOrder, pinnedOrder, nativePinOrder] {
            let current = try array(db, owner.scope, key)
            // A project or pin may have disappeared after this snapshot was saved.
            let desired = (snapshot[key] as? [String] ?? []).filter { item in
                if key == nativePinOrder { return actualPins.contains(item) }
                return catalog.projects.contains(item) || (key == pinnedOrder && pinKeys.contains(item))
            }
            let managed = Set(
                current.filter {
                    if key == nativePinOrder { return UUID(uuidString: $0) != nil }
                    return catalog.projects.contains($0) || (key == pinnedOrder && CodexSidebarFollow.isLocalThread($0))
                })
            try store(key, CodexSidebarLayout.arrange(current, managed: managed, desired: desired))
        }
        for (key, keys) in [(folds, foldKeys), (preferences, sortKeys)] {
            var current = try CodexSidebarLayout.object(db.value(owner.scope, key))
            let desired = snapshot[key] as? Object ?? [:]
            for field in keys { current[field] = desired[field] }
            try store(key, current)
        }
        try store(projectList, snapshot[projectList])
        let oldExpanded = try expansions(db, owner.scope, catalog)
        let desiredExpanded = (snapshot["expanded"] as? [String: Bool] ?? [:]).filter { key, _ in
            key.hasPrefix(expandPrefix) && catalog.projects.contains("codex:project:" + key.dropFirst(expandPrefix.count))
        }
        for key in Set(oldExpanded.keys).union(desiredExpanded.keys) where oldExpanded[key] != desiredExpanded[key] {
            try store(key, desiredExpanded[key])
        }
        return changed
    }

    struct Result {
        var owners = 0
        var changedRows = 0
    }

    static func enable(home: URL) throws -> Result {
        let dir = directory(home)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = dir.appendingPathComponent("shared-workspace.sqlite").path
        let fd = open(path, O_CREAT | O_EXCL | O_RDWR, 0o600)
        if fd >= 0 { close(fd) } else if errno != EEXIST { throw POSIXError(.EACCES) }
        let result = try synchronize(home: home, initialize: !isEnabled(home))
        guard result.owners > 0 else {
            throw NSError(domain: "RoryOrbit.Workspace", code: 1, userInfo: [NSLocalizedDescriptionKey: "请先打开本机 Codex 工作区"])
        }
        if !isEnabled(home) {
            try KeychainStore.writeAtomicFile(data: Data("1\n".utf8), to: marker(home), mode: 0o600)
        }
        return result
    }

    /// The Pulsar ledger and the Codex presentation rows commit in the same SQLite
    /// transaction. Native chat history, project membership and actual pins are read-only.
    static func synchronize(home: URL, incoming: Owner? = nil, initialize: Bool = false) throws -> Result {
        let db = try Store(CodexSidebarLayout.database(in: home), readOnly: false)
        let host = try Store(home.appendingPathComponent("state_5.sqlite"), readOnly: true)
        let ledger = directory(home).appendingPathComponent("shared-workspace.sqlite")
        _ = try db.strings("ATTACH DATABASE ? AS pulsar", [ledger.path])
        return try host.transaction(write: false) {
            try db.transaction(write: true) {
                _ = try db.strings(
                    "CREATE TABLE IF NOT EXISTS pulsar.workspace (id INTEGER PRIMARY KEY CHECK(id=1), state TEXT NOT NULL)")
                let previous = try db.strings("SELECT state FROM pulsar.workspace WHERE id=1").first
                var state = try CodexSidebarLayout.object(initialize ? nil : previous)
                let active = try CodexSidebarLayout.resolveOwner(db.activeHash(), in: db)
                let catalog = try Catalog(settings: db, host: host, home: home)
                let storedHashes = state["fingerprints"] as? [String: String] ?? [:]
                var writers = state["writers"] as? [String: String] ?? [:]
                var owners: [String: Owner] = [:]
                for scope in try db.strings(
                    "SELECT scope FROM settings WHERE key='settings-workspace-owner-v1' AND scope GLOB 'electron-owner-atoms:*'"
                ) {
                    if let o = try CodexSidebarLayout.resolveOwner(String(scope.dropFirst(scopePrefix.count)), in: db) {
                        owners[o.hash] = o
                    }
                }
                if let incoming { owners[incoming.hash] = incoming }
                var sourceHash: String?
                var selected = state["layout"] as? Object
                let last = state["active"] as? String
                // Flush the departing owner even when the account changed between
                // notifications or while Pulsar was closed. Never seed from an empty new login.
                if let last, last != active?.hash, let departed = owners[last],
                    let final = try capture(departed, in: db, catalog: catalog), try fingerprint(final) != storedHashes[last]
                {
                    selected = final
                    sourceHash = last
                }
                let activeView = try active.flatMap { try capture($0, in: db, catalog: catalog) }
                let activeLoading = active.map { storedHashes[$0.hash] != nil && activeView == nil } ?? false
                if activeLoading && incoming == nil { return Result() }
                if let active, let view = activeView {
                    let hasBaseline = storedHashes[active.hash] != nil
                    let edited = try fingerprint(view) != storedHashes[active.hash]
                    let authoredAfterLogin =
                        writers[active.hash] != nil && writers[active.hash] != view["writerMark"] as? String
                    if selected == nil || (hasBaseline && edited && (sourceHash == nil || authoredAfterLogin)) {
                        selected = view
                        sourceHash = active.hash
                    }
                }
                guard let layout = selected else { return Result() }
                // Do not publish a partial view during sign-out or host catalog migration.
                let headings = (layout["view"] as? Object)?["sections"] as? [Object] ?? []
                let required = Set(headings.compactMap { ($0["hostSectionIds"] as? [String: String])?["local"] })
                guard required.isSubset(of: catalog.sections) else { return Result() }
                var hashes = storedHashes
                var result = Result(owners: owners.count)
                for (hash, owner) in owners {
                    // The active renderer is the author of normal edits. Its in-memory
                    // object can contain cloud/remote metadata not used in a portable view.
                    if hash == active?.hash && activeLoading { continue }
                    var current = try hash == active?.hash ? activeView : capture(owner, in: db, catalog: catalog)
                    if hash != sourceHash {
                        let matches = try current.map(fingerprint) == storedHashes[hash]
                        if sourceHash != nil || !matches || storedHashes[hash] == nil {
                            result.changedRows += try apply(layout, to: owner, in: db, catalog: catalog)
                            current = try capture(owner, in: db, catalog: catalog)
                        }
                    }
                    if let current {
                        hashes[hash] = try fingerprint(current)
                        writers[hash] = current["writerMark"] as? String
                    }
                }
                state["layout"] = layout
                state["active"] = active?.hash ?? last
                state["fingerprints"] = hashes
                state["writers"] = writers
                let encoded = try CodexSidebarLayout.json(state)
                if encoded != previous {
                    _ = try db.strings(
                        "INSERT INTO pulsar.workspace(id,state) VALUES(1,?) ON CONFLICT(id) DO UPDATE SET state=excluded.state",
                        [encoded])
                }
                return result
            }
        }
    }
}
