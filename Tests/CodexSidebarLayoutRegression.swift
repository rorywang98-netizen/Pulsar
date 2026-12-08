import Foundation
import SQLite3

func verifyCodexSidebarRoundTrip() throws {
    typealias Object = [String: Any]
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    func check(_ result: Bool, _ message: String) throws {
        if !result { throw NSError(domain: "SidebarRegression", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
    func json(_ v: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }
    func quote(_ v: String) -> String { "'" + v.replacingOccurrences(of: "'", with: "''") + "'" }
    func run(_ db: OpaquePointer?, _ sql: String) throws {
        try check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "fixture SQL failed")
    }
    func scalar(_ db: OpaquePointer?, _ sql: String) throws -> String {
        var st: OpaquePointer?
        try check(sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, "prepare fixture read")
        defer { sqlite3_finalize(st) }
        guard sqlite3_step(st) == SQLITE_ROW, let raw = sqlite3_column_text(st, 0) else { return "" }
        return String(cString: raw)
    }
    var settings: OpaquePointer?, host: OpaquePointer?
    try check(sqlite3_open(CodexSidebarLayout.database(in: temp).path, &settings) == SQLITE_OK, "settings store")
    defer { sqlite3_close(settings) }
    try check(sqlite3_open(temp.appendingPathComponent("state_5.sqlite").path, &host) == SQLITE_OK, "thread store")
    defer { sqlite3_close(host) }
    try run(settings, "CREATE TABLE settings(scope TEXT, key TEXT, value TEXT, PRIMARY KEY(scope,key)) WITHOUT ROWID")
    try run(host, "CREATE TABLE threads(id TEXT PRIMARY KEY,archived INTEGER,is_pinned INTEGER); CREATE TABLE thread_sections(id TEXT PRIMARY KEY); INSERT INTO thread_sections VALUES('host-work')")
    func set(_ scope: String, _ key: String, _ v: Any) throws {
        try run(settings,"INSERT OR REPLACE INTO settings VALUES(\(quote(scope)),\(quote(key)),\(quote(try json(v))))")
    }
    let sectionKey = "sidebar-custom-sections-v3", pinKey = "app-server-pinned-thread-order-v1"
    func get(_ scope: String, _ key: String) throws -> String {
        try scalar(settings, "SELECT value FROM settings WHERE scope=\(quote(scope)) AND key=\(quote(key))")
    }
    let a = CodexAuthIdentity(canonicalAccountId:"a",userId:"user-a",chatgptAccountId:"account-a",email:"a@example.test",displayName:"A",plan:nil)
    let b = CodexAuthIdentity(canonicalAccountId:"b",userId:"user-b",chatgptAccountId:"account-b",email:"b@example.test",displayName:"B",plan:nil)
    func hash(_ i: CodexAuthIdentity) -> String { CodexProjectSync.ownerKey(userId:i.userId,accountId:i.chatgptAccountId) }
    let aScope = "electron-owner-atoms:" + hash(a), bScope = "electron-owner-atoms:" + hash(b)
    let thread = UUID().uuidString.lowercased(), gone = UUID().uuidString.lowercased()
    let tk = "codex:thread:local:" + thread, goneKey = "codex:thread:local:" + gone
    let local = "codex:project:p", regular = "codex:project:ordinary", added = "codex:project:new"
    let cloud = "chatgpt:conversation:private-a", linked = "codex:project:linked", remote = "codex:thread:remote:opaque"
    let trap: Object = ["private-marker":"untouched"]
    let laterMove = "codex:project:moved-later"
    let ordinaryProjects: Object = ["p":["id":"p"],"ordinary":["id":"ordinary"],"moved-later":["id":"moved-later"],"linked":["id":"linked","chatGptBacking":["projectId":"g-p-example"]]]
    try set("global","local-projects",ordinaryProjects)
    try set("global","electron-renderer-content-owner",hash(a))
    try set(aScope,"settings-workspace-owner-v1",[try json([a.chatgptAccountId,a.userId,"local"]):[:]] as Object)
    try run(host,"INSERT INTO threads VALUES(\(quote(thread)),0,0),(\(quote(gone)),0,0)")
    func group(_ id: String, _ name: String, _ keys: [String]) -> Object {
        var g: Object = ["id":id,"name":name,"itemKeys":keys]
        if id == "work" { g["hostSectionIds"]=["local":"host-work"] }
        return g
    }
    func state(_ groups: [Object]) -> Object {
        ["sections":groups,"sectionOrder":["pinned","custom:work","custom:mixed","threads"],"collapsedSectionIds":[],"future-setting":27]
    }
    let aGood = state([group("work","日常",[local,tk,goneKey,laterMove]),group("mixed","财务",[cloud,linked,remote])])
    let bGood = state([group("different","B 专属",["chatgpt:conversation:private-b"])])
    try set(aScope,sectionKey,[a.chatgptAccountId:aGood,"sibling":trap])
    try set(bScope,sectionKey,[b.chatgptAccountId:bGood,"sibling":trap])
    try set(aScope,pinKey,[String]())
    let bBefore = try get(bScope,sectionKey)
    let file = try CodexSidebarLayout.saveCurrent(home:temp)
    let snapshot = try String(contentsOf:file,encoding:.utf8)
    try check(![cloud,linked,remote,"private-b","private-marker"].contains(where:snapshot.contains), "snapshot contains foreign, cloud or linked items")
    let leave = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:a,to:b)
    try check(!leave.applied && (try get(bScope,sectionKey)) == bBefore,"first switch changed another account's layout")
    try set("global","electron-renderer-content-owner",hash(b))
    var currentProjects=ordinaryProjects;currentProjects["new"]=["id":"new"];try set("global","local-projects",currentProjects)
    try run(host,"UPDATE threads SET archived=1 WHERE id=\(quote(gone))")
    let aStale = state([group("work","旧名称",[added]),group("mixed","现在的财务",[cloud,regular,linked,remote,local]),group("later","新分区",[laterMove])])
    try set(aScope,sectionKey,[a.chatgptAccountId:aStale,"sibling":trap])
    try set(aScope,pinKey,[gone])
    let staleRaw = try get(aScope,sectionKey)
    let back = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:b,to:a)
    try check(back.applied,"return did not recover A")
    let raw = try get(aScope,sectionKey)
    let obj=try JSONSerialization.jsonObject(with:Data(raw.utf8)) as? Object
    guard let own=obj?[a.chatgptAccountId] as? Object,let groups=own["sections"] as? [Object],
          let work=groups.first(where:{$0["id"] as? String=="work"}),let mixed=groups.first(where:{$0["id"] as? String=="mixed"}) else {
        throw NSError(domain:"SidebarRegression",code:2)
    }
    try check(work["name"] as? String=="日常" && work["itemKeys"] as? [String]==[added,local,tk],"renamed group or member order")
    try check(groups.first(where:{$0["id"] as? String=="later"})?["itemKeys"] as? [String]==[laterMove],"later placement lost")
    try check(mixed["name"] as? String=="现在的财务" && mixed["itemKeys"] as? [String]==[cloud,linked,remote],"Work or remote items moved")
    try check((obj?["sibling"] as? [String:String])?["private-marker"]=="untouched","sibling account changed")
    try check(!raw.contains(goneKey) && !raw.contains(regular),"archived chat or default project restored into a group")
    try check(try get(aScope,pinKey)=="[]","stale native pin order")
    try check(try get(bScope,sectionKey)==bBefore,"B changed on round trip")
    try check(try scalar(host,"SELECT group_concat(archived) FROM threads ORDER BY rowid")=="0,1","host archive state changed")
    let replay = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:b,to:a)
    try check(!replay.applied,"return replay should be a no-op")
    try CodexProjectSync.rollback(back)
    try check(try get(aScope,sectionKey)==staleRaw,"exact row rollback")
    let second = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:b,to:a)
    try set(aScope,pinKey,["new-edit"])
    var refused=false
    do { try CodexProjectSync.rollback(second) } catch { refused=true }
    try check(refused,"rollback overwrote a concurrent edit")
    try check(try get(aScope,sectionKey)==raw,"conditional rollback was not atomic")
    var reset=state([group("mixed","现在的财务",[cloud,linked,remote])])
    reset["sectionOrder"]=["pinned","custom:mixed","threads","chats"]
    try set(aScope,sectionKey,[a.chatgptAccountId:reset,"sibling":trap])
    _ = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:b,to:a)
    let recovered=try JSONSerialization.jsonObject(with:Data(try get(aScope,sectionKey).utf8)) as? Object
    let recoveredState=recovered?[a.chatgptAccountId] as? Object
    try check(recoveredState?["sectionOrder"] as? [String]==["pinned","custom:work","custom:mixed","threads","chats"],"rebuilt custom heading order")
    let recoveredGroups=recoveredState?["sections"] as? [Object]
    try check((recoveredGroups?.first(where:{$0["id"] as? String=="work"})?["hostSectionIds"] as? [String:String])?["local"]=="host-work","existing host section mapping")
    try check(!FileManager.default.fileExists(atPath:temp.appendingPathComponent(".codex-global-state.json").path),"created a legacy store")
}
