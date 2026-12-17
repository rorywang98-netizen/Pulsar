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

    // Enable following after the independent-checkpoint tests. Exercise the same
    // entry point that switchAccount uses, including a switch between two small accounts.
    let orderKey = "unified-sidebar-project-order-v1"
    let bChat = "codex:thread:local:" + UUID().uuidString.lowercased()
    let bCloud = "chatgpt:conversation:only-in-b"
    let remoteProject = "codex:project:remote-p"
    let finance = group("work", "财务", [regular, tk, local, cloud])
    var master = state([finance, group("empty", "下一组", []), group("private", "云端分组", [cloud])])
    master["sectionOrder"] = ["pinned","custom:empty","custom:work","custom:private","threads","chats"]
    master["collapsedSectionIds"] = ["empty"]
    try set("global","electron-renderer-content-owner",hash(a))
    currentProjects["remote-p"] = ["id":"remote-p","hostId":"remote"]
    try set("global","local-projects",currentProjects)
    let aliasURL = temp.appendingPathComponent("local-store-alias")
    try FileManager.default.createSymbolicLink(at: aliasURL, withDestinationURL: temp)
    try set("global","app-server-project-id-by-legacy-project-id-by-host",
            ["local:"+aliasURL.path:["p":"native-p","ordinary":"native-ordinary"], "ssh:remote":["remote-p":"native-remote"]])
    try set(aScope,sectionKey,[a.chatgptAccountId:master,"sibling":trap])
    try set(aScope,orderKey,[regular,"chatgpt:project:a",local,linked,remoteProject])
    try CodexSidebarLayout.setCurrentAsPrimary(home:temp)

    var alias = group("b-work", "旧财务", [bChat, local, bCloud])
    alias["hostSectionIds"] = ["local":"host-work","remote":"remote-id"]
    var secondary = state([alias, group("extra","我的分组",[linked,remote,remoteProject]),group("retired","已撤分组",[regular])])
    secondary["sectionOrder"] = ["pinned","custom:b-work","custom:extra","custom:retired","threads","chats"]
    secondary["collapsedSectionIds"] = ["extra"]
    try set(bScope,sectionKey,[b.chatgptAccountId:secondary,"sibling":trap])
    try set(bScope,orderKey,[local,"chatgpt:project:b",regular,linked])
    try set(bScope,pinKey,["target-pin"])
    let bStart = try get(bScope,sectionKey), orderStart = try get(bScope,orderKey)
    func inspected(_ scope: String,_ account: String) throws -> Object {
        let outer = try JSONSerialization.jsonObject(with:Data(try get(scope,sectionKey).utf8)) as? Object
        guard let own = outer?[account] as? Object else { throw NSError(domain:"SidebarRegression",code:3) }
        return own
    }
    let follow = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:a,to:b)
    let bSynced = try inspected(bScope,b.chatgptAccountId)
    let bs = bSynced["sections"] as? [Object] ?? []
    try check(bs.compactMap { $0["name"] as? String }.contains("下一组"),"missing empty heading")
    try check(!bs.contains { ["retired","private","work"].contains($0["id"] as? String ?? "") },"obsolete, cloud-only or duplicate native heading")
    let bWork = bs.first { ($0["id"] as? String)=="b-work" }
    try check(bWork?["name"] as? String=="财务","rename via stable host section ID")
    try check(bWork?["itemKeys"] as? [String]==[bChat,regular,bCloud,local],"shared project slots or private members changed")
    try check((bWork?["hostSectionIds"] as? [String:String])?["remote"]=="remote-id","remote host binding")
    try check(bs.first { ($0["id"] as? String)=="extra" }?["itemKeys"] as? [String]==[linked,remote,remoteProject],"private group membership")
    try check(Set(bSynced["collapsedSectionIds"] as? [String] ?? [])==["extra","empty"],"personal fold state and new heading default")
    let headings=(bSynced["sectionOrder"] as? [String] ?? []).filter { ["custom:empty","custom:b-work"].contains($0) }
    try check(headings==["custom:empty","custom:b-work"],"primary custom order")
    try check(try get(bScope,pinKey)==json(["target-pin"]),"secondary pin order changed")
    let bOrder=try JSONDecoder().decode([String].self,from:Data(try get(bScope,orderKey).utf8))
    try check(bOrder==[regular,"chatgpt:project:b",local,linked],"ordinary project order or cloud slot")
    let firstRaw=try get(bScope,sectionKey)
    try check(firstRaw.contains("private-marker") && !firstRaw.contains(tk) && !firstRaw.contains(cloud),"account scope leak")
    try check(!(try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:a,to:b)).applied,"follow replay changed state")
    try CodexProjectSync.rollback(follow)
    try check(try get(bScope,sectionKey)==bStart && get(bScope,orderKey)==orderStart,"follow rollback")
    _ = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:a,to:b)

    let c = CodexAuthIdentity(canonicalAccountId:"c",userId:"user-c",chatgptAccountId:"account-c",email:"",displayName:"C",plan:nil)
    let cScope = "electron-owner-atoms:"+hash(c)
    try set("global","electron-renderer-content-owner",hash(b))
    master["sections"]=[group("empty","本机工具",[local]),group("work","新财务",[tk])]
    master["sectionOrder"]=["pinned","custom:work","custom:empty","threads","chats"]
    try set(aScope,sectionKey,[a.chatgptAccountId:master,"sibling":trap])
    let mainBefore = try get(aScope,sectionKey)
    _ = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:b,to:c)
    let firstVisit = try inspected(cScope,c.chatgptAccountId)
    let cs = firstVisit["sections"] as? [Object] ?? []
    try check(cs.compactMap { $0["name"] as? String }==["新财务","本机工具"],"B to first-visit C did not use A")
    try check(cs.flatMap { $0["itemKeys"] as? [String] ?? [] }==[local],"a private chat or ungrouped project appeared in C")
    try set("global","electron-renderer-content-owner",hash(c))
    _ = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:c,to:b)
    let returning = (try inspected(bScope,b.chatgptAccountId)["sections"] as? [Object]) ?? []
    try check(returning.first { $0["id"] as? String=="b-work" }?["itemKeys"] as? [String]==[bChat,bCloud],"target private items after projects moved out")
    try check(returning.first { $0["id"] as? String=="empty" }?["itemKeys"] as? [String]==[local],"project moving between primary headings")
    try check(!returning.flatMap { $0["itemKeys"] as? [String] ?? [] }.contains(regular),"project moved back to ordinary Projects")
    _ = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:b,to:a)
    try check(try get(aScope,sectionKey)==mainBefore,"secondary switch wrote back to primary")

    // A missing destination layout can require personal recovery and following in the same transaction.
    try set(bScope,sectionKey,["sibling":trap])
    let missing = try get(bScope,sectionKey)
    let recoveredFollow = try CodexProjectSync.prepareAndApply(codexHomeURL:temp,from:c,to:b)
    let recoveredRaw = try get(bScope,sectionKey)
    try check(recoveredFollow.applied && recoveredRaw.contains("新财务"),"missing layout did not recover and follow")
    try CodexProjectSync.rollback(recoveredFollow)
    try check(try get(bScope,sectionKey)==missing,"two-step exact rollback")
}
