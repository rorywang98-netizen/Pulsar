import Foundation

/// Projects are registered on this computer. Chats, pins, cloud pairings and
/// remote-host entries remain private to each destination layout.
enum CodexSidebarFollow {
    typealias Object = [String: Any]
    private static let builtins = ["pinned", "orbit", "agents", "threads", "chats"]

    static func unique(_ keys: [String]) -> [String] {
        var seen = Set<String>()
        return keys.filter { seen.insert($0).inserted }
    }

    static func localProjectKeys(_ registry: Object, hostMaps: Object, localHost: String,
                                 includePairedLocalFolders: Bool = false) -> Set<String> {
        var local: [String: String] = [:]
        var elsewhere = Set<String>()
        for (host, value) in hostMaps {
            guard let map = value as? [String: String] else { continue }
            // The desktop can persist a symlink spelling of the same local directory.
            var thisComputer = host == "local" || host == localHost
            if !thisComputer, host.hasPrefix("local:/") {
                let url = URL(fileURLWithPath: String(host.dropFirst("local:".count)), isDirectory: true)
                thisComputer = CodexProjectSync.localHostKey(codexHomeURL: url) == localHost
            }
            if thisComputer { local.merge(map) { first, _ in first } }
            else { elsewhere.formUnion(map.keys) }
        }
        var keys = Set<String>()
        for (id, value) in registry {
            guard let record = value as? Object,
                  (record["hostId"] as? String ?? "local") == "local",
                  record["projectKind"] as? String != "remote", !elsewhere.contains(id) || local[id] != nil else { continue }
            if CodexProjectSync.isCloudProjectEntry(id: id, value: record) {
                // Only carry the registered folder key. Its cloud pairing belongs to the login.
                guard includePairedLocalFolders, local[id] != nil, !CodexProjectSync.isCloudProjectId(id),
                      (record["rootPaths"] as? [String])?.contains(where: { $0.hasPrefix("/") }) == true,
                      (record["kind"] as? String) != "cloud", record["isCloud"] as? Bool != true else { continue }
            }
            keys.insert("codex:project:" + id)
            if let nativeID = local[id] { keys.insert("codex:project:" + nativeID) }
        }
        return keys
    }

    private struct Section {
        let id: String
        var name: String
        var items: [String]
        var hosts: [String: String]
        var fields: Object

        init(_ row: Object) throws {
            guard let id = row["id"] as? String, !id.isEmpty, let name = row["name"] as? String,
                  let items = row["itemKeys"] as? [String] else { throw CocoaError(.coderInvalidValue) }
            self.id = id
            self.name = name
            self.items = items
            self.hosts = row["hostSectionIds"] as? [String: String] ?? [:]
            self.fields = row
        }

        var key: String { "custom:" + id }
        var row: Object {
            var result = fields
            result["name"] = name
            result["itemKeys"] = items
            if !hosts.isEmpty { result["hostSectionIds"] = hosts }
            return result
        }
    }

    private static func sections(_ layout: Object) throws -> [Section] {
        guard let value = layout["sections"] else { return [] }
        guard let rows = value as? [Object] else { throw CocoaError(.coderInvalidValue) }
        var result: [Section] = []
        for raw in rows {
            let section = try Section(raw)
            if let i = result.firstIndex(where: { $0.id == section.id }) {
                result[i].items = unique(result[i].items + section.items)
                for (host, id) in section.hosts {
                    if let old = result[i].hosts[host], old != id { throw CocoaError(.coderInvalidValue) }
                    result[i].hosts[host] = id
                }
            } else {
                result.append(section)
            }
        }
        return result
    }

    private static func order(_ stored: [String]?, sections: [Section]) -> [String] {
        let keys = sections.map(\.key)
        let valid = Set(keys)
        let base = stored.flatMap { $0.isEmpty ? nil : $0 } ?? builtins
        var result = unique(base.filter { !$0.hasPrefix("custom:") || valid.contains($0) })
        let insertion = result.lastIndex(where: { $0.hasPrefix("custom:") }).map { $0 + 1 }
            ?? result.firstIndex(where: { $0 == "threads" || $0 == "chats" }) ?? result.endIndex
        result.insert(contentsOf: keys.filter { !result.contains($0) }, at: insertion)
        return result
    }

