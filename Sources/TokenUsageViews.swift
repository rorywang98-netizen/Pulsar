import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared Theme & Formatting Helpers for Local Token Analytics

enum TokenAnalyticsStyle {
    static let uncachedInputColor = Color(red: 0.24, green: 0.51, blue: 0.96)
    static let outputColor        = Color(red: 0.58, green: 0.36, blue: 0.94)
    static let cacheReadColor     = Color(red: 0.14, green: 0.72, blue: 0.48)
    static let cacheWriteColor    = Color(red: 0.93, green: 0.55, blue: 0.18)
    static let speedAccentColor   = Color(red: 0.95, green: 0.58, blue: 0.14)
    static let privacyGreen       = Color(nsColor: .systemGreen)

    static func color(for client: TokenClientID) -> Color {
        if let parsed = colorFromHex(client.hexColor) {
            return parsed
        }
        switch client {
        case .claude:      return Color(red: 0.85, green: 0.47, blue: 0.34)
        case .codex:       return Color(red: 0.10, green: 0.68, blue: 0.54)
        case .cursor:      return Color(red: 0.24, green: 0.51, blue: 0.96)
        case .antigravity: return Color(red: 0.54, green: 0.36, blue: 0.94)
        case .grok:        return Color(red: 0.92, green: 0.62, blue: 0.14)
        case .dsh:         return Color(red: 0.14, green: 0.65, blue: 0.86)
        case .kimi:        return Color(red: 0.84, green: 0.34, blue: 0.64)
        case .opencode:    return Color(red: 0.38, green: 0.72, blue: 0.26)
        case .zcode:       return Color(red: 0.88, green: 0.34, blue: 0.36)
        case .workbuddy:   return Color(red: 0.58, green: 0.52, blue: 0.48)
        case .other:       return Color.secondary
        }
    }

    static func heatmapColor(level: Int, tint: Color? = nil) -> Color {
        let base = tint ?? Color(red: 0.14, green: 0.69, blue: 0.43)
        switch level {
        case 0:  return Color.primary.opacity(0.07)
        case 1:  return base.opacity(0.30)
        case 2:  return base.opacity(0.54)
        case 3:  return base.opacity(0.77)
        default: return base
        }
    }

    static func colorFromHex(_ hex: String) -> Color? {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else {
            return nil
        }
        let r = Double((rgb & 0xFF0000) >> 16) / 255.0
        let g = Double((rgb & 0x00FF00) >> 8) / 255.0
        let b = Double(rgb & 0x0000FF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static func shortMonthDay(_ yyyyMMdd: String) -> String {
        guard yyyyMMdd.count >= 10 else { return yyyyMMdd }
        let idx = yyyyMMdd.index(yyyyMMdd.startIndex, offsetBy: 5)
        return String(yyyyMMdd[idx...])
    }

    static func shortYearMonthDay(_ yyyyMMdd: String) -> String {
        guard yyyyMMdd.count >= 10 else { return yyyyMMdd }
        let start = yyyyMMdd.index(yyyyMMdd.startIndex, offsetBy: 2)
        return String(yyyyMMdd[start...]).replacingOccurrences(of: "-", with: "/", range: nil)
    }

    static func compactCount(_ count: Int) -> String {
        let absVal = abs(count)
        if absVal >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if absVal >= 10_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return exactCount(count)
    }

    static func exactCount(_ count: Int) -> String {
        let negative = count < 0
        let digits = String(abs(count))
        guard digits.count > 3 else {
            return negative ? "-\(digits)" : digits
        }
        var out = ""
        out.reserveCapacity(digits.count + digits.count / 3 + (negative ? 1 : 0))
        if negative { out.append("-") }
        let firstGroup = digits.count % 3
        for (idx, ch) in digits.enumerated() {
            if idx > 0 && ((idx - firstGroup) % 3 == 0) {
                out.append(",")
            }
            out.append(ch)
        }
        return out
    }

    static func weekdayShortCN(for yyyyMMdd: String) -> String {
        guard let date = TokenFormatters.date(fromYMD: yyyyMMdd) else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let wd = cal.component(.weekday, from: date)
        switch wd {
        case 1: return "周日"
        case 2: return "周一"
        case 3: return "周二"
        case 4: return "周三"
        case 5: return "周四"
        case 6: return "周五"
        case 7: return "周六"
        default: return ""
        }
    }

    static func weekdayIndexMonFirst(for yyyyMMdd: String) -> Int {
        guard let date = TokenFormatters.date(fromYMD: yyyyMMdd) else { return 0 }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        // Calendar weekday: 1=Sun, 2=Mon, ..., 7=Sat -> Mon=0, ..., Sun=6
        let wd = cal.component(.weekday, from: date)
        return (wd + 5) % 7
    }

    static func monthLabelCN(for yyyyMMdd: String) -> String {
        guard yyyyMMdd.count >= 7 else { return "" }
        let start = yyyyMMdd.index(yyyyMMdd.startIndex, offsetBy: 5)
        let end = yyyyMMdd.index(yyyyMMdd.startIndex, offsetBy: 7)
        let monthInt = Int(yyyyMMdd[start..<end]) ?? 0
        return monthInt > 0 ? "\(monthInt)月" : ""
    }

    static func shortDuration(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds > 0 else { return "0s" }
        if seconds < 10.0 {
            return String(format: "%.1fs", seconds)
        }
        return String(format: "%.0fs", seconds)
    }

    /// Compact date label for the toolbar Custom Date button (zero truncation even at 340pt).
    static func toolbarCustomButtonLabel(
        for selection: TokenUsageDateSelection,
        ultraCompact: Bool
    ) -> String {
        guard let bounds = selection.customBounds else {
            return "自定义"
        }
        let fullLabel = TokenFormatters.customRangeLabel(startDate: bounds.startDate, endDate: bounds.endDate)
        if !ultraCompact {
            return fullLabel.replacingOccurrences(of: " ~ ", with: "~")
        }
        if bounds.startDate == bounds.endDate {
            return shortMonthDay(bounds.startDate)
        }
        return "\(shortMonthDay(bounds.startDate))~\(shortMonthDay(bounds.endDate))"
    }

    /// Groups chronological `TokenDailyPoint` items into Monday-first calendar week columns (7 rows each).
    static func buildHeatmapWeeks(from cells: [TokenDailyPoint]) -> [[TokenDailyPoint?]] {
        guard !cells.isEmpty else { return [] }
        let ordered = cells.sorted { $0.date < $1.date }
        var weeks: [[TokenDailyPoint?]] = []
        var currentWeek = Array<TokenDailyPoint?>(repeating: nil, count: 7)

        for (index, cell) in ordered.enumerated() {
            let row = weekdayIndexMonFirst(for: cell.date)
            if index > 0 && row == 0 {
                weeks.append(currentWeek)
                currentWeek = Array<TokenDailyPoint?>(repeating: nil, count: 7)
            }
            currentWeek[row] = cell
        }
        if currentWeek.contains(where: { $0 != nil }) {
            weeks.append(currentWeek)
        }
        return weeks
    }

    /// Returns a month label for column `colIdx` while preventing label collisions on tight narrow grids.
    static func monthHeaderLabel(
        for colIdx: Int,
        weeks: [[TokenDailyPoint?]],
        minColumnGap: Int = 2
    ) -> String {
        guard weeks.indices.contains(colIdx) else { return "" }
        let lastDateInCol = weeks[colIdx].compactMap({ $0?.date }).last ?? ""
        let currentMonth = monthLabelCN(for: lastDateInCol)
        guard !currentMonth.isEmpty else { return "" }

        if colIdx == 0 {
            if minColumnGap >= 2 && weeks.count > 1 {
                let nextDate = weeks[1].compactMap({ $0?.date }).last ?? ""
                let nextMonth = monthLabelCN(for: nextDate)
                if !nextMonth.isEmpty && nextMonth != currentMonth {
                    return ""
                }
            }
            return currentMonth
        }

        let prevDate = weeks[colIdx - 1].compactMap({ $0?.date }).last ?? ""
        let prevMonth = monthLabelCN(for: prevDate)
        guard currentMonth != prevMonth else { return "" }

        if minColumnGap >= 2 && colIdx == weeks.count - 1 {
            let prevPrevDate = colIdx >= 2 ? (weeks[colIdx - 2].compactMap({ $0?.date }).last ?? "") : ""
            let prevPrevMonth = monthLabelCN(for: prevPrevDate)
            if !prevPrevMonth.isEmpty && prevPrevMonth != prevMonth {
                return ""
            }
        }
        return currentMonth
    }
}

// MARK: - Local JSON Export Payload

private struct ExportedTokenUsageReport: Codable {
    let exportedAt: Date
    let appName: String
    let appVersion: String
    let selectionLabel: String
    let startDate: String
    let endDate: String
    let isCustomRange: Bool
    let clientFilter: String?
    let summary: TokenRangeSummary
    let liveSpeed: LiveTokenSpeedSnapshot
}

// MARK: - Reusable Subcomponents

private struct LocalPrivacyBadge: View {
    var text: String
    var compact: Bool = true

    var body: some View {
        HStack(spacing: compact ? 3.5 : 5) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
            Text(text)
                .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundColor(TokenAnalyticsStyle.privacyGreen)
        .padding(.horizontal, compact ? 6.5 : 8.5)
        .padding(.vertical, compact ? 2.5 : 3.5)
        .background(TokenAnalyticsStyle.privacyGreen.opacity(0.13))
        .overlay(
            Capsule()
                .stroke(TokenAnalyticsStyle.privacyGreen.opacity(0.28), lineWidth: 0.7)
        )
        .clipShape(Capsule())
    }
}

struct TokenCompositionBar: View {
    let totals: TokenComponentTotals
    var height: CGFloat = 6

    @Environment(\.accessibilityReduceMotion) private var envReduceMotion

    private var reduceMotion: Bool {
        envReduceMotion || OrbitMotion.isReducedMotion
    }

    private var shares: [Double] {
        let input = Double(max(0, totals.uncachedInputTokens))
        let output = Double(max(0, totals.outputTokens))
        let cacheRead = Double(max(0, totals.cacheReadTokens))
        let cacheWrite = Double(max(0, totals.cacheWriteTokens))
        let sum = input + output + cacheRead + cacheWrite
        guard sum > 0 else { return [0, 0, 0, 0] }
        return [input / sum, output / sum, cacheRead / sum, cacheWrite / sum]
    }

    private static let palette: [Color] = [
        TokenAnalyticsStyle.uncachedInputColor,
        TokenAnalyticsStyle.outputColor,
        TokenAnalyticsStyle.cacheReadColor,
        TokenAnalyticsStyle.cacheWriteColor,
    ]

    private func segmentWidths(totalWidth: CGFloat) -> [CGFloat] {
        let ratios = shares
        let activeIndices = ratios.indices.filter { ratios[$0] > 0.0005 }
        guard !activeIndices.isEmpty, totalWidth > 0 else {
            return [0, 0, 0, 0]
        }

        let gap: CGFloat = 1.0
        let totalGap = CGFloat(max(0, activeIndices.count - 1)) * gap
        let usable = max(0, totalWidth - totalGap)
        var widths = [CGFloat](repeating: 0, count: 4)
        var clampedDelta: CGFloat = 0

        for idx in activeIndices {
            let raw = usable * CGFloat(ratios[idx])
            if raw < 2.0 && usable >= CGFloat(activeIndices.count) * 2.0 {
                widths[idx] = 2.0
                clampedDelta += (2.0 - raw)
            } else {
                widths[idx] = raw
            }
        }

        if clampedDelta > 0, let largestIdx = activeIndices.max(by: { widths[$0] < widths[$1] }) {
            widths[largestIdx] = max(2.0, widths[largestIdx] - clampedDelta)
        }
        return widths
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let widths = segmentWidths(totalWidth: w)
            let lastActive = shares.lastIndex(where: { $0 > 0.0005 })

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.09))

                if lastActive != nil {
                    HStack(spacing: 0) {
                        ForEach(0..<4, id: \.self) { idx in
                            let segW = widths[idx]
                            let isActive = segW > 0.1
                            let trailingGap: CGFloat = (isActive && lastActive != nil && idx < lastActive!) ? 1.0 : 0.0
                            Rectangle()
                                .fill(Self.palette[idx])
                                .frame(width: segW)
                                .opacity(isActive ? 1.0 : 0.0)
                                .padding(.trailing, trailingGap)
                        }
                    }
                    .clipShape(Capsule())
                    .animation(reduceMotion ? .linear(duration: 0.05) : OrbitMotion.smooth, value: totals)
                }
            }
        }
        .frame(height: height)
    }
}

