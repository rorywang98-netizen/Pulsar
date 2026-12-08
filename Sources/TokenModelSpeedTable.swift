import AppKit
import SwiftUI

/// All rows, headings and meter tracks share column widths derived from the visible sample.
struct TokenModelSpeedColumns: Equatable {
    let client: CGFloat
    let average: CGFloat
    let latest: CGFloat
    let samples: CGFloat
    static let spacing: CGFloat = 5

    init(rows: [ModelSpeedStat]) {
        let numericFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let badgeFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
        func width(_ strings: [String], font: NSFont, minimum: CGFloat) -> CGFloat {
            let measured = strings.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            return max(minimum, ceil(measured) + 1)
        }
        client = width(rows.map { $0.client.shortName }, font: badgeFont, minimum: 19) + 18
        average = width(rows.map { Self.rate($0.averageOutputTokPerSec) }, font: numericFont, minimum: 25)
        latest = width(rows.map { Self.rate($0.latestOutputTokPerSec) }, font: numericFont, minimum: 25)
        samples = width(rows.map { String($0.sampleCount) }, font: numericFont, minimum: 22)
    }

    static func rate(_ value: Double) -> String { String(format: "%.1f", value) }
}

struct TokenModelSpeedTable: View, Equatable {
    let rows: [ModelSpeedStat]
    let masksEmails: Bool

    var body: some View {
        let columns = TokenModelSpeedColumns(rows: rows)
        let maximum = max(rows.map(\.averageOutputTokPerSec).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: TokenModelSpeedColumns.spacing) {
                Text("客户端").frame(width: columns.client, alignment: .leading)
                Text("模型").frame(maxWidth: .infinity, alignment: .leading)
                Text("均速").frame(width: columns.average, alignment: .trailing)
                Text("最新").frame(width: columns.latest, alignment: .trailing)
                Text("轮数").frame(width: columns.samples, alignment: .trailing)
            }
            .font(.system(size: 9.5, weight: .medium)).foregroundStyle(.secondary)
            .lineLimit(1)
            if rows.isEmpty {
                Text("当前筛选暂无测速样本").font(.caption).foregroundStyle(.secondary)
                    .padding(.vertical, 3)
            }
            ForEach(rows) { stat in
                let model = PulsarPrivacy.text(stat.modelId, masked: masksEmails)
                let average = TokenModelSpeedColumns.rate(stat.averageOutputTokPerSec)
                let latest = TokenModelSpeedColumns.rate(stat.latestOutputTokPerSec)
                let tint = TokenAnalyticsStyle.color(for: stat.client)
                VStack(spacing: 2) {
                    HStack(spacing: TokenModelSpeedColumns.spacing) {
                        ClientPillBadge(client: stat.client, useShortName: true, compact: true, columnWidth: columns.client)
                        Text(verbatim: model).font(.system(size: 11, weight: .medium))
                            .lineLimit(1).truncationMode(.middle)
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        number(average, width: columns.average, emphasized: true)
                        number(latest, width: columns.latest)
                        number(String(stat.sampleCount), width: columns.samples)
                    }
                    HStack(spacing: TokenModelSpeedColumns.spacing) {
                        Color.clear.frame(width: columns.client)
                        OrbitAnimatedProgressBar(fraction: max(0, min(1, stat.averageOutputTokPerSec / maximum)),
                                                 tint: tint, trackColor: Color.primary.opacity(0.10),
                                                 height: 3, minFillWidth: 0, animateOnAppear: false)
                        Color.clear.frame(width: columns.samples)
                    }
                    .frame(height: 3).accessibilityHidden(true)
                }
                .help("\(model) · \(stat.client.displayName)\n均速 \(average) tok/s · 最新 \(latest) tok/s · \(stat.sampleCount) 轮\n峰值 \(TokenFormatters.tokensPerSec(stat.peakOutputTokPerSec)) · 最近 \(TokenFormatters.compactTokens(stat.lastOutputTokens)) tokens / \(TokenAnalyticsStyle.shortDuration(stat.lastDurationSec))")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(stat.client.displayName)，\(model)，平均输出速度每秒 \(average) token，最近一轮 \(latest)，共 \(stat.sampleCount) 轮")
            }
        }
    }

    private func number(_ text: String, width: CGFloat, emphasized: Bool = false) -> some View {
        Text(verbatim: text)
            .font(.system(size: 10, weight: emphasized ? .semibold : .regular))
            .monospacedDigit().lineLimit(1)
            .foregroundColor(emphasized ? .primary : .secondary)
            .frame(width: width, alignment: .trailing)
    }
}
