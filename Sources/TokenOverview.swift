import SwiftUI

struct TokenOverview: View {
    let summary: TokenRangeSummary
    let points: [TokenDailyPoint]
    let compact: Bool
    @Binding var expanded: Bool

    private var totals: TokenComponentTotals { summary.totals }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: compact ? 7 : 10) {
                HStack(alignment: .center, spacing: 10) {
                    Button { expanded.toggle() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text("Token 总量")
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(PulsarInk.muted)
                            Text(TokenFormatters.compactTokens(totals.totalTokens))
                                .font(.system(size: compact ? 26 : 30, weight: .semibold))
                                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(TokenFormatters.exactTokens(totals.totalTokens)) tokens · 点击查看精确用量和活跃日均")
                    .accessibilityLabel("Token 总量 \(totals.totalTokens)，\(expanded ? "收起" : "展开")明细")
                    TokenSparkline(points: points, compact: compact)
                        .frame(maxWidth: .infinity)
                }
                PulsarInk.ink.opacity(0.16).frame(height: 0.6)
                HStack(spacing: 8) {
                    metric("API 估值", TokenFormatters.usd(totals.estimatedCostUSD))
                        .help("按模型单价折算的美元金额，实际费用以账单为准。")
                    metric("缓存命中", totals.totalInputTokens > 0 ? TokenFormatters.percent(totals.cacheHitRate) : "—")
                        .help("缓存读取量 ÷ 全部输入量，含缓存写入")
                    metric("消息", TokenAnalyticsStyle.compactCount(totals.messageCount))
                        .help("\(TokenAnalyticsStyle.exactCount(totals.messageCount)) 条消息")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, compact ? 9 : 11)
            .pulsarReadout()
            VStack(spacing: 6) {
                TokenCompositionBar(totals: totals, height: 4)
                TokenComponentRow(totals: totals)
            }
            .padding(.horizontal, 12).padding(.vertical, compact ? 7 : 9)
        }
        .pulsarSurface(radius: 12)
    }

    private func metric(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.system(size: 10.5)).foregroundStyle(PulsarInk.muted)
            Text(value).font(.system(size: compact ? 14 : 15, weight: .semibold))
                .monospacedDigit().minimumScaleFactor(0.70).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct TokenComponentRow: View {
    let totals: TokenComponentTotals

    var body: some View {
        HStack(alignment: .top, spacing: 4) {
            item("未缓存输入", totals.uncachedInputTokens, TokenAnalyticsStyle.uncachedInputColor,
                 note: "旧归档的未拆分输入也计入此项。")
            item("输出", totals.outputTokens, TokenAnalyticsStyle.outputColor,
                 note: "含推理 \(TokenFormatters.exactTokens(totals.reasoningTokens)) tokens")
            item("缓存读", totals.cacheReadTokens, TokenAnalyticsStyle.cacheReadColor)
            item("缓存写", totals.cacheWriteTokens, TokenAnalyticsStyle.cacheWriteColor)
        }
    }

    private func item(_ title: String, _ amount: Int64, _ color: Color, note: String = "") -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 1.4).fill(color).frame(width: 6, height: 6)
                Text(title).font(.system(size: 10)).foregroundStyle(PulsarInk.muted)
                    .lineLimit(1).minimumScaleFactor(0.84)
            }
            Text(TokenFormatters.compactTokens(amount))
                .font(.system(size: 11.5, weight: .semibold)).monospacedDigit().foregroundStyle(PulsarInk.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(amount) tokens")
        .help("\(title) · \(TokenFormatters.exactTokens(amount)) tokens " + note)
    }
}

/// The total stays pinned to the selection. Hovering only inspects a daily point.
private struct TokenSparkline: View {
    let points: [TokenDailyPoint]
    let compact: Bool
    @State private var hover: Int?

    var body: some View {
        let sample = Array(points.suffix(30))
        let peak = sample.map(\.totals.totalTokens).max() ?? 0
        let cursor = hover.flatMap { sample.indices.contains($0) ? $0 : nil }
        let focus = cursor ?? max(0, sample.count - 1)
        let isSparse = sample.count > 1 && TokenFormatters.inclusiveDayCount(
            startDate: sample[0].date, endDate: sample[sample.count - 1].date) != sample.count
        let span = isSparse ? "\(sample.count) 个活跃日" : "\(sample.count) 天"
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 4) {
                if let cursor {
                    Text(TokenAnalyticsStyle.shortMonthDay(sample[cursor].date))
                    Text(TokenFormatters.compactTokens(sample[cursor].totals.totalTokens))
                        .foregroundStyle(PulsarInk.mint)
                } else if peak > 0 {
                    Text("\(span)峰值")
                    Text(TokenFormatters.compactTokens(peak)).foregroundStyle(PulsarInk.mint)
                } else {
                    Text("暂无趋势数据")
                }
            }
            .font(.system(size: 10, weight: .medium)).monospacedDigit()
            .foregroundStyle(PulsarInk.muted).lineLimit(1).minimumScaleFactor(0.8)
            GeometryReader { geo in
                Canvas { context, size in
                    let w = max(0, size.width - 8), h = max(0, size.height - 8)
                    func point(_ index: Int) -> CGPoint {
                        let fraction = Double(sample[index].totals.totalTokens) / Double(max(1, peak))
                        return CGPoint(x: 4 + w * CGFloat(index) / CGFloat(max(1, sample.count - 1)),
                                       y: 4 + h * (1 - fraction))
                    }
                    var grid = Path()
                    for tick in 0...2 {
                        let y = 4 + CGFloat(tick) * h / 2
                        grid.move(to: CGPoint(x: 4, y: y))
                        grid.addLine(to: CGPoint(x: w + 4, y: y))
                    }
                    context.stroke(grid, with: .color(PulsarInk.ink.opacity(0.20)), style: StrokeStyle(lineWidth: 0.6, dash: [2, 3]))
                    guard peak > 0 && !sample.isEmpty else { return }
                    var line = Path()
                    line.move(to: point(0))
                    for i in sample.indices.dropFirst() { line.addLine(to: point(i)) }
                    var area = line
                    area.addLine(to: CGPoint(x: w + 4, y: h + 4))
                    area.addLine(to: CGPoint(x: 4, y: h + 4))
                    area.closeSubpath()
                    let gradient = Gradient(colors: [PulsarInk.mint.opacity(0.34), PulsarInk.mint.opacity(0)])
                    context.fill(area, with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: 0, y: h + 4)))
                    context.stroke(line, with: .color(PulsarInk.mint), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    let p = point(focus)
                    if cursor != nil {
                        context.fill(Path(CGRect(x: p.x - 0.4, y: 1, width: 0.8, height: size.height - 2)),
                                     with: .color(PulsarInk.ink.opacity(0.6)))
                    }
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 3.6, y: p.y - 3.6, width: 7.2, height: 7.2)),
                                 with: .color(PulsarInk.mint.opacity(0.33)))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)),
                                 with: .color(PulsarInk.mint))
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        let f = min(1, max(0, (location.x - 4) / max(1, geo.size.width - 8)))
                        hover = Int((f * CGFloat(max(0, sample.count - 1))).rounded())
                    case .ended: hover = nil
                    }
                }
            }
            .frame(height: compact ? 27 : 33)
        }
        .accessibilityElement(children: .combine)
        .help("每日 Token 用量，悬停查看单日数据")
    }
}
