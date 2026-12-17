import Foundation

func verifyPulsarDashboard(_ expect: (Bool, String) -> Void) {
    let now = Date(timeIntervalSince1970: 1_797_000_000)
    let short = QuotaWindow(id: "5h", label: "5小时", remainingFraction: 0.3, resetAt: now.addingTimeInterval(600),
                            windowSeconds: 18_000, isPrimary: true)
    let weekly = QuotaWindow(id: "weekly", label: "本周", remainingFraction: 0.95, resetAt: now.addingTimeInterval(9_000),
                             windowSeconds: 604_800)
    let review = QuotaWindow(id: "code_review_weekly", label: "代码审查 · 本周", remainingFraction: 0.01)
    let extra = QuotaWindow(id: "add_other_5h", label: "附加 · 5小时", remainingFraction: 0)
    let base = [review, short, weekly, extra]
    expect(PulsarQuota.codexMain(base) == [short, weekly], "Review and extra budgets don't replace main Codex limits")
    expect(PulsarQuota.codexMain([review]) == [review], "Extra-only account keeps its real windows")
    expect(PulsarQuota.focus([review, weekly, extra], provider: .codex, pool: .autoLowest) == weekly,
           "Hidden short quota preserves the weekly focus")
    let gemini = QuotaWindow(id: "gemini_5h", label: "Gemini · 5小时", remainingFraction: 0.93, isPrimary: true)
    let claude = QuotaWindow(id: "claude_weekly", label: "Claude / GPT · 周", remainingFraction: 0.22)
    let argon = QuotaWindow(id: "argon_5h", label: "Argon · 5小时", remainingFraction: 0.72)
    for (pool, focus) in [(AntigravityPoolPreference.autoLowest, claude), (.gemini, gemini), (.argon, argon), (.claude, claude)] {
        expect(PulsarQuota.focus([gemini, claude, argon], provider: .antigravity, pool: pool) == focus,
               "Selected pool \(pool) drives the first row")
    }
    var elapsed = short
    elapsed.detail = ClaudeProvider.resetElapsedDetailMessage
    expect(PulsarQuota.expired(elapsed) && !PulsarQuota.expired(short), "Elapsed local Claude values are not current readings")
    let paid = BalanceInfo(currency: "USD", totalBalance: 8, detail: "按量付费已消费 $8.00 (无上限)")
    let credit = BalanceInfo(currency: "USD", totalBalance: 45, detail: "套餐剩余 $45.00 · 按量付费已消费 $8.00")
    expect(PulsarQuota.isSpend(paid) && !PulsarQuota.isSpend(credit), "Cursor spend and remaining budget stay distinct")
    expect(ProviderID.deepseek.tokenClient == .dsh && Set(ProviderID.allCases.map(\.tokenClient)).count == 7,
           "Each provider links to a distinct local client")
    func entry(_ id: String, _ windows: [QuotaWindow], showShort: Bool = true, stale: Bool = false) -> PulsarAccountOrder.Entry {
        let account = AccountRecord(id: id, provider: .codex, email: "", displayName: id)
        let quota = QuotaSnapshot(provider: .codex, accountId: id, windows: windows,
                                  status: .ready(fetchedAt: now, stale: stale), sourceLabel: "test")
        return .init(account: account, snapshot: quota, settings: AccountCardConfig(showFiveHour: showShort), pool: .autoLowest, now: now)
    }
    let sample = [entry("missing", []), entry("short", base), entry("weekly", base, showShort: false), entry("stale", base, stale: true)]
    expect(PulsarAccountOrder.automatic.ordered(sample).map(\.id) == ["missing", "short", "weekly", "stale"], "Keep default ordering intact")
    expect(PulsarAccountOrder.remaining.ordered(sample).map(\.id) == ["weekly", "short", "missing", "stale"], "Respect hidden windows and rank stale data last")
    expect(PulsarAccountOrder.reset.ordered(sample).map(\.id) == ["short", "weekly", "missing", "stale"], "Next reset sort respects visible windows")
    let totals = TokenComponentTotals(totalTokens: 100, outputTokens: 14, cacheReadTokens: 60, cacheWriteTokens: 6,
                                      reasoningTokens: 9, estimatedCostUSD: 0.54, messageCount: 3)
    expect(TokenOrder.allCases.map { $0.measure(totals) } == [100, 0.54, 14, 20, 3], "Ranking dimensions use independent measures")
    expect(TokenOrder.shareText(nil) == "—" && TokenOrder.shareText(0.0001) == "<0.1%", "Missing and small shares differ")
    let project = TokenProjectBreakdown(id: "local", projectName: "Studio", pathDisplay: "~/test/alpha@example.org",
                                        clients: [.antigravity], totals: totals, shareOfTokens: 1, lastActiveDate: "2026-12-13")
    let row = TokenBreakdownRow(project: project, masked: true)
    expect(row.matches("studio") && row.matches("AGY") && row.matches("test"), "Search names, client aliases and paths")
    expect(!row.matches("alpha") && !row.path.contains("@"), "Search never reveals masked email fields")
}
