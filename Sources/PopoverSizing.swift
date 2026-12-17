import CoreGraphics
import Foundation

enum PopoverResizeEdge: Equatable, Sendable {
    case left
    case right
    case bottom
    case bottomLeft
    case bottomRight

    var adjustsWidth: Bool {
        switch self {
        case .left, .right, .bottomLeft, .bottomRight: return true
        case .bottom: return false
        }
    }

    var adjustsHeight: Bool {
        switch self {
        case .bottom, .bottomLeft, .bottomRight: return true
        case .left, .right: return false
        }
    }

    var widthSign: CGFloat {
        switch self {
        case .left, .bottomLeft: return -1
        case .right, .bottomRight: return 1
        case .bottom: return 0
        }
    }
}

/// Content limits in AppKit points. The stored preference can exceed them.
struct PopoverSizing: Equatable, Sendable {
    let width: ClosedRange<Double>
    let height: ClosedRange<Double>

    // Keep the resize handles clear of the Dock and screen edges. Use a provisional
    // arrow allowance until a native popover window is available for measurement.
    static let margin: CGFloat = 8
    static let estimatedChrome = CGSize(width: 2, height: 20)

    init(visibleFrame: CGRect, anchor: CGRect? = nil, chrome: CGSize = estimatedChrome) {
        guard !visibleFrame.isEmpty, !visibleFrame.isInfinite, visibleFrame.isFiniteRect else {
            width = AppSettings.popoverWidthRange.lowerBound...AppSettings.defaultPopoverWidth
            height = AppSettings.popoverHeightRange.lowerBound...AppSettings.defaultPopoverHeight
            return
        }
        let display = visibleFrame
        // visibleFrame already excludes the menu bar. A lower status item
        // (e.g. auto-hidden menu bar) may reduce the available space further.
        var top = display.maxY
        if let anchor, anchor.isFiniteRect, anchor.maxX > display.minX, anchor.minX < display.maxX,
           anchor.minY > display.minY {
            top = min(top, anchor.minY)
        }
        let maxWidth = max(1, floor(display.width - Self.margin * 2 - max(0, chrome.width)))
        let maxHeight = max(1, floor(top - display.minY - Self.margin - max(0, chrome.height)))
        width = min(maxWidth, AppSettings.popoverWidthRange.lowerBound)...maxWidth
        height = min(maxHeight, AppSettings.popoverHeightRange.lowerBound)...maxHeight
    }

    func visibleSize(for settings: AppSettings) -> CGSize {
        visibleSize(CGSize(width: settings.popoverWidth, height: settings.popoverHeight))
    }

    func visibleSize(_ requested: CGSize) -> CGSize {
        func fit(_ value: Double, in range: ClosedRange<Double>, fallback: Double) -> Double {
            min(range.upperBound, max(range.lowerBound, (value.isFinite ? value : fallback).rounded()))
        }
        return CGSize(width: fit(requested.width, in: width, fallback: AppSettings.defaultPopoverWidth),
                      height: fit(requested.height, in: height, fallback: AppSettings.defaultPopoverHeight))
    }

    func resized(start: CGSize, edge: PopoverResizeEdge, from origin: CGPoint, to mouse: CGPoint) -> CGSize {
        // Drag from what is actually displayed. A clipped preference survives
        // on axes the user didn't change, including a click at the limit.
        let shown = visibleSize(start)
        let dx = edge.adjustsWidth ? edge.widthSign * (mouse.x - origin.x) : 0
        let dy = edge.adjustsHeight ? origin.y - mouse.y : 0
        let next = visibleSize(CGSize(width: shown.width + dx, height: shown.height + dy))
        return CGSize(width: next.width == shown.width ? start.width : next.width,
                      height: next.height == shown.height ? start.height : next.height)
    }
}

private extension CGRect {
    var isFiniteRect: Bool { minX.isFinite && maxX.isFinite && minY.isFinite && maxY.isFinite }
}
