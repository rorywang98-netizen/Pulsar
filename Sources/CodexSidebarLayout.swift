import Foundation
import SQLite3

/// New desktop releases store sidebar settings in (scope, key) SQLite rows.
/// Save the outgoing owner's local layout and recover the incoming owner's own
/// checkpoint. The existing switch coordinator calls this while the client is closed.
enum CodexSidebarLayout {
    typealias Object = [String: Any]
    private static let sectionKey = "sidebar-custom-sections-v3"
    private static let pinOrderKey = "app-server-pinned-thread-order-v1"
    private static let threadPrefix = "codex:thread:local:"
    private static let projectPrefix = "codex:project:"

    struct Change: Sendable {
        let scope: String
        let key: String
        let before: String?
        let after: String
    }

    private struct Owner {
        let hash: String
        let account: String
        var scope: String { "electron-owner-atoms:" + hash }
        init(user: String, account: String) {
            self.account = account
            hash = CodexProjectSync.ownerKey(userId: user, accountId: account)
        }
        init(_ identity: CodexAuthIdentity) {
            self.init(user: identity.userId, account: identity.chatgptAccountId)
        }
        func file(in home: URL) -> URL {
            home.appendingPathComponent("roryorbit-sidebar-checkpoints", isDirectory: true)
                .appendingPathComponent(hash + ".json")
        }
    }

    private struct Group: Codable {
        let id: String
        let name: String
        let items: [String]
        let localOnly: Bool
        let localHostSection: String?
    }
    private struct Checkpoint: Codable {
        let version: Int
        let owner: String
        let groups: [Group]
        let knownSections: [String]
        let localProjects: [String]
        let sectionOrder: [Position]
        let pinOrder: [String]?
    }
    private struct Position: Codable {
        let key: String
        let index: Int
    }

    static func database(in home: URL) -> URL { home.appendingPathComponent(".codex-global-state.sqlite") }

