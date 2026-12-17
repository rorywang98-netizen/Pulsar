import AppKit
import SwiftUI

struct PreviewError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

let panes: [String: PulsarSettingsPane] = ["general": .general, "menubar": .menuBar, "layout": .layout, "providers": .providers, "migration": .migration]
let primaryScenes = ProviderID.allCases.map(\.rawValue) + ["token", "general", "menubar", "layout", "providers", "migration"]
let extraScenes = ["quota-options", "token-day", "codex-compact", "token-history", "token-models", "onboarding", "claude-stale", "grok-login", "cursor-spend", "token-empty", "token-client"]
struct Options {
    var output: URL
    var menu = NSSize(width: 390, height: 620)
    var settings = NSSize(width: 568, height: 620)
    var cardScale = AccountCardSize.standard
    var scenes = primaryScenes
    var schemes: [ColorScheme] = [.light, .dark]

    init(_ args: [String]) throws {
        output = URL(fileURLWithPath: args[2], isDirectory: true).appendingPathComponent("pulsar-previews-\(UUID().uuidString)")
        var arguments = args.dropFirst(3).makeIterator()
        while let flag = arguments.next() {
            guard let value = arguments.next() else { throw PreviewError("Missing value for \(flag)") }
            switch flag {
            case "--output": output = URL(fileURLWithPath: value, isDirectory: true)
            case "--scene":
                scenes = value == "all" ? primaryScenes : value.components(separatedBy: ",")
                for name in scenes where !(primaryScenes + extraScenes).contains(name) { throw PreviewError("Unknown scene \(name)") }
            case "--scheme":
                switch value {
                case "light": schemes = [.light]
                case "dark": schemes = [.dark]
                case "both": schemes = [.light, .dark]
                default: throw PreviewError("Invalid scheme \(value)")
                }
            case "--card-size":
                guard let percent = Double(value), AccountCardSize.range.contains(percent / 100) else {
                    throw PreviewError("Card size must be 85 to 135 percent")
                }
                cardScale = percent / 100
            case "--size", "--settings-size":
                let components = value.lowercased().components(separatedBy: "x")
                guard components.count == 2, let w = Int(components[0]), let h = Int(components[1]),
                      (flag == "--size" ? (320...4096).contains(w) && (360...4096).contains(h)
                        : (540...2400).contains(w) && (490...2400).contains(h))
                else { throw PreviewError("Invalid \(flag) \(value)") }
                if flag == "--size" { menu = NSSize(width: w, height: h) }
                else { settings = NSSize(width: w, height: h) }
            default: throw PreviewError("Unknown option \(flag)")
            }
        }
    }
}