struct ClientPillBadge: View {
    let client: TokenClientID
    var useShortName: Bool = true
    var compact: Bool = false
    var columnWidth: CGFloat? = nil

    var body: some View {
        let tint = TokenAnalyticsStyle.color(for: client)
        HStack(spacing: compact ? 3 : 3.5) {
            Circle()
                .fill(tint)
                .frame(width: compact ? 5 : 5.5, height: compact ? 5 : 5.5)
            Text(useShortName ? client.shortName : client.displayName)
                .font(.system(size: compact ? 9 : 9.5, weight: .semibold))
                .foregroundColor(tint)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, compact ? 1.5 : 2)
        .frame(width: columnWidth, alignment: .leading)
        .background(tint.opacity(0.13))
        .clipShape(Capsule())
    }
}

private struct CardOrderActionButton: View {
    let systemImage: String
    let disabled: Bool
    let helpText: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(disabled ? .secondary.opacity(0.32) : .secondary)
                .frame(width: 21, height: 21)
                .background(Color.primary.opacity(disabled ? 0.02 : 0.055))
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(helpText)
    }
}

// MARK: - Drag & Drop Delegate for Reordering Client Filter Chips

private struct TokenClientChipDropDelegate: DropDelegate {
    let targetClient: TokenClientID
    let availableClients: [TokenClientID]
    @ObservedObject var store: AppStore
    @Binding var draggingClient: TokenClientID?
    @Binding var dragOverClient: TokenClientID?
    let animation: Animation

    func dropEntered(info: DropInfo) {
        dragOverClient = targetClient
        guard let source = draggingClient, source != targetClient else { return }
        let currentOrder = store.orderedTokenClients(from: availableClients)
        guard let targetIndex = currentOrder.firstIndex(of: targetClient) else { return }
        withAnimation(animation) {
            store.moveTokenClient(source, toIndex: targetIndex, available: availableClients)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dragOverClient == targetClient {
            dragOverClient = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        let currentOrder = store.orderedTokenClients(from: availableClients)
        if let source = draggingClient {
            if source != targetClient, let targetIndex = currentOrder.firstIndex(of: targetClient) {
                withAnimation(animation) {
                    store.moveTokenClient(source, toIndex: targetIndex, available: availableClients)
                }
            }
            draggingClient = nil
            dragOverClient = nil
            return true
        }

        if let provider = info.itemProviders(for: [.plainText]).first {
            let storeRef = store
            let available = availableClients
            let target = targetClient
            let anim = animation
            provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let raw = object as? String,
                      let source = TokenClientID(rawValue: raw),
                      source != target else {
                    return
                }
                DispatchQueue.main.async {
                    let ordered = storeRef.orderedTokenClients(from: available)
                    guard let targetIndex = ordered.firstIndex(of: target) else { return }
                    withAnimation(anim) {
                        storeRef.moveTokenClient(source, toIndex: targetIndex, available: available)
                    }
                }
            }
            dragOverClient = nil
            return true
        }

        draggingClient = nil
        dragOverClient = nil
        return false
    }
}

// MARK: - Custom Date Picker Popover (Single Day + Arbitrary Range + Quick Shortcuts)

private struct TokenUsageCustomDatePopoverView: View {
    @ObservedObject var store: AppStore
    let availableBounds: (minDate: String, maxDate: String)?
    @Binding var isPresented: Bool

    private enum PickerMode: String, CaseIterable, Identifiable {
        case singleDay = "单日"
        case range = "日期区间"
        var id: String { rawValue }
    }

    @Environment(\.accessibilityReduceMotion) private var envReduceMotion
    @Namespace private var modePillNamespace

    @State private var mode: PickerMode = .singleDay
    @State private var draftSingleDate: Date = Date()
    @State private var draftStartDate: Date = Date()
    @State private var draftEndDate: Date = Date()
    @State private var hasInitializedDraft: Bool = false

    private var reduceMotion: Bool {
        envReduceMotion || OrbitMotion.isReducedMotion
    }

    private var pillAnim: Animation {
        reduceMotion ? .linear(duration: 0.05) : OrbitMotion.pill
    }

    private var snappyAnim: Animation {
        reduceMotion ? .linear(duration: 0.05) : OrbitMotion.snappy
    }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        cal.firstWeekday = 2 // Monday
        return cal
    }

    private var todayStart: Date {
        calendar.startOfDay(for: Date())
    }

    private var pickerDateRange: ClosedRange<Date> {
        let fallbackMin = calendar.date(byAdding: .year, value: -5, to: todayStart) ?? todayStart
        let parsedMin = availableBounds.flatMap { TokenFormatters.date(fromYMD: $0.minDate) }
        let parsedMax = availableBounds.flatMap { TokenFormatters.date(fromYMD: $0.maxDate) }
        let lower = min(parsedMin ?? fallbackMin, todayStart)
        let upper = max(parsedMax ?? todayStart, todayStart)
        return lower...upper
    }

    private func clampToPickerBounds(_ date: Date) -> Date {
        let range = pickerDateRange
        if date < range.lowerBound { return range.lowerBound }
        if date > range.upperBound { return range.upperBound }
        return date
    }

    private func initializeDraftIfNeeded() {
        guard !hasInitializedDraft else { return }
        hasInitializedDraft = true

        switch store.tokenUsageDateSelection {
        case .custom(let startStr, let endStr):
            let sDate = clampToPickerBounds(TokenFormatters.date(fromYMD: startStr) ?? todayStart)
            let eDate = clampToPickerBounds(TokenFormatters.date(fromYMD: endStr) ?? todayStart)
            if startStr == endStr {
                mode = .singleDay
                draftSingleDate = sDate
                draftStartDate = sDate
                draftEndDate = sDate
            } else {
                mode = .range
                draftStartDate = min(sDate, eDate)
                draftEndDate = max(sDate, eDate)
                draftSingleDate = draftEndDate
            }
        case .preset(let preset):
            if preset == .today {
                mode = .singleDay
                draftSingleDate = clampToPickerBounds(todayStart)
                draftStartDate = draftSingleDate
                draftEndDate = draftSingleDate
            } else if let snap = store.tokenUsage {
                let s = snap.summary(for: preset)
                let sDate = clampToPickerBounds(TokenFormatters.date(fromYMD: s.startDate) ?? todayStart)
                let eDate = clampToPickerBounds(TokenFormatters.date(fromYMD: s.endDate) ?? todayStart)
                mode = .range
                draftStartDate = min(sDate, eDate)
                draftEndDate = max(sDate, eDate)
                draftSingleDate = draftEndDate
            } else {
                mode = .singleDay
                draftSingleDate = clampToPickerBounds(todayStart)
                draftStartDate = draftSingleDate
                draftEndDate = draftSingleDate
            }
        }
    }

    private struct QuickShortcut: Identifiable {
        let id: String
        let title: String
        let startDate: Date
        let endDate: Date
        let isSingleDay: Bool
    }

    private var shortcuts: [QuickShortcut] {
        let today = todayStart
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let last3Start = calendar.date(byAdding: .day, value: -2, to: today) ?? today
        let last14Start = calendar.date(byAdding: .day, value: -13, to: today) ?? today

        let weekday = calendar.component(.weekday, from: today)
        let daysSinceMonday = (weekday + 5) % 7
        let weekStart = calendar.date(byAdding: .day, value: -daysSinceMonday, to: today) ?? today

        let monthComps = calendar.dateComponents([.year, .month], from: today)
        let monthStart = calendar.date(from: monthComps) ?? today

        return [
            QuickShortcut(id: "yesterday", title: "昨日", startDate: yesterday, endDate: yesterday, isSingleDay: true),
            QuickShortcut(id: "last3", title: "近 3 天", startDate: last3Start, endDate: today, isSingleDay: false),
            QuickShortcut(id: "last14", title: "近 14 天", startDate: last14Start, endDate: today, isSingleDay: false),
            QuickShortcut(id: "thisWeek", title: "本周", startDate: weekStart, endDate: today, isSingleDay: false),
            QuickShortcut(id: "thisMonth", title: "本月", startDate: monthStart, endDate: today, isSingleDay: false),
        ]
    }

