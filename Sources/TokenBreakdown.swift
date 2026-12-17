import SwiftUI

enum TokenOrder: String, CaseIterable {
    case tokens = "Token 总量"
    case cost = "API 估值"
    case output = "输出"
    case input = "未缓存输入"
    case messages = "消息数"

    func measure(_ totals: TokenComponentTotals) -> Double {
        switch self {
        case .tokens: return Double(totals.totalTokens)
        case .cost: return totals.estimatedCostUSD
        case .output: return Double(totals.outputTokens)
        case .input: return Double(totals.uncachedInputTokens)
        case .messages: return Double(totals.messageCount)
        }
    }

    func formatted(_ totals: TokenComponentTotals) -> String {
        switch self {
        case .tokens: return TokenFormatters.compactTokens(totals.totalTokens)
        case .cost: return TokenFormatters.usd(totals.estimatedCostUSD)
        case .output: return TokenFormatters.compactTokens(totals.outputTokens)
        case .input: return TokenFormatters.compactTokens(totals.uncachedInputTokens)
        case .messages: return TokenAnalyticsStyle.compactCount(totals.messageCount)
        }
    }

    static func shareText(_ ratio: Double?) -> String {
        guard let ratio, ratio.isFinite else { return "—" }
        if ratio > 0 && ratio < 0.001 { return "<0.1%" }
        return TokenFormatters.percent(ratio)
    }
}

/// A single set of numeric columns for both models and projects. No raw
/// identifier is used as a visible string, search key, tooltip or AX label.
struct TokenBreakdownRow: Identifiable {
    let id: String
    let name: String
    let path: String
    let clients: [TokenClientID]
    let lastActive: String
    let totals: TokenComponentTotals
    let average: Double?

    init(model: TokenModelBreakdown, speed: LiveTokenSpeedSnapshot, masked: Bool) {
        id = "model:" + model.id
        name = PulsarPrivacy.text(model.modelId, masked: masked)
        path = ""
        clients = [model.client]
        lastActive = ""
        totals = model.totals
        average = speed.speedStat(for: model.client, modelId: model.modelId)?.averageOutputTokPerSec
    }

    init(project: TokenProjectBreakdown, masked: Bool) {
        id = "project:" + project.id
        name = PulsarPrivacy.text(project.projectName, masked: masked)
        // Slash is valid inside an email prefix. Treat path segments separately
        // so masking one directory does not swallow its searchable ancestors.
        path = project.pathDisplay.components(separatedBy: "/").map {
            PulsarPrivacy.text($0, masked: masked)
        }.joined(separator: "/")
        clients = project.clients
        lastActive = project.lastActiveDate
        totals = project.totals
        average = nil
    }

    func matches(_ search: String) -> Bool {
        search.isEmpty || name.localizedCaseInsensitiveContains(search)
            || path.localizedCaseInsensitiveContains(search)
            || clients.contains { $0.displayName.localizedCaseInsensitiveContains(search) || $0.shortName.localizedCaseInsensitiveContains(search) }
    }

    var source: String {
        clients.isEmpty ? "未识别" : clients.map(\.shortName).joined(separator: " / ")
    }
}

struct TokenBreakdown: View {
    typealias Tab = TokenUsagePopoverView.BreakdownTab
    let summary: TokenRangeSummary
    let speed: LiveTokenSpeedSnapshot
    let width: CGFloat
    let compact: Bool
    let masked: Bool
    @Binding var tab: Tab
    @State private var order = TokenOrder.tokens
    @State private var expanded: String?
    @State private var showAll = false
    @State private var showSearch = false
    @State private var query = ""
    @FocusState private var searching: Bool

    private var rows: [TokenBreakdownRow] {
        switch tab {
        case .models: return summary.byModel.map { TokenBreakdownRow(model: $0, speed: speed, masked: masked) }
        case .projects: return summary.byProject.map { TokenBreakdownRow(project: $0, masked: masked) }
        }
    }

    private var firstWidth: CGFloat { width < 410 ? 51 : 67 }
    private var lastWidth: CGFloat { width < 410 ? 65 : 83 }
    private var firstColumn: TokenOrder { order == .cost ? .tokens : order }
    private var secondColumn: TokenOrder { .cost }

