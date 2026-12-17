import AppKit
import Combine
import Darwin
import Foundation
import SwiftUI

// MARK: - CLI Subcommand Dispatch (Executed Before NSApplication)

enum CLIRunner {
    static let versionString = "RoryOrbit \(AppStore.appVersion)"

    static func printUsage() {
        let usage = """
        RoryOrbit \(AppStore.appVersion) — 原生 macOS 菜单栏 AI 账号切换、配额监控与纯本地 Token 用量分析

        用法:
          RoryOrbit                                       启动菜单栏应用（默认）
          RoryOrbit --version                             显示版本号并退出
          RoryOrbit --help                                显示此帮助信息并退出
          RoryOrbit --save-codex-sidebar                  保存当前账号的本机 Codex 分区，供下次切回时恢复
          RoryOrbit --set-codex-sidebar-primary            将当前 Codex 账号设为分组和本机项目位置的来源
          RoryOrbit --share-codex-workspace                启用本机共享的 Codex 聊天、项目和侧栏布局
          RoryOrbit --migrate-legacy                      执行一次性历史账号与密钥迁移（输出 JSON 统计，零密钥）
          RoryOrbit --smoke-quota                         对已配置服务执行只读配额自检并打印脱敏摘要表
          RoryOrbit --export-accountpool-json [选项]      导出 AccountPool 兼容 JSON（零密钥，Claude 仅限本地被动归档）
              --max-age <秒>                              缓存最大有效期，默认 240 秒
              --refresh                                   强制在跨进程文件锁保护下执行实时刷新
          RoryOrbit --export-usage-archive [--full]       执行纯本地日志扫描、写出日归档并输出 1 行 JSON 摘要
          RoryOrbit --smoke-usage                         执行纯本地日志扫描并打印脱敏 Token 用量自检表
        """
        print(usage)
    }

