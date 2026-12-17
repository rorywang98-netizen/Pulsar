import AppKit
import SwiftUI

func verifyPulsarTheme(_ expect: (Bool, String) -> Void) {
    let suite = "pulsar.test.theme." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else {
        expect(false, "theme test preferences available")
        return
    }
    defer { defaults.removePersistentDomain(forName: suite) }
    expect(PulsarTheme.allCases == [.light, .black], "Offer light and graphite")
    expect(PulsarTheme.saved(in: defaults) == .black, "Start in dark appearance on a new installation")
    defaults.set(false, forKey: PulsarPrivacy.preferenceKey)
    for theme in PulsarTheme.allCases {
        defaults.set(theme.rawValue, forKey: PulsarTheme.preferenceKey)
        let stored = PulsarTheme.saved(in: defaults)
        expect(stored == theme, "Reopen with the selected theme")
        expect(stored.appearance?.name == (theme == .light ? .aqua : .darkAqua), "Native controls follow the selection")
        expect(stored.scheme == (theme == .light ? .light : .dark), "SwiftUI follows the selection")
        expect(!defaults.bool(forKey: PulsarPrivacy.preferenceKey), "A theme change preserves the email preference")
        let level = stored.background.usingColorSpace(.sRGB)?.redComponent ?? -1
        expect(theme == .black ? (0.11...0.21).contains(level) : level > 0.9, "Canvas matches the chosen appearance")
    }
    defaults.set("removed-theme", forKey: PulsarTheme.preferenceKey)
    expect(PulsarTheme.saved(in: defaults) == .black, "Unknown appearance uses a legible default")
}
