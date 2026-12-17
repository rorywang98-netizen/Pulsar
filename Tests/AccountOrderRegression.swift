import Foundation

@MainActor
func verifyAccountOrderRegression(_ expect: (Bool, String) -> Void) {
    let suite = "pulsar.test.account-order." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else {
        expect(false, "account order test preferences available")
        return
    }
    defer { defaults.removePersistentDomain(forName: suite) }

    let a = "private-a@example.test", b = "private-b@example.test", c = "private-c@example.test"
    let ids = [a, b, c]
    let instant = Date(timeIntervalSince1970: 42)
    func displayed(_ order: AccountCardOrder, _ visible: [String], live: String,
                   service: ProviderID = .codex) -> [String] {
        let entries = visible.map { id in
            let account = AccountRecord(id: id, provider: service, email: id, displayName: id,
                                        addedAt: instant, isActiveLive: id == live)
            return PulsarAccountOrder.Entry(account: account, snapshot: nil, settings: AccountCardConfig(),
                                            pool: .autoLowest, now: instant)
        }
        return order.ordered(entries, for: service).map(\.id)
    }

    let order = AccountCardOrder(defaults: defaults)
    expect(displayed(order, [b, a, c], live: a) == ids, "default keeps the active account first")
    expect(!order.move(a, relativeTo: b, after: false, in: ids, for: .codex)
           && !order.move(a, relativeTo: "missing", after: true, in: ids, for: .codex)
           && order.mode(for: .codex) == .automatic, "unchanged or stale drops leave automatic order alone")
    let bounds = [
        a: CGRect(x: 10, y: 20, width: 320, height: 115),
        b: CGRect(x: 10, y: 141, width: 320, height: 94),
        c: CGRect(x: 10, y: 241, width: 320, height: 75)
    ]
    guard let layout = AccountDragLayout(ids: ids, sourceID: a, frames: bounds),
          let reverse = AccountDragLayout(ids: ids, sourceID: c, frames: bounds) else {
        expect(false, "A mounted set of cards can start a drag")
        return
    }
    expect(layout.index(at: CGPoint(x: 30, y: 35)) == 0, "Stay in the original slot while over source")
    expect(layout.index(at: CGPoint(x: 30, y: 187)) == 0, "Do not displace until the midpoint")
    expect(layout.index(at: CGPoint(x: 30, y: 190)) == 1, "Slide past the neighbour")
    expect(layout.index(at: CGPoint(x: 30, y: 240)) == 1, "A gap keeps the same destination")
    expect(layout.index(at: CGPoint(x: 500, y: 210)) == nil, "Dropping outside cancels the move")
    expect(layout.displacement(of: b, to: 2) == -121 && layout.displacement(of: c, to: 1) == 0,
           "Only crossed cards move by the source height plus the gap")
    expect(layout.placeholderOffset(to: 2) == 181, "The placeholder accounts for varying card heights")
    expect(reverse.displacement(of: a, to: 0) == 81 && reverse.placeholderOffset(to: 0) == -221, "Upward layout mirrors the selected slot")
    expect(AccountDragLayout(ids: ids, sourceID: "missing", frames: bounds) == nil, "No obsolete source")
    expect(AccountDragLayout(ids: ids, sourceID: a, frames: [a:bounds[a]!]) == nil, "Wait for complete layout")
    let motion = order.motion
    motion.viewport = CGRect(x: 0, y: 190, width: 340, height: 420)
    expect(motion.velocity(at: CGPoint(x: 42, y: 190)) == -560 && motion.velocity(at: CGPoint(x: 42, y: 610)) == 560,
           "Both edges autoscroll in the expected direction")
    expect(motion.velocity(at: CGPoint(x: 42, y: 400)) == 0 && motion.velocity(at: CGPoint(x: 42, y: 654)) == 0,
           "No scrolling in the middle or outside the popover")
    expect(order.move(a, relativeTo: c, after: true, in: ids, for: .codex),
           "Allow moving the active card to the end")
    let restored = AccountCardOrder(defaults: defaults)
    expect(restored.mode(for: .codex) == .manual && displayed(restored, [c, a, b], live: c) == [b, c, a],
           "reload, switch and refreshed input preserve the complete manual order")
    expect(displayed(restored, ["new2", c, a, "new1"], live: "new2") == [c, a, "new1", "new2"],
           "ignore removed accounts and append new ones independently of active status")
    expect(restored.mode(for: .claude) == .automatic && displayed(restored, ids, live: c, service: .claude) == [c, a, b],
           "unrelated service retains default order for matching IDs")

    for mode in [AccountCardOrder.Mode.remaining, .reset, .automatic] {
        restored.select(mode, for: .codex, visible: [b, c, a])
        expect(displayed(restored, ids, live: c) == [c, a, b], "built-in sort pins current account: \(mode)")
    }
    restored.select(.manual, for: .codex, visible: [c, a, b])
    expect(displayed(restored, ids, live: a) == [b, c, a], "returning to manual restores the last saved order")
    expect(restored.move(a, relativeTo: b, after: false, in: [b, c, a], for: .codex)
           && displayed(restored, ids, live: b) == ids, "upper half inserts before the first card")
    for service in ProviderID.allCases where service.supportsMultiAccount {
        restored.move(c, relativeTo: b, after: false, in: ids, for: service)
        expect(displayed(restored, ids, live: b, service: service) == [a, c, b],
               "middle insertion works for \(service.rawValue)")
    }
    let persisted = defaults.persistentDomain(forName: suite)?.values.compactMap { $0 as? Data } ?? []
    expect(!persisted.isEmpty && persisted.allSatisfy { $0.range(of: Data("@example.test".utf8)) == nil },
           "only hashed account identifiers are persisted")
}
