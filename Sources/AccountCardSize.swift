import SwiftUI

/// Stored separately from the account registry so dragging the slider only
/// updates a local presentation preference. Keep the 100% layout unchanged.
struct AccountCardSize {
    static let key = "pulsar.accountCardScale"
    static let range = 0.85...1.35
    static let standard = 1.0

    let scale: Double

    init(_ value: Double) {
        scale = value.isFinite ? min(Self.range.upperBound, max(Self.range.lowerBound, value)) : Self.standard
    }

    func points(_ base: CGFloat) -> CGFloat { base * CGFloat(scale) }
    func font(_ base: CGFloat) -> CGFloat { max(9.5, points(base)) }

    /// Leave room for both the plan badge and a recognizable account name.
    func stackPlan(width: CGFloat) -> Bool { width < points(337) }

    /// Allow for the outer insets and the gap between two quota columns.
    func columns(width: CGFloat, highlighted: Bool) -> Int {
        let minimum = points(highlighted ? 132 : 110)
        return width - 56 >= 2 * minimum ? 2 : 1
    }
}

struct AccountCardSizeControl: View {
    @Binding var scale: Double

    var body: some View {
        let value = AccountCardSize(scale).scale
        let percent = "\(Int((value * 100).rounded()))%"
        HStack(spacing: 7) {
            Text("卡片大小").fixedSize()
            Slider(value: Binding(get: { AccountCardSize(scale).scale }, set: { scale = AccountCardSize($0).scale }),
                   in: AccountCardSize.range)
                .controlSize(.small)
                .accessibilityLabel("账号卡片大小")
                .accessibilityValue(percent)
            Text(percent).monospacedDigit().frame(width: 36, alignment: .trailing)
            Button {
                scale = AccountCardSize.standard
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .frame(width: 21, height: 21).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(scale == AccountCardSize.standard)
            .accessibilityLabel("恢复卡片默认大小")
            .help("恢复卡片大小至 100%")
        }
        .font(.system(size: 11, weight: .medium))
        .help("调整账号卡片的字号、头像、额度条和间距，紧凑布局可单独设置")
    }
}