    static func runMigrateLegacy() -> Int32 {
        let migrator = LegacyMigrator(keychain: .shared, paths: .liveDefaults)
        let report = migrator.runMigration()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report),
           let json = String(data: data, encoding: .utf8) {
            print(json)
        } else {
            print(report.summaryText)
        }
        fflush(stdout)
        return report.succeeded ? 0 : 1
    }

    static func runSmokeQuota() async -> Int32 {
        let baseRegistry = (try? RegistryData.load()) ?? RegistryData()
        let adapters = AppStore.makeDefaultAdapters(
            keychain: .shared,
            processController: .shared
        )

        struct AccountSmokeDetail: Sendable {
            let account: AccountRecord
            let snapshot: QuotaSnapshot
        }

        struct ProviderSmokeRow: Sendable {
            let provider: ProviderID
            let accountCount: Int
            let liveCount: Int
            let statusLabel: String
            let remainingLabel: String
            let balanceLabel: String
            let windowCount: Int
            let sourceLabel: String
            let details: [AccountSmokeDetail]
        }

        let providers = ProviderID.allCases
        var rowsByProvider: [ProviderID: ProviderSmokeRow] = [:]

        await withTaskGroup(of: ProviderSmokeRow.self) { group in
            for provider in providers {
                let adapter = adapters[provider]
                let initialAccounts = baseRegistry.accounts(for: provider)
                let settings = baseRegistry.settings
                let schemaVersion = baseRegistry.schemaVersion

                group.addTask {
                    guard let adapter else {
                        return ProviderSmokeRow(
                            provider: provider,
                            accountCount: 0,
                            liveCount: 0,
                            statusLabel: "missing-adapter",
                            remainingLabel: "-",
                            balanceLabel: "-",
                            windowCount: 0,
                            sourceLabel: "-",
                            details: []
                        )
                    }

                    // Strictly read-only in-memory registry copy (never mutates registry.json on disk).
                    var scopedRegistry = RegistryData(
                        schemaVersion: schemaVersion,
                        accounts: initialAccounts,
                        settings: settings
                    )
                    let liveId = await adapter.syncLiveAccount(registry: &scopedRegistry)
                    if let liveId {
                        scopedRegistry.setActiveLive(accountId: liveId, for: provider)
                    }

                    var accounts = scopedRegistry.accounts(for: provider)
                    if !provider.supportsMultiAccount {
                        let defaultId = provider.supportsAPIKeyConfig
                            ? "\(provider.rawValue):api"
                            : "\(provider.rawValue):default"
                        if let liveId,
                           liveId != defaultId,
                           accounts.count > 1,
                           accounts.contains(where: { $0.id == liveId }) {
                            accounts.removeAll { $0.id == defaultId && $0.email.isEmpty }
                        }
                        if accounts.isEmpty {
                            accounts = [
                                AccountRecord(
                                    id: defaultId,
                                    provider: provider,
                                    email: "",
                                    displayName: provider.displayName,
                                    plan: provider.supportsAPIKeyConfig ? PlanInfo(kind: .api, displayName: "API") : nil,
                                    addedAt: Date(),
                                    isActiveLive: true
                                )
                            ]
                        }
                    } else {
                        accounts.sort { lhs, rhs in
                            if lhs.isActiveLive != rhs.isActiveLive {
                                return lhs.isActiveLive
                            }
                            if lhs.addedAt != rhs.addedAt {
                                return lhs.addedAt < rhs.addedAt
                            }
                            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
                        }
                    }

                    guard !accounts.isEmpty else {
                        return ProviderSmokeRow(
                            provider: provider,
                            accountCount: 0,
                            liveCount: 0,
                            statusLabel: "no-accounts",
                            remainingLabel: "-",
                            balanceLabel: "-",
                            windowCount: 0,
                            sourceLabel: "-",
                            details: []
                        )
                    }

                    var details: [AccountSmokeDetail] = []
                    for account in accounts {
                        // CRITICAL: Pass exact `isActiveLive` so active Codex refresh tokens are NEVER touched.
                        let snap = await adapter.fetchQuota(for: account, isActiveLive: account.isActiveLive)
                        details.append(AccountSmokeDetail(account: account, snapshot: snap))
                    }

                    let snapshots = details.map(\.snapshot)
                    let liveCount = accounts.filter { $0.isActiveLive }.count
                    let activeIds = Set(accounts.filter { $0.isActiveLive }.map { $0.id })
                    let representative = snapshots.first(where: { activeIds.contains($0.accountId) })
                        ?? snapshots.first(where: { $0.status.isReady })
                        ?? snapshots.first

                    let readyCount = snapshots.filter { $0.status.isReady }.count
                    let statusLabel: String
                    if let rep = representative {
                        let repKind = Self.statusKindString(rep.status)
                        statusLabel = accounts.count > 1 ? "\(repKind) (\(readyCount)/\(accounts.count) ok)" : repKind
                    } else {
                        statusLabel = "none"
                    }

                    let remainingLabel: String
                    if let pct = representative?.primaryRemainingPercent, representative?.status.isReady == true {
                        remainingLabel = "\(pct)%"
                    } else if let anyReadyPct = snapshots.compactMap({ $0.status.isReady ? $0.primaryRemainingPercent : nil }).first {
                        remainingLabel = "\(anyReadyPct)%"
                    } else {
                        remainingLabel = "-"
                    }

                    let balanceLabel: String
                    if let bal = representative?.balance, representative?.status.isReady == true {
                        balanceLabel = AppStore.exactCurrencyString(bal)
                    } else {
                        balanceLabel = "-"
                    }

                    let totalWindows = snapshots.reduce(0) { $0 + $1.windows.count }
                    let sourceLabel = (representative?.sourceLabel.isEmpty == false)
                        ? representative!.sourceLabel
                        : "-"

                    return ProviderSmokeRow(
                        provider: provider,
                        accountCount: accounts.count,
                        liveCount: liveCount,
                        statusLabel: statusLabel,
                        remainingLabel: remainingLabel,
                        balanceLabel: balanceLabel,
                        windowCount: totalWindows,
                        sourceLabel: sourceLabel,
                        details: details
                    )
                }
            }

            for await row in group {
                rowsByProvider[row.provider] = row
            }
        }

        let rule = String(repeating: "-", count: 94)
        let masked = PulsarPrivacy.isEnabled
        func printDetail(_ line: String) {
            print(PulsarPrivacy.text(line, masked: masked))
        }
        print("RoryOrbit \(AppStore.appVersion) — Quota Smoke Summary (sanitized, zero secrets)")
        print(rule)
        print(
            pad("Provider", 13)
                + pad("Accts", 6)
                + pad("Live", 5)
                + pad("Status", 23)
                + pad("Remain", 8)
                + pad("Wins", 6)
                + pad("Balance", 13)
                + "Source"
        )
        print(rule)

        for provider in providers {
            guard let row = rowsByProvider[provider] else { continue }
            printDetail(
                pad(row.provider.displayName, 13)
                    + pad("\(row.accountCount)", 6)
                    + pad("\(row.liveCount)", 5)
                    + pad(row.statusLabel, 23)
                    + pad(row.remainingLabel, 8)
                    + pad("\(row.windowCount)", 6)
                    + pad(row.balanceLabel, 13)
                    + row.sourceLabel
            )
        }
        print(rule)

        // Detailed per-account & per-window breakdown (sanitized, zero secrets)
        print("")
        print("Detailed Accounts & Quota Windows (sanitized, zero secrets)")
        print(rule)
        let now = Date()
        for provider in providers {
            guard let row = rowsByProvider[provider] else { continue }
            print("[\(provider.displayName)]")
            if row.details.isEmpty {
                print("  (no accounts)")
                continue
            }
            for item in row.details {
                let acct = item.account
                let snap = item.snapshot
                let identity = acct.email.isEmpty ? acct.displayName : (masked ? "***" : acct.email)
                let accountSuffix = masked && provider.supportsMultiAccount ? " · \(PulsarPrivacy.accountCode(acct))" : ""
                let liveTag = acct.isActiveLive ? " [LIVE]" : ""
                let planName = (snap.plan ?? acct.plan).map { provider == .codex ? CodexPlan.displayName($0) : $0.displayName } ?? "-"
                let statusStr = Self.statusKindString(snap.status)
                let srcStr = snap.sourceLabel.isEmpty ? "-" : snap.sourceLabel
                printDetail("  - \(identity)\(accountSuffix)\(liveTag) | plan=\(planName) | status=\(statusStr) | source=\(srcStr)")

                if let msg = snap.status.message, !msg.isEmpty {
                    printDetail("      message: \(msg)")
                }

                if snap.windows.isEmpty {
                    if snap.balance == nil && snap.status.isReady {
                        print("      (no windows)")
                    }
                } else {
                    for win in snap.windows {
                        let primaryMark = win.isPrimary ? "*" : " "
                        let durPart = win.windowSeconds.map { " | win=\(Self.compactWindowDuration($0))" } ?? ""
                        let resetPart: String
                        if let resetAt = win.resetAt {
                            let utc = Formatters.formatRFC3339UTC(resetAt)
                            let rel = Formatters.relativeResetString(to: resetAt, now: now)
                            resetPart = " | resetAt=\(utc) (\(rel))"
                        } else {
                            resetPart = " | resetAt=-"
                        }
                        let detailPart: String
                        if let detail = win.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                            detailPart = " | detail=\(detail)"
                        } else {
                            detailPart = ""
                        }
                        printDetail("    \(primaryMark) [\(win.id)] \(win.label): \(win.remainingPercent)% rem\(durPart)\(resetPart)\(detailPart)")
                    }
                }

                if let balance = snap.balance {
                    var balParts: [String] = [
                        "\(AppStore.exactCurrencyString(balance)) (\(balance.currency.uppercased()))",
                    ]
                    if let granted = balance.grantedBalance {
                        balParts.append("granted=\(AppStore.exactCurrencyString(amount: granted, currency: balance.currency))")
                    }
                    if let toppedUp = balance.toppedUpBalance {
                        balParts.append("toppedUp=\(AppStore.exactCurrencyString(amount: toppedUp, currency: balance.currency))")
                    }
                    if let detail = balance.detail?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                        balParts.append("detail=\(detail)")
                    }
                    printDetail("      balance: \(balParts.joined(separator: " | "))")
                }

                if let pace = snap.paceNote?.trimmingCharacters(in: .whitespacesAndNewlines), !pace.isEmpty {
                    printDetail("      pace: \(pace)")
                }
            }
        }
        print(rule)
        fflush(stdout)
        return 0
    }

    private static func compactWindowDuration(_ seconds: Int) -> String {
        if seconds <= 0 { return "\(seconds)s" }
        if seconds % 86_400 == 0 {
            return "\(seconds / 86_400)d"
        }
        if seconds % 3_600 == 0 {
            return "\(seconds / 3_600)h"
        }
        if seconds % 60 == 0 {
            return "\(seconds / 60)m"
        }
        return "\(seconds)s"
    }

    private static func statusKindString(_ status: QuotaStatus) -> String {
        switch status {
        case .loading: return "loading"
        case .ready(_, let stale): return stale ? "ready(stale)" : "ready"
        case .reauthRequired: return "reauthRequired"
        case .unconfigured: return "unconfigured"
        case .failed: return "failed"
        }
    }

    private static func pad(_ text: String, _ width: Int) -> String {
        if text.count >= width {
            return String(text.prefix(max(1, width - 1))) + " "
        }
        return text + String(repeating: " ", count: width - text.count)
    }

    static func runExportAccountPoolJSON(args: [String]) async -> Int32 {
        var maxAgeSeconds: TimeInterval = 240
        var forceRefresh = false
        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "--refresh" {
                forceRefresh = true
                idx += 1
            } else if arg == "--max-age" {
                guard idx + 1 < args.count,
                      let parsed = Double(args[idx + 1]),
                      parsed.isFinite,
                      parsed >= 0 else {
                    fputs("错误: --max-age 需要一个非负数字参数\n", stderr)
                    return 2
                }
                maxAgeSeconds = parsed
                idx += 2
            } else if arg.hasPrefix("--max-age=") {
                let rawVal = String(arg.dropFirst("--max-age=".count))
                guard let parsed = Double(rawVal),
                      parsed.isFinite,
                      parsed >= 0 else {
                    fputs("错误: --max-age 需要一个非负数字参数\n", stderr)
                    return 2
                }
                maxAgeSeconds = parsed
                idx += 1
            } else {
                fputs("未知参数: \(arg)\n", stderr)
                return 2
            }
        }

        do {
            let data = try await AccountPoolExporter.shared.exportJSONData(
                maxAgeSeconds: maxAgeSeconds,
                forceRefresh: forceRefresh
            )
            if let text = String(data: data, encoding: .utf8) {
                print(text)
            } else {
                FileHandle.standardOutput.write(data)
            }
            fflush(stdout)
            return 0
        } catch {
            fputs("导出 AccountPool JSON 失败: \(error.localizedDescription)\n", stderr)
            fflush(stderr)
            return 1
        }
    }

    static func runExportUsageArchive(args: [String]) async -> Int32 {
        var forceFullRescan = false
        for arg in args {
            if arg == "--full" {
                forceFullRescan = true
            } else {
                fputs("未知参数: \(arg)\n", stderr)
                return 2
            }
        }

        let snapshot = await TokenUsageEngine.shared.scanAndExportArchive(forceFullRescan: forceFullRescan)
        let summaryJSON = TokenUsageEngine.formatArchiveExportSummaryJSON(snapshot)
        print(summaryJSON)
        fflush(stdout)
        return 0
    }

    static func runSmokeUsage() async -> Int32 {
        let snapshot = await TokenUsageEngine.shared.scanAndExportArchive(forceFullRescan: false)
        let report = TokenUsageEngine.formatSmokeReport(snapshot)
        print(PulsarPrivacy.text(report, masked: PulsarPrivacy.isEnabled))
        fflush(stdout)
        return 0
    }

    static func handleCLIArgumentsIfPresent() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard !args.isEmpty else { return }

        // Ignore macOS LaunchServices / AppKit system arguments (e.g. -psn_*, -AppleLanguages).
        let userArgs = args.filter { arg in
            if arg.hasPrefix("-psn_") || arg.hasPrefix("-NS") || arg.hasPrefix("-Apple") {
                return false
            }
            return true
        }
        guard let first = userArgs.first else { return }
        let rest = Array(userArgs.dropFirst())

        switch first {
        case "--version", "-v":
            print(versionString)
            fflush(stdout)
            Darwin.exit(0)

        case "--help", "-h":
            printUsage()
            fflush(stdout)
            Darwin.exit(0)

        case "--save-codex-sidebar", "--set-codex-sidebar-primary", "--share-codex-workspace":
            do {
                let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
                    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
                if first == "--share-codex-workspace" {
                    let result = try CodexSharedWorkspace.enable(home:home)
                    print("已为 \(result.owners) 个本机账号启用共享工作区。")
                } else if first == "--set-codex-sidebar-primary" {
                    try CodexSidebarLayout.setCurrentAsPrimary(home: home)
                    print("已将当前 Codex 账号设为侧栏主账号。")
                } else {
                    _ = try CodexSidebarLayout.saveCurrent(home: home)
                    print("已保存当前账号的本机 Codex 侧栏。")
                }
                Darwin.exit(0)
            } catch {
                fputs("保存侧栏失败：\(error.localizedDescription)\n", stderr)
                Darwin.exit(1)
            }

        case "--migrate-legacy":
            let code = runMigrateLegacy()
            Darwin.exit(code)

        case "--smoke-quota":
            Task {
                let code = await runSmokeQuota()
                Darwin.exit(code)
            }
            dispatchMain()

        case "--export-accountpool-json":
            Task {
                let code = await runExportAccountPoolJSON(args: rest)
                Darwin.exit(code)
            }
            dispatchMain()

        case "--export-usage-archive":
            Task {
                let code = await runExportUsageArchive(args: rest)
                Darwin.exit(code)
            }
            dispatchMain()

        case "--smoke-usage":
            Task {
                let code = await runSmokeUsage()
                Darwin.exit(code)
            }
            dispatchMain()

        default:
            if first.hasPrefix("--") {
                fputs("未知参数: \(first)\n", stderr)
                printUsage()
                Darwin.exit(2)
            }
        }
    }
}

