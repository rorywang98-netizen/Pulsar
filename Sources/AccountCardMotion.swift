import AppKit
import SwiftUI

/// The resting frames never include the visual offsets. Crossing a neighbour's
/// midpoint moves it once, even when its height differs from the dragged row.
struct AccountDragLayout {
    let ids: [String]
    let frames: [String: CGRect]
    let source: Int
    let gap: CGFloat

    init?(ids: [String], sourceID: String, frames: [String: CGRect]) {
        guard let source = ids.firstIndex(of: sourceID), ids.count > 1,
              ids.allSatisfy({ frames[$0]?.isEmpty == false }) else { return nil }
        self.ids = ids
        self.frames = frames
        self.source = source
        self.gap = max(0, frames[ids[1]]!.minY - frames[ids[0]]!.maxY)
    }

    var sourceFrame: CGRect { frames[ids[source]]! }

    func index(at point: CGPoint) -> Int? {
        guard point.x >= sourceFrame.minX - 12, point.x <= sourceFrame.maxX + 12 else { return nil }
        let lower = ids.prefix(source).firstIndex { point.y < frames[$0]!.midY }
        if let lower { return lower }
        let upper = ids.suffix(from: source + 1).lastIndex { point.y > frames[$0]!.midY }
        return upper ?? source
    }

    func displacement(of id: String, to slot: Int) -> CGFloat {
        guard let i = ids.firstIndex(of: id) else { return 0 }
        if source < i && i <= slot { return -(sourceFrame.height + gap) }
        if slot <= i && i < source { return sourceFrame.height + gap }
        return 0
    }

    func placeholderOffset(to slot: Int) -> CGFloat {
        let target = frames[ids[slot]]!
        return slot > source ? target.maxY - sourceFrame.maxY : target.minY - sourceFrame.minY
    }
}

/// Per-drag state is observed only by card wrappers, not the whole popover.
/// Keep every account mounted until mouse-up so autoscroll can't lose the grab.
@MainActor
final class AccountCardMotion: ObservableObject {
    nonisolated init() {}

    struct Lift {
        let provider: ProviderID
        let layout: AccountDragLayout
        let start: CGPoint
        let scrollOrigin: CGFloat
        var pointer: CGPoint
        var offset: CGSize = .zero
        var slot: Int?
        var id: String { layout.ids[layout.source] }
    }
    @Published private(set) var lift: Lift?
    @Published private(set) var landingID: String?
    private var frames: [ProviderID: [String: CGRect]] = [:]
    weak var marker: NSView?
    var viewport = CGRect.zero
    private var timer: Timer?
    private var lastTick: TimeInterval = 0
    private var landing: DispatchWorkItem?

    deinit { timer?.invalidate(); landing?.cancel() }

    func setFrame(_ frame: CGRect, for position: AccountCardPosition) {
        frames[position.provider, default: [:]][position.id] = frame
    }

    private var scrollView: NSScrollView? { marker?.enclosingScrollView }

    private var scrollOrigin: CGFloat {
        guard let clip = scrollView?.contentView else { return 0 }
        return clip.bounds.minY * (clip.isFlipped ? 1 : -1)
    }

    func track(_ value: DragGesture.Value, at position: AccountCardPosition) {
        if lift == nil {
            guard let layout = AccountDragLayout(ids: position.visible, sourceID: position.id,
                                                 frames: frames[position.provider] ?? [:]) else { return }
            landing?.cancel()
            landingID = nil
            lift = Lift(provider: position.provider, layout: layout, start: value.startLocation,
                        scrollOrigin: scrollOrigin, pointer: value.location, slot: layout.source)
        }
        guard let active = lift, active.id == position.id, active.provider == position.provider,
              active.layout.ids == position.visible else { cancel(); return }
        place(at: value.location)
        if velocity(at: value.location) == 0 {
            stopScrolling()
        } else if timer == nil {
            lastTick = ProcessInfo.processInfo.systemUptime
            let task = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else { timer.invalidate(); return }
                    self.scrollStep()
                }
            }
            timer = task
            RunLoop.main.add(task, forMode: .common)
        }
    }

    private func inList(_ point: CGPoint) -> Bool {
        viewport.isEmpty || viewport.insetBy(dx: -2, dy: -24).contains(point)
    }

    private func place(at point: CGPoint) {
        guard var active = lift else { return }
        let scroll = scrollOrigin - active.scrollOrigin
        active.pointer = point
        active.offset = CGSize(width: max(-4, min(4, (point.x - active.start.x) * 0.12)),
                               height: point.y - active.start.y + scroll)
        let local = CGPoint(x: point.x, y: point.y + scroll)
        active.slot = inList(point) ? active.layout.index(at: local) : nil
        if active.offset != lift?.offset || active.slot != lift?.slot { lift = active }
    }

    // A held pointer keeps scrolling. The velocity ramps up over the last 44pt.
    func velocity(at point: CGPoint) -> CGFloat {
        guard !viewport.isEmpty, inList(point) else { return 0 }
        let edge = min(44, viewport.height * 0.24)
        let bottom = max(0, 1 - (viewport.maxY - point.y) / edge)
        let top = max(0, 1 - (point.y - viewport.minY) / edge)
        return min(1, max(-1, bottom - top)) * 560
    }

    private func scrollStep() {
        guard let active = lift, let scroll = scrollView, let doc = scroll.documentView else {
            stopScrolling(); return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(0.045, max(0, now - lastTick))
        lastTick = now
        let speed = velocity(at: active.pointer)
        let clip = scroll.contentView
        let start = clip.bounds.origin
        let sign: CGFloat = clip.isFlipped ? 1 : -1
        let end = max(0, doc.frame.height - clip.bounds.height)
        var delta = speed * dt
        let layout = active.layout
        let displacement = scrollOrigin - active.scrollOrigin
        // Stop at the first/last card, not the usage summary beyond the list.
        let top = layout.frames[layout.ids[0]]!.minY - displacement - viewport.minY
        let bottom = layout.frames[layout.ids[layout.ids.count - 1]]!.maxY - displacement - viewport.maxY
        delta = max(min(0, top - 7), min(max(0, bottom + 7), delta))
        let y = min(end, max(0, start.y + sign * delta))
        guard abs(y - start.y) > 0.01 else { stopScrolling(); return }
        clip.scroll(to: CGPoint(x: start.x, y: y))
        scroll.reflectScrolledClipView(clip)
        place(at: active.pointer)
    }

    private func stopScrolling() {
        timer?.invalidate()
        timer = nil
    }

    func cancel() {
        stopScrolling()
        if lift != nil { lift = nil }
    }

    func release(_ point: CGPoint, at position: AccountCardPosition, reduced: Bool) {
        stopScrolling()
        place(at: point)
        guard let active = lift, active.provider == position.provider, active.id == position.id,
              active.layout.ids == position.visible else { cancel(); return }
        let destination = active.slot ?? active.layout.source
        let ids = active.layout.ids
        landingID = position.id
        withAnimation(reduced ? nil : .spring(response: 0.29, dampingFraction: 0.84)) {
            if destination != active.layout.source {
                position.order.move(active.id, relativeTo: ids[destination], after: destination > active.layout.source,
                                    in: ids, for: active.provider)
            }
            lift = nil
        }
        let clear = DispatchWorkItem { [weak self] in self?.landingID = nil }
        landing = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduced ? 0 : 0.32), execute: clear)
    }
}

