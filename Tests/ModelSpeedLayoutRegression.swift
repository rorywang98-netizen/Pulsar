import AppKit
import SwiftUI

/// An actual NSHostingView raster verifies that different badge and count widths
/// never move the endpoints of equally long meters.
@MainActor
func verifyTokenModelSpeedLayout(_ expect: (Bool, String) -> Void) {
    let examples: [(TokenClientID, String, Double, Int)] = [
        (.codex, "gpt-6.2-astra", 1.3, 1),
        (.antigravity, "gemini-4-neon-xhigh", 99.0, 200),
        (.claude, "a-long-synthetic-family-name-2026-12-release", 1234.5, 4),
        (.workbuddy, "tiny", 9.9, 1234)
    ]
    let rows = examples.map { client, name, rate, count in
        ModelSpeedStat(client: client, modelId: name, latestOutputTokPerSec: rate,
                       averageOutputTokPerSec: 42, peakOutputTokPerSec: 1235,
                       latestTotalTokPerSec: rate, sampleCount: count, lastOutputTokens: 12,
                       lastDurationSec: 3, lastActiveAt: .distantPast)
    }
    let widths = TokenModelSpeedColumns(rows: rows)
    expect(widths == TokenModelSpeedColumns(rows: Array(rows.reversed())), "speed widths are independent of row order")
    expect(widths.latest > widths.average, "four digit latest speed retains its full column")
    expect(widths.samples >= TokenModelSpeedColumns(rows: Array(rows.prefix(1))).samples, "sample column accommodates all counts")
    for width in [340, 342, 390, 520] {
        for scheme in [ColorScheme.light, .dark] {
            let bounds = NSRect(x: 0, y: 0, width: CGFloat(width), height: 160)
            let root = TokenModelSpeedTable(rows: rows, masksEmails: true)
                .padding(10)
                .frame(width: bounds.width, height: bounds.height, alignment: .topLeading)
                .background(scheme == .dark ? Color.black : Color.white)
                .environment(\.colorScheme, scheme)
            let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: root)
            window.contentView = host
            host.frame = bounds
            window.displayIfNeeded()
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: bounds) else {
                expect(false, "speed table bitmap available")
                continue
            }
            host.cacheDisplay(in: bounds, to: rep)
            let lines = coloredMeterExtents(rep)
            expect(lines.count == rows.count, "all native speed meters are visible at \(width) \(scheme)")
            if let first = lines.first {
                expect(lines.allSatisfy { abs($0.lowerBound - first.lowerBound) <= 2 && abs($0.upperBound - first.upperBound) <= 2 },
                       "shared meter endpoints at \(width) \(scheme): \(lines)")
            }
            window.orderOut(nil)
        }
    }
}

private func coloredMeterExtents(_ bitmap: NSBitmapImageRep) -> [Range<Int>] {
    guard let image = bitmap.cgImage else { return [] }
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    return bytes.withUnsafeMutableBytes { raw in
        guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return [] }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var meters: [Range<Int>] = []
        var insideBand = false
        for y in 0..<height {
            var start = 0, best = 0..<0
            for x in 0..<width {
                let p = (y * width + x) * 4
                let high = max(raw[p], raw[p+1], raw[p+2]), low = min(raw[p], raw[p+1], raw[p+2])
                if high - low > 30 {
                    if x + 1 - start > best.count { best = start..<(x + 1) }
                } else {
                    start = x + 1
                }
            }
            if best.count > width / 3 {
                if insideBand {
                    if best.count > meters[meters.count-1].count { meters[meters.count-1] = best }
                } else { meters.append(best) }
                insideBand = true
            } else { insideBand = false }
        }
        return meters
    }
}