// MARK: - GUI Menu Bar AppDelegate

@MainActor
final class RoryOrbitAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private enum StatusItemIconKey: Equatable {
        case hidden
        case provider(ProviderID)
        case pulsarBrand
        case sfSymbol(String, isWarning: Bool)
    }

    private struct StatusItemSnapshot: Equatable {
        let summary: MenuBarSummary
        let iconKey: StatusItemIconKey
    }

    private var store: AppStore!
    private var workspaceObserver: CodexWorkspaceObserver?
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var settingsWindow: NSWindow?
    private var codexDeviceLoginWindow: CodexDeviceLoginWindowController?
    private var storeCancellable: AnyCancellable?
    private var appearanceCancellable: AnyCancellable?
    private var popoverSizeCancellable: AnyCancellable?
    private var displayCancellable: AnyCancellable?
    private var popoverChrome = PopoverSizing.estimatedChrome
    private var tooltipSpeedTask: Task<Void, Never>?
    private var quickMenu: NSMenu!
    private var lastStatusItemSnapshot: StatusItemSnapshot?

    nonisolated override init() {
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let appStore = AppStore()
        self.store = appStore
        self.codexDeviceLoginWindow = CodexDeviceLoginWindowController(store: appStore)
        workspaceObserver = CodexWorkspaceObserver()

        // Use the app appearance for the popover arrow and native controls.
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.appearance = NSApp.appearance
        pop.contentSize = appStore.visiblePopoverSize
        pop.delegate = self
        self.popover = pop

        // SwiftUI updates the visible content. AppKit owns the popover arrow,
        // window chrome and native dialogs, which can outlive a SwiftUI view.
        self.appearanceCancellable = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in PulsarTheme.saved() }
            .prepend(PulsarTheme.saved())
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] theme in self?.applyAppearance(theme) }

        // Configure right-click quick menu
        self.quickMenu = buildQuickMenu()

        // Configure status bar item
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = item
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageLeading
            button.addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                owner: self, userInfo: nil
            ))
        }

        // Observe AppStore changes via Combine to keep status bar summary synced
        let privacyChanges = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .map { _ in PulsarPrivacy.isEnabled }
            .removeDuplicates()
            .map { _ in () }
        self.storeCancellable = appStore.objectWillChange
            .merge(with: appStore.menuBarClockTick, privacyChanges)
            .debounce(for: .milliseconds(60), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusItem()
            }

        // Subscribe to the projected size. Display changes must never rewrite
        // the registry or cause a second write during a drag.
        self.popoverSizeCancellable = appStore.$registry
            .combineLatest(appStore.$popoverLimits)
            .map { registry, limits in limits.visibleSize(for: registry.settings) }
            .removeDuplicates()
            .sink { [weak self] size in self?.syncPopoverContentSize(size) }

        self.displayCancellable = NotificationCenter.default
            .publisher(for: NSWindow.didChangeScreenNotification)
            .filter { [weak self] notification in
                guard let self, let window = notification.object as? NSWindow else { return false }
                return window === self.statusItem.button?.window
                    || window === self.popover.contentViewController?.view.window
            }
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshPopoverLimits() }

        updateStatusItem()
        refreshPopoverLimits()

        // Trigger initial read-only quota refresh shortly after launch (TokenUsageEngine scans in parallel)
        Task { [weak self] in
            await self?.store.refreshAll()
        }
    }

    private func refreshPopoverLimits() {
        let button = statusItem.button
        let window = button?.window
        let anchor = button.flatMap { view in
            window?.convertToScreen(view.convert(view.bounds, to: nil))
        }
        // Menu bar items can be mirrored on several displays. While the
        // popover is open its native window resolves which copy AppKit used.
        let presentedScreen = popover.isShown ? popover.contentViewController?.view.window?.screen : nil
        guard let screen = presentedScreen ?? window?.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let limits = PopoverSizing(visibleFrame: screen.visibleFrame,
                                   anchor: window?.screen === screen ? anchor : nil, chrome: popoverChrome)
        if limits != store.popoverLimits { store.popoverLimits = limits }
    }

    private func syncPopoverContentSize(_ size: NSSize) {
        guard popover.contentSize != size else { return }
        popover.contentSize = size
    }

    private func buildQuickMenu() -> NSMenu {
        let menu = NSMenu(title: "Pulsar")

        let openItem = NSMenuItem(
            title: "打开 Pulsar",
            action: #selector(menuOpenPopover),
            keyEquivalent: ""
        )
        openItem.target = self
        menu.addItem(openItem)

        menu.addItem(NSMenuItem.separator())

        let refreshItem = NSMenuItem(
            title: "刷新全部配额",
            action: #selector(menuRefreshAll),
            keyEquivalent: "r"
        )
        refreshItem.target = self
        menu.addItem(refreshItem)

        let scanTokenItem = NSMenuItem(
            title: "重新扫描本地 Token",
            action: #selector(menuScanTokenUsage),
            keyEquivalent: ""
        )
        scanTokenItem.target = self
        menu.addItem(scanTokenItem)

        menu.addItem(NSMenuItem.separator())

        let checkUpdatesItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(menuCheckForUpdates),
            keyEquivalent: ""
        )
        checkUpdatesItem.target = self
        menu.addItem(checkUpdatesItem)

        let settingsItem = NSMenuItem(
            title: "偏好设置…",
            action: #selector(menuOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(
            title: "退出 Pulsar",
            action: #selector(menuQuit),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    private func resolvedStatusItemIconKey(for summary: MenuBarSummary) -> StatusItemIconKey {
        if summary.symbol.isEmpty {
            return .hidden
        }
        if let provider = summary.providerKind {
            return .provider(provider)
        }
        if summary.symbol == "sparkles" {
            return .pulsarBrand
        }
        return .sfSymbol(summary.symbol, isWarning: summary.isWarning)
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button, let store else { return }
        let summary = store.menuBarSummaryDetail()
        let iconKey = resolvedStatusItemIconKey(for: summary)
        let snapshot = StatusItemSnapshot(summary: summary, iconKey: iconKey)

        if lastStatusItemSnapshot == snapshot {
            return
        }
        lastStatusItemSnapshot = snapshot

        switch iconKey {
        case .hidden:
            button.image = nil
            button.imagePosition = .noImage

        case .provider(let provider):
            if let officialImage = ProviderBrandIcon.menuBarImage(for: provider, size: 15) {
                button.image = officialImage
                button.imagePosition = summary.title.isEmpty ? .imageOnly : .imageLeading
            } else {
                button.image = nil
                button.imagePosition = .noImage
            }

        case .pulsarBrand:
            if let pulsarImage = ProviderBrandIcon.pulsarMenuBarImage(size: 15) {
                button.image = pulsarImage
                button.imagePosition = summary.title.isEmpty ? .imageOnly : .imageLeading
            } else {
                button.image = nil
                button.imagePosition = .noImage
            }

        case .sfSymbol(let symbolName, let isWarning):
            if let baseImage = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Pulsar") {
                let configuredImage: NSImage?
                if isWarning {
                    let sizeConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                    let colorConfig = NSImage.SymbolConfiguration(paletteColors: [.systemOrange])
                    configuredImage = baseImage.withSymbolConfiguration(sizeConfig.applying(colorConfig))
                    configuredImage?.isTemplate = false
                } else {
                    let sizeConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
                    configuredImage = baseImage.withSymbolConfiguration(sizeConfig)
                    configuredImage?.isTemplate = true
                }
                button.image = configuredImage ?? baseImage
                button.imagePosition = summary.title.isEmpty ? .imageOnly : .imageLeading
            } else {
                button.image = nil
                button.imagePosition = .noImage
            }
        }

        if summary.title.isEmpty {
            button.title = ""
            button.attributedTitle = NSAttributedString(string: "")
        } else {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            ]
            if summary.isWarning {
                attrs[.foregroundColor] = NSColor.systemOrange
            }
            let leadingGap = button.image == nil ? "" : " "
            button.attributedTitle = NSAttributedString(string: "\(leadingGap)\(summary.title)", attributes: attrs)
        }

        button.toolTip = summary.tooltip
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            if popover.isShown {
                popover.performClose(sender)
            }
            quickMenu.popUp(
                positioning: nil,
                at: NSPoint(x: 0, y: sender.bounds.height + 4),
                in: sender
            )
            return
        }

        togglePopover(sender)
    }

    @objc(mouseEntered:) private func statusItemMouseEntered(_ event: NSEvent) {
        updateStatusItem()
        guard !store.needsLiveTokenSpeed else { return }
        tooltipSpeedTask?.cancel()
        tooltipSpeedTask = Task(priority: .utility) { [weak self] in
            // A brief pass across the status bar should not wake the local log sampler.
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let store = self?.store,
                  !store.isScanningTokenUsage, !store.needsLiveTokenSpeed else { return }
            await store.refreshLiveTokenSpeed(onlyPublishIfChanged: true)
        }
    }

    @objc(mouseExited:) private func statusItemMouseExited(_ event: NSEvent) {
        tooltipSpeedTask?.cancel()
        tooltipSpeedTask = nil
    }

    private func applyAppearance(_ theme: PulsarTheme) {
        NSApp.appearance = theme.appearance
        popover.appearance = theme.appearance
        popover.contentViewController?.view.layer?.backgroundColor = theme.background.cgColor
        settingsWindow?.appearance = theme.appearance
        settingsWindow?.backgroundColor = theme.background
    }

    private func showPopover(from button: NSStatusBarButton, triggerStaleRefresh: Bool = true) {
        refreshPopoverLimits()
        if popover.contentViewController == nil {
            let controller = NSHostingController(rootView: MenuBarView(
                store: store,
                onOpenSettings: { [weak self] in self?.openSettingsWindow() }
            ))
            // AppKit gets a single, explicit content size. An intrinsic size
            // from the previous SwiftUI layout would fight a shrinking drag.
            controller.sizingOptions = []
            controller.view.wantsLayer = true
            controller.view.layer?.backgroundColor = PulsarTheme.saved().background.cgColor
            popover.contentViewController = controller
        }
        syncPopoverContentSize(store.visiblePopoverSize)
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()

        if triggerStaleRefresh {
            Task { @MainActor [weak self] in
                guard let self, let store = self.store else { return }
                let settings = store.registry.settings
                if settings.refreshOnMenuOpen || settings.refreshCadence == .onMenuOpen {
                    store.refreshStaleQuotasIfNeeded(maxAgeSeconds: 45)
                } else {
                    store.checkAndRefreshExpiredResetWindows()
                }
            }
        }
    }

    func popoverDidShow(_ notification: Notification) {
        if let view = popover.contentViewController?.view, let window = view.window,
           !view.bounds.isEmpty {
            let chrome = CGSize(width: window.frame.width - view.bounds.width,
                                height: window.frame.height - view.bounds.height)
            if chrome.width >= 0, chrome.height > 0 { popoverChrome = chrome }
        }
        refreshPopoverLimits()
        syncPopoverContentSize(store.visiblePopoverSize)
        store.setPopoverVisible(true)
    }

    func popoverDidClose(_ notification: Notification) {
        store.setPopoverVisible(false)
        popover.contentViewController = nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        settingsWindow = nil
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopover(from: sender)
        }
    }

    func openSettingsWindow() {
        refreshPopoverLimits()
        if popover.isShown {
            popover.performClose(nil)
        }

        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 568, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Pulsar · 偏好设置"
        window.appearance = NSApp.appearance
        window.backgroundColor = PulsarTheme.saved().background
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 540, height: 520)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: SettingsView(store: store)
        )
        window.center()

        self.settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func menuOpenPopover() {
        guard let button = statusItem?.button else { return }
        if !popover.isShown {
            showPopover(from: button)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    @objc private func menuScanTokenUsage() {
        Task { [weak self] in
            await self?.store.refreshTokenUsage()
        }
    }

    @objc private func menuRefreshAll() {
        Task { [weak self] in
            await self?.store.refreshAll()
        }
    }

    @objc private func menuCheckForUpdates() {
        Task { @MainActor [weak self] in
            guard let self, let store = self.store else { return }
            await store.checkForUpdates(userInitiated: true)
            if let settingsWindow = self.settingsWindow, settingsWindow.isVisible {
                NSApp.activate(ignoringOtherApps: true)
                settingsWindow.makeKeyAndOrderFront(nil)
            } else if let button = self.statusItem?.button {
                if case .upToDate = store.updatePhase, store.selectedPopoverTab != .quota {
                    store.selectPopoverTab(.quota)
                }
                if !self.popover.isShown {
                    self.showPopover(from: button, triggerStaleRefresh: false)
                } else {
                    NSApp.activate(ignoringOtherApps: true)
                    self.popover.contentViewController?.view.window?.makeKey()
                }
            }
        }
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}

// MARK: - Process Entry Point

CLIRunner.handleCLIArgumentsIfPresent()

let app = NSApplication.shared
app.appearance = PulsarTheme.saved().appearance
let appDelegate = RoryOrbitAppDelegate()
app.delegate = appDelegate
app.run()