    var body: some View {
        let entries = rows
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = entries.filter { $0.matches(search) }.sorted { order.measure($0.totals) > order.measure($1.totals) }
        // The project denominator is the sum attributed to projects. Searching
        // does not renormalize rows, so a share is comparable across searches.
        let denominator = tab == .models ? order.measure(summary.totals)
            : entries.reduce(0.0) { $0 + order.measure($1.totals) }
        let limit = compact ? 8 : 7
        let shown = showAll ? filtered : Array(filtered.prefix(limit))
        return VStack(alignment: .leading, spacing: 0) {
            controls
            if showSearch {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(PulsarInk.muted)
                    TextField(tab == .models ? "搜索模型或客户端" : "搜索项目、路径或客户端", text: $query)
                        .textFieldStyle(.plain).focused($searching)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("清空搜索")
                    }
                }
                .font(.system(size: 11)).padding(7).background(PulsarInk.canvas, in: RoundedRectangle(cornerRadius: 6))
                .padding(.bottom, 5).onAppear { searching = true }
            }
            HStack(spacing: 5) {
                Text(tab == .models ? "模型 / 客户端" : "项目 / 客户端")
                    .frame(maxWidth: .infinity, alignment: .leading)
                heading(firstColumn, width: firstWidth)
                heading(secondColumn, width: lastWidth)
            }
            .foregroundStyle(PulsarInk.muted).font(.system(size: 10, weight: .medium))
            .padding(.vertical, 5)
            Divider()
            if filtered.isEmpty {
                Text(!search.isEmpty ? "没有匹配的\(tab.shortTitle)" : "所选时段暂无\(tab.shortTitle)记录")
                    .font(.system(size: 11)).foregroundStyle(PulsarInk.muted)
                    .frame(maxWidth: .infinity, minHeight: 55)
            } else {
                ForEach(shown) { entry in
                    let fraction = denominator > 0 ? order.measure(entry.totals) / denominator : nil
                    row(entry, fraction: fraction)
                    if entry.id != shown.last?.id { Divider().opacity(0.68) }
                }
                if filtered.count > limit {
                    Divider()
                    Button { showAll.toggle() } label: {
                        Text(showAll ? "收起" : "查看全部 \(filtered.count) 个\(tab.shortTitle)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PulsarInk.blue).frame(maxWidth: .infinity, minHeight: 26)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if tab == .projects {
                    Text("占比按已归属项目的\(order.rawValue)计算")
                        .font(.system(size: 10)).foregroundStyle(PulsarInk.muted).padding(.top, 4)
                }
            }
        }
        .padding(.horizontal, compact ? 9 : 11).padding(.top, 7).padding(.bottom, 5)
        .pulsarSurface()
        .onChange(of: tab) { _ in expanded = nil; showAll = false; query = "" }
        .onChange(of: masked) { _ in query = "" }
    }

    private func heading(_ metric: TokenOrder, width: CGFloat) -> some View {
        Button { order = metric } label: {
            HStack(spacing: 1) {
                if order == metric { Image(systemName: "arrow.down").font(.system(size: 8)) }
                Text(metric == .tokens ? "Tokens" : metric.rawValue).lineLimit(1).minimumScaleFactor(0.78)
            }
            .foregroundStyle(order == metric ? PulsarInk.blue : PulsarInk.muted)
            .frame(width: width, alignment: .trailing).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("按\(metric.rawValue)从高到低排列")
    }

    private var controls: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases) { item in
                let active = tab == item
                let count = item == .models ? summary.byModel.count : summary.byProject.count
                Button { tab = item } label: {
                    HStack(spacing: 4) {
                        Text(item.shortTitle).font(.system(size: 12, weight: .semibold))
                        Text("\(count)").font(.system(size: 10, weight: .medium)).monospacedDigit()
                    }
                    .foregroundStyle(active ? PulsarInk.blue : PulsarInk.muted)
                    .padding(.horizontal, 7).frame(height: 25)
                    .background(active ? PulsarInk.blue.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).fixedSize().accessibilityAddTraits(active ? .isSelected : [])
            }
            Spacer(minLength: 1)
            Button {
                showSearch.toggle()
                if !showSearch { query = "" }
            } label: {
                Image(systemName: showSearch ? "xmark" : "magnifyingglass").font(.system(size: 12, weight: .medium))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(PulsarInk.muted)
            .accessibilityLabel(showSearch ? "关闭搜索" : "搜索排行").help(showSearch ? "关闭搜索" : "搜索排行")
            Menu {
                Picker("排序指标", selection: $order) {
                    ForEach(TokenOrder.allCases, id: \.self) { key in Text(key.rawValue).tag(key) }
                }.pickerStyle(.inline)
            } label: {
                Label("排序", systemImage: "arrow.down.to.line").font(.system(size: 10))
            }
            .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
            .help("当前按\(order.rawValue)从高到低排列，横条显示该指标的占比")
        }
    }

