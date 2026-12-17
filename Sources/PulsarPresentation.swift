import AppKit
import CryptoKit
import SwiftUI

enum PulsarPrivacy {
    static let preferenceKey = "pulsar.maskAccountEmails"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true
    }

    // Compile once. Excluding delimiters keeps surrounding punctuation and status text intact.
    private static let emailPattern = try! NSRegularExpression(
        pattern: #"(?:[\p{L}\p{M}\p{N}A-Za-z0-9.!#$%&'*+/=?^_\x60{|}~-]+|"[^"\r\n]+")@(?:\[[^\]\r\n\s]+\]|[\p{L}\p{M}\p{N}A-Za-z0-9_-]+(?:\.[\p{L}\p{M}\p{N}A-Za-z0-9_-]+)*)"#
    )

    static func text(_ text: String, masked: Bool) -> String {
        guard masked, text.contains("@") else { return text }
        return emailPattern.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..<text.endIndex, in: text), withTemplate: "***"
        )
    }

    static func accountCode(_ account: AccountRecord) -> String {
        let input = Data((account.provider.rawValue + "\0" + account.id).utf8)
        return SHA256.hash(data: input).prefix(3).map { String(format: "%02X", $0) }.joined()
    }

    static func accountName(_ account: AccountRecord, masked: Bool) -> String {
        let value = account.displayName.isEmpty ? account.email : account.displayName
        guard masked else { return value }
        if !account.email.isEmpty && value.caseInsensitiveCompare(account.email) == .orderedSame {
            return "***"
        }
        return text(value, masked: true)
    }
}

enum PulsarSettingsPane: Hashable {
    case general, menuBar, layout, providers, migration
}

@MainActor
final class PulsarSettingsNavigation: ObservableObject {
    static let shared = PulsarSettingsNavigation()
    @Published var selection: PulsarSettingsPane = .general
}

enum PulsarPalette {
    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(value >> 16) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }

    static let fiveHour = color(0x12976A, 0x60D7A1)
    static let weekly = color(0x337FD9, 0x70ADFF)
    static let warning = color(0x985306, 0xFFC76D)
}
