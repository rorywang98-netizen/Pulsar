import SwiftUI

/// Semantic colors use the selected appearance throughout the window, including
/// the primary readout. No desktop tint or inverse-theme card behind the data.
enum PulsarInk {
    static let canvas = PulsarPalette.color(0xF2F4F8, 0x23262C)
    static let panel = PulsarPalette.color(0xFFFFFF, 0x2E323A)
    static let readout = PulsarPalette.color(0xF6FAFF, 0x333D4B)
    static let line = PulsarPalette.color(0xD4DBE5, 0x474D58)
    static let ink = PulsarPalette.color(0x121C2D, 0xF4F6FA)
    static let muted = PulsarPalette.color(0x526176, 0xBBC3D0)
    static let blue = PulsarPalette.color(0x115EC4, 0x80BAFF)
    static let positive = PulsarPalette.color(0x007962, 0x5CDCBD)
    static let mint = PulsarPalette.color(0x007963, 0x52E6C2)
    static let sky = PulsarPalette.color(0x155FB9, 0x6BBCFF)
    static let amber = PulsarPalette.color(0x995006, 0xFFC46B)
}

extension View {
    func pulsarSurface(radius: CGFloat = 11) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(PulsarInk.panel))
            .overlay(shape.strokeBorder(PulsarInk.line, lineWidth: 0.65).allowsHitTesting(false))
    }

    func pulsarReadout() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return foregroundColor(PulsarInk.ink)
            .background(shape.fill(PulsarInk.readout))
            .overlay(shape.strokeBorder(PulsarInk.line, lineWidth: 0.7).allowsHitTesting(false))
    }
}

/// Rectangular tick marks maintain a common scale across columns. An empty
/// window never receives a minimum-width fill.
struct PulsarMeter: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 5
    var highlighted = false
    var divisions = 0

    var body: some View {
        GeometryReader { frame in
            let width = max(0, frame.size.width)
            let progress = fraction.isFinite ? max(0, min(1, fraction)) : 0
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(highlighted ? 0.14 : 0.085))
                Rectangle().fill(color).frame(width: width * progress)
                if divisions > 1 {
                    ForEach(1..<divisions, id: \.self) { tick in
                        Rectangle().fill(highlighted ? PulsarInk.readout : PulsarInk.panel)
                            .frame(width: 1)
                            .offset(x: width * CGFloat(tick) / CGFloat(divisions) - 0.5)
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius: min(height / 2, 2), style: .continuous))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct PulsarSectionLabel: View {
    let title: String
    let symbol: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(PulsarInk.blue).accessibilityHidden(true)
            Text(title).foregroundStyle(PulsarInk.ink)
        }
        .font(.system(size: 12, weight: .semibold))
        .lineLimit(1)
    }
}