    private func isShortcutActive(_ item: QuickShortcut) -> Bool {
        guard let cur = store.tokenUsageDateSelection.customBounds else { return false }
        let s = TokenFormatters.ymdString(from: item.startDate)
        let e = TokenFormatters.ymdString(from: item.endDate)
        return cur.startDate == s && cur.endDate == e
    }

    var body: some View {
        let boundsRange = pickerDateRange

        VStack(alignment: .leading, spacing: 10) {
            // Header + Mode Segment Switch
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.accentColor)
                    Text("自定义日期")
                        .font(.system(size: 12.5, weight: .bold))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    ForEach(PickerMode.allCases) { item in
                        let isOn = (mode == item)
                        Button {
                            withAnimation(pillAnim) {
                                mode = item
                            }
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 10.5, weight: isOn ? .semibold : .medium))
                                .foregroundColor(isOn ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background {
                                    if isOn {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color(nsColor: .controlBackgroundColor))
                                            .shadow(color: Color.black.opacity(0.08), radius: 1.2, y: 0.5)
                                            .matchedGeometryEffect(id: "customDateModePill", in: modePillNamespace)
                                    }
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .orbitInteractiveButton(pressedScale: 0.97, hoverTint: isOn ? nil : Color.primary.opacity(0.045), cornerRadius: 6)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.065))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            // Quick Shortcut Chips
            VStack(alignment: .leading, spacing: 5) {
                Text("快捷选择")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)