    static func project(_ source: Object, into destination: Object, projects: Set<String>,
                        liveHostSections: Set<String>, sectionThreads: [String: [String]]? = nil) throws -> Object {
        let primary = try sections(source)
        let current = try sections(destination)
        var target = current
        let sourceDeleted = Set(source["appServerDeletedSectionIds"] as? [String] ?? [])
        let expectedHosts = primary.compactMap { group in sourceDeleted.contains(group.id) ? nil : group.hosts["local"] }
        // An unrefreshed host catalog can temporarily omit real sections. Defer the
        // projection instead of interpreting a partial snapshot as a set of deletions.
        guard Set(expectedHosts).subtracting(sourceDeleted).isSubset(of: liveHostSections) else { return destination }
        let targetDeleted = destination["appServerDeletedSectionIds"] as? [String] ?? []
        let sourceCollapsed = Set(source["collapsedSectionIds"] as? [String] ?? [])
        var collapsed = Set(destination["collapsedSectionIds"] as? [String] ?? [])
        var mapped: [String: String] = [:]
        var wanted: [String: [String]] = [:]
        var claimed = Set<String>()
        var liveMappings = Set<String>()

        for group in primary where !sourceDeleted.contains(group.id) {
            let host = group.hosts["local"]
            if let host {
                guard liveHostSections.contains(host), !sourceDeleted.contains(host) else { continue }
            } else {
                let hasLocalItem = group.items.contains { projects.contains($0) || $0.hasPrefix("codex:thread:local:") }
                guard hasLocalItem || (group.items.isEmpty && group.hosts.isEmpty) else { continue }
                if targetDeleted.contains(group.id) { continue }
            }

            // Different profiles can use different presentation IDs for the same native section.
            let nativeMatch = host.flatMap { id in target.firstIndex { $0.hosts["local"] == id } }
            let idMatch = target.firstIndex { $0.id == group.id }
            let legacyMatches = target.indices.filter { i in
                host != nil && target[i].hosts.isEmpty && target[i].name == group.name &&
                    target[i].items.allSatisfy { projects.contains($0) || $0.hasPrefix("codex:thread:local:") }
            }
            let i: Int
            if let match = nativeMatch ?? idMatch ?? (legacyMatches.count == 1 ? legacyMatches.first : nil) {
                i = match
                if let host, let existing = target[i].hosts["local"], host != existing {
                    throw CocoaError(.coderInvalidValue)
                }
            } else {
                i = target.endIndex
                target.append(try Section(["id": group.id, "name": group.name, "itemKeys": [String]()]))
                if sourceCollapsed.contains(group.id) { collapsed.insert(group.id) }
            }
            target[i].name = group.name
            if let host {
                target[i].hosts["local"] = host
                liveMappings.formUnion([host, target[i].id])
            }
            if sectionThreads != nil {
                target[i].fields["appearance"] = group.fields["appearance"]
                if sourceCollapsed.contains(group.id) { collapsed.insert(target[i].id) }
                else { collapsed.remove(target[i].id) }
            }
            mapped[group.key] = target[i].key
            let native = host.flatMap { sectionThreads?[$0] } ?? []
            let members = Set(native)
            let items = (group.items + native).filter {
                (projects.contains($0) || members.contains($0)) && claimed.insert($0).inserted
            }
            wanted[target[i].id, default: []].append(contentsOf: items)
        }

        var managed = projects
        if sectionThreads != nil {
            let oldLocalLinks = target.flatMap(\.items).filter(isLocalThread)
            managed.formUnion(oldLocalLinks)
        }
        for i in target.indices {
            target[i].items = CodexSidebarLayout.arrange(target[i].items, managed: managed, desired: wanted[target[i].id] ?? [])
        }
        // Retired headings can disappear once empty. A small account keeps its own
        // headings wherever it still has a chat, cloud entry or remote host.
        target.removeAll { wanted[$0.id] == nil && $0.items.isEmpty && $0.hosts.keys.allSatisfy { $0 == "local" } }
        let surviving = Set(target.map(\.key))
        let currentOrder = order(destination["sectionOrder"] as? [String], sections: current)
            .filter { !$0.hasPrefix("custom:") || surviving.contains($0) }
        let desired = unique(order(source["sectionOrder"] as? [String], sections: primary).compactMap { key in
            mapped[key] ?? (builtins.contains(key) && currentOrder.contains(key) ? key : nil)
        })
        let merged = CodexSidebarLayout.arrange(currentOrder, managed: Set(desired), desired: desired)
        let finalOrder = order(merged, sections: target)
        let byKey = Dictionary(uniqueKeysWithValues: target.map { ($0.key, $0) })
        let sorted = finalOrder.compactMap { byKey[$0] }
        var result = destination
        result["sections"] = sorted.map(\.row)
        if let sectionThreads {
            var hints = destination["threadHostIds"] as? [String: String] ?? [:]
            for old in current.flatMap(\.items) where isLocalThread(old) && !claimed.contains(old) {
                let id = String(old.dropFirst("codex:thread:local:".count))
                if hints[id] == "local" { hints.removeValue(forKey: id) }
            }
            for key in sectionThreads.values.joined() where claimed.contains(key) {
                hints[String(key.dropFirst("codex:thread:local:".count))] = "local"
            }
            result["threadHostIds"] = hints
        }
        result["sectionOrder"] = finalOrder
        let oldFoldOrder = destination["collapsedSectionIds"] as? [String] ?? []
        let survivingIDs = Set(target.map(\.id))
        result["collapsedSectionIds"] = unique(oldFoldOrder.filter { survivingIDs.contains($0) && collapsed.contains($0) }
                                               + sorted.map(\.id).filter(collapsed.contains))
        if !targetDeleted.isEmpty {
            result["appServerDeletedSectionIds"] = targetDeleted.filter { !liveMappings.contains($0) }
        }
        return result
    }

    static func isLocalThread(_ key: String) -> Bool {
        let prefix = "codex:thread:local:"
        return key.hasPrefix(prefix) && UUID(uuidString: String(key.dropFirst(prefix.count))) != nil
    }
}
