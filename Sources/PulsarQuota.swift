import SwiftUI

enum PulsarQuota {
    /// Additional and review budgets must not displace the main Codex windows.
    static func codexMain(_ windows: [QuotaWindow]) -> [QuotaWindow] {
        let main = windows.filter {
            let key = $0.id.lowercased()
            return !key.hasPrefix("add_") && !key.hasPrefix("code_review_")
        }
        return main.isEmpty ? windows : main
    }

    static func focus(_ windows: [QuotaWindow], provider: ProviderID,
                      pool: AntigravityPoolPreference) -> QuotaWindow? {
        if provider == .antigravity {
            let matches = windows.filter { pool == .autoLowest || $0.antigravityPoolKind == pool }
            return (matches.isEmpty ? windows : matches).min { lhs, rhs in
                if lhs.remainingFraction != rhs.remainingFraction { return lhs.remainingFraction < rhs.remainingFraction }
                if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
                return (lhs.resetAt ?? .distantFuture) < (rhs.resetAt ?? .distantFuture)
            }
        }
        let core = provider == .codex ? codexMain(windows) : windows
        return core.first(where: \.isPrimary) ?? core.first
    }

    static func expired(_ window: QuotaWindow) -> Bool {
        window.detail == ClaudeProvider.resetElapsedDetailMessage
    }

    static func isSpend(_ balance: BalanceInfo) -> Bool {
        balance.detail?.hasPrefix("按量付费已消费") == true
    }
}

/// Use the same meter and the same remaining-vs-used setting for the current
/// account, comparison rows, and providers that expose a single main budget.
struct PulsarWindowReading: View {
    let window: QuotaWindow
    let title: String
    let reset: String
    let tooltip: String
    let showRemaining: Bool
    let warning: Double
    let highlighted: Bool
    let compact: Bool
    let size: AccountCardSize

    var body: some View {
        let expired = PulsarQuota.expired(window)
        let low = window.remainingFraction <= warning && !expired
        let value = Formatters.percentString(remainingFraction: window.remainingFraction, showRemaining: showRemaining)
        let fraction = showRemaining ? window.remainingFraction : 1 - window.remainingFraction
        let text = PulsarInk.ink
        let secondary = PulsarInk.muted
        let alarm = PulsarInk.amber
        let short = window.cadence == .fiveHour || window.cadence == .daily
        let normal = highlighted ? (short ? PulsarInk.mint : PulsarInk.sky) : (short ? PulsarInk.positive : PulsarInk.blue)
        let label = "\(title) \(showRemaining ? "剩余" : "已用")"
        return VStack(alignment: .leading, spacing: size.points(highlighted ? 5 : 3)) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: label).font(.system(size: size.font(highlighted ? 11 : 10), weight: .medium))
                    .foregroundColor(secondary).lineLimit(1).minimumScaleFactor(0.82)
                Spacer(minLength: 0)
                if low {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: size.font(9))).foregroundColor(alarm).accessibilityLabel("余量低")
                }
                Text(expired ? "待更新" : value)
                    .font(.system(size: size.font(expired ? 11 : highlighted ? (compact ? 20 : 23) : 13), weight: .semibold))
                    .monospacedDigit().foregroundColor(low || expired ? alarm : text)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            if expired {
                Text("已过重置时间").font(.system(size: size.font(10))).foregroundColor(secondary)
            } else {
                PulsarMeter(fraction: fraction, color: low ? alarm : normal, height: size.points(highlighted ? 6 : 4),
                            highlighted: highlighted, divisions: highlighted ? 10 : 0)
                if !reset.isEmpty {
                    Text(reset).font(.system(size: size.font(10))).monospacedDigit().foregroundColor(secondary)
                        .lineLimit(1).minimumScaleFactor(0.82)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(expired ? ClaudeProvider.resetElapsedDetailMessage : tooltip)
        .accessibilityElement(children: .combine)
    }
}

struct PulsarBalanceReading: View {
    let balance: BalanceInfo
    let note: String?
    let extraDetail: String?
    let size: AccountCardSize