    private static func object(_ raw: String?) throws -> Object {
        guard let raw else { return [:] }
        guard let dict = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Object else {
            throw failure("侧栏设置的格式无法识别")
        }
        return dict
    }
    private static func failure(_ description: String) -> NSError {
        NSError(domain: "RoryOrbit.CodexSidebar", code: 1, userInfo: [NSLocalizedDescriptionKey: description])
    }
    private static func stringArray(_ raw: String?) throws -> [String]? {
        guard let raw else { return nil }
        return try JSONDecoder().decode([String].self, from: Data(raw.utf8))
    }
    private static func json(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
    private static func localProjects(_ db: Store) throws -> Set<String> {
        let projects = try object(db.value("global", "local-projects"))
        return Set(projects.compactMap { id, value in
            guard value is Object, !CodexProjectSync.isCloudProjectEntry(id: id, value: value) else { return nil }
            return projectPrefix + id
        })
    }
    private static func threadID(_ key: String) -> String? {
        guard key.hasPrefix(threadPrefix) else { return nil }
        let id = String(key.dropFirst(threadPrefix.count))
        return UUID(uuidString: id) != nil ? id : nil
    }

    private static func activeOwner(_ db: Store) throws -> Owner? {
        guard let active = try db.activeHash(),
              let raw = try db.value("electron-owner-atoms:" + active, "settings-workspace-owner-v1") else { return nil }
        for key in try object(raw).keys {
            guard let parts = try? JSONDecoder().decode([String].self, from: Data(key.utf8)),
                  parts.count == 3, parts[2] == "local" else { continue }
            let owner = Owner(user: parts[1], account: parts[0])
            if owner.hash == active { return owner }
        }
        return nil
    }

    /// Seed a checkpoint while the app is open. Its owner comes from the client's settings;
    /// the SQLite connection is read-only and no credentials are needed.
    @discardableResult
    static func saveCurrent(home: URL) throws -> URL {
        let db = try Store(database(in: home), readOnly: true)
        return try db.transaction(write: false) {
            guard let owner = try activeOwner(db), try capture(db, owner, home) else {
                throw failure("当前账号尚无可保存的侧栏")
            }
            return owner.file(in: home)
        }
    }

    static func prepare(home: URL, from source: CodexAuthIdentity?, to target: CodexAuthIdentity) throws -> CodexProjectSync.RollbackHandle {
        let url = database(in: home)
        let db = try Store(url, readOnly: false)
        let destination = Owner(target)
        let path = destination.file(in: home)
        let changes = try db.transaction(write: true) { () -> [Change] in
            let outgoing = try source.map(Owner.init) ?? activeOwner(db)
            if let outgoing, try db.activeHash() == outgoing.hash {
                _ = try capture(db, outgoing, home)
                if outgoing.hash == destination.hash { return [] }
            }
            guard FileManager.default.fileExists(atPath: path.path) else { return [] }
            let saved = try JSONDecoder().decode(Checkpoint.self, from: Data(contentsOf: path))
            guard saved.version == 1, saved.owner == destination.hash else { throw failure("侧栏备份与目标账号不匹配") }
            return try restore(saved, to: destination, in: db, home: home)
        }
        return .init(globalStateURL: url, backupURL: path, applied: !changes.isEmpty,
                     reason: changes.isEmpty ? "sqlite-personal-layout-current-or-new" : "sqlite-personal-layout-restored",
                     sqliteChanges: changes)
    }

    private static func capture(_ db: Store, _ owner: Owner, _ home: URL) throws -> Bool {
        let states = try object(db.value(owner.scope, sectionKey))
        guard let own = states[owner.account] as? Object, let sections = own["sections"] as? [Object] else { return false }
        let projects = try localProjects(db)
        var groups: [Group] = []
        for entry in sections {
            guard let id = entry["id"] as? String, let name = entry["name"] as? String,
                  let items = entry["itemKeys"] as? [String] else { throw failure("无法读取当前账号的分区条目") }
            let local = items.filter { projects.contains($0) || threadID($0) != nil }
            guard !local.isEmpty || items.isEmpty else { continue }
            groups.append(.init(id: id, name: name, items: local, localOnly: items.count == local.count,
                                localHostSection: (entry["hostSectionIds"] as? [String: String])?["local"]))
        }
        let localSections = Set(groups.filter(\.localOnly).map { "custom:" + $0.id })
        let order = (own["sectionOrder"] as? [String] ?? []).enumerated().compactMap { index, key in
            localSections.contains(key) ? Position(key: key, index: index) : nil
        }
        let saved = Checkpoint(version: 1, owner: owner.hash, groups: groups,
                               knownSections: sections.compactMap { $0["id"] as? String }, localProjects: projects.sorted(),
                               sectionOrder: order,
                               pinOrder: try stringArray(db.value(owner.scope, pinOrderKey))?.filter { UUID(uuidString: $0) != nil })
        let file = owner.file(in: home)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(saved)
        if FileManager.default.fileExists(atPath: file.path), try Data(contentsOf: file) == data { return true }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try KeychainStore.writeAtomicFile(data: data, to: file, mode: 0o600)
        return true
    }

    /// Substitute only managed slots. Everything newly added or belonging to Work/another
    /// host retains its section and relative order. Add any missing saved items at the end.
    private static func arrange(_ current: [String], managed: Set<String>, desired: [String]) -> [String] {
        var next = desired.makeIterator()
        var result: [String] = []
        for key in current {
            if managed.contains(key) {
                if let replacement = next.next() { result.append(replacement) }
            } else { result.append(key) }
        }
        while let extra = next.next() { result.append(extra) }
        return result
    }

    private static func restore(_ saved: Checkpoint, to owner: Owner, in db: Store, home: URL) throws -> [Change] {
        let original = try db.value(owner.scope, sectionKey)
        var states = try object(original)
        let own = states[owner.account] as? Object ?? [:]
        guard own["sections"] == nil || own["sections"] is [Object] else { throw failure("目标分区的格式无法识别") }
        var sections = own["sections"] as? [Object] ?? []
        let projects = try localProjects(db)
        // Only recover existing, unarchived threads from this owner's own checkpoint, and
        // never write thread history, pin membership, project assignments or host sections.
        let catalogURL = home.appendingPathComponent("state_5.sqlite")
        guard FileManager.default.fileExists(atPath: catalogURL.path) else { return [] }
        let catalog = try Store(catalogURL, readOnly: true)
        let liveThreads = Set(try catalog.strings("SELECT id FROM threads WHERE archived=0"))
        let hostSections = Set(try catalog.strings("SELECT id FROM thread_sections"))
        let deleted = Set(own["appServerDeletedSectionIds"] as? [String] ?? [])
        var desired: [String: [String]] = [:]
        let knownSections = Set(saved.knownSections)
        let laterPlacements = Set(sections.filter { !knownSections.contains($0["id"] as? String ?? "") }
            .flatMap { $0["itemKeys"] as? [String] ?? [] })
        let assignedAtSave = Set(saved.groups.flatMap(\.items))
        var managed = Set(saved.localProjects).subtracting(assignedAtSave).intersection(projects).subtracting(laterPlacements)
        var sortable = Set<String>()
        for group in saved.groups {
            if deleted.contains(group.id) || group.localHostSection.map(deleted.contains) == true { continue }
            let wanted = group.items.filter {
                !laterPlacements.contains($0) && (projects.contains($0) || threadID($0).map(liveThreads.contains) == true)
            }
            if let index = sections.firstIndex(where: { $0["id"] as? String == group.id }) {
                guard let items = sections[index]["itemKeys"] as? [String] else { throw failure("无法读取目标账号的分区条目") }
                if group.localOnly && items.allSatisfy({ projects.contains($0) || threadID($0) != nil }) {
                    sections[index]["name"] = group.name
                    sortable.insert("custom:" + group.id)
                }
            } else {
                guard !wanted.isEmpty, group.localHostSection.map(hostSections.contains) != false else { continue }
                var new: Object = ["id": group.id, "name": group.name, "itemKeys": [String]()]
                if let host = group.localHostSection { new["hostSectionIds"] = ["local": host] }
                sections.append(new)
                if group.localOnly { sortable.insert("custom:" + group.id) }
            }
            desired[group.id] = wanted
            managed.formUnion(wanted)
        }
        for i in sections.indices {
            guard let id = sections[i]["id"] as? String, let items = sections[i]["itemKeys"] as? [String] else { continue }
            sections[i]["itemKeys"] = arrange(items, managed: managed, desired: desired[id] ?? [])
        }
        var updated = own
        updated["sections"] = sections
        if updated["collapsedSectionIds"] == nil { updated["collapsedSectionIds"] = [String]() }
        let order = own["sectionOrder"] as? [String] ?? []
        let positions = saved.sectionOrder.filter { sortable.contains($0.key) }
        var restoredOrder = arrange(order, managed: sortable, desired: positions.map(\.key).filter(order.contains))
        for p in positions where !restoredOrder.contains(p.key) {
            restoredOrder.insert(p.key, at: min(max(0, p.index), restoredOrder.count))
        }
        updated["sectionOrder"] = restoredOrder
        var changes: [Change] = []
        if !(own as NSDictionary).isEqual(to: updated) {
            states[owner.account] = updated
            changes.append(.init(scope: owner.scope, key: sectionKey, before: original, after: try json(states)))
        }
        if let savedPins = saved.pinOrder {
            let raw = try db.value(owner.scope, pinOrderKey)
            let current = try stringArray(raw) ?? []
            let actualPins = Set(try catalog.strings("SELECT id FROM threads WHERE archived=0 AND is_pinned=1"))
            let preferred = savedPins.filter(actualPins.contains)
            let extra = current.filter { actualPins.contains($0) && !preferred.contains($0) }
            let next = arrange(current, managed: Set(current.filter { UUID(uuidString: $0) != nil }), desired: preferred + extra)
            if next != current { changes.append(.init(scope: owner.scope, key: pinOrderKey, before: raw, after: try json(next))) }
        }
        for change in changes {
            try db.set(change.scope, change.key, change.after)
            guard try db.value(change.scope, change.key) == change.after else { throw failure("分区恢复后的回读校验失败") }
        }
        return changes
    }

    static func rollback(database: URL, changes: [Change]) throws {
        let db = try Store(database, readOnly: false)
        try db.transaction(write: true) {
            for c in changes {
                guard try db.value(c.scope, c.key) == c.after else { throw failure("侧栏已有新改动，已保留现场") }
                try db.set(c.scope, c.key, c.before)
            }
        }
    }

    private final class Store {
        let handle: OpaquePointer
        init(_ url: URL, readOnly: Bool) throws {
            var ptr: OpaquePointer?
            let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE
            guard sqlite3_open_v2(url.path, &ptr, flags, nil) == SQLITE_OK, let ptr else {
                if let ptr { sqlite3_close(ptr) }
                throw failure("无法打开本机设置库 \(url.lastPathComponent)")
            }
            handle = ptr
            sqlite3_busy_timeout(ptr, 3000)
        }
        deinit { sqlite3_close(handle) }
        func strings(_ sql: String, _ args: [String] = []) throws -> [String] {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error() }
            defer { sqlite3_finalize(stmt) }
            for (i, arg) in args.enumerated() {
                guard sqlite3_bind_text(stmt, Int32(i + 1), arg, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { throw error() }
            }
            var result: [String] = []
            var rc = sqlite3_step(stmt)
            while rc == SQLITE_ROW {
                if let text = sqlite3_column_text(stmt, 0) { result.append(String(cString: text)) }
                rc = sqlite3_step(stmt)
            }
            guard rc == SQLITE_DONE else { throw error() }
            return result
        }
        private func error() -> NSError { failure("SQLite 错误 \(sqlite3_extended_errcode(handle))") }
        func value(_ scope: String, _ key: String) throws -> String? {
            try strings("SELECT value FROM settings WHERE scope=? AND key=?", [scope, key]).first
        }
        func activeHash() throws -> String? {
            guard let raw = try value("global", "electron-renderer-content-owner") else { return nil }
            return try JSONDecoder().decode(String?.self, from: Data(raw.utf8))
        }
        func set(_ scope: String, _ key: String, _ value: String?) throws {
            if let value {
                _ = try strings("INSERT INTO settings(scope,key,value) VALUES(?,?,?) ON CONFLICT(scope,key) DO UPDATE SET value=excluded.value", [scope,key,value])
            } else { _ = try strings("DELETE FROM settings WHERE scope=? AND key=?", [scope,key]) }
        }
        func transaction<T>(write: Bool, _ body: () throws -> T) throws -> T {
            _ = try strings(write ? "BEGIN IMMEDIATE" : "BEGIN")
            do {
                let result = try body()
                _ = try strings("COMMIT")
                return result
            } catch {
                _ = try? strings("ROLLBACK")
                throw error
            }
        }
    }
}
