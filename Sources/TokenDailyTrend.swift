import SwiftUI

struct TokenDailyTrend: View {
    let points: [TokenDailyPoint]
    let selection: TokenUsageDateSelection
    let compact: Bool
    let selectDay: (String) -> Void

    @State private var metric = Metric.tokens
    private static let calendarLimit = 5 * 366

    /// Use the snapshot's reporting day, including on a machine in a different
    /// time zone. All-time summaries contain active days, not calendar days.
    static func series(snapshot: TokenUsageSnapshot, summary: TokenRangeSummary,
                       selection: TokenUsageDateSelection, client: TokenClientID?) -> [TokenDailyPoint] {
        let start: String
        let end: String
        if let bounds = selection.customBounds,
           !TokenFormatters.isValidYMD(bounds.startDate) || !TokenFormatters.isValidYMD(bounds.endDate) { return [] }
        if let bounds = selection.customBounds, bounds.startDate != bounds.endDate {
            start = bounds.startDate
            end = bounds.endDate
        } else {
            let candidates = [selection.customBounds?.endDate, summary.endDate,
                              snapshot.ranges[.today]?.endDate, snapshot.heatmap112Days.last?.date]
            end = candidates.compactMap { $0 }.first(where: TokenFormatters.isValidYMD)
                ?? TokenFormatters.ymdString(from: snapshot.generatedAt, timeZone: TimeZone(identifier: "Asia/Shanghai")!)
            let length: Int
            switch selection {
            case .preset(.days7): length = 7
            case .preset(.days30), .preset(.allTime): length = 30
            default: length = 14
            }
            let calendar = Calendar(identifier: .gregorian)
            guard let last = TokenFormatters.date(fromYMD: end),
                  let first = calendar.date(byAdding: .day, value: 1 - length, to: last) else { return [] }
            start = max("1970-01-01", TokenFormatters.ymdString(from: first))
        }
        guard let span = TokenFormatters.inclusiveDayCount(startDate: start, endDate: end) else { return [] }
        // Never expand a multi-decade imported range just to draw empty dates.
        guard span <= calendarLimit else { return summary.dailySeries }

        var days: [String: TokenDailyPoint] = [:]
        func include(_ day: TokenDailyPoint) {
            guard day.date >= start, day.date <= end else { return }
            if let client {
                guard let row = day.byClient.first(where: { $0.client == client }) else { return }
                days[day.date] = TokenDailyPoint(date: day.date, totals: row.totals,
                                                activeTimeMs: day.activeTimeMs, byClient: [row])
            } else {
                days[day.date] = day
            }
        }
        // The normal path needs only daily aggregates, never project/model rankings.
        if snapshot.allDays.isEmpty && snapshot.heatmap112Days.isEmpty && !snapshot.modelRecords.isEmpty {
            snapshot.summary(startDate: start, endDate: end, clientFilter: client).dailySeries.forEach(include)
        }
        snapshot.heatmap112Days.forEach(include)
        snapshot.allDays.forEach(include)
        summary.dailySeries.forEach(include)
        return TokenFormatters.dateSequence(from: start, to: end).map {
            days[$0] ?? TokenDailyPoint(date: $0, totals: .zero)
        }
    }

    enum Metric: String, CaseIterable {
        case tokens = "Tokens"
        case output = "输出"
        case cost = "API 估值"

        func value(_ totals: TokenComponentTotals) -> Double {
            switch self {
            case .tokens: return Double(totals.totalTokens)
            case .output: return Double(totals.outputTokens)
            case .cost: return totals.estimatedCostUSD
            }
        }
    }

    struct Scale {
        let step: Double
        let count: Int
        var ceiling: Double { step * Double(count) }

