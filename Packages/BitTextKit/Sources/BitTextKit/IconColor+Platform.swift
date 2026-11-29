import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension IconColor {
    /// A page icon's color (Q-P): the system color of that name.
    public nonisolated var platformColor: PlatformColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .mint: .systemMint
        case .teal: .systemTeal
        case .cyan: .systemCyan
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .purple: .systemPurple
        case .pink: .systemPink
        case .brown: .systemBrown
        case .gray: .systemGray
        }
    }

    /// A stored icon color's name as a color; nil for none (the default tint).
    public nonisolated static func platformColor(_ name: String?) -> PlatformColor? {
        name.flatMap(IconColor.init(rawValue:))?.platformColor
    }
}
