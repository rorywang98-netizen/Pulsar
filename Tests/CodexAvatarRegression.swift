import Foundation

func verifyCodexAvatarRegression(_ expect: (Bool, String) -> Void) {
    let picture = "https://lh3.googleusercontent.com/a/synthetic=s96-c"
    let other = "https://cdn.openai.com/avatars/other.png"
    let claims: [String: Any] = [
        "sub": "person", "email": "sample@example.test", "picture": picture,
        "https://api.openai.com/auth": ["chatgpt_account_id": "account"]
    ]
    let payload = Formatters.base64URLEncode(try! JSONSerialization.data(withJSONObject: claims))
    let identity = Formatters.extractCodexAuthIdentity(from: [
        "tokens": ["id_token": "synthetic.\(payload).signature"], "profile": ["picture": other]
    ])
    expect(identity?.avatarURL == picture && identity?.canonicalAccountId == "codex:person:account",
           "Codex uses the picture belonging to the parsed identity")
    let mismatch = Formatters.extractCodexAuthIdentity(from: [
        "tokens": ["account_id": "other", "id_token": "synthetic.\(payload).signature"]
    ])
    expect(mismatch?.canonicalAccountId == "codex:person:other" && mismatch?.avatarURL == nil,
           "Conflicting workspace identifiers must not transfer an avatar or change login selection")
    expect(CodexAvatar.picture(in: ["https://api.openai.com/profile": ["avatar_url": other]]) == other,
           "Codex can read the explicit picture from the login profile")
    expect(CodexAvatar.picture(in: ["profile": ["avatar_url": other], "owner": ["avatar_url": other]]) == nil,
           "Agent and repository pictures must never be attributed to a Codex user")

    for invalid in ["http://cdn.openai.com/unsafe", "https://cdn.openai.com.example.test/path",
                    "https://user@cdn.openai.com/path", "https://cdn.openai.com:81/path",
                    "https://cdn.openai.com/path?token=test", "https://localhost/path", "file:///tmp/photo"] {
        expect(CodexAvatar.trustedURL(invalid) == nil, "Reject untrusted or private picture URL")
    }

    var codex = AccountRecord(id: "codex:person:account", provider: .codex, email: "Sample@example.test", displayName: "A")
    let peer = AccountRecord(id: "google", provider: .antigravity, email: "sample@example.test", displayName: "B", avatarURL: other)
    expect(CodexAvatar.cachedPeerURL(for: codex, among: [codex, peer]) == other && codex.avatarURL == nil,
           "Exact email fallback is transient")
    var conflict = peer
    conflict.id = "second"
    conflict.avatarURL = picture
    expect(CodexAvatar.cachedPeerURL(for: codex, among: [peer, conflict]) == nil, "Ambiguous emails do not match")
    for email in ["", "sample+alias@example.test", "sample@example.net", "sample", "sample @example.test"] {
        codex.email = email
        expect(CodexAvatar.cachedPeerURL(for: codex, among: [peer]) == nil, "No partial email or alias matching")
    }
    codex.avatarURL = identity?.avatarURL
    let decoded = try? JSONDecoder().decode(AccountRecord.self, from: JSONEncoder().encode(codex))
    expect(decoded?.avatarURL == picture, "Codex's own picture survives registry serialization")
}

private final class NoCodexPhotoNetwork: URLProtocol {
    private static let lock = NSLock()
    private static var requests = 0
    static var count: Int { lock.withLock { requests } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.withLock { Self.requests += 1 }
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

@MainActor
func verifyCodexAvatarCacheRegression(_ expect: (Bool, String) -> Void) async {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let absent = dir.appendingPathComponent("absent")
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [NoCodexPhotoNetwork.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let registry = dir.appendingPathComponent("registry.json")
    let store = AppStore(
        keychain: KeychainStore(backend: InMemoryKeychainBackend()), adapters: [:], registryURL: registry,
        migrationPaths: LegacyMigrationPaths(orbitSwitchBackupAccountsURL: absent, codexBarManagedAccountsURL: absent,
            codexBarManagedHomesDirURL: absent, codexBarConfigURL: absent, registryURL: registry),
        startScheduler: false,
        tokenUsageEngine: TokenUsageEngine(homeDirectoryURL: dir, appSupportURL: dir, legacyTokenMonitorDirURL: absent),
        accountPoolExporter: AccountPoolExporter(appSupportURL: dir), persistAccountPoolExport: false,
        avatarCacheDirectoryURL: dir, avatarSession: session
    )

    let peerURL = "https://lh3.googleusercontent.com/a/local"
    let ownURL = "https://cdn.openai.com/avatars/profile.png"
    var codex = AccountRecord(id: "codex:user:workspace", provider: .codex, email: "user@example.test", displayName: "U")
    let peer = AccountRecord(id: "google", provider: .antigravity, email: codex.email, displayName: "U", avatarURL: peerURL)
    store.registry.accounts = [codex, peer]
    store.ensureAvatarLoaded(for: codex)
    try? await Task.sleep(nanoseconds: 100_000_000)
    expect(store.avatarImages[codex.id] == nil, "A missing local picture leaves the default in place")
    do {
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for url in [peerURL, ownURL] {
            try png.write(to: AppStore.avatarCacheFileURL(forHTTPSURL: url, in: dir))
        }
    } catch {
        expect(false, "Could not create synthetic avatar cache")
        return
    }
    store.ensureAvatarLoaded(for: codex)
    for _ in 0..<80 where store.avatarImages[codex.id] == nil { try? await Task.sleep(nanoseconds: 20_000_000) }
    expect(store.avatarSourceLabel(for: codex) == "同邮箱的本机缓存头像" && store.registry.accounts[0].avatarURL == nil,
           "The cached peer image has its own label and does not overwrite the Codex record")
    codex.avatarURL = ownURL
    store.registry.accounts = [codex, peer]
    store.ensureAvatarLoaded(for: codex)
    expect(store.avatarImages[codex.id] == nil, "Invalidate the old photo before awaiting a replacement")
    for _ in 0..<80 where store.avatarImages[codex.id] == nil { try? await Task.sleep(nanoseconds: 20_000_000) }
    expect(store.avatarSourceLabel(for: codex) == "Codex 账号头像", "Codex's own picture takes precedence")
    expect(NoCodexPhotoNetwork.count == 0, "Same-email fallback and cache hits must never request a URL")
}