                HStack(spacing: 5) {
                    ForEach(shortcuts) { item in
                        let active = isShortcutActive(item)
                        Button {
                            withAnimation(snappyAnim) {
                                if item.isSingleDay {
                                    let ymd = TokenFormatters.ymdString(from: item.startDate)
                                    store.selectTokenUsageSingleDay(ymd)
                                } else {
                                    store.selectTokenUsageCustomRange(start: item.startDate, end: item.endDate)
                                }
                            }
                            isPresented = false
                        } label: {
                            Text(item.title)
                                .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                                .foregroundColor(active ? .accentColor : .primary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(active ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06))
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(active ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.09), lineWidth: 0.65)
                                )
                        }
                        .orbitInteractiveButton(pressedScale: 0.96, hoverTint: nil, cornerRadius: 99)
                    }
                }
            }

            Divider().opacity(0.45)

            // Native DatePicker Area
            if mode == .singleDay {
                VStack(alignment: .leading, spacing: 6) {
                    DatePicker(
                        "选择单日",
                        selection: $draftSingleDate,
                        in: boundsRange,
                        displayedComponents: [.date]
                    )
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .center)

                    let singleYMD = TokenFormatters.ymdString(from: draftSingleDate)
                    HStack(spacing: 6) {
                        Text("已选单日")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("\(singleYMD) \(TokenAnalyticsStyle.weekdayShortCN(for: singleYMD))")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.accentColor)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.045))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("开始日期")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.primary)
                        Spacer()
                        DatePicker(
                            "开始日期",
                            selection: $draftStartDate,
                            in: boundsRange,
                            displayedComponents: [.date]
                        )
                        .datePickerStyle(.compact)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    HStack {
                        Text("结束日期")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.primary)
                        Spacer()
                        DatePicker(
                            "结束日期",
                            selection: $draftEndDate,
                            in: boundsRange,
                            displayedComponents: [.date]
                        )
                        .datePickerStyle(.compact)
                        .labelsHidden()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    let rawStartYMD = TokenFormatters.ymdString(from: draftStartDate)
                    let rawEndYMD = TokenFormatters.ymdString(from: draftEndDate)
                    let normStart = min(rawStartYMD, rawEndYMD)
                    let normEnd = max(rawStartYMD, rawEndYMD)
                    let dayCount = TokenFormatters.inclusiveDayCount(startDate: normStart, endDate: normEnd) ?? 1

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 5) {
                            Text("已选区间")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("\(normStart) ~ \(normEnd)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.accentColor)
                            Text("共 \(dayCount) 天")
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.primary.opacity(0.06))
                                .clipShape(Capsule())
                        }
                        if rawStartYMD > rawEndYMD {
                            Text("开始日期晚于结束日期，应用时将自动对齐先后顺序。")
                                .font(.system(size: 9.5))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.045))
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }

            // Local History Bounds Caption
            HStack(spacing: 4.5) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
                if let bounds = availableBounds {
                    Text("本地历史：\(bounds.minDate) ~ \(bounds.maxDate)")
                        .font(.system(size: 10, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else {
                    Text("本地历史：等待首次扫描")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            Divider().opacity(0.45)

            // Footer Actions
            HStack(spacing: 8) {
                Button {
                    withAnimation(snappyAnim) {
                        store.resetTokenUsageSelectionToToday()
                    }
                    isPresented = false
                } label: {
                    Label("回到今日", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.tokenUsageDateSelection == .preset(.today))

                Spacer()

                Button {
                    withAnimation(snappyAnim) {
                        if mode == .singleDay {
                            let ymd = TokenFormatters.ymdString(from: draftSingleDate)
                            store.selectTokenUsageSingleDay(ymd)
                        } else {
                            store.selectTokenUsageCustomRange(start: draftStartDate, end: draftEndDate)
                        }
                    }
                    isPresented = false
                } label: {
                    Text("应用")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 306)
        .pulsarPopoverBackground()
        .onAppear {
            initializeDraftIfNeeded()
        }
    }
}

// MARK: - Unified Card & Client Order Customizer Popover

private struct UnifiedTokenCustomizerPopoverView: View {
    @ObservedObject var store: AppStore
    let availableClients: [TokenClientID]

    private enum CustomizerTab: String, CaseIterable, Identifiable {
        case cards = "显示卡片"
        case clients = "客户端排序"
        var id: String { rawValue }
    }

    @Environment(\.accessibilityReduceMotion) private var envReduceMotion
    @Namespace private var customizerTabNamespace

    @State private var selectedTab: CustomizerTab = .cards

    private var reduceMotion: Bool {
        envReduceMotion || OrbitMotion.isReducedMotion
    }

    private var snappyAnim: Animation {
        reduceMotion ? .linear(duration: 0.05) : OrbitMotion.snappy
    }

    private var pillAnim: Animation {
        reduceMotion ? .linear(duration: 0.05) : OrbitMotion.pill
    }

    private var effectiveAvailableClients: [TokenClientID] {
        if !availableClients.isEmpty {
            return availableClients
        }
        return TokenClientID.allCases.filter { $0 != .other }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header + Segmented Switcher
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.accentColor)
                Text("面板自定义")
                    .font(.system(size: 12.5, weight: .bold))
                    .lineLimit(1)

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    ForEach(CustomizerTab.allCases) { tab in
                        let isOn = (selectedTab == tab)
                        Button {
                            withAnimation(pillAnim) {
                                selectedTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 10.5, weight: isOn ? .semibold : .medium))
                                .foregroundColor(isOn ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background {
                                    if isOn {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color(nsColor: .controlBackgroundColor))
                                            .shadow(color: Color.black.opacity(0.08), radius: 1.2, y: 0.5)
                                            .matchedGeometryEffect(id: "customizerTabPill", in: customizerTabNamespace)
                                    }
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .orbitInteractiveButton(pressedScale: 0.97, hoverTint: isOn ? nil : Color.primary.opacity(0.045), cornerRadius: 6)
                    }
                }
                .padding(2)
                .background(Color.primary.opacity(0.065))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            PulsarAppearanceControls()
            Divider()
            if selectedTab == .cards {
                cardsTabContent
            } else {
                clientOrderTabContent
            }
        }
        .padding(12)
        .frame(width: 324)
        .pulsarPopoverBackground()
    }

    private var cardsTabContent: some View {
        let cfg = store.registry.settings.tokenDashboardCards
        let visibleCount = cfg.visibleCards.count
        let totalCount = DashboardTokenCard.allCases.count

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("选择要显示的统计卡片与上下顺序")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("已启 \(visibleCount)/\(totalCount)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                    .orbitNumericTransition()
            }

            VStack(spacing: 4) {
                ForEach(cfg.orderedCards) { card in
                    let enabled = cfg.isEnabled(card)
                    let canUp = cfg.canMoveCard(card, direction: .up)
                    let canDown = cfg.canMoveCard(card, direction: .down)

                    HStack(spacing: 7) {
                        Button {
                            withAnimation(snappyAnim) {
                                store.updateDashboardTokenCards { $0.toggleCard(card) }
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: enabled ? "checkmark.square.fill" : "square")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundColor(enabled ? .accentColor : .secondary.opacity(0.6))

                                Image(systemName: card.symbolName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(enabled ? .primary : .secondary)
                                    .frame(width: 15, alignment: .center)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(card.title)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(enabled ? .primary : .secondary)
                                        .lineLimit(1)
                                    Text(card.subtitle)
                                        .font(.system(size: 9.5))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 3) {
                            CardOrderActionButton(
                                systemImage: "chevron.up",
                                disabled: !canUp,
                                helpText: "上移卡片"
                            ) {
                                withAnimation(snappyAnim) {
                                    store.updateDashboardTokenCards { $0.moveCard(card, direction: .up) }
                                }
                            }
                            CardOrderActionButton(
                                systemImage: "chevron.down",
                                disabled: !canDown,
                                helpText: "下移卡片"
                            ) {
                                withAnimation(snappyAnim) {
                                    store.updateDashboardTokenCards { $0.moveCard(card, direction: .down) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(enabled ? Color.primary.opacity(0.04) : Color.primary.opacity(0.015))
                    )
                    .orbitHoverHighlight(cornerRadius: 7)
                }
            }
            .animation(snappyAnim, value: cfg.orderedCards)

            Divider().opacity(0.45)

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("紧凑密度")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("收紧卡片内边距与图表高度，单屏容纳更多内容")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(
                    get: { store.registry.settings.tokenDashboardCards.compactDensity },
                    set: { newVal in
                        withAnimation(snappyAnim) {
                            store.updateDashboardTokenCards { $0.compactDensity = newVal }
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            Divider().opacity(0.45)

            HStack {
                Button {
                    withAnimation(snappyAnim) {
                        store.resetDashboardTokenCards()
                    }
                } label: {
                    Label("恢复默认卡片", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(cfg == .default)

                Spacer()

                Text("实时保存")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
            }
        }
    }

    private var clientOrderTabContent: some View {
        let baseClients = effectiveAvailableClients
        let orderedClients = store.orderedTokenClients(from: baseClients)

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("把常用客户端放前，不常用的放后")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(store.hasCustomTokenClientOrder ? "已自定义" : "默认按用量")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(store.hasCustomTokenClientOrder ? .accentColor : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (store.hasCustomTokenClientOrder ? Color.accentColor : Color.primary).opacity(0.09)
                    )
                    .clipShape(Capsule())
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 4) {
                    ForEach(Array(orderedClients.enumerated()), id: \.element.id) { idx, client in
                        let tint = TokenAnalyticsStyle.color(for: client)
                        let canUp = store.canMoveTokenClient(client, direction: .up, available: baseClients)
                        let canDown = store.canMoveTokenClient(client, direction: .down, available: baseClients)

                        HStack(spacing: 7) {
                            Text("\(idx + 1)")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(idx < 3 ? .accentColor : .secondary)
                                .frame(width: 14, alignment: .center)

                            Circle()
                                .fill(tint)
                                .frame(width: 7.5, height: 7.5)

                            Text(client.displayName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            Spacer(minLength: 4)

                            HStack(spacing: 3) {
                                CardOrderActionButton(
                                    systemImage: "arrow.up.to.line",
                                    disabled: idx == 0,
                                    helpText: "置顶到最前"
                                ) {
                                    withAnimation(snappyAnim) {
                                        store.pinTokenClientToFront(client, available: baseClients)
                                    }
                                }
                                CardOrderActionButton(
                                    systemImage: "chevron.up",
                                    disabled: !canUp,
                                    helpText: "向前一位"
                                ) {
                                    withAnimation(snappyAnim) {
                                        store.moveTokenClient(client, direction: .up, available: baseClients)
                                    }
                                }
                                CardOrderActionButton(
                                    systemImage: "chevron.down",
                                    disabled: !canDown,
                                    helpText: "向后一位"
                                ) {
                                    withAnimation(snappyAnim) {
                                        store.moveTokenClient(client, direction: .down, available: baseClients)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                        .orbitHoverHighlight(cornerRadius: 7)
                    }
                }
                .animation(snappyAnim, value: orderedClients)
            }
            .frame(maxHeight: 236)

            Text("提示：客户端筛选栏支持鼠标滚轮左右滑动、直接拖拽芯片或右键调序。")
                .font(.system(size: 9.5))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider().opacity(0.45)

            HStack {
                Button {
                    withAnimation(snappyAnim) {
                        store.resetTokenClientOrder()
                    }
                } label: {
                    Label("恢复默认（按用量排序）", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!store.hasCustomTokenClientOrder)

                Spacer()

                Text("实时保存")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - Unified Token Usage Panel (Adaptive, 5 Customizable Cards)

public struct TokenUsagePopoverView: View {
    @ObservedObject public var store: AppStore
    public var onOpenDashboard: (() -> Void)?

    public enum BreakdownTab: String, CaseIterable, Identifiable {
        case models = "模型排行"
        case projects = "项目排行"
        public var id: String { rawValue }

        public var shortTitle: String {
            switch self {
            case .models: return "模型"
            case .projects: return "项目"
            }
        }
    }

    public nonisolated static let defaultBreakdownTab: BreakdownTab = .models

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var envReduceMotion

    @AppStorage(PulsarPrivacy.preferenceKey) private var masksAccountEmails = true
    @State private var showKPIDetail = false
    @State private var showSpeedDetail = false
    @State private var showAllSpeeds = false
    @State private var showClientChoices = false

    private var selectedClient: TokenClientID? {
        get { store.tokenClientFilter }
        nonmutating set { store.tokenClientFilter = newValue }
    }

    private func displayed(_ value: String) -> String {
        PulsarPrivacy.text(value, masked: masksAccountEmails)
    }
    @State private var selectedHeatmapDate: String? = nil
    @State private var hoveredHeatmapDate: String? = nil
    @State private var hoveredHeatmapRow: Int? = nil
    @State private var selectedBreakdownTab: BreakdownTab = .models
    @State private var showCustomDatePopover: Bool = false
    @State private var showCardCustomizer: Bool = false
    @State private var draggingClient: TokenClientID? = nil
    @State private var dragOverClient: TokenClientID? = nil
    @State private var exportToastMessage: String? = nil
    @State private var exportToastIsError: Bool = false
    @State private var exportToastTask: Task<Void, Never>? = nil

    public init(
        store: AppStore,
        onOpenDashboard: (() -> Void)? = nil
    ) {
        self.store = store
        self.onOpenDashboard = onOpenDashboard
    }

    private var reduceMotion: Bool {
        envReduceMotion || OrbitMotion.isReducedMotion
    }

    private var pillAnim: Animation {
        reduceMotion ? .linear(duration: 0.05) : OrbitMotion.pill
    }

    private var snappyAnim: Animation {
        reduceMotion ? .linear(duration: 0.05) : OrbitMotion.snappy
    }

    private var hoverAnim: Animation {
        reduceMotion ? .linear(duration: 0.04) : OrbitMotion.hover
    }

    private var cardTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.988, anchor: .top)),
            removal: .opacity
        )
    }

    private var effectiveSpeed: LiveTokenSpeedSnapshot { store.effectiveLiveTokenSpeed }

    private var nestedSubtleSurface: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.055)
            : Color.black.opacity(0.036)
    }

    private var nestedSubtleBorder: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.06)
    }

    /// Explicit appearance-resolved inks used inside macOS 26/27 `.glassEffect` controls
    /// so dynamic Liquid Glass vibrancy passes never invert label/icon contrast across Light/Dark wallpapers.
    private var glassPrimaryInk: Color {
        colorScheme == .dark ? Color.white.opacity(0.92) : Color.black.opacity(0.84)
    }

    private var glassSecondaryInk: Color {
        colorScheme == .dark ? Color.white.opacity(0.64) : Color.black.opacity(0.56)
    }

    private var glassControlTintFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.042)
    }

    private var glassControlSpecularBorder: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color.white.opacity(0.24), Color.white.opacity(0.06)]
                : [Color.white.opacity(0.90), Color.black.opacity(0.10)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public var body: some View {
        let speed = effectiveSpeed
        let cardConfig = store.registry.settings.tokenDashboardCards
        let visibleCards = cardConfig.visibleCards
        let compactDensity = cardConfig.compactDensity
        let dateSelection = store.tokenUsageDateSelection

        return GeometryReader { geo in
            let availableWidth = geo.size.width > 1 ? geo.size.width : store.visiblePopoverSize.width
            let isUltraNarrow = availableWidth < 370
            let isCompactWidth = availableWidth < 460
            let contentPad: CGFloat = isUltraNarrow ? 9 : (isCompactWidth ? 10.5 : 12.5)
            let cardPad: CGFloat = compactDensity ? 8.5 : (isUltraNarrow ? 9.5 : 11.5)
            let cardSpacing: CGFloat = compactDensity ? 7 : (isUltraNarrow ? 8.5 : 10.5)
            let cardInnerWidth = max(180, availableWidth - contentPad * 2 - cardPad * 2)
            let availableClients = store.tokenUsage?.ranges[.allTime]?.byClient.map(\.client) ?? []

            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    unifiedTopControlBar(
                        availableWidth: availableWidth,
                        contentPad: contentPad,
                        availableClients: availableClients,
                        dateSelection: dateSelection
                    )

                    if store.tokenUsage != nil {
                        let summary = store.tokenUsageSummary(for: dateSelection, clientFilter: selectedClient) ?? .empty(range: .today)
                        let heatmapCells = visibleCards.contains(.heatmap) ? store.tokenUsageHeatmap(clientFilter: selectedClient) : []
                        let trend = visibleCards.contains(.kpiGrid) || visibleCards.contains(.dailyTrend)
                            ? store.tokenTrend(for: dateSelection, client: selectedClient) : []

                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: cardSpacing) {
                                if visibleCards.isEmpty {
                                    emptyCardsNoticeCard(cardPad: cardPad)
                                        .transition(cardTransition)
                                } else {
                                    ForEach(visibleCards) { card in
                                        unifiedCardView(
                                            for: card,
                                            trend: trend,
                                            summary: summary,
                                            heatmapCells: heatmapCells,
                                            speed: speed,
                                            dateSelection: dateSelection,
                                            availableWidth: availableWidth,
                                            cardInnerWidth: cardInnerWidth,
                                            cardPad: cardPad,
                                            compactDensity: compactDensity
                                        )
                                        .transition(cardTransition)
                                    }
                                }
                            }
                            .padding(.horizontal, contentPad)
                            .padding(.top, 3)
                            .padding(.bottom, compactDensity ? 10 : 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .animation(snappyAnim, value: dateSelection)
                            .animation(snappyAnim, value: selectedClient)
                            .animation(snappyAnim, value: visibleCards)
                            .animation(snappyAnim, value: compactDensity)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if store.isScanningTokenUsage {
                        ScrollView(.vertical, showsIndicators: false) {
                            scanningPlaceholderCard(availableWidth: availableWidth)
                                .padding(.horizontal, contentPad)
                                .padding(.top, 10)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            emptyScanCard
                                .padding(.horizontal, contentPad)
                                .padding(.top, 10)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }

                    Divider().opacity(0.32)
                    unifiedFooterBar(availableWidth: availableWidth, contentPad: contentPad)
                }
                .frame(width: availableWidth, height: geo.size.height > 1 ? geo.size.height : nil)

                if let toast = exportToastMessage {
                    exportToastBanner(message: toast, isError: exportToastIsError)
                        .padding(.bottom, 34)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(snappyAnim, value: exportToastMessage)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pulsarCanvas()
        .onAppear {
            if store.tokenUsage == nil && !store.isScanningTokenUsage {
                Task { await store.refreshTokenUsage() }
            }
        }
        .onDisappear {
            exportToastTask?.cancel()
            exportToastTask = nil
        }
    }

    // MARK: - Top Control Bar & Horizontal Client Filter Strip

    private func unifiedTopControlBar(
        availableWidth: CGFloat,
        contentPad: CGFloat,
        availableClients: [TokenClientID],
        dateSelection: TokenUsageDateSelection
    ) -> some View {
        let narrow = availableWidth < 390
        let custom = dateSelection.isCustom || showCustomDatePopover
        let summary = store.tokenUsageSummary(for: dateSelection, clientFilter: selectedClient)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                HStack(spacing: 2) {
                    ForEach(TokenUsageRange.presetCases) { range in
                        let active = dateSelection.presetRange == range
                        Button { store.selectTokenUsagePreset(range) } label: {
                            Text(range.displayName).font(.system(size: 11, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? PulsarInk.blue : PulsarInk.muted)
                                .padding(.horizontal, narrow ? 5 : 8).frame(height: 24)
                                .background(active ? PulsarInk.blue.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).fixedSize().accessibilityAddTraits(active ? .isSelected : [])
                    }
                    Button { showCustomDatePopover.toggle() } label: {
                        Image(systemName: custom ? "calendar.badge.checkmark" : "calendar")
                            .font(.system(size: 12)).foregroundStyle(custom ? PulsarInk.blue : PulsarInk.muted)
                            .frame(width: 26, height: 24)
                            .background(custom ? PulsarInk.blue.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("自定义日期").help("选择单日或日期区间")
                    .popover(isPresented: $showCustomDatePopover, arrowEdge: .bottom) {
                        TokenUsageCustomDatePopoverView(store: store, availableBounds: store.tokenUsage?.availableDateBounds,
                                                        isPresented: $showCustomDatePopover)
                    }
                }
                .padding(2).pulsarSurface(radius: 7)

                Spacer(minLength: 1)
                Button { showClientChoices.toggle() } label: {
                    HStack(spacing: 4) {
                        if let client = selectedClient {
                            Circle().fill(TokenAnalyticsStyle.color(for: client)).frame(width: 6, height: 6)
                        }
                        Text(selectedClient?.shortName ?? "全部客户端").lineLimit(1).minimumScaleFactor(0.84)
                        Image(systemName: showClientChoices ? "chevron.up" : "chevron.down").font(.system(size: 8))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selectedClient == nil ? PulsarInk.muted : PulsarInk.blue)
                    .padding(.horizontal, 5).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("选择客户端，拖动或右键可调整顺序")
                if selectedClient != nil {
                    Button { selectedClient = nil } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 20, height: 26)
                    }.buttonStyle(.plain).foregroundStyle(PulsarInk.muted)
                        .help("清除客户端筛选").accessibilityLabel("清除客户端筛选")
                }
            }
            if showClientChoices && !availableClients.isEmpty {
                clientFilterChipsStrip(availableClients: availableClients, isUltraNarrow: narrow)
            }
            HStack(spacing: 7) {
                if let summary, !summary.startDate.isEmpty {
                    let isSingle = summary.startDate == summary.endDate
                    let dates = isSingle ? "\(summary.startDate) \(TokenAnalyticsStyle.weekdayShortCN(for: summary.startDate))"
                        : "\(TokenAnalyticsStyle.shortYearMonthDay(summary.startDate)) – \(TokenAnalyticsStyle.shortYearMonthDay(summary.endDate))"
                    Text(dates).font(.system(size: 10.5, weight: .medium)).monospacedDigit().lineLimit(1)
                        .minimumScaleFactor(0.9).foregroundStyle(PulsarInk.muted)
                    if !narrow || isSingle {
                        Text(isSingle ? "\(summary.byClient.count) 个客户端" : "活跃 \(summary.activeDays) 天")
                            .font(.system(size: 10)).foregroundStyle(PulsarInk.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Button { showCardCustomizer.toggle() } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .medium))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(showCardCustomizer ? PulsarInk.blue : PulsarInk.muted)
                .accessibilityLabel("自定义卡片与客户端排序").help("自定义卡片、密度与客户端顺序")
                .popover(isPresented: $showCardCustomizer, arrowEdge: .bottom) {
                    UnifiedTokenCustomizerPopoverView(store: store, availableClients: availableClients)
                }
                tokenActions
            }
        }
        .padding(.horizontal, contentPad)
        .padding(.top, 8).padding(.bottom, 1)
    }

    private var tokenActions: some View {
        Menu {
            Button { Task { await store.refreshTokenUsage(forceFullRescan: false) } } label: {
                Label("增量扫描本地日志", systemImage: "arrow.clockwise")
            }.disabled(store.isScanningTokenUsage)
            Button { Task { await store.refreshTokenUsage(forceFullRescan: true) } } label: {
                Label("立即全量重扫", systemImage: "arrow.triangle.2.circlepath")
            }.disabled(store.isScanningTokenUsage)
            Divider()
            Button("自定义卡片与客户端排序…") { showCardCustomizer = true }
            Button("导出当前统计为 JSON…") { exportCurrentReportAsJSON() }.disabled(store.tokenUsage == nil)
            Divider()
            Button("在 Finder 中显示归档文件") { store.revealTokenArchiveInFinder() }
            Button("打开归档数据目录") { store.openDataDirectory() }
        } label: {
            Image(systemName: "ellipsis").frame(width: 22, height: 24)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("更多用量操作").help("扫描、导出 JSON 或查看归档")
    }

    private func clientFilterChipsStrip(
        availableClients: [TokenClientID],
        isUltraNarrow: Bool
    ) -> some View {
        let orderedClients = store.orderedTokenClients(from: availableClients)

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: isUltraNarrow ? 4.5 : 5.5) {
                // Pinned "All Clients" Chip
                clientFilterChipButton(
                    title: "全部客户端",
                    dotColor: nil,
                    isSelected: selectedClient == nil,
                    isDragging: false,
                    isDropTarget: false,
                    ultraNarrow: isUltraNarrow
                ) {
                    withAnimation(pillAnim) {
                        selectedClient = nil
                    }
                }
                .contextMenu {
                    if selectedClient != nil {
                        Button("显示全部客户端") {
                            withAnimation(pillAnim) {
                                selectedClient = nil
                            }
                        }
                    }
                    Button("恢复客户端默认顺序") {
                        withAnimation(snappyAnim) {
                            store.resetTokenClientOrder()
                        }
                    }
                    .disabled(!store.hasCustomTokenClientOrder)
                }
                .help("显示全部客户端汇总（滚轮可左右滑动）")

                // User-Orderable Client Chips (Drag & Drop + Right-Click Context Menu)
                ForEach(Array(orderedClients.enumerated()), id: \.element.id) { idx, client in
                    let canUp = store.canMoveTokenClient(client, direction: .up, available: availableClients)
                    let canDown = store.canMoveTokenClient(client, direction: .down, available: availableClients)
                    let isFirst = (idx == 0)
                    let isLast = (idx == orderedClients.count - 1)

                    clientFilterChipButton(
                        title: client.displayName,
                        dotColor: TokenAnalyticsStyle.color(for: client),
                        isSelected: selectedClient == client,
                        isDragging: draggingClient == client,
                        isDropTarget: dragOverClient == client && draggingClient != client,
                        ultraNarrow: isUltraNarrow
                    ) {
                        withAnimation(pillAnim) {
                            selectedClient = (selectedClient == client) ? nil : client
                        }
                    }
                    .onDrag {
                        draggingClient = client
                        return NSItemProvider(object: client.rawValue as NSString)
                    }
                    .onDrop(
                        of: [.plainText],
                        delegate: TokenClientChipDropDelegate(
                            targetClient: client,
                            availableClients: availableClients,
                            store: store,
                            draggingClient: $draggingClient,
                            dragOverClient: $dragOverClient,
                            animation: snappyAnim
                        )
                    )
                    .contextMenu {
                        Button {
                            withAnimation(snappyAnim) {
                                store.pinTokenClientToFront(client, available: availableClients)
                            }
                        } label: {
                            Label("移到最前", systemImage: "arrow.left.to.line")
                        }
                        .disabled(isFirst)

                        Button {
                            withAnimation(snappyAnim) {
                                store.moveTokenClient(client, direction: .up, available: availableClients)
                            }
                        } label: {
                            Label("向前一位", systemImage: "chevron.left")
                        }
                        .disabled(!canUp)

                        Button {
                            withAnimation(snappyAnim) {
                                store.moveTokenClient(client, direction: .down, available: availableClients)
                            }
                        } label: {
                            Label("向后一位", systemImage: "chevron.right")
                        }
                        .disabled(!canDown)

                        Button {
                            withAnimation(snappyAnim) {
                                store.pinTokenClientToEnd(client, available: availableClients)
                            }
                        } label: {
                            Label("移到最后", systemImage: "arrow.right.to.line")
                        }
                        .disabled(isLast)

                        Divider()

                        Button {
                            withAnimation(snappyAnim) {
                                store.resetTokenClientOrder()
                            }
                        } label: {
                            Label("恢复默认顺序", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(!store.hasCustomTokenClientOrder)
                    }
                    .help("点击筛选 \(client.displayName) · 滚轮横滑 · 拖拽或右键可放前放后")
                }
            }
            .padding(.vertical, 2.5)
            .padding(.horizontal, 2)
            .animation(snappyAnim, value: orderedClients)
        }
        .orbitHorizontalWheelScroll()
    }

    private func clientFilterChipButton(
        title: String,
        dotColor: Color?,
        isSelected: Bool,
        isDragging: Bool,
        isDropTarget: Bool,
        ultraNarrow: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isDark = (colorScheme == .dark)
        let activeTint = dotColor ?? Color.accentColor
        let unselectedFill: Color = isDark
            ? Color.white.opacity(0.085)
            : Color.white.opacity(0.58)

        return Button(action: action) {
            HStack(spacing: 4.5) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                }
                Text(title)
                    .font(.system(size: ultraNarrow ? 10.5 : 11, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? glassPrimaryInk : glassSecondaryInk)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, ultraNarrow ? 8 : 9)
            .padding(.vertical, 4)
            .background {
                if isSelected {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    activeTint.opacity(isDark ? 0.30 : 0.21),
                                    activeTint.opacity(isDark ? 0.18 : 0.12),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                } else {
                    Capsule()
                        .fill(unselectedFill)
                }
            }
            .overlay {
                if isDropTarget {
                    Capsule()
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                } else if isSelected {
                    Capsule()
                        .strokeBorder(activeTint.opacity(isDark ? 0.72 : 0.56), lineWidth: 1.0)
                } else {
                    Capsule()
                        .strokeBorder(glassControlSpecularBorder, lineWidth: 0.65)
                }
            }
            .shadow(
                color: isSelected
                    ? activeTint.opacity(isDark ? 0.22 : 0.12)
                    : Color.black.opacity(isDark ? 0.14 : 0.04),
                radius: isSelected ? 2.5 : 1.2,
                y: 0.6
            )
            .contentShape(Capsule())
        }
        .orbitInteractiveButton(
            pressedScale: 0.96,
            hoverTint: isSelected ? nil : Color.primary.opacity(0.05),
            cornerRadius: 99
        )
        .opacity(isDragging ? 0.52 : 1.0)
        .scaleEffect((isDropTarget && !reduceMotion) ? 1.05 : 1.0)
        .animation(hoverAnim, value: isDropTarget)
        .animation(hoverAnim, value: isDragging)
    }

    // MARK: - Unified Card Dispatcher

    @ViewBuilder
    private func unifiedCardView(
        for card: DashboardTokenCard,
        trend: [TokenDailyPoint],
        summary: TokenRangeSummary,
        heatmapCells: [TokenDailyPoint],
        speed: LiveTokenSpeedSnapshot,
        dateSelection: TokenUsageDateSelection,
        availableWidth: CGFloat,
        cardInnerWidth: CGFloat,
        cardPad: CGFloat,
        compactDensity: Bool
    ) -> some View {
        switch card {
        case .kpiGrid:
            VStack(alignment: .leading, spacing: 6) {
                TokenOverview(summary: summary, points: trend, compact: compactDensity, expanded: $showKPIDetail)
                if showKPIDetail { usageDetails(summary: summary, cardPad: cardPad) }
            }
        case .liveSpeed:
            liveSpeedSectionCard(
                speed: speed,
                availableWidth: availableWidth,
                cardInnerWidth: cardInnerWidth,
                cardPad: cardPad,
                compactDensity: compactDensity
            )
        case .heatmap:
            heatmapCard(
                cells: heatmapCells,
                dateSelection: dateSelection,
                availableWidth: availableWidth,
                cardInnerWidth: cardInnerWidth,
                cardPad: cardPad,
                compactDensity: compactDensity
            )
        case .dailyTrend:
            glassContentCard(padding: cardPad) {
                TokenDailyTrend(points: trend, selection: dateSelection, compact: compactDensity) { date in
                    store.selectTokenUsageSingleDay(date)
                }
            }
        case .deepBreakdown:
            TokenBreakdown(summary: summary, speed: speed, width: availableWidth, compact: compactDensity,
                           masked: masksAccountEmails, tab: $selectedBreakdownTab)
        }
    }

    // MARK: - Empty & Scanning Placeholder States

    private func emptyCardsNoticeCard(cardPad: CGFloat) -> some View {
        glassContentCard(padding: cardPad + 8) {
            VStack(spacing: 10) {
                Image(systemName: "rectangle.stack.badge.minus")
                    .font(.system(size: 26))
                    .foregroundColor(.secondary)
                Text("已隐藏全部统计卡片")
                    .font(.system(size: 13, weight: .semibold))
                Text("选择要显示的卡片，或恢复默认的 5 张卡片。")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        showCardCustomizer = true
                    } label: {
                        Label("自定义卡片", systemImage: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        withAnimation(snappyAnim) {
                            store.resetDashboardTokenCards()
                        }
                    } label: {
                        Label("恢复默认卡片", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        }
    }

    private func scanningPlaceholderCard(availableWidth: CGFloat) -> some View {
        glassContentCard(padding: 18) {
            VStack(spacing: 10) {
                PulsarBrandIconView(size: 32, showGlowShadow: true)
                ProgressView()
                    .controlSize(.regular)
                Text("正在扫描本机历史与会话日志…")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("只读本机日志，扫描时不会启动客户端。")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                LocalPrivacyBadge(
                    text: "本机只读统计",
                    compact: availableWidth < 380
                )
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    private var emptyScanCard: some View {
        glassContentCard(padding: 18) {
            VStack(spacing: 10) {
                PulsarBrandIconView(size: 34, showGlowShadow: true)
                Text("尚未扫描本机 Token 日志")
                    .font(.system(size: 13, weight: .semibold))
                Text("点击下方按钮扫描历史基线及本机客户端会话日志。")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await store.refreshTokenUsage() }
                } label: {
                    Label("立即扫描本地日志", systemImage: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Exact counts and source coverage

    private func usageDetails(summary: TokenRangeSummary, cardPad: CGFloat) -> some View {
        let totals = summary.totals
        return glassContentCard(padding: cardPad) {
            VStack(alignment: .leading, spacing: 7) {
                PulsarSectionLabel(title: "用量明细", symbol: "sum")
                detailLine("Token 总量", TokenFormatters.exactTokens(totals.totalTokens))
                detailLine("全部输入", TokenFormatters.exactTokens(totals.totalInputTokens))
                detailLine("输出", TokenFormatters.exactTokens(totals.outputTokens))
                detailLine("其中推理", TokenFormatters.exactTokens(totals.reasoningTokens))
                detailLine("消息数", TokenAnalyticsStyle.exactCount(totals.messageCount))
                if totals.messageCount > 0 {
                    detailLine("每条消息平均用量", TokenFormatters.exactTokens(totals.totalTokens / Int64(totals.messageCount)))
                }
                if summary.activeDays > 0 {
                    let amount = totals.estimatedCostUSD / Double(summary.activeDays)
                    let count = totals.totalTokens / Int64(summary.activeDays)
                    detailLine("活跃日均 · \(summary.activeDays) 天", "\(TokenFormatters.compactTokens(count))  /  \(TokenFormatters.usd(amount))")
                }
                if selectedClient == nil, let days = store.tokenUsage?.allDays {
                    let recorded = days.filter { $0.date >= summary.startDate && $0.date <= summary.endDate && $0.activeTimeMs > 0 }
                    if !recorded.isEmpty {
                        let seconds = recorded.reduce(0.0) { $0 + Double($1.activeTimeMs) / 1000 }
                        let duration = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
                        detailLine("已归档活跃时长 · \(recorded.count) 天", duration)
                    }
                }
                Divider()
                Text("缓存命中按缓存读取量除以全部输入量计算。API 估值按公开单价折算，实际费用以账单为准。")
                    .font(.system(size: 10.5)).foregroundStyle(PulsarInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func detailLine(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).foregroundStyle(PulsarInk.muted)
            Spacer(minLength: 4)
            Text(value).fontWeight(.medium).monospacedDigit().textSelection(.enabled)
        }.font(.system(size: 11))
    }

    // MARK: - Card 2: Complete Live & Recent Model Speed Card (.liveSpeed)

    private func liveSpeedSectionCard(
        speed: LiveTokenSpeedSnapshot,
        availableWidth: CGFloat,
        cardInnerWidth: CGFloat,
        cardPad: CGFloat,
        compactDensity: Bool
    ) -> some View {
        let recent = speed.recentModels.filter { selectedClient == nil || $0.client == selectedClient }
        let active = speed.currentModel.flatMap { selectedClient == nil || $0.client == selectedClient ? $0 : nil }
        let generating = speed.isGenerating && active != nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                PulsarSectionLabel(title: "输出速度", symbol: "waveform.path.ecg")
                Spacer(minLength: 2)
                Circle().fill(generating ? PulsarPalette.fiveHour : Color.secondary).frame(width: 5, height: 5)
                Text(generating ? TokenFormatters.tokensPerSec(active?.latestOutputTokPerSec ?? 0) : "待机")
                    .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                Button { showSpeedDetail.toggle() } label: {
                    Image(systemName: showSpeedDetail ? "chevron.up" : "ellipsis").frame(width: 18, height: 16)
                }
                .buttonStyle(.plain).help("活跃模型、60 秒输出和总吞吐").accessibilityLabel("速度明细")
            }
            HStack {
                Text("全端 60 秒输出 \(TokenFormatters.tokensPerSec(speed.rollingOutputTokPerSec60s))")
                Spacer(minLength: 4)
                Text("近 7 天 · tok/s")
            }
            .font(.system(size: 10)).monospacedDigit().foregroundStyle(PulsarInk.muted)
            .help("均速为各轮输出量合计除以有效时长合计，最新为最近一轮。60 秒速度汇总所有客户端在窗口内的输出。")
            TokenModelSpeedTable(rows: showAllSpeeds ? recent : Array(recent.prefix(6)), masksEmails: masksAccountEmails).equatable()
            if recent.count > 6 {
                Button(showAllSpeeds ? "收起" : "查看全部 \(recent.count) 个模型") { showAllSpeeds.toggle() }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PulsarInk.blue).frame(maxWidth: .infinity, minHeight: 20)
            }
            if showSpeedDetail {
                Divider()
                activeModelSpeedBlock(activeModel: active ?? recent.first, isGenerating: generating,
                                      availableWidth: availableWidth, narrow: availableWidth < 480)
                rollingThroughputBlock(speed: speed, horizontalRow: true)
            }
        }
        .padding(cardPad).pulsarSurface()
    }

    @ViewBuilder
    private func activeModelSpeedBlock(
        activeModel: ModelSpeedStat?,
        isGenerating: Bool,
        availableWidth: CGFloat,
        narrow: Bool
    ) -> some View {
        let rateFontSize: CGFloat = availableWidth < 375 ? 16 : (narrow ? 17.5 : 19.5)

        if let cur = activeModel {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5.5) {
                    ClientPillBadge(client: cur.client, useShortName: true, compact: narrow)
                        .layoutPriority(1)

                    Text(displayed(cur.modelId))
                        .font(.system(size: narrow ? 11 : 11.5, weight: .bold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help("\(displayed(cur.modelId)) (\(cur.client.displayName))")

                    Spacer(minLength: 2)

                    Text(store.relativeTimeAgoString(since: cur.lastActiveAt))
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                HStack(alignment: .center, spacing: narrow ? 7.5 : 10) {
                    Text(TokenFormatters.tokensPerSec(cur.latestOutputTokPerSec))
                        .font(.system(size: rateFontSize, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(isGenerating ? Color(nsColor: .systemGreen) : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                        .fixedSize(horizontal: true, vertical: false)
                        .orbitNumericTransition()

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text("均速 \(TokenFormatters.tokensPerSec(cur.averageOutputTokPerSec))")
                                .orbitNumericTransition()
                            Text("·")
                                .foregroundColor(.secondary.opacity(0.55))
                            Text("峰值 \(TokenFormatters.tokensPerSec(cur.peakOutputTokPerSec))")
                                .orbitNumericTransition()
                        }
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundColor(.primary.opacity(0.86))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)

                        Text("末轮 \(TokenFormatters.compactTokens(cur.lastOutputTokens)) tok / \(TokenAnalyticsStyle.shortDuration(cur.lastDurationSec)) · \(cur.sampleCount) 轮样本")
                            .font(.system(size: 9.5, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(selectedClient == nil ? "当前待机 · 暂无近期测速样本" : "所选客户端暂无近期测速样本")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.primary)
                Text("本地客户端产生新回复后将自动采集输出速度与总吞吐。")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rollingThroughputBlock(
        speed: LiveTokenSpeedSnapshot,
        horizontalRow: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4.5) {
            Text("近 60 秒全客户端合并")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(.secondary)
                .lineLimit(1)

            if horizontalRow {
                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Text("输出速率")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Text(TokenFormatters.tokensPerSec(speed.rollingOutputTokPerSec60s))
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(speed.rollingOutputTokPerSec60s >= 0.05 ? Color(nsColor: .systemGreen) : .primary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .orbitNumericTransition()
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Text("总吞吐")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Text(TokenFormatters.tokensPerSec(speed.rollingTotalTokPerSec60s))
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.primary.opacity(0.88))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .orbitNumericTransition()
                    }
                }
            } else {
                HStack(spacing: 4) {
                    Text("输出速率")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(TokenFormatters.tokensPerSec(speed.rollingOutputTokPerSec60s))
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(speed.rollingOutputTokPerSec60s >= 0.05 ? Color(nsColor: .systemGreen) : .primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .orbitNumericTransition()
                }

                HStack(spacing: 4) {
                    Text("总吞吐")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(TokenFormatters.tokensPerSec(speed.rollingTotalTokPerSec60s))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.primary.opacity(0.88))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .orbitNumericTransition()
                }
            }
        }
    }

    // MARK: - Card 3: Adaptive 16-Week Activity Heatmap (.heatmap)

    private func heatmapCard(
        cells: [TokenDailyPoint],
        dateSelection: TokenUsageDateSelection,
        availableWidth: CGFloat,
        cardInnerWidth: CGFloat,
        cardPad: CGFloat,
        compactDensity: Bool
    ) -> some View {
        let weeks = TokenAnalyticsStyle.buildHeatmapWeeks(from: cells)
        let activeTint = selectedClient.map { TokenAnalyticsStyle.color(for: $0) }
        let customBounds = dateSelection.customBounds
        let todayYMD = TokenFormatters.ymdString(from: Date())

        let hoveredCell = hoveredHeatmapDate.flatMap { d in cells.first(where: { $0.date == d }) }
        let customFocusDate: String? = {
            guard let b = customBounds else { return nil }
            if cells.contains(where: { $0.date == b.endDate }) {
                return b.endDate
            }
            if cells.contains(where: { $0.date == b.startDate }) {
                return b.startDate
            }
            return nil
        }()
        let focusDate: String? = {
            if let h = hoveredCell { return h.date }
            if let cf = customFocusDate { return cf }
            if let chosen = selectedHeatmapDate, cells.contains(where: { $0.date == chosen }) {
                return chosen
            }
            return cells.last(where: { $0.totals.totalTokens > 0 })?.date ?? cells.last?.date
        }()
        let focusCell = focusDate.flatMap { d in cells.first(where: { $0.date == d }) }

        let colCount = max(weeks.count, 1)
        let weekdayColW: CGFloat = availableWidth < 430 ? 11 : 15
        let cellGap: CGFloat = availableWidth < 380 ? 2.0 : (availableWidth < 460 ? 2.4 : (availableWidth < 560 ? 3.0 : 4.0))
        let matrixInset: CGFloat = 4
        let totalGapsWidth = CGFloat(colCount) * cellGap
        let availableForCells = max(120, cardInnerWidth - matrixInset - weekdayColW - totalGapsWidth)
        let rawCellSize = floor((availableForCells / CGFloat(colCount)) * 2.0) / 2.0
        let maxCellSize: CGFloat = compactDensity ? 18 : 22
        let minReadableCell: CGFloat = 10.5
        let cellSize = min(maxCellSize, max(minReadableCell, rawCellSize))
        let needsHorizontalScroll = rawCellSize < minReadableCell
        let cellCornerRadius: CGFloat = cellSize < 15 ? 2.6 : 3.6
        let legendSquareSize: CGFloat = availableWidth < 430 ? 8 : 9.5

        return glassContentCard(padding: cardPad) {
            VStack(alignment: .leading, spacing: compactDensity ? 7 : 9) {
                HStack(spacing: 6) {
                    PulsarSectionLabel(title: "近 16 周活跃度", symbol: "square.grid.3x3.fill")

                    Spacer(minLength: 4)

                    HStack(spacing: 3) {
                        Text("少")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                        ForEach(0..<5, id: \.self) { lv in
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(TokenAnalyticsStyle.heatmapColor(level: lv, tint: activeTint))
                                .frame(width: legendSquareSize, height: legendSquareSize)
                        }
                        Text("多")
                            .font(.system(size: 9))
                            .foregroundColor(.secondary)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }

                // 7-row × ~17-col Matrix
                Group {
                    if needsHorizontalScroll {
                        ScrollView(.horizontal, showsIndicators: false) {
                            heatmapMatrixView(
                                weeks: weeks,
                                weekdayColW: weekdayColW,
                                cellSize: cellSize,
                                cellGap: cellGap,
                                cellCornerRadius: cellCornerRadius,
                                activeTint: activeTint,
                                customBounds: customBounds,
                                todayYMD: todayYMD,
                                isTodayPreset: dateSelection == .preset(.today),
                                minMonthGap: 2
                            )
                        }
                        .orbitHorizontalWheelScroll()
                    } else {
                        heatmapMatrixView(
                            weeks: weeks,
                            weekdayColW: weekdayColW,
                            cellSize: cellSize,
                            cellGap: cellGap,
                            cellCornerRadius: cellCornerRadius,
                            activeTint: activeTint,
                            customBounds: customBounds,
                            todayYMD: todayYMD,
                            isTodayPreset: dateSelection == .preset(.today),
                            minMonthGap: availableWidth < 480 ? 2 : 1
                        )
                    }
                }

                Divider().opacity(0.36)

                // Hover / Selected Day Detail Box
                if let cell = focusCell {
                    let isHoverPreview = (hoveredCell != nil)
                    let isCurrentCustomSingleDay = (customBounds?.startDate == cell.date && customBounds?.endDate == cell.date)
                    let isCustomRangeEnd = (!isCurrentCustomSingleDay && customBounds?.endDate == cell.date)
                    let isAccentTag = isHoverPreview || isCurrentCustomSingleDay || isCustomRangeEnd
                    let statusTag: String = {
                        if isHoverPreview { return "悬停预览" }
                        if isCurrentCustomSingleDay { return "已选单日" }
                        if isCustomRangeEnd { return "区间末日" }
                        return "近期活跃"
                    }()

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 5) {
                            Text(statusTag)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(isAccentTag ? .accentColor : .secondary)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background((isAccentTag ? Color.accentColor : Color.primary).opacity(0.10))
                                .clipShape(Capsule())
                                .fixedSize(horizontal: true, vertical: false)

                            Text("\(cell.date) \(TokenAnalyticsStyle.weekdayShortCN(for: cell.date))")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.84)

                            Spacer(minLength: 4)

                            Text(TokenFormatters.compactTokens(cell.totals.totalTokens))
                                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .orbitNumericTransition()
                                .help("精确：\(TokenFormatters.exactTokens(cell.totals.totalTokens))")

                            Text(TokenFormatters.usd(cell.totals.estimatedCostUSD))
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(Color(nsColor: .systemGreen))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .orbitNumericTransition()
                        }

                        if cell.totals.totalTokens == 0 {
                            Text("当日无用量记录 · 点击热力图任意格子可直接切换到该日统计")
                                .font(.system(size: 9.5))
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            if availableWidth < 460 {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("精确 \(TokenFormatters.exactTokens(cell.totals.totalTokens)) tok")
                                        .lineLimit(1)
                                    HStack(spacing: 5) {
                                        Text("缓存命中 \(cell.totals.totalInputTokens > 0 ? TokenFormatters.percent(cell.totals.cacheHitRate) : "—")")
                                        Text("·")
                                        Text("\(TokenAnalyticsStyle.exactCount(cell.totals.messageCount)) 条消息")
                                    }
                                    .lineLimit(1)
                                }
                                .font(.system(size: 9.5, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                            } else {
                                HStack(spacing: 8) {
                                    Text("精确 \(TokenFormatters.exactTokens(cell.totals.totalTokens)) tok")
                                    Text("·")
                                    Text("缓存命中 \(cell.totals.totalInputTokens > 0 ? TokenFormatters.percent(cell.totals.cacheHitRate) : "—")")
                                    Text("·")
                                    Text("\(TokenAnalyticsStyle.exactCount(cell.totals.messageCount)) 条消息")
                                }
                                .font(.system(size: 10, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.86)
                            }

                            if !cell.byClient.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 5) {
                                        ForEach(cell.byClient) { item in
                                            let tint = TokenAnalyticsStyle.color(for: item.client)
                                            HStack(spacing: 3.5) {
                                                Circle()
                                                    .fill(tint)
                                                    .frame(width: 5.5, height: 5.5)
                                                Text(item.client.displayName)
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                Text(TokenFormatters.compactTokens(item.totals.totalTokens))
                                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                                    .monospacedDigit()
                                                Text(TokenFormatters.usd(item.totals.estimatedCostUSD))
                                                    .font(.system(size: 9, design: .rounded))
                                                    .monospacedDigit()
                                                    .foregroundColor(.secondary)
                                            }
                                            .padding(.horizontal, 6.5)
                                            .padding(.vertical, 3)
                                            .background(tint.opacity(0.11))
                                            .clipShape(Capsule())
                                        }
                                    }
                                }
                                .orbitHorizontalWheelScroll()
                            }
                        }

                        if !isHoverPreview {
                            Text("点选日期查看单日用量")
                                .font(.system(size: 9))
                                .foregroundColor(.secondary.opacity(0.85))
                                .lineLimit(1)
                                .minimumScaleFactor(0.86)
                        }
                    }
                    .padding(compactDensity ? 7 : 8.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(nestedSubtleSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(nestedSubtleBorder, lineWidth: 0.6)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .animation(hoverAnim, value: cell.date)
                }
            }
        }
    }

    private func heatmapMatrixView(
        weeks: [[TokenDailyPoint?]],
        weekdayColW: CGFloat,
        cellSize: CGFloat,
        cellGap: CGFloat,
        cellCornerRadius: CGFloat,
        activeTint: Color?,
        customBounds: (startDate: String, endDate: String)?,
        todayYMD: String,
        isTodayPreset: Bool,
        minMonthGap: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 3.5) {
            // Month Header Row
            HStack(alignment: .center, spacing: cellGap) {
                Color.clear
                    .frame(width: weekdayColW, height: 11)
                ForEach(Array(weeks.enumerated()), id: \.offset) { colIdx, _ in
                    let label = TokenAnalyticsStyle.monthHeaderLabel(
                        for: colIdx,
                        weeks: weeks,
                        minColumnGap: minMonthGap
                    )
                    let labelAlign: Alignment = (colIdx >= weeks.count - 1) ? .trailing : .leading
                    Color.clear
                        .frame(width: cellSize, height: 11)
                        .overlay(alignment: labelAlign) {
                            if !label.isEmpty {
                                Text(label)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                }
            }
            .frame(height: 11)
            .padding(.horizontal, 2)

            // 7 Weekday Rows
            VStack(alignment: .leading, spacing: cellGap) {
                ForEach(0..<7, id: \.self) { row in
                    let weekdayLabel: String = {
                        switch row {
                        case 0: return "一"
                        case 2: return "三"
                        case 4: return "五"
                        default: return ""
                        }
                    }()
                    let rowContainsHover = (hoveredHeatmapRow == row)

                    HStack(alignment: .center, spacing: cellGap) {
                        Text(weekdayLabel)
                            .font(.system(size: 8.5))
                            .foregroundColor(.secondary)
                            .frame(width: weekdayColW, alignment: .leading)

                        ForEach(Array(weeks.enumerated()), id: \.offset) { colIdx, week in
                            if let point = week[row] {
                                let isInCustomRange: Bool = {
                                    guard let b = customBounds else { return false }
                                    return point.date >= b.startDate && point.date <= b.endDate
                                }()
                                let isCustomEndpoint: Bool = {
                                    guard let b = customBounds else { return false }
                                    return point.date == b.startDate || point.date == b.endDate
                                }()
                                let isTodayHighlighted = isTodayPreset && (point.date == todayYMD)
                                let isHovered = (hoveredHeatmapDate == point.date)

                                let strokeColor: Color = {
                                    if isInCustomRange {
                                        return Color.accentColor
                                    }
                                    if isHovered {
                                        return Color.primary.opacity(0.68)
                                    }
                                    if isTodayHighlighted {
                                        return Color(nsColor: .systemGreen).opacity(0.92)
                                    }
                                    return Color.primary.opacity(0.065)
                                }()
                                let strokeWidth: CGFloat = {
                                    if isCustomEndpoint { return 1.8 }
                                    if isInCustomRange { return 1.35 }
                                    if isHovered { return 1.15 }
                                    if isTodayHighlighted { return 1.25 }
                                    return 0.45
                                }()

                                Button {
                                    withAnimation(snappyAnim) {
                                        selectedHeatmapDate = point.date
                                        store.selectTokenUsageSingleDay(point.date)
                                    }
                                } label: {
                                    RoundedRectangle(cornerRadius: cellCornerRadius, style: .continuous)
                                        .fill(TokenAnalyticsStyle.heatmapColor(level: point.heatmapLevel, tint: activeTint))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: cellCornerRadius, style: .continuous)
                                                .strokeBorder(strokeColor, lineWidth: strokeWidth)
                                        )
                                        .frame(width: cellSize, height: cellSize)
                                        .scaleEffect((isHovered && !reduceMotion) ? 1.16 : 1.0)
                                        .shadow(
                                            color: isInCustomRange
                                                ? Color.accentColor.opacity(0.32)
                                                : (isHovered ? (activeTint ?? Color.accentColor).opacity(0.28) : .clear),
                                            radius: isInCustomRange ? 2.5 : 3,
                                            y: 0.5
                                        )
                                        .animation(hoverAnim, value: isHovered)
                                        .animation(snappyAnim, value: isInCustomRange)
                                }
                                .buttonStyle(.plain)
                                .zIndex(isHovered ? 5 : (isInCustomRange ? 3 : Double(colIdx) * 0.001))
                                .onHover { hovering in
                                    if hovering {
                                        hoveredHeatmapDate = point.date
                                        hoveredHeatmapRow = row
                                    } else {
                                        if hoveredHeatmapDate == point.date {
                                            hoveredHeatmapDate = nil
                                        }
                                        if hoveredHeatmapRow == row && hoveredHeatmapDate == nil {
                                            hoveredHeatmapRow = nil
                                        }
                                    }
                                }
                                .help("\(point.date) (\(TokenAnalyticsStyle.weekdayShortCN(for: point.date)))\nTokens: \(TokenFormatters.exactTokens(point.totals.totalTokens))\n费用: \(TokenFormatters.usd(point.totals.estimatedCostUSD))\n点击切换到该日单日统计")
                            } else {
                                Color.clear
                                    .frame(width: cellSize, height: cellSize)
                            }
                        }
                    }
                    .zIndex(rowContainsHover ? 3 : 0)
                }
            }
            .padding(2)
        }
    }

    // MARK: - Scope and archive coverage

    private func unifiedFooterBar(availableWidth: CGFloat, contentPad: CGFloat) -> some View {
        HStack(spacing: 6) {
            Label("本机统计", systemImage: "checkmark.shield")
                .font(.system(size: 10, weight: .medium)).foregroundStyle(PulsarInk.positive)
                .help("在本机只读解析客户端日志。")
            Spacer(minLength: 2)
            if let snap = store.tokenUsage {
                Text("归档 \(snap.totalDaysCount) 天 · \(snap.liveScannedFilesCount) 个文件")
                    .font(.system(size: 10)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.84)
                    .foregroundStyle(PulsarInk.muted)
                    .help("历史基线 \(snap.seedDaysCount) 天 · 上次扫描 \(store.relativeTimeAgoString(since: snap.lastScannedAt))")
            }
        }
        .padding(.horizontal, contentPad + 2).padding(.vertical, 7)
        .background(PulsarInk.canvas)
    }

    // MARK: - Local JSON Export Action & Toast

    private func exportCurrentReportAsJSON() {
        let selection = store.tokenUsageDateSelection
        guard let summary = store.tokenUsageSummary(for: selection, clientFilter: selectedClient) else { return }
        let speed = effectiveSpeed

        let report = ExportedTokenUsageReport(
            exportedAt: Date(),
            appName: "Pulsar",
            appVersion: AppStore.appVersion,
            selectionLabel: selection.displayName,
            startDate: summary.startDate,
            endDate: summary.endDate,
            isCustomRange: summary.isCustomRange,
            clientFilter: selectedClient?.rawValue,
            summary: summary,
            liveSpeed: speed
        )

        let slugRange: String = {
            if !summary.startDate.isEmpty {
                return summary.startDate == summary.endDate
                    ? summary.startDate
                    : "\(summary.startDate)_to_\(summary.endDate)"
            }
            return TokenFormatters.ymdString(from: Date())
        }()
        let clientSuffix = selectedClient.map { "-\($0.rawValue)" } ?? ""
        let suggestedName = "pulsar-token-usage-\(slugRange)\(clientSuffix).json"

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        guard let payloadData = try? encoder.encode(report) else {
            showExportToast("JSON 序列化失败", isError: true)
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.title = "导出 Token 用量统计 (JSON)"
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        panel.begin { response in
            guard response == .OK, let targetURL = panel.url else { return }
            do {
                try payloadData.write(to: targetURL, options: .atomic)
                Task { @MainActor in
                    showExportToast("已导出 \(targetURL.lastPathComponent)", isError: false)
                }
            } catch {
                Task { @MainActor in
                    showExportToast("导出失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    private func showExportToast(_ message: String, isError: Bool) {
        exportToastTask?.cancel()
        exportToastIsError = isError
        exportToastMessage = message
        exportToastTask = Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                exportToastMessage = nil
            }
        }
    }

    private func exportToastBanner(message: String, isError: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(isError ? Color(nsColor: .systemOrange) : Color(nsColor: .systemGreen))
            Text(displayed(message))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(glassPrimaryInk)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Capsule().fill(glassControlTintFill))
        .overlay(Capsule().strokeBorder(glassControlSpecularBorder, lineWidth: 0.65))
        .orbitGlassCapsule(interactive: false)
        .shadow(color: Color.black.opacity(0.16), radius: 6, y: 2)
    }

    private func glassContentCard<Content: View>(
        padding: CGFloat, @ViewBuilder content: () -> Content
    ) -> some View {
        content().padding(padding).frame(maxWidth: .infinity, alignment: .topLeading).pulsarSurface()
    }
}

// MARK: - Backward-Compatible Dashboard Wrapper (Forwards Directly to Unified Panel)

public struct TokenUsageDashboardView: View {
    @ObservedObject public var store: AppStore

    public init(store: AppStore) {
        self.store = store
    }

    public var body: some View {
        TokenUsagePopoverView(store: store)
    }
}
