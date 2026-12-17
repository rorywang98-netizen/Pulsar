import AppKit
import SwiftUI

/// An app preference, independent of the desktop's appearance and of account data.
enum PulsarTheme: String, CaseIterable, Identifiable {
    case light
    case black

    static let preferenceKey = "pulsar.appearance"
    static let initial = PulsarTheme.black

    static func saved(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? initial
    }

    var id: String { rawValue }
    var title: String { self == .black ? "深色" : "浅色" }
    var symbol: String { self == .black ? "moon.fill" : "sun.max.fill" }
    var scheme: ColorScheme { self == .black ? .dark : .light }
    var appearance: NSAppearance? { NSAppearance(named: self == .black ? .darkAqua : .aqua) }
    var background: NSColor {
        self == .black ? NSColor(srgbRed: 0.137, green: 0.149, blue: 0.173, alpha: 1)
                       : NSColor(srgbRed: 0.949, green: 0.957, blue: 0.973, alpha: 1)
    }
}

private struct PulsarCanvas: ViewModifier {
    @AppStorage(PulsarTheme.preferenceKey) private var theme = PulsarTheme.initial

    func body(content: Content) -> some View {
        content
            .background(Color(nsColor: theme.background), ignoresSafeAreaEdges: .all)
            .environment(\.colorScheme, theme.scheme)
            .preferredColorScheme(theme.scheme)
    }
}

extension View {
    func pulsarCanvas() -> some View { modifier(PulsarCanvas()) }

    @ViewBuilder
    func pulsarPopoverBackground() -> some View {
        if #available(macOS 13.3, *) {
            pulsarCanvas().presentationBackground(PulsarInk.canvas)
        } else {
            pulsarCanvas()
        }
    }
}

/// Reuse the privacy key already read by the account, token, menu and settings views.
struct PulsarAppearanceControls: View {
    @AppStorage(PulsarTheme.preferenceKey) private var theme = PulsarTheme.initial
    @AppStorage(PulsarPrivacy.preferenceKey) private var masked = true

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Label("外观", systemImage: "circle.lefthalf.filled")
                Spacer()
                HStack(spacing: 2) {
                    ForEach(PulsarTheme.allCases) { option in
                        let chosen = theme == option
                        Button { theme = option } label: {
                            HStack(spacing: 5) {
                                Image(systemName: option.symbol).font(.system(size: 10))
                                Text(option.title)
                            }
                            .foregroundStyle(chosen ? PulsarInk.blue : PulsarInk.muted)
                            .frame(width: 64, height: 24)
                            .background(chosen ? PulsarInk.blue.opacity(0.14) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .help("切换至\(option.title)外观")
                    }
                }.padding(2).pulsarSurface(radius: 7)
            }
            HStack(spacing: 6) {
                Label("隐藏邮箱", systemImage: masked ? "eye.slash" : "eye")
                Spacer()
                Toggle("隐藏邮箱", isOn: $masked).labelsHidden().toggleStyle(.switch)
                    .controlSize(.small).accessibilityLabel("隐藏邮箱")
            }
            .help("在这台 Mac 上隐藏完整邮箱，以固定短编号区分账号。")
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(PulsarInk.ink)
    }
}
