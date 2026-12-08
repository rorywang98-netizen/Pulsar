import Foundation

private actor StartupQuotaProbe: ProviderAdapter {
    nonisolated let id = ProviderID.antigravity
    nonisolated let capabilities: ProviderCapability = [.quota]

    struct Observations {
        var started: [String] = []
        var markedLive: [String] = []
        var peak = 0
        var stalledFinishedBeforeHealthy: Int?
    }

    let stalled: Set<String>
    private var observations = Observations()
    private var running = 0
    private var finishedStalls = 0

    init(stalled: Set<String> = []) { self.stalled = stalled }

    func syncLiveAccount(registry: inout RegistryData) async -> String? {
        registry.accounts(for: id).first?.id
    }

    func fetchQuota(for account: AccountRecord, isActiveLive: Bool) async -> QuotaSnapshot {
        observations.started.append(account.id)
        if isActiveLive { observations.markedLive.append(account.id) }
        running += 1
        observations.peak = max(observations.peak, running)
        let shouldStall = stalled.contains(account.id)
        if !shouldStall, observations.stalledFinishedBeforeHealthy == nil {
            observations.stalledFinishedBeforeHealthy = finishedStalls
        }
        try? await Task.sleep(nanoseconds: shouldStall ? 5_000_000_000 : 50_000_000)
        running -= 1
        if shouldStall { finishedStalls += 1 }
        return QuotaSnapshot(provider: id, accountId: account.id, windows: [],
                             status: .ready(fetchedAt: Date(), stale: false), primaryRemainingPercent: 75)
    }

    func takeObservations() -> Observations {
        defer { observations = Observations() }
        return observations
    }
}

@MainActor
func verifyStartupQuotaAdmission(_ expect: (Bool, String) -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let absent = directory.appendingPathComponent("absent")
    let registry = directory.appendingPathComponent("registry.json")
    let ids = ["first", "second", "third", "fourth"]
    let accounts = ids.map { AccountRecord(id: $0, provider: .antigravity, email: "", displayName: $0, isActiveLive: $0 == ids[0]) }
    let settings = AppSettings(enabledProviders: [.antigravity], autoCheckUpdates: false, claudePassiveProviderMigrated: true)
    try RegistryData(accounts: accounts, settings: settings).save(to: registry)
    func store(_ probe: StartupQuotaProbe, providerTimeout: Double = 28, accountTimeout: Double? = nil) -> AppStore {
        AppStore(keychain: KeychainStore(backend: InMemoryKeychainBackend()), adapters: [.antigravity: probe],
                 registryURL: registry, migrationPaths: LegacyMigrationPaths(orbitSwitchBackupAccountsURL: absent,
                 codexBarManagedAccountsURL: absent, codexBarManagedHomesDirURL: absent, codexBarConfigURL: absent,
                 registryURL: registry), startScheduler: false,
                 tokenUsageEngine: TokenUsageEngine(homeDirectoryURL: directory, appSupportURL: directory, legacyTokenMonitorDirURL: absent),
                 accountPoolExporter: AccountPoolExporter(appSupportURL: directory), persistAccountPoolExport: false,
                 providerRefreshTimeoutSeconds: providerTimeout, perAccountRefreshTimeoutSeconds: accountTimeout)
    }

    let probe = StartupQuotaProbe()
    let automatic = store(probe)
    await automatic.refreshProvider(.antigravity)
    let cold = await probe.takeObservations()
    expect(cold.peak == 1, "Healthy cold reads should complete one at a time")
    expect(cold.started == ids && cold.markedLive == [ids[0]], "Cold admission preserves every account, its order, and the live flag")
    await automatic.refreshProvider(.antigravity)
    let warm = await probe.takeObservations()
    expect(warm.peak > 1 && Set(warm.started) == Set(ids), "A warm refresh restores concurrent independent reads")
    let manual = store(probe)
    await manual.refreshProvider(.antigravity, userInitiated: true)
    let explicit = await probe.takeObservations()
    expect(explicit.peak > 1 && Set(explicit.started) == Set(ids), "An explicit first refresh starts peers concurrently")

    let stalled = Set(ids.prefix(2))
    let slowProbe = StartupQuotaProbe(stalled: stalled)
    let withStalls = store(slowProbe, providerTimeout: 2.8, accountTimeout: 1.2)
    await withStalls.refreshProvider(.antigravity)
    let slow = await slowProbe.takeObservations()
    expect(slow.stalledFinishedBeforeHealthy == 0, "Later healthy accounts start while the two preceding accounts are still stalled")
    expect(Set(slow.started) == Set(ids) && slow.started.count == ids.count, "Deadline admission fetches each account once")
    for id in ids {
        let key = AppStore.snapshotKey(provider: .antigravity, accountId: id)
        expect(withStalls.snapshots[key]?.status.isReady == !stalled.contains(id), "A timeout is isolated to its own account")
    }
}
