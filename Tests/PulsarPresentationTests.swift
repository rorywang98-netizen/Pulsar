import Foundation

func verifyPulsarPresentation(_ expect: (Bool, String) -> Void) {
    let examples = [
        ("North <person.name+lab@example.com> / blue@example.net", "North <***> / ***"),
        ("*** · 12A6EF", "*** · 12A6EF"),
        ("“工作邮箱” <用户@示例.测试>", "“工作邮箱” <***>"),
        ("provider <local@internal>", "provider <***>"),
        ("<\"test account\"@[127.0.0.1]>", "<***>"),
        ("09:41 · 正在同步", "09:41 · 正在同步"),
    ]
    for (raw, masked) in examples {
        expect(PulsarPrivacy.text(raw, masked: true) == masked, "privacy covers synthetic label")
        expect(PulsarPrivacy.text(raw, masked: false) == raw, "explicit reveal preserves display")
    }
    let first = AccountRecord(id: "synthetic-001", provider: .codex, email: "alpha@example.com", displayName: "North")
    var alias = first
    alias.email = "changed@example.net"
    let second = AccountRecord(id: "synthetic-002", provider: .codex, email: "bravo@example.com", displayName: "North")
    let emailName = AccountRecord(id: "synthetic-003", provider: .codex, email: "echo@example.com", displayName: "Echo@Example.com")
    expect(PulsarPrivacy.accountCode(first) == PulsarPrivacy.accountCode(alias), "short identity survives email metadata edits")
    expect(PulsarPrivacy.accountCode(first) != PulsarPrivacy.accountCode(second), "similar names remain distinguishable")
    expect(PulsarPrivacy.accountCode(first).count == 6, "short account identifier has six hex digits")
    expect(PulsarPrivacy.accountName(emailName, masked: true) == "***", "email-as-name stays fully masked")
    expect(PulsarPrivacy.accountName(emailName, masked: false) == "Echo@Example.com", "display-case preserved when visible")
    // Sunday 6 December ends a week whose Monday is still in November.
    let weeks = TokenAnalyticsStyle.buildHeatmapWeeks(from: [
        TokenDailyPoint(date: "2026-11-23", totals: .zero),
        TokenDailyPoint(date: "2026-11-30", totals: .zero),
        TokenDailyPoint(date: "2026-12-06", totals: .zero)
    ])
    expect(TokenAnalyticsStyle.monthHeaderLabel(for: 1, weeks: weeks, minColumnGap: 1) == "12月", "month boundary visible in its first calendar week")
    expect(TokenAnalyticsStyle.monthHeaderLabel(for: -1, weeks: weeks).isEmpty, "invalid month label column is safe")
}
