import SwiftUI
import UIKit

/// Design tokens in the D.A.D language: black ground, two surfaces, one accent, large radii,
/// weights 400 and 600 only. Light and dark follow the phone unless Settings says otherwise.
enum Tokens {
    // MARK: Colour

    static let background = dynamic(light: 0xF7F7F8, dark: 0x000000)
    static let raised = dynamic(light: 0xFFFFFF, dark: 0x161617)
    static let sunken = dynamic(light: 0xF0F0F2, dark: 0x161617)
    static let elevated = dynamic(light: 0xFFFFFF, dark: 0x1D1D1F)
    /// Quiet pill and avatar fill.
    static let quiet = dynamic(light: 0xE8E8ED, dark: 0x2A2A2D)
    static let border = dynamic(light: 0x0A0B0D, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.08)
    static let borderStrong = dynamic(light: 0x0A0B0D, lightAlpha: 0.14, dark: 0xFFFFFF, darkAlpha: 0.16)
    static let foreground = dynamic(light: 0x0C0D10, dark: 0xF5F5F7)
    static let muted = dynamic(light: 0x575D66, dark: 0xA1A1A6)
    static let faint = dynamic(light: 0x686D75, dark: 0x8E8E93)
    static let signal = dynamic(light: 0x4F56E8, dark: 0x7C83FF)
    /// Text and icons on the accent.
    static let onSignal = dynamic(light: 0xFFFFFF, dark: 0x000000)
    static let onSuccess = dynamic(light: 0xFFFFFF, dark: 0x000000)
    /// The ring of an open checkbox.
    static let ring = dynamic(light: 0x767C85, dark: 0x77777D)
    /// A pressed quiet surface.
    static let pressed = dynamic(light: 0xDCDCE2, dark: 0x3A3A3E)
    static let signalSoft = dynamic(light: 0x4F56E8, lightAlpha: 0.12, dark: 0x7C83FF, darkAlpha: 0.14)
    static let success = dynamic(light: 0x0F7A4E, dark: 0x3DBE8B)
    static let warning = dynamic(light: 0x965C00, dark: 0xE5A93D)
    static let destructive = dynamic(light: 0xC22F2B, dark: 0xF77672)
    static let info = dynamic(light: 0x1F7AE0, dark: 0x4EA8FF)

    // MARK: Space (4-pt grid) and radius

    static let s1: CGFloat = 4
    static let s2: CGFloat = 8
    static let s3: CGFloat = 12
    static let s4: CGFloat = 16
    static let s5: CGFloat = 20
    static let s6: CGFloat = 24
    static let s8: CGFloat = 32
    static let gutter: CGFloat = 16
    static let radiusControl: CGFloat = 12
    static let radiusPanel: CGFloat = 28
    static let radiusSheet: CGFloat = 28
    /// Minimum hit target.
    static let target: CGFloat = 44

    // MARK: Motion

    static let quick = Animation.easeOut(duration: 0.12)
    static let sheet = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.24)
    /// Rows, bars and folds: settles without a bounce and can be interrupted.
    static let glide = Animation.spring(response: 0.34, dampingFraction: 1)

    private static func dynamic(light: UInt32, lightAlpha: CGFloat = 1, dark: UInt32, darkAlpha: CGFloat = 1) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .light ? UIColor(hex: light, alpha: lightAlpha) : UIColor(hex: dark, alpha: darkAlpha)
        })
    }

    /// A board/status colour from the API (`#RRGGBB`), falling back to the faint grey.
    static func color(hex: String?) -> Color {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return faint }
        return Color(uiColor: UIColor(hex: value, alpha: 1))
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

/// Type scale mapped onto Dynamic Type styles (never fixed point sizes).
extension Font {
    static let mDisplay = Font.largeTitle.weight(.semibold)
    static let mTitle = Font.title2.weight(.semibold)
    static let mTitleSmall = Font.headline
    static let mBody = Font.body
    static let mBodySmall = Font.subheadline
    static let mMeta = Font.footnote
    static let mCaption = Font.caption
    static let mSection = Font.footnote.weight(.semibold)
    /// Hero numeral for the focus timer.
    static let mHero = Font.system(.largeTitle, design: .monospaced).weight(.semibold)
}
