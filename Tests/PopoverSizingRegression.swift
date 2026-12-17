import CoreGraphics
import Foundation

func verifyPopoverSizingRegression(_ expect: (Bool, String) -> Void) {
    // Negative origins and a Dock below the display must not affect its capacity.
    let display = CGRect(x: -1440, y: -800, width: 1440, height: 840)
    let button = CGRect(x: -50, y: 40, width: 40, height: 24)
    let limits = PopoverSizing(visibleFrame: display, anchor: button)
    let maxSize = CGSize(width: 1422, height: 812)
    let minSize = CGSize(width: 320, height: 360)
    expect(limits.visibleSize(CGSize(width: 5000, height: 5000)) == maxSize,
           "reserve both edges, bottom inset and popover chrome without subtracting the menu bar twice")
    expect(limits.visibleSize(.zero) == minSize, "compact layout is reachable")
    expect(limits.visibleSize(CGSize(width: CGFloat.nan, height: CGFloat.infinity)) == CGSize(width: 390, height: 620),
           "non-finite dimensions use defaults")
    let lower = PopoverSizing(visibleFrame: display, anchor: button.offsetBy(dx: 0, dy: -24),
                              chrome: CGSize(width: 4, height: 16))
    expect(lower.width.upperBound == 1420 && lower.height.upperBound == 792,
           "honor a lower anchor and measured arrow size")
    let other = PopoverSizing(visibleFrame: display, anchor: button.offsetBy(dx: 1440, dy: -100))
    expect(other == limits, "an anchor on another display does not reduce the usable height")

    let big = PopoverSizing(visibleFrame: CGRect(x: 0, y: 40, width: 2560, height: 1360))
    let saved = AppSettings(popoverWidth: 1960, popoverHeight: 1220)
    let request = CGSize(width: 1960, height: 1220)
    expect(big.visibleSize(for: saved) == request && limits.visibleSize(for: saved) == maxSize
           && big.visibleSize(for: saved) == request, "switching displays preserves the larger requested size")
    expect(big.visibleSize(for: AppSettings(popoverWidth: 340, popoverHeight: 920)) == CGSize(width: 340, height: 920),
           "keep existing preferences, including the old limits")

    let origin = CGPoint(x: -380, y: -320)
    func drag(_ edge: PopoverResizeEdge, _ dx: CGFloat, _ dy: CGFloat, _ start: CGSize = request) -> CGSize {
        limits.resized(start: start, edge: edge, from: origin, to: CGPoint(x: origin.x + dx, y: origin.y + dy))
    }
    expect(drag(.left, 12, 20) == CGSize(width: 1410, height: 1220)
           && drag(.right, -12, 20) == CGSize(width: 1410, height: 1220),
           "horizontal handles shrink from the visible edge and preserve a clipped preferred height")
    expect(drag(.bottom, 80, 32) == CGSize(width: 1960, height: 780),
           "dragging up shrinks immediately without changing preferred width")
    expect(drag(.bottomLeft, 200, 12) == CGSize(width: 1222, height: 800)
           && drag(.bottomRight, -200, 12) == CGSize(width: 1222, height: 800),
           "both corners shrink in screen coordinates")
    expect(drag(.bottomRight, 530, -304, minSize) == CGSize(width: 850, height: 664)
           && drag(.bottomLeft, -530, -304, minSize) == CGSize(width: 850, height: 664),
           "both corners can grow from the smallest size")
    expect(drag(.bottomRight, 5000, -5000, minSize) == maxSize
           && drag(.bottomLeft, 5000, 5000) == minSize, "dragging cannot overshoot either bound")
    expect(drag(.bottomRight, 3, -5) == request, "a drag against a screen limit preserves the original preference")

    let tiny = PopoverSizing(visibleFrame: CGRect(x: 0, y: 0, width: 310, height: 350))
    expect(tiny.visibleSize(for: saved) == CGSize(width: 292, height: 322)
           && tiny.width.lowerBound == tiny.width.upperBound && tiny.height.lowerBound == tiny.height.upperBound,
           "a virtual screen smaller than the layout minimum has valid, fixed limits")
    expect(PopoverSizing(visibleFrame: .zero).visibleSize(for: saved) == CGSize(width: 390, height: 620),
           "a transient missing display is safe")
}
