import UIKit
import SwiftUI

struct KeyboardPalette {
    let background: UIColor
    let key: UIColor
    let secondaryKey: UIColor
    let text: UIColor
    let accent: UIColor
    let glass: Bool

    // Solid, gentle feedback follows each theme and keeps its text contrast.
    var pressedKey: UIColor { key.blended(with: text, amount: 0.18) }
    var pressedText: UIColor { text }
    var previewKey: UIColor { key.blended(with: text, amount: 0.12) }

    init(_ settings: KeyboardSettings) {
        glass = false
        switch settings.theme {
        case .glass:
            background = UIColor(hex: "252133")
            key = UIColor(hex: "454150")
            secondaryKey = UIColor(hex: "363240")
            text = .white; accent = UIColor(hex: "CCBCFF")
        case .minimalLight:
            background = UIColor(hex: "ECEEF2"); key = .white
            secondaryKey = UIColor(hex: "D8DBE2"); text = UIColor(hex: "23232B"); accent = UIColor(hex: "6750A4")
        case .minimalDark:
            background = UIColor(hex: "24252A"); key = UIColor(hex: "383A41")
            secondaryKey = UIColor(hex: "303137"); text = UIColor(hex: "F3F3F7"); accent = UIColor(hex: "D2C0FF")
        case .midnight:
            background = UIColor(hex: "080A0E"); key = UIColor(hex: "1B1E26")
            secondaryKey = UIColor(hex: "12151C"); text = UIColor(hex: "E6E9F0"); accent = UIColor(hex: "9FB8FF")
        case .purple:
            background = UIColor(hex: "20132F"); key = UIColor(hex: "3E2657")
            secondaryKey = UIColor(hex: "301D45"); text = UIColor(hex: "F9F1FF"); accent = UIColor(hex: "CFABFF")
        case .sage:
            background = UIColor(hex: "E6EEE8"); key = UIColor(hex: "F9FCF8")
            secondaryKey = UIColor(hex: "CBD9CE"); text = UIColor(hex: "1F342B"); accent = UIColor(hex: "26684E")
        case .lagoon:
            background = UIColor(hex: "102633"); key = UIColor(hex: "213F4E")
            secondaryKey = UIColor(hex: "192F3E"); text = UIColor(hex: "F1FAFD"); accent = UIColor(hex: "8EE3DF")
        case .rose:
            background = UIColor(hex: "2F1D27"); key = UIColor(hex: "523643")
            secondaryKey = UIColor(hex: "402833"); text = UIColor(hex: "FFF4F5"); accent = UIColor(hex: "FFB5BD")
        case .sand:
            background = UIColor(hex: "F2EADD"); key = UIColor(hex: "FFFCF5")
            secondaryKey = UIColor(hex: "DED0BC"); text = UIColor(hex: "392F27"); accent = UIColor(hex: "86522F")
        case .custom:
            background = UIColor(hex: settings.customBackground); key = UIColor(hex: settings.customKey)
            secondaryKey = UIColor(hex: settings.customKey).withAlphaComponent(0.65)
            text = UIColor(hex: settings.customText); accent = UIColor(hex: settings.customAccent)
        }
    }
}

extension UIColor {
    func blended(with other: UIColor, amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r + (r2-r)*amount, green: g + (g2-g)*amount, blue: b + (b2-b)*amount, alpha: 1)
    }

    convenience init(hex: String) {
        let value = UInt64(hex, radix: 16) ?? 0x6750A4
        self.init(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

struct KeyboardPreview: View {
    var settings: KeyboardSettings
    private var palette: KeyboardPalette { KeyboardPalette(settings) }
    var body: some View {
        VStack(spacing: 6) {
            HStack { Text("Hello"); Spacer(); Text("there"); Spacer(); Text("you") }
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Color(palette.accent)).padding(.horizontal, 12).padding(.bottom, 4)
            if settings.numberRow { previewRow(Array("1234567890").map(String.init), small: true) }
            previewRow(Array("qwertyuiop").map(String.init))
            previewRow(Array("asdfghjkl").map(String.init)).padding(.horizontal, 10)
            previewRow(["⇧", "z", "x", "c", "v", "b", "n", "m", "⌫"])
            HStack(spacing: 5) {
                previewKey("123"); previewKey("☺︎")
                Text("space").font(.system(size: 11)).frame(maxWidth: .infinity, minHeight: 27).background(Color(palette.key), in: RoundedRectangle(cornerRadius: 6))
                previewKey("↵")
            }
        }
        .foregroundStyle(Color(palette.text)).padding(12)
        .background(Color(palette.background), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(settings.theme == .glass ? 0.2 : 0), lineWidth: 1))
        .accessibilityLabel("Preview of \(settings.theme.title) keyboard")
    }
    private func previewRow(_ keys: [String], small: Bool = false) -> some View {
        HStack(spacing: 4) { ForEach(Array(keys.enumerated()), id: \.offset) { _, key in previewKey(key, small: small) } }
    }
    private func previewKey(_ value: String, small: Bool = false) -> some View {
        Text(value).font(.system(size: small ? 11 : 14)).frame(maxWidth: .infinity, minHeight: small ? 23 : 29)
            .background(Color(palette.key), in: RoundedRectangle(cornerRadius: 6))
    }
}