    var body: some View {
        let spend = PulsarQuota.isSpend(balance)
        let title = spend ? "按量已消费" : "账户余额"
        let unavailable = note?.contains("不可用") == true || (!spend && balance.totalBalance <= 0)
        VStack(alignment: .leading, spacing: size.points(9)) {
            HStack {
                Text(title).font(.system(size: size.font(11), weight: .medium)).fixedSize().foregroundStyle(PulsarInk.muted)
                Spacer()
                if let note, !note.isEmpty {
                    Text(verbatim: note).font(.system(size: size.font(10.5), weight: .medium))
                        .foregroundStyle(unavailable ? PulsarInk.amber : PulsarInk.mint)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(AppStore.exactCurrencyString(balance))
                    .font(.system(size: size.font(30), weight: .semibold)).monospacedDigit()
                    .foregroundColor(unavailable ? PulsarInk.amber : PulsarInk.ink)
                    .lineLimit(1).minimumScaleFactor(0.65)
                Text(balance.currency.uppercased()).foregroundStyle(PulsarInk.muted).font(.system(size: size.font(12))).fixedSize()
            }
            if let paid = balance.toppedUpBalance, let gift = balance.grantedBalance, paid >= 0, gift >= 0, paid + gift > 0 {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        PulsarInk.sky.frame(width: proxy.size.width * (paid / (paid + gift)))
                        PulsarInk.mint
                    }.clipShape(Capsule())
                }.frame(height: size.points(6)).accessibilityHidden(true)
            }
            HStack(spacing: 10) {
                if let paid = balance.toppedUpBalance { component("充值", paid, PulsarInk.sky) }
                if let gift = balance.grantedBalance { component("赠金", gift, PulsarInk.mint) }
            }
            if let extraDetail {
                Text(verbatim: extraDetail).font(.system(size: size.font(11))).foregroundStyle(PulsarInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 13).padding(.vertical, size.points(13))
        .frame(maxWidth: .infinity, alignment: .leading).pulsarReadout()
    }

    private func component(_ label: String, _ amount: Double, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).foregroundStyle(PulsarInk.muted)
            Text(AppStore.exactCurrencyString(amount: amount, currency: balance.currency))
                .monospacedDigit().fontWeight(.semibold)
        }
        .font(.system(size: size.font(11))).lineLimit(1).minimumScaleFactor(0.78)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum PulsarAccountOrder: String, CaseIterable {
    case automatic = "默认顺序"
    case remaining = "余量从高到低"
    case reset = "即将重置优先"

    struct Entry {
        let account: AccountRecord
        let remaining: Double?
        let reset: Date?

        init(account: AccountRecord, snapshot: QuotaSnapshot?, settings: AccountCardConfig,
             pool: AntigravityPoolPreference, now: Date) {
            self.account = account
            guard let snapshot, snapshot.status.isReady, !snapshot.status.isStale else {
                remaining = nil; reset = nil
                return
            }
            let windows = account.provider == .codex ? PulsarQuota.codexMain(snapshot.windows) : snapshot.windows
            let visible = windows.filter {
                if account.provider == .antigravity && pool != .autoLowest && pool != $0.antigravityPoolKind { return false }
                if $0.cadence == .fiveHour && !settings.showFiveHour { return false }
                if $0.cadence == .weekly && !settings.showWeekly { return false }
                return !PulsarQuota.expired($0)
            }
            remaining = visible.map(\.remainingFraction).min()
            reset = visible.compactMap(\.resetAt).filter { $0 > now }.min()
        }
    }

    func ordered(_ entries: [Entry]) -> [AccountRecord] {
        switch self {
        case .automatic: return entries.map(\.account)
        case .remaining: return entries.sorted { ($0.remaining ?? -1) > ($1.remaining ?? -1) }.map(\.account)
        case .reset: return entries.sorted { ($0.reset ?? .distantFuture) < ($1.reset ?? .distantFuture) }.map(\.account)
        }
    }
}

extension ProviderID {
    var tokenClient: TokenClientID {
        switch self {
        case .antigravity: return .antigravity
        case .codex: return .codex
        case .claude: return .claude
        case .grok: return .grok
        case .cursor: return .cursor
        case .kimi: return .kimi
        case .deepseek: return .dsh
        }
    }
}
