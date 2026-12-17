import Foundation

// All paths are inside the disposable home.
@MainActor
func previewStore(home: URL, now: Date) throws -> AppStore {
    let support = RegistryData.defaultDirectoryURL
    let registry = support.appendingPathComponent("registry.json")
    let unused = home.appendingPathComponent("unused")
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    for url in [TokenUsageEngine.defaultArchiveURL, AccountPoolExporter.defaultSnapshotURL] {
        try Data("{}".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-60)], ofItemAtPath: url.path)
    }
    let store = AppStore(
        keychain: KeychainStore(backend: InMemoryKeychainBackend()), adapters: [:], registryURL: registry,
        migrationPaths: LegacyMigrationPaths(orbitSwitchBackupAccountsURL: unused, codexBarManagedAccountsURL: unused,
            codexBarManagedHomesDirURL: unused, codexBarConfigURL: unused, registryURL: registry),
        startScheduler: false,
        tokenUsageEngine: TokenUsageEngine(homeDirectoryURL: home, appSupportURL: support, legacyTokenMonitorDirURL: unused),
        accountPoolExporter: AccountPoolExporter(appSupportURL: support), persistAccountPoolExport: false,
        quotaHistoryStore: QuotaHistoryStore(fileURL: nil)
    )
    store.registry = RegistryData(settings: AppSettings(selectedProvider: .codex, claudePassiveProviderMigrated: true))
    store.apiKeyConfiguredMap = [.deepseek: true, .kimi: true]
    let fetched = now.addingTimeInterval(-128)
    store.lastRefreshedAt = fetched
    for provider in [ProviderID.codex, .antigravity, .claude, .cursor] {
        let process = ClientProcessInfo(id: 0, name: provider.displayName, executablePath: "/preview/" + provider.rawValue,
                                        isInteractiveCLI: provider == .claude)
        store.clientStatuses[provider] = ClientRuntimeStatus(runningProcesses: [process])
    }
    func window(_ id: String, _ label: String, _ percent: Int, _ seconds: Int, _ reset: Int, _ detail: String? = nil) -> QuotaWindow {
        QuotaWindow(id: id, label: label, remainingFraction: Double(percent) / 100, usedPercent: Double(100 - percent),
                    resetAt: now.addingTimeInterval(Double(reset)), windowSeconds: seconds, detail: detail)
    }
    func pair(_ id: String, _ label: String, _ short: Int, _ week: Int, _ offset: Int = 0) -> [QuotaWindow] {
        [window(id + "_5h", label + "5小时", short, 18000, 8400 + offset),
         window(id + "_weekly", label + "周额度", week, 604800, 266400 + offset * 31)]
    }
    func account(_ provider: ProviderID, _ name: String, _ plan: PlanInfo?, _ windows: [QuotaWindow],
                 source: String, balance: BalanceInfo? = nil, id: String? = nil, error: QuotaStatus? = nil) {
        let n = store.registry.accounts(for: provider).count
        let identifier = id ?? "preview-\(provider.rawValue)-\(n)"
        let email = provider.supportsAPIKeyConfig || error != nil ? "" : "\(identifier)@example.com"
        let record = AccountRecord(id: identifier, provider: provider, email: email, displayName: name, plan: plan,
                                   addedAt: fetched.addingTimeInterval(Double(n)), isActiveLive: n == 0)
        store.registry.accounts.append(record)
        var rows = windows
        if !rows.isEmpty { rows[0].isPrimary = true }
        let snapshot = QuotaSnapshot(provider: provider, accountId: identifier, plan: plan, windows: rows, balance: balance,
                                     status: error ?? .ready(fetchedAt: fetched, stale: false), sourceLabel: source)
        store.snapshots[AppStore.snapshotKey(provider: provider, accountId: identifier)] = snapshot
    }
    for (n, row) in [("North", 64, 83), ("Cedar", 12, 46), ("Robin", 96, 91), ("Atlas", 42, 7)].enumerated() {
        let tier = ["promax", "pro", "promax", "plus"][n]
        account(.codex, row.0, PlanInfo.normalized(kindRaw: tier, name: tier),
                pair("codex", "", row.1, row.2, n * 1800), source: "Codex API")
    }
    let pools = pair("gemini", "Gemini · ", 83, 68) + pair("claude", "Claude / GPT · ", 58, 36)
        + pair("argon", "Argon · ", 97, 88)
    account(.antigravity, "North", PlanInfo(kind: .ultra), pools, source: "Google Cloud Code")
    account(.antigravity, "Cedar", PlanInfo(kind: .pro), pair("gemini", "Gemini · ", 22, 17), source: "Google Cloud Code")
    account(.claude, "主力 CLI", PlanInfo(kind: .max), pair("claude", "Claude · ", 77, 44), source: "本地状态栏", id: "claude:default")
    account(.claude, "新账号", nil, [], source: "本地被动", id: "claude-profile:work", error: .unconfigured(ClaudeProvider.passiveUnconfiguredMessage))
    account(.grok, "North", PlanInfo(kind: .pro, displayName: "SuperGrok"),
            [window("grok-credits", "7天额度", 63, 604800, 342000, "剩余 630 / 1,000")], source: "Grok Billing API")
    let month = 2592000, reset = 1234800
    account(.cursor, "North", PlanInfo(kind: .pro, displayName: "Pro+"), [
        window("cursor-plan", "套餐额度", 65, month, reset, "已用 $21.00 / $60.00 · 剩余 $39.00"),
        window("cursor-auto", "Auto + Composer", 81, month, reset, "已用 19.0% · 自动路由与 Composer 通道"),
        window("cursor-api", "API / 指定模型", 48, month, reset, "已用 52.0% · 指定模型 API 通道"),
        window("cursor-ondemand", "按量付费额度", 94, month, reset, "已用 $3.00 / $50.00")
    ], source: "Cursor API", balance: BalanceInfo(currency: "USD", totalBalance: 39, detail: "套餐剩余 $39.00 · 按量付费已消费 $3.00"))
    account(.kimi, "Kimi Code", PlanInfo(kind: .pro), [
        window("kimi-limit-18000", "5小时限额", 76, 18000, 6800), window("kimi-weekly", "每周额度", 54, 604800, 197000)
    ], source: "Kimi Code API")
    account(.deepseek, "DeepSeek API", PlanInfo(kind: .api), [], source: "DeepSeek API",
            balance: BalanceInfo(currency: "CNY", totalBalance: 158.72, grantedBalance: 6.50, toppedUpBalance: 152.22))
    store.tokenUsage = previewTokens(now: now)
    return store
}