    private func row(_ entry: TokenBreakdownRow, fraction: Double?) -> some View {
        let open = expanded == entry.id
        let source = entry.source
        let tint = entry.clients.count == 1 ? TokenAnalyticsStyle.color(for: entry.clients[0]) : PulsarInk.blue
        let share = TokenOrder.shareText(fraction)
        let rate = entry.average.map(TokenFormatters.tokensPerSec)
        let hint = ([entry.name, entry.path, source, "\(TokenFormatters.exactTokens(entry.totals.totalTokens)) tokens",
                     "API 估值 \(TokenFormatters.usd(entry.totals.estimatedCostUSD))",
                     rate.map { "近 7 天平均输出 \($0)" } ?? "", "\(order.rawValue)占比 \(share)"])
            .filter { !$0.isEmpty }.joined(separator: "\n")
        return VStack(alignment: .leading, spacing: 6) {
            Button { expanded = open ? nil : entry.id } label: {
                VStack(spacing: compact ? 3 : 5) {
                    HStack(spacing: 5) {
                        HStack(spacing: 5) {
                            if tab == .projects {
                                Image(systemName: "folder").font(.system(size: 11)).foregroundStyle(PulsarInk.muted)
                            } else if let client = entry.clients.first,
                                      let provider = ProviderID.allCases.first(where: { $0.tokenClient == client }) {
                                ProviderBrandIconView(provider: provider, size: 13, renderingAccent: PulsarInk.ink)
                            } else {
                                Image(systemName: "terminal").font(.system(size: 11)).foregroundStyle(tint)
                            }
                            Text(verbatim: entry.name).font(.system(size: width < 410 ? 11.5 : 12, weight: .semibold))
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        number(firstColumn, entry.totals, width: firstWidth)
                        number(secondColumn, entry.totals, width: lastWidth)
                    }
                    HStack(spacing: 6) {
                        Text(verbatim: entry.clients.count > 1 ? "\(entry.clients.count) 个客户端" : source).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(width: width < 410 ? 54 : 73, alignment: .leading)
                        let secondary = tab == .models ? rate ?? "—"
                            : entry.lastActive.isEmpty ? "—" : TokenAnalyticsStyle.shortMonthDay(entry.lastActive)
                        Text(secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.82)
                            .frame(width: width < 410 ? 61 : 72, alignment: .leading)
                        PulsarMeter(fraction: fraction ?? 0, color: tint, height: 3.5)
                        Text(share).monospacedDigit().frame(width: 40, alignment: .trailing)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 8))
                    }
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(PulsarInk.muted)
                }
                .foregroundStyle(PulsarInk.ink)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help(hint)
            .accessibilityLabel(hint).accessibilityHint(open ? "收起明细" : "展开明细")
            if open {
                rowDetail(entry)
            }
        }
        .padding(.vertical, compact ? 5 : 7)
    }

    private func number(_ metric: TokenOrder, _ totals: TokenComponentTotals, width: CGFloat) -> some View {
        Text(metric.formatted(totals))
            .font(.system(size: 11.5, weight: order == metric ? .semibold : .medium)).monospacedDigit()
            .foregroundStyle(order == metric ? PulsarInk.ink : PulsarInk.muted)
            .lineLimit(1).minimumScaleFactor(0.7).frame(width: width, alignment: .trailing)
    }

    private func rowDetail(_ entry: TokenBreakdownRow) -> some View {
        let totals = entry.totals
        let cache = totals.totalInputTokens > 0 ? TokenFormatters.percent(totals.cacheHitRate) : "—"
        return VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: entry.path.isEmpty ? entry.name : entry.path)
                .font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            TokenComponentRow(totals: totals)
            Divider()
            Text("\(TokenFormatters.exactTokens(totals.totalTokens)) tokens · 缓存命中 \(cache) · \(TokenAnalyticsStyle.exactCount(totals.messageCount)) 条消息")
            if let rate = entry.average {
                Text("近 7 天平均输出 \(TokenFormatters.tokensPerSec(rate))")
            } else if !entry.lastActive.isEmpty {
                Text(verbatim: "\(entry.source) · 最近活跃 \(entry.lastActive)")
            }
        }
        .font(.system(size: 10.5)).monospacedDigit().foregroundStyle(PulsarInk.muted)
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(PulsarInk.canvas, in: RoundedRectangle(cornerRadius: 7))
    }
}