@MainActor
func render(_ scene: String, store: AppStore, options: Options, scheme: ColorScheme) throws {
    var size = panes[scene] == nil ? options.menu : options.settings
    // Make the requested offscreen surface independent of the development monitor.
    store.popoverLimits = PopoverSizing(visibleFrame: CGRect(x: 0, y: 0, width: max(1600, size.width + 40), height: max(1200, size.height + 40)))
    UserDefaults.standard.set(options.cardScale, forKey: AccountCardSize.key)
    let theme: PulsarTheme = scheme == .dark ? .black : .light
    UserDefaults.standard.set(theme.rawValue, forKey: PulsarTheme.preferenceKey)
    let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    NSApplication.shared.appearance = appearance
    let view: AnyView
    if let pane = panes[scene] {
        PulsarSettingsNavigation.shared.selection = pane
        view = AnyView(SettingsView(store: store))
    } else {
        store.registry.settings.popoverWidth = size.width
        store.registry.settings.popoverHeight = size.height
        store.registry.settings.selectedProvider = ProviderID(rawValue: scene) ?? .codex
        store.selectedPopoverTab = scene.hasPrefix("token") ? .tokenUsage : .quota
        if scene == "token-day" {
            store.registry.settings.tokenDashboardCards.orderedCards = [.kpiGrid, .deepBreakdown, .dailyTrend, .liveSpeed, .heatmap]
            store.tokenUsageDateSelection = .preset(.today)
        }
        if scene == "codex-compact" {
            store.registry.settings.accountCardConfig = AccountCardConfig(showFiveHour: false, showWeekly: true,
                showResetFootnote: false, showSourceBadge: false, compactDensity: true)
        }
        if scene == "token-history" {
            store.registry.settings.tokenDashboardCards.orderedCards = [.heatmap, .dailyTrend]
            store.tokenUsageDateSelection = .preset(.days7)
        }
        if scene == "token-models" { store.registry.settings.tokenDashboardCards.orderedCards = [.deepBreakdown] }
        if scene == "claude-stale" || scene == "grok-login" || scene == "cursor-spend" {
            let provider: ProviderID = scene == "claude-stale" ? .claude : (scene == "grok-login" ? .grok : .cursor)
            store.registry.settings.selectedProvider = provider
            if var snap = store.primarySnapshot(for: provider) {
                if provider == .claude {
                    snap.status = .ready(fetchedAt: Date().addingTimeInterval(-86_400), stale: true)
                    snap.windows[0].detail = ClaudeProvider.resetElapsedDetailMessage
                    snap.windows[0].remainingFraction = 1
                    snap.windows[0].resetAt = nil
                } else if provider == .grok {
                    snap.status = .reauthRequired("请重新登录 Grok CLI")
                    snap.windows = []
                } else {
                    snap.balance = BalanceInfo(currency: "USD", totalBalance: 8, detail: "按量付费已消费 $8.00 (无上限)")
                }
                store.snapshots[AppStore.snapshotKey(provider: provider, accountId: snap.accountId)] = snap
            }
        }
        if scene == "token-empty" || scene == "token-client" {
            store.tokenClientFilter = scene == "token-empty" ? .dsh : .codex
            store.tokenUsageDateSelection = .preset(.days7)
            store.registry.settings.tokenDashboardCards.orderedCards = [.kpiGrid, .deepBreakdown, .dailyTrend, .liveSpeed, .heatmap]
        }
        if scene == "onboarding" {
            store.registry.accounts.removeAll { $0.provider == .codex }
            store.operationBanner = "尚未导入 Codex 账号"
            store.operationBannerIsError = true
        }
        let menu = MenuBarView(store: store, onOpenSettings: {}, onQuit: {})
        if scene == "quota-options" {
            view = AnyView(menu.quotaCustomizePopoverView)
            let ideal = NSHostingView(rootView: view).fittingSize
            size = NSSize(width: ceil(ideal.width), height: ceil(ideal.height))
        } else {
            view = AnyView(menu)
        }
    }
    let bounds = NSRect(origin: .zero, size: size)
    let root = view.frame(width: size.width, height: size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, scheme)
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = appearance
    window.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: root)
    window.contentView = host
    host.frame = bounds
    defer { window.contentView = nil; window.close() }
    // Give AppKit-backed controls, tab selection and SwiftUI preferences a layout pass without displaying the window.
    // Quota bars use an explicit onAppear spring. Let that settle before caching their pixels.
    for _ in 0..<(panes[scene] == nil ? 13 : 3) {
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.035))
    }
    guard host.bounds.size == size, let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else {
        throw PreviewError("Unexpected native view size for \(scene): \(host.bounds)")
    }
    host.cacheDisplay(in: bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]), png.count > 2000 else {
        throw PreviewError("Cannot render \(scene)")
    }
    let name = "\(scene)-\(Int(size.width))x\(Int(size.height))-\(scheme == .dark ? "dark" : "light").png"
    let url = options.output.appendingPathComponent(name)
    try png.write(to: url, options: .atomic)
    print(url.path)
    fflush(stdout)
}

@MainActor
func runPreview() throws {
    let args = CommandLine.arguments
    guard args.count >= 3 else { throw PreviewError("Use scripts/preview-pulsar.sh") }
    let home = URL(fileURLWithPath: args[1], isDirectory: true).resolvingSymlinksInPath()
    let fm = FileManager.default
    guard home == fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath(),
          home.lastPathComponent == "home", home.deletingLastPathComponent().lastPathComponent.hasPrefix("pulsar-render."),
          fm.fileExists(atPath: home.path), try fm.contentsOfDirectory(atPath: home.path).isEmpty else {
        throw PreviewError("Could not isolate the preview home")
    }
    let options = try Options(args)
    let defaults = UserDefaults.standard
    let keys = [PulsarTheme.preferenceKey, AccountCardSize.key, PulsarPrivacy.preferenceKey]
    let original = keys.map { defaults.object(forKey: $0) }
    defer {
        for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) }
    }
    defaults.set(true, forKey: PulsarPrivacy.preferenceKey)
    try fm.createDirectory(at: options.output, withIntermediateDirectories: true)
    NSApplication.shared.setActivationPolicy(.prohibited)
    let now = Date()
    for scheme in options.schemes {
        for scene in options.scenes {
            try autoreleasepool {
                let store = try previewStore(home: home, now: now)
                try render(scene, store: store, options: options, scheme: scheme)
            }
        }
    }
}

Task { @MainActor in
    do { try runPreview(); exit(0) }
    catch { fputs("Pulsar preview: \(error)\n", stderr); exit(1) }
}
RunLoop.main.run()
