import CryptoKit
import SwiftUI

/// Presentation only. The registry and the order used for account switching stay intact.
final class AccountCardOrder: ObservableObject {
    enum Mode: String, Codable, CaseIterable {
        case automatic, manual, remaining, reset

        var sort: PulsarAccountOrder? {
            switch self {
            case .automatic: return .automatic
            case .manual: return nil
            case .remaining: return .remaining
            case .reset: return .reset
            }
        }

        var title: String { sort?.rawValue ?? "手动顺序" }
    }

    private struct Preference: Codable {
        var mode: Mode = .automatic
        var keys: [String] = []
    }

    private let defaults: UserDefaults
    @Published private var preferences: [ProviderID: Preference] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for provider in ProviderID.allCases where provider.supportsMultiAccount {
            if let data = defaults.data(forKey: Self.key(provider)),
               let saved = try? JSONDecoder().decode(Preference.self, from: data) {
                preferences[provider] = saved
            }
        }
    }

    private static func key(_ provider: ProviderID) -> String {
        "pulsar.accountCardOrder.v1." + provider.rawValue
    }

    private static func fingerprint(_ id: String, for provider: ProviderID) -> String {
        let data = Data("\(provider.rawValue)\u{0}\(id)".utf8)
        return Data(SHA256.hash(data: data)).base64EncodedString()
    }

    func mode(for provider: ProviderID) -> Mode { preferences[provider]?.mode ?? .automatic }

    func select(_ mode: Mode, for provider: ProviderID, visible: [String]) {
        guard provider.supportsMultiAccount else { return }
        var pref = preferences[provider] ?? Preference()
        pref.mode = mode
        if mode == .manual && pref.keys.isEmpty {
            pref.keys = visible.map { Self.fingerprint($0, for: provider) }
        }
        save(pref, for: provider)
    }

    private func save(_ pref: Preference, for provider: ProviderID) {
        guard let data = try? JSONEncoder().encode(pref) else { return }
        defaults.set(data, forKey: Self.key(provider))
        preferences[provider] = pref
    }

    func ordered(_ entries: [PulsarAccountOrder.Entry], for provider: ProviderID) -> [AccountRecord] {
        if let sort = mode(for: provider).sort {
            return entries.filter { $0.account.isActiveLive }.map(\.account)
                + sort.ordered(entries.filter { !$0.account.isActiveLive })
        }

        // Incoming order follows live status and quota. New accounts must keep
        // their place at the end even if one of them becomes the active account.
        let ranks = Dictionary((preferences[provider]?.keys ?? []).enumerated().map { ($1, $0) },
                               uniquingKeysWith: min)
        let ranked = entries.map { ($0.account, ranks[Self.fingerprint($0.account.id, for: provider)] ?? Int.max) }
        return ranked.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            if lhs.0.addedAt != rhs.0.addedAt { return lhs.0.addedAt < rhs.0.addedAt }
            return lhs.0.id < rhs.0.id
        }.map(\.0)
    }

    @discardableResult
    func move(_ source: String, relativeTo target: String, after: Bool, in visible: [String],
              for provider: ProviderID) -> Bool {
        guard provider.supportsMultiAccount, source != target,
              let from = visible.firstIndex(of: source) else { return false }
        var ids = visible
        ids.remove(at: from)
        guard let index = ids.firstIndex(of: target) else { return false }
        ids.insert(source, at: index + (after ? 1 : 0))
        guard ids != visible else { return false }
        save(Preference(mode: .manual, keys: ids.map { Self.fingerprint($0, for: provider) }), for: provider)
        return true
    }

    let motion = AccountCardMotion()

}

struct AccountCardPosition {
    let order: AccountCardOrder
    let provider: ProviderID
    let id: String
    let visible: [String]

    var handle: some View { AccountDragHandle(position: self) }

    @ViewBuilder var menu: some View {
        if let i = visible.firstIndex(of: id) {
            Button("上移一位") {
                if i > 0 { order.move(id, relativeTo: visible[i - 1], after: false, in: visible, for: provider) }
            }.disabled(i == 0)
            Button("下移一位") {
                if i + 1 < visible.count { order.move(id, relativeTo: visible[i + 1], after: true, in: visible, for: provider) }
            }.disabled(i + 1 == visible.count)
        }
    }
}

private struct AccountDragHandle: View {
    let position: AccountCardPosition
    @GestureState private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hovered = false

    var body: some View {
        let motion = position.order.motion
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(dragging || hovered ? PulsarInk.blue : PulsarInk.muted)
            .frame(width: 22, height: 28)
            .background(PulsarInk.blue.opacity(dragging ? 0.16 : hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .accessibilityLabel("拖动排序")
            .help("上下拖动卡片，靠近列表边缘时自动滚动")
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { value in motion.track(value, at: position) }
                    .onEnded { value in motion.release(value.location, at: position, reduced: reduced) }
            )
            .onChange(of: dragging) { active in
                if !active, motion.lift?.id == position.id { motion.cancel() }
            }
    }
}