private func previewTokens(now: Date) -> TokenUsageSnapshot {
    let models: [(TokenClientID, String, Int, Double)] = [
        (.codex, "gpt-6.3-astra-xhigh", 175, 136.8), (.codex, "gpt-6.2-terra-max", 106, 83.4),
        (.claude, "claude-opus-4-6-thinking", 91, 69.1), (.antigravity, "gemini-4-neon-xhigh", 78, 124.6),
        (.cursor, "composer-2.5-fast-preview", 28, 255.2), (.grok, "grok-code-fast-1", 22, 172.8),
        (.kimi, "kimi-k2.5-thinking-preview", 9, 54.2)
    ]
    let projects = ["Data Studio", "Pulsar", "mobile-app", "Product Analytics"]
    let weights = [38, 71, 42, 90, 17, 55, 29, 82, 44, 67, 32, 98, 58, 76]
    var days: [TokenDailyPoint] = [], records: [TokenModelDayRecord] = [], work: [TokenProjectDayRecord] = []
    for (i, weight) in weights.enumerated() {
        let date = TokenFormatters.ymdString(from: Calendar.current.date(byAdding: .day, value: i - weights.count + 1, to: now)!)
        var clients = [TokenClientID: TokenComponentTotals](), total = TokenComponentTotals.zero
        for (j, model) in models.enumerated() {
            let project = projects[j % projects.count]
            let count = Int64(model.2 * weight * 880)
            let amount = TokenComponentTotals(totalTokens: count, outputTokens: count / 16, cacheReadTokens: count * 4 / 5,
                cacheWriteTokens: count / 30, reasoningTokens: count / 76, estimatedCostUSD: Double(count) / 394000,
                messageCount: Int(count / 37000))
            total.add(amount)
            clients[model.0, default: .zero].add(amount)
            records.append(TokenModelDayRecord(date: date, client: model.0, modelId: model.1, totals: amount))
            work.append(TokenProjectDayRecord(date: date, client: model.0, projectId: project, projectName: project,
                                              pathDisplay: "~/Projects/" + project, totals: amount))
        }
        let breakdown = clients.map { TokenClientBreakdown(client: $0.key, totals: $0.value,
            shareOfTokens: Double($0.value.totalTokens) / Double(total.totalTokens), activeDays: 1) }
            .sorted { $0.totals.totalTokens > $1.totals.totalTokens }
        days.append(TokenDailyPoint(date: date, totals: total, activeTimeMs: Int64(weight * 210000),
                                    byClient: breakdown, heatmapLevel: 1 + weight / 25))
    }
    let speeds = models.enumerated().map { i, model in
        ModelSpeedStat(client: model.0, modelId: model.1, latestOutputTokPerSec: model.3,
            averageOutputTokPerSec: model.3 * 0.88, peakOutputTokPerSec: model.3 * 1.35, latestTotalTokPerSec: model.3 * 3,
            sampleCount: model.2, lastOutputTokens: Int64(model.3 * 8), lastDurationSec: 8,
            lastActiveAt: now.addingTimeInterval(-Double(i * 350)))
    }
    let speed = LiveTokenSpeedSnapshot(sampledAt: now, isGenerating: true, currentModel: speeds.first,
        rollingOutputTokPerSec60s: 112, rollingTotalTokPerSec60s: 542, recentModels: speeds,
        modelSpeedIndex: Dictionary(uniqueKeysWithValues: speeds.map { ($0.id, $0) }))
    // The scanner pads the 16-week calendar even on a Mac with only 14 days of logs.
    let emptyDays = (days.count..<112).reversed().map { offset in
        let date = Calendar.current.date(byAdding: .day, value: -offset, to: now)!
        return TokenDailyPoint(date: TokenFormatters.ymdString(from: date), totals: .zero)
    }
    var snapshot = TokenUsageSnapshot(generatedAt: now, lastScannedAt: now, seedDaysCount: 0, totalDaysCount: days.count,
        liveScannedFilesCount: 245, archiveFileURLPath: "~/Library/Application Support/RoryOrbit/daily-history-archive.json",
        heatmap112Days: emptyDays + days, allDays: days, ranges: [:], projectRecords: work, modelRecords: records, speedSnapshot: speed)
    for range in TokenUsageRange.allCases {
        let span = range == .today ? 1 : range == .days7 ? 7 : days.count
        var summary = snapshot.summary(startDate: days[days.count - span].date, endDate: days.last!.date)
        summary.range = range
        summary.isCustomRange = false
        snapshot.ranges[range] = summary
    }
    return snapshot
}