/// The marker is a non-interactive child of the quota scroll document. It
/// resolves only the enclosing scroll view, even when several windows are open.
struct AccountScrollMarker: NSViewRepresentable {
    let motion: AccountCardMotion
    final class Marker: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> NSView {
        let marker = Marker()
        motion.marker = marker
        return marker
    }
    func updateNSView(_ nsView: NSView, context: Context) { motion.marker = nsView }
}

struct AccountCardDropTarget: ViewModifier {
    let position: AccountCardPosition
    let current: Bool
    @ObservedObject private var motion: AccountCardMotion
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme

    init(position: AccountCardPosition, current: Bool) {
        self.position = position
        self.current = current
        self.motion = position.order.motion
    }

    func body(content: Content) -> some View {
        let lift = motion.lift
        let held = lift?.id == position.id && lift?.provider == position.provider
        let slot = lift?.slot ?? lift?.layout.source ?? 0
        let shifted = lift?.layout.displacement(of: position.id, to: slot) ?? 0
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let stretch = min(0.014, 4 / max(300, lift?.layout.sourceFrame.width ?? 300))
        let dark = scheme == .dark
        return content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(current ? PulsarInk.readout : PulsarInk.panel)
                    .shadow(color: .black.opacity(held ? (dark ? 0.46 : 0.18) : 0.025),
                            radius: held ? 11 : 1, x: 0, y: held ? 7 : 1)
                    .shadow(color: .black.opacity(held ? (dark ? 0.26 : 0.10) : 0),
                            radius: held ? 3 : 0, x: 0, y: held ? 2 : 0)
            }
            .overlay {
                shape.strokeBorder(held ? PulsarInk.blue.opacity(0.85) :
                    (current ? PulsarInk.blue.opacity(0.38) : PulsarInk.line), lineWidth: held ? 1.3 : 0.7)
                    .allowsHitTesting(false)
            }
            .scaleEffect(held && !reduced ? 1 + stretch : 1)
            .animation(reduced ? nil : .spring(response: 0.22, dampingFraction: 0.82), value: held)
            .offset(y: shifted)
            .animation(reduced ? nil : .spring(response: 0.27, dampingFraction: 0.86), value: shifted)
            // Pointer movement is deliberately outside the spring. The item
            // follows the cursor without one frame of interpolation lag.
            .offset(held ? (lift?.offset ?? .zero) : .zero)
            .background {
                if held, let lift {
                    shape.fill(PulsarInk.blue.opacity(0.07))
                        .overlay(shape.strokeBorder(PulsarInk.blue.opacity(0.6),
                                 style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
                        .offset(y: lift.layout.placeholderOffset(to: slot))
                        .animation(reduced ? nil : .spring(response: 0.27, dampingFraction: 0.86), value: slot)
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
                motion.setFrame($0, for: position)
            }
            .zIndex(held || motion.landingID == position.id ? 2 : 0)
    }
}

struct AccountDragCaption: View {
    @ObservedObject var motion: AccountCardMotion
    var manual: Bool

    var body: some View {
        let label: String
        if let lift = motion.lift {
            label = lift.slot.map { "移至第 \($0 + 1) 位" } ?? "松开取消"
        } else {
            label = manual ? "手动顺序已保存" : "拖动左侧把手排序"
        }
        return Text(verbatim: label)
            .font(.system(size: 10.5, weight: .medium)).monospacedDigit()
            .foregroundStyle(motion.lift == nil ? PulsarInk.muted : PulsarInk.blue)
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
    }
}
