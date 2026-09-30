// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

enum Theme {
    static let background = Color(hex: 0x08090A)
    static let panel = Color(hex: 0x111312)
    static let raised = Color(hex: 0x181B1A)
    static let selection = Color(hex: 0x1B2019)
    static let separator = Color(hex: 0x252927)
    static let grid = Color(hex: 0x1A1D1B)
    static let label = Color(hex: 0x7B827D)
    static let faint = Color(hex: 0x4B514D)
    static let value = Color(hex: 0xE3E6E3)
    static let lime = Color(hex: 0xB9E84A)
    static let green = Color(hex: 0x5CC97A)
    static let amber = Color(hex: 0xE4A73C)
    static let red = Color(hex: 0xEE5A4F)
    static let unknown = Color(hex: 0x5D635F)

    static func mono(_ size: CGFloat = 11.5, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func ui(_ size: CGFloat = 11, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static let header = Font.system(size: 9.5, weight: .semibold)
    static let radius: CGFloat = 1.5

    static func color(_ confidence: Confidence) -> Color {
        switch confidence {
        case .direct: return green
        case .derived: return value.opacity(0.85)
        case .inferred: return amber
        case .unknown: return unknown
        case .notObservable: return faint
        }
    }

    static func color(_ emphasis: Emphasis) -> Color {
        switch emphasis {
        case .normal: return value
        case .good: return green
        case .warning: return amber
        case .error: return red
        case .muted: return unknown
        }
    }

    static func color(_ severity: Severity) -> Color {
        switch severity {
        case .info: return value
        case .attention: return amber
        case .problem: return red
        }
    }

    static func color(_ health: ProviderStatus.Health) -> Color {
        switch health {
        case .ok: return green
        case .warning: return amber
        case .error: return red
        case .idle: return unknown
        }
    }

    static func levelColor(_ db: Float) -> Color {
        if db > 0 { return red }
        if db > -3 { return amber }
        return green
    }
}
