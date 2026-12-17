import Foundation

func verifyCodexSharedWorkspace() throws {
    typealias Object = CodexSidebarLayout.Object
    typealias Store = CodexSidebarLayout.Store
    let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: home) }

    func check(_ passed: Bool, _ message: String) throws {
        if !passed { throw NSError(domain: "SharedWorkspaceTest", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    func database(_ name: String) throws -> Store {
        let file = home.appendingPathComponent(name)
        try Data().write(to: file)
        return try Store(file, readOnly: false)
    }
    let db = try database(".codex-global-state.sqlite")
    let host = try database("state_5.sqlite")
    _ = try db.strings("CREATE TABLE settings(scope TEXT,key TEXT,value TEXT,PRIMARY KEY(scope,key))")
    _ = try host.strings("CREATE TABLE thread_sections(id TEXT PRIMARY KEY,name TEXT)")
    _ = try host.strings(
        "CREATE TABLE threads(id TEXT PRIMARY KEY,archived INT,is_pinned INT,thread_section_id TEXT,section_position INT)")
    let roles = ["A", "B", "C"].map { letter in
        CodexSidebarLayout.Owner(user: "user-" + letter, account: "account-" + letter)
    }
    let a = roles[0]
    let b = roles[1]
    let c = roles[2]
    let storeKey = "sidebar-custom-sections-v3"
    let pinOrder = "unified-sidebar-pinned-order-v1"
    let p = "codex:project:project1"
    let linked = "codex:project:paired"
    let id = UUID().uuidString.lowercased()
    let t = "codex:thread:local:" + id
    let older = UUID().uuidString.lowercased()
    let stale = "codex:thread:local:" + older
    let remote = "codex:thread:remote:private"
    let cloud = "chatgpt:conversation:owner-only"
    func set(_ scope: String, _ key: String, _ value: Any) throws {
        try db.set(scope, key, CodexSidebarLayout.json(value))
    }
    func activate(_ owner: CodexSidebarLayout.Owner) throws {
        try set("global", "electron-renderer-content-owner", owner.hash)
    }
    func groups(_ owner: CodexSidebarLayout.Owner) throws -> Object {
        let outer = try CodexSidebarLayout.object(db.value(owner.scope, storeKey))
        guard let inner = outer[owner.account] as? Object else { throw CocoaError(.coderInvalidValue) }
        return inner
    }
    func group(_ localID: String, _ hostID: String, _ name: String, _ items: [String]) -> Object {
        ["id": localID, "name": name, "hostSectionIds": ["local": hostID], "itemKeys": items]
    }
    func view(_ owner: CodexSidebarLayout.Owner, _ sections: [Object], _ collapsed: [String] = []) throws {
        let order = ["pinned"] + sections.compactMap { $0["id"] as? String }.map { "custom:" + $0 } + ["threads", "chats"]
        try set(
            owner.scope, storeKey,
            [
                owner.account: ["sections": sections, "sectionOrder": order, "collapsedSectionIds": collapsed],
                "unrelated-account": ["marker": "untouched"],
            ])
    }
    try set(
        "global", "local-projects",
        [
            "project1": ["id": "project1"],
            "paired": ["id": "paired", "rootPaths": ["/local/shared"], "chatGptBacking": ["projectId": "g-p-secret"]],
        ])
    try set(
        "global", "app-server-project-id-by-legacy-project-id-by-host",
        [CodexProjectSync.localHostKey(codexHomeURL: home): ["project1": "native-p1", "paired": "native-paired"]])
    for (i, owner) in roles.enumerated() {
        let key = try CodexSidebarLayout.json([owner.account, "user-" + ["A", "B", "C"][i], "local"])
        try set(owner.scope, "settings-workspace-owner-v1", [key: true])
        try view(
            owner,
            [
                group("group\(i)", "host-work", "旧分组", owner.hash == b.hash ? [cloud, remote, stale] : []),
                group("other\(i)", "host-next", "推荐", []),
            ], ["other\(i)"])
    }
    _ = try host.strings("INSERT INTO thread_sections VALUES('host-work','工作'),('host-next','推荐'),('host-pins','Pinned')")
    _ = try host.strings("INSERT INTO threads VALUES(?,0,0,'host-work',2),(?,1,0,'host-work',1)", [id, older])
    try activate(a)
    try view(a, [group("group0", "host-work", "工作", [linked, t, p]), group("next", "host-next", "推荐", [])], ["group0"])
    try set(a.scope, "sidebar-project-expanded-v1-codex:project1", true)
    try set(a.scope, "flat-project-sidebar-preferences-v1", ["mode": "project", "chatSortMode": "manual"])
    try set(b.scope, "flat-project-sidebar-preferences-v1", ["ownerOnly": true])
    let first = try CodexSharedWorkspace.enable(home: home)
    try check(first.owners == 3 && first.changedRows > 0, "enrollment")
    let bView = try groups(b)
    let bGroups = bView["sections"] as? [Object] ?? []
    let bWork = bGroups.first { $0["id"] as? String == "group1" }
    try check(
        (bWork?["itemKeys"] as? [String])?.filter { $0 == t || $0 == p || $0 == linked } == [linked, t, p],
        "shared chat and registered local folders")
    try check(
        (bWork?["itemKeys"] as? [String])?.filter { $0 == remote || $0 == cloud } == [cloud, remote], "private items in B")
    try check(
        !(try db.value(a.scope, storeKey) ?? "").contains(cloud)
            && !(try db.value(c.scope, storeKey) ?? "").contains(remote), "private contents exported")
    try check(
        !(try db.value(b.scope, storeKey) ?? "").contains(stale) && bView["collapsedSectionIds"] as? [String] == ["group1"],
        "archive and section folding")
    try check(try db.value(b.scope, "sidebar-project-expanded-v1-codex:project1") == "true", "project expansion")
    try check(try CodexSharedWorkspace.synchronize(home: home).changedRows == 0, "idempotent idle tick")

    // B edits, then the desktop switches to C before the observer runs.
    try activate(b)
    _ = try CodexSharedWorkspace.synchronize(home: home)
    _ = try host.strings("UPDATE threads SET thread_section_id='host-next',is_pinned=1 WHERE id=?", [id])
    try view(
        b, [group("b-next", "host-next", "推荐新版", [t, p]), group("group1", "host-work", "工作", [cloud, linked, remote])],
        ["b-next"])
    try set(b.scope, pinOrder, ["chatgpt:project:personal", t])
    try set(b.scope, "app-server-pinned-thread-order-v1", [id])
    try set(b.scope, "sidebar-project-expanded-v1-codex:project1", false)
    try activate(c)
    _ = try CodexSharedWorkspace.synchronize(home: home)
    for owner in [a, c] {
        let result = try groups(owner)
        let list = result["sections"] as? [Object] ?? []
        try check(
            list.first?["name"] as? String == "推荐新版" && list.first?["itemKeys"] as? [String] == [t, p],
            "B edit lost during direct switch")
        try check(try db.value(owner.scope, pinOrder) == CodexSidebarLayout.json([t]), "shared pin order")
        try check(
            try db.value(owner.scope, "sidebar-project-expanded-v1-codex:project1") == "false", "B fold did not propagate")
    }
    // Native unpin and ungroup must not be undone by another profile's stale receipt.
    _ = try host.strings("UPDATE threads SET is_pinned=0,thread_section_id=NULL WHERE id=?", [id])
    try view(c, [group("group2", "host-work", "工作", [p])])
    _ = try CodexSharedWorkspace.synchronize(home: home)
    for owner in roles {
        if owner.hash != c.hash {
            try check(!(try db.value(owner.scope, storeKey) ?? "").contains(t), "resurrected ungrouped chat")
            try check(!(try db.value(owner.scope, pinOrder) ?? "").contains(t), "resurrected unpinned chat")
        }
        try check((try db.value(owner.scope, storeKey) ?? "").contains("unrelated-account"), "sibling account changed")
    }
    try check(try host.strings("SELECT archived FROM threads WHERE id=?", [older]) == ["1"], "host history modified")

    // Captured from the actual desktop move-to-Pinned operation: legacy flag 0.
    let pinSection = "01984de2-8f74-7c91-a3b2-5c5e937cf318"
    _ = try host.strings("INSERT INTO thread_sections VALUES(?, 'Pinned')", [pinSection])
    _ = try host.strings("UPDATE threads SET thread_section_id=?,is_pinned=0 WHERE id=?", [pinSection, id])
    try set(c.scope, "app-server-pinned-thread-order-v1", [id])
    _ = try CodexSharedWorkspace.synchronize(home: home)
    for owner in [a, b] {
        let sorted = try JSONDecoder().decode([String].self, from: Data((db.value(owner.scope, pinOrder) ?? "[]").utf8))
        try check(sorted.contains(t), "native Pinned section did not propagate to the other account")
        try check(
            try db.value(owner.scope, "app-server-pinned-thread-order-v1") == CodexSidebarLayout.json([id]),
            "native pin order missing")
    }
    let other = UUID().uuidString.lowercased()
    let otherKey = "codex:thread:local:" + other
    _ = try host.strings("INSERT INTO threads VALUES(?,0,0,?,3)", [other, pinSection])
    try set(c.scope, pinOrder, [t, otherKey])  // Desktop can leave the older mixed order in the renderer.
    try set(c.scope, "app-server-pinned-thread-order-v1", [other, id])
    _ = try CodexSharedWorkspace.synchronize(home: home)
    try check(try db.value(a.scope, pinOrder) == CodexSidebarLayout.json([otherKey, t]), "stale mixed pin order won")
    _ = try host.strings("UPDATE threads SET thread_section_id=NULL WHERE id=?", [other])
    _ = try host.strings("UPDATE threads SET thread_section_id=NULL WHERE id=?", [id])
    try set(c.scope, "app-server-pinned-thread-order-v1", [])
    _ = try CodexSharedWorkspace.synchronize(home: home)

    try activate(a)
    _ = try CodexSharedWorkspace.synchronize(home: home)
    try view(a, [group("group0", "host-work", "切换前的编辑", [p])])
    try activate(b)
    try view(b, [group("group1", "host-work", "切换后的编辑", [cloud, p])])
    _ = try CodexSharedWorkspace.synchronize(home: home)
    for owner in [a, c] {
        try check((try db.value(owner.scope, storeKey) ?? "").contains("切换后的编辑"), "later edit on arriving account lost")
    }
}
