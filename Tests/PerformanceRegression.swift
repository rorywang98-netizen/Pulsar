import Foundation

func verifySharedTimestampFormats(_ expect: (Bool, String) -> Void) async {
    let cases = [
        (" 2024-03-01T07:59:59.125987654+08:00\n", "2024-02-29T23:59:59.125Z"),
        ("2024-02-29T23:59:59Z", "2024-02-29T23:59:59.000Z"),
        ("2024-02-29T23:59:59.9Z", "2024-02-29T23:59:59.900Z"),
        ("2024-02-29T23:59:59.06Z", "2024-02-29T23:59:59.060Z"),
        ("1969-12-31T23:59:58.875Z", "1969-12-31T23:59:58.875Z")
    ]
    for (input, output) in cases {
        expect(Formatters.parseRFC3339(input).map(Formatters.formatRFC3339UTC) == output, "Timestamp round trip: \(output)")
    }
    expect(Formatters.parseRFC3339("invalid") == nil, "Malformed timestamps must still fail")

    await withTaskGroup(of: Bool.self) { group in
        for offset in -6...6 {
            group.addTask {
                let zone = TimeZone(secondsFromGMT: offset * 3600)!
                let date = Date(timeIntervalSince1970: 1_709_251_199.125)
                let day = offset > 0 ? "03-01" : "02-29"
                let expectedReset = String(format: "%@ %02d:59 重置", day, (23 + offset) % 24)
                return (0..<30).allSatisfy { iteration in
                    let (input, output) = cases[iteration % cases.count]
                    return Formatters.parseRFC3339(input).map(Formatters.formatRFC3339UTC) == output
                        && Formatters.absoluteResetString(date, timeZone: zone) == expectedReset
                }
            }
        }
        for await correct in group { expect(correct, "Concurrent UTC and time-zone-specific formatting") }
    }
}

@MainActor
func verifyDemandDrivenSampling(_ expect: (Bool, String) -> Void) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let support = root.appendingPathComponent("support", isDirectory: true)
    let registry = support.appendingPathComponent("registry.json")
    let unused = root.appendingPathComponent("unused")
    defer { try? FileManager.default.removeItem(at: root) }
    var settings = AppSettings(menuBarDisplayMode: .custom, refreshCadence: .manual, autoCheckUpdates: false)
    settings.menuBarCustom.modules = [.quota]
    try RegistryData(settings: settings).save(to: registry)
    let store = AppStore(
        keychain: KeychainStore(backend: InMemoryKeychainBackend()), adapters: [:], registryURL: registry,
        migrationPaths: LegacyMigrationPaths(
            orbitSwitchBackupAccountsURL: unused, codexBarManagedAccountsURL: unused,
            codexBarManagedHomesDirURL: unused, codexBarConfigURL: unused, registryURL: registry
        ),
        tokenUsageEngine: TokenUsageEngine(homeDirectoryURL: root, appSupportURL: support, legacyTokenMonitorDirURL: unused),
        accountPoolExporter: AccountPoolExporter(appSupportURL: support), persistAccountPoolExport: false
    )
    let clock = Date()
    expect(store.relativeTimeAgoString(since: clock.addingTimeInterval(-55), now: clock) == "刚刚", "Partial minutes do not display zero minutes")
    expect(store.relativeTimeAgoString(since: clock.addingTimeInterval(-60), now: clock) == "1 分钟前", "First complete minute displays normally")
    func waitFor(_ predicate: () -> Bool) async -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while !predicate(), ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return predicate()
    }
    func writeTurn(model: String) throws {
        let directory = root.appendingPathComponent(".grok/sessions/project/\(model)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let turn: [String: Any] = [
            "primaryModelId": model, "outputTokens": 24, "inputTokens": 2, "apiDurationMs": 1000,
            "endedAt": Formatters.formatRFC3339UTC(Date()), "turnNumber": 1
        ]
        let data = try JSONSerialization.data(withJSONObject: ["turns": [turn]])
        try data.write(to: directory.appendingPathComponent("usage.json"), options: .atomic)
    }

    expect(await waitFor { store.tokenUsage != nil }, "Background archive still runs with the popover closed")
    let archive = support.appendingPathComponent("daily-history-archive.json")
    let archived = try Data(contentsOf: archive)
    try writeTurn(model: "fixture-a")
    store.updateMenuBarCustom { $0.modules = [.tokenRate] }
    expect(await waitFor { store.liveTokenSpeed.currentModel?.modelId == "fixture-a" }, "Adding a speed module samples immediately")
    store.updateMenuBarCustom { $0.modules = [.quota] }
    try writeTurn(model: "fixture-b")
    try await Task.sleep(nanoseconds: 4_250_000_000)
    expect(store.liveTokenSpeed.currentModel?.modelId == "fixture-a", "Removing the last speed module stops the four-second poll")
    store.setPopoverVisible(true)
    expect(!store.needsLiveTokenSpeed, "Quota panel does not poll token speed")
    store.selectPopoverTab(.tokenUsage)
    expect(await waitFor { store.liveTokenSpeed.currentModel?.modelId == "fixture-b" }, "Visible Token page resumes with the latest session")
    expect(try Data(contentsOf: archive) == archived, "Live samples leave the last background archive intact")
    store.tokenClientFilter = .codex
    store.selectTokenUsagePreset(.days7)
    store.setPopoverVisible(false)
    store.setPopoverVisible(true)
    expect(store.tokenClientFilter == .codex && store.tokenUsageDateSelection == .preset(.days7), "Popover reopening preserves Token filters")
    store.updateSettings { $0.tokenDashboardCards.enabledCards = [.heatmap, .dailyTrend] }
    expect(!store.needsLiveTokenSpeed, "A Token page with only historical cards skips live sampling")
    store.setPopoverVisible(false)

    for module in MenuBarModule.allCases {
        store.updateMenuBarCustom { $0.modules = [module] }
        let usesSpeed = module == .tokenRate || module == .tokenRate60s || module == .activeModel
        expect(store.needsLiveTokenSpeed == usesSpeed, "Closed popover demand for \(module.rawValue)")
    }
    store.updateMenuBarCustom { $0.modules = [.tokenRate] }
    for mode in MenuBarDisplayMode.allCases where mode != .custom {
        store.updateSettings { $0.menuBarDisplayMode = mode }
        expect(!store.needsLiveTokenSpeed, "Inactive custom modules in \(mode.rawValue)")
    }

    if var snapshot = store.tokenUsage {
        let date = "2026-11-01"
        for value: Int64 in [12, 34] {
            let totals = TokenComponentTotals(totalTokens: value)
            var summary = TokenRangeSummary.empty(range: .today, date: date)
            summary.totals = totals
            snapshot.ranges[.today] = summary
            snapshot.allDays = [TokenDailyPoint(date: date, totals: totals)]
            snapshot.heatmap112Days = []
            store.tokenUsage = snapshot
            expect(store.tokenUsageSummary(for: .preset(.today))?.totals.totalTokens == value, "Summary cache follows replacement snapshots")
            expect(store.tokenTrend(for: .preset(.today), client: nil).last?.totals.totalTokens == value, "Trend cache follows replacement snapshots")
            expect(store.tokenTrend(for: .preset(.today), client: .claude).last?.totals.totalTokens == 0, "Trend cache tracks the selected client")
            expect(store.tokenUsageHeatmap(clientFilter: nil).first?.totals.totalTokens == value, "Heatmap cache follows replacement snapshots")
        }
    }
}
