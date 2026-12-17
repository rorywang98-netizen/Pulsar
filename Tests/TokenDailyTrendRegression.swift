import Foundation

func runTokenDailyTrendRegressionTests(_ expect: (Bool, String) -> Void) {
    let codex = TokenComponentTotals(totalTokens: 31, outputTokens: 9, estimatedCostUSD: 0.003)
    let mixed = TokenDailyPoint(
        date: "2024-02-29", totals: TokenComponentTotals(totalTokens: 100),
        byClient: [TokenClientBreakdown(client: .codex, totals: codex, shareOfTokens: 0.31, activeDays: 1)]
    )
    let old = TokenDailyPoint(date: "2023-12-31", totals: TokenComponentTotals(totalTokens: 47))
    let now = TokenFormatters.date(fromYMD: "2024-03-02")!
    let snapshot = TokenUsageSnapshot(generatedAt: now, lastScannedAt: now, seedDaysCount: 0,
                                      totalDaysCount: 2, liveScannedFilesCount: 0, archiveFileURLPath: "",
                                      heatmap112Days: [], allDays: [old, mixed], ranges: [:])
    func series(_ selection: TokenUsageDateSelection, client: TokenClientID? = nil) -> [TokenDailyPoint] {
        let summary: TokenRangeSummary
        if let range = selection.presetRange {
            var sparse = TokenRangeSummary.empty(range: range, date: "2024-03-02")
            if range == .allTime { sparse.dailySeries = [old, mixed] }
            summary = sparse
        } else {
            summary = snapshot.summary(for: selection, clientFilter: client)
        }
        return TokenDailyTrend.series(snapshot: snapshot, summary: summary, selection: selection, client: client)
    }
    let all = series(.preset(.allTime))
    expect(all.count == 30 && all.first?.date == "2024-02-02", "All-time chart spans the last 30 calendar days")
    expect(all.last?.date == "2024-03-02" && all.last?.totals == .zero, "Keep quiet days after last recorded usage")
    expect(all[27].date == mixed.date && all[27].totals == mixed.totals, "Leap-day total survives sparse source overlap")
    expect(series(.preset(.today)).count == 14, "Today gets a 14-day context")
    expect(series(.preset(.days7)).count == 7, "Seven-day preset has seven calendar days")
    expect(series(.preset(.days30)) == all, "Month and all-time chart agree for sparse daily sources")
    let historical = series(.singleDay("2024-01-02"))
    expect(historical.first?.date == "2023-12-20" && historical.last?.date == "2024-01-02", "Historical context crosses a year boundary")
    expect(historical[11].totals.totalTokens == 47, "A historical day includes prior nearby usage")
    let selection = TokenUsageDateSelection.custom(startDate: "2024-03-01", endDate: "2024-02-28")
    expect(series(selection, client: .codex).map(\.totals) == [.zero, codex, .zero], "Reverse bounds, client selection and zero fill")
    expect(series(.singleDay(mixed.date), client: .claude).allSatisfy { $0.totals == .zero }, "No usage from a different client")
    let year = series(.custom(startDate: "2023-03-02", endDate: "2024-03-01"))
    expect(year.count == 366, "Restore calendar gaps in a sparse custom summary over 180 days")
    expect(series(.singleDay("not-a-day")).isEmpty, "An invalid custom day never substitutes today")
    expect(series(.singleDay("1970-01-02")).count == 2, "Context respects the earliest supported calendar date")
    let sparse = series(.custom(startDate: "1970-01-01", endDate: "2100-12-31"))
    expect(sparse.map(\.date) == [old.date, mixed.date], "Unbounded imported range stays sparse")
    expect(TokenDailyTrend.Metric.output.value(codex) == 9, "Output uses generated tokens only")
    expect(TokenDailyTrend.Metric.cost.value(codex) == 0.003, "API estimate uses unrounded USD totals")
    for maximum in [0, 1, 7, 101, 30_000_001, 0.00002, 0.035] {
        let cost = maximum < 1
        let axis = TokenDailyTrend.Scale(maximum: maximum, cost: cost)
        expect(axis.fraction(0) == 0, "Zero never has a visible bar")
        expect(axis.ceiling >= maximum && axis.count <= 5, "Readable axis covers the true maximum")
        if maximum > 0 {
            expect(abs(Double(axis.fraction(maximum)) * axis.ceiling - maximum) < 0.000001, "Bar and axis scales agree")
            let labels = (0...axis.count).map { axis.label($0, cost: cost) }
            expect(Set(labels).count == labels.count, "Sub-cent and token ticks stay distinct")
        }
    }
}