        init(maximum: Double, cost: Bool) {
            guard maximum.isFinite, maximum > 0 else {
                step = 1
                count = 0
                return
            }
            let target = max(maximum / 4, cost ? 1e-12 : 1)
            let power = pow(10.0, floor(log10(target)))
            let factor = [1.0, 2, 2.5, 5, 10].first { $0 * power >= target } ?? 10
            step = cost ? factor * power : ceil(factor * power)
            count = max(1, Int(ceil(maximum / step)))
        }

        func fraction(_ value: Double) -> CGFloat {
            guard value.isFinite, value > 0, ceiling > 0 else { return 0 }
            return CGFloat(min(1, value / ceiling))
        }

        func label(_ index: Int, cost: Bool) -> String {
            let amount = Double(index) * step
            let prefix = cost ? "$" : ""
            for (denominator, unit) in [(1e9, "B"), (1e6, "M"), (1e3, "K")] where amount >= denominator {
                return prefix + String(format: "%.4g", amount / denominator) + unit
            }
            return prefix + String(format: "%.4g", amount)
        }
    }

    private var caption: String {
        if let bounds = selection.customBounds,
           let days = TokenFormatters.inclusiveDayCount(startDate: bounds.startDate, endDate: bounds.endDate) {
            if days > Self.calendarLimit { return "仅显示活跃日" }
            if days > 1 { return "自选 \(days) 天" }
            return "截至所选日 · \(points.count) 天"
        }
        return "近 \(points.count) 天"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 9 : 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    PulsarSectionLabel(title: "每日趋势", symbol: "chart.bar.fill")
                    Text(caption).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Picker("趋势指标", selection: $metric) {
                    ForEach(Metric.allCases, id: \.self) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .labelsHidden().pickerStyle(.segmented).controlSize(.small).fixedSize()
                .tint(PulsarInk.blue)
            }
            if points.isEmpty {
                Text("所选区间暂无用量记录")
                    .foregroundStyle(.secondary).font(.system(size: 11))
                    .frame(maxWidth: .infinity, minHeight: 110)
            } else {
                let maximum = points.reduce(0.0) { max($0, metric.value($1.totals)) }
                Plot(points: points, metric: metric, scale: Scale(maximum: maximum, cost: metric == .cost),
                     height: compact ? 104 : 136, selectDay: selectDay)
                    .id(selection)
            }
        }
    }

    /// Keep hover state below the scale and series so pointer movement does not
    /// aggregate the archive or rerun the dashboard's range queries.
    private struct Plot: View {
        let points: [TokenDailyPoint]
        let metric: Metric
        let scale: Scale
        let height: CGFloat
        let selectDay: (String) -> Void
        @State private var hovered: Int?
        private let gutter: CGFloat = 46
        private var focus: Int { hovered.flatMap { points.indices.contains($0) ? $0 : nil } ?? points.count - 1 }

        var body: some View {
            VStack(spacing: 10) {
                readout(points[focus])
                GeometryReader { geo in
                    let width = max(1, geo.size.width - gutter)
                    let pitch = width / CGFloat(points.count)
                    ZStack(alignment: .topLeading) {
                        grid
                        if pitch < 8 {
                            ScrollViewReader { proxy in
                                ScrollView(.horizontal, showsIndicators: false) {
                                    columns(pitch: 12)
                                }
                                .orbitHorizontalWheelScroll()
                                .onAppear { proxy.scrollTo(points.count - 1, anchor: .trailing) }
                            }
                            .padding(.leading, gutter)
                        } else {
                            columns(pitch: pitch).padding(.leading, gutter)
                        }
                    }
                }
                .frame(height: height + 23)
            }
        }

        private func readout(_ point: TokenDailyPoint) -> some View {
            let totals = point.totals
            let count = metric == .output ? totals.outputTokens : totals.totalTokens
            let cost = totals.estimatedCostUSD
            let estimate = cost > 0 && cost < 0.0001 ? "<$0.0001" : TokenFormatters.usd(cost)
            return ViewThatFits(in: .horizontal) {
                // The full date must survive both narrow panels and large USD values.
                HStack(spacing: 7) {
                    Text("\(point.date) \(TokenAnalyticsStyle.weekdayShortCN(for: point.date))").foregroundStyle(.secondary)
                    Spacer(minLength: 2)
                    readoutValues(count: count, estimate: estimate)
                    Text("\(TokenAnalyticsStyle.compactCount(totals.messageCount)) 条消息").foregroundStyle(.secondary)
                }.lineLimit(1)
                HStack(spacing: 6) {
                    Text(verbatim: point.date).foregroundStyle(.secondary).fixedSize()
                    Spacer(minLength: 1)
                    readoutValues(count: count, estimate: estimate)
                }.lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
            .help("\(point.date) · \(totals.messageCount) 条消息 · \(TokenFormatters.exactTokens(count)) tokens")
        }

        @ViewBuilder
        private func readoutValues(count: Int64, estimate: String) -> some View {
            Text(TokenFormatters.compactTokens(count) + (metric == .output ? " 输出" : " Tokens"))
                .foregroundStyle(metric == .cost ? Color.secondary : PulsarInk.blue)
            Text(estimate).foregroundStyle(metric == .cost ? PulsarInk.blue : Color.secondary)
        }

        private var grid: some View {
            ZStack(alignment: .topLeading) {
                ForEach(0...scale.count, id: \.self) { tick in
                    let y = height * (1 - CGFloat(tick) / CGFloat(max(1, scale.count)))
                    HStack(spacing: 6) {
                        Text(scale.label(tick, cost: metric == .cost))
                            .font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .frame(width: gutter - 6, alignment: .trailing)
                        Rectangle().fill(Color.primary.opacity(tick == 0 ? 0.18 : 0.085)).frame(height: 0.65)
                    }
                    .frame(height: 12).offset(y: y - 6)
                }
                if scale.count == 0 {
                    Text("此指标暂无用量").font(.system(size: 11)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: height).padding(.leading, gutter)
                }
            }
            .allowsHitTesting(false)
        }

        private func columns(pitch: CGFloat) -> some View {
            let acrossYears = points.first?.date.prefix(4) != points.last?.date.prefix(4)
            let labelWidth: CGFloat = acrossYears ? 70 : 50
            let spacing = max(1, Int(ceil(labelWidth / pitch)))
            let last = points.count - 1
            return LazyHStack(alignment: .top, spacing: 0) {
                ForEach(points.indices, id: \.self) { index in
                    let point = points[index]
                    let active = index == focus
                    let fraction = scale.fraction(metric.value(point.totals))
                    Button { selectDay(point.date) } label: {
                        ZStack(alignment: .bottom) {
                            Color.clear
                            if active && hovered != nil {
                                Rectangle().fill(PulsarInk.blue.opacity(0.075))
                            }
                            if fraction > 0 {
                                RoundedRectangle(cornerRadius: min(3, pitch * 0.2), style: .continuous)
                                    .fill(PulsarInk.blue.opacity(active ? 1 : 0.54))
                                    .frame(width: min(34, pitch * 0.72), height: height * fraction)
                            }
                        }
                        .frame(width: pitch, height: height)
                        .padding(.bottom, 23)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hovered = index } else if hovered == index { hovered = nil }
                    }
                    .overlay(alignment: pitch >= labelWidth ? .bottom :
                             (index == 0 ? .bottomLeading : (index == last ? .bottomTrailing : .bottom))) {
                        if index == 0 || index == last || (index % spacing == 0 && last - index >= spacing) {
                            Text(acrossYears ? TokenAnalyticsStyle.shortYearMonthDay(point.date) : TokenAnalyticsStyle.shortMonthDay(point.date))
                                .font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.secondary)
                                .fixedSize().allowsHitTesting(false)
                        }
                    }
                    .accessibilityLabel("\(point.date)，\(metric.rawValue) \(metric.value(point.totals))")
                    .help("\(point.date) · \(point.totals.messageCount) 条消息\n点击查看当日用量")
                }
            }
        }
    }
}
