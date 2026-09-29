// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum Fmt {
    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let preciseFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func clock(_ date: Date) -> String { clockFormatter.string(from: date) }
    static func preciseClock(_ date: Date) -> String { preciseFormatter.string(from: date) }
    static func day(_ date: Date) -> String { dayFormatter.string(from: date) }

    static func rate(_ hz: Double?) -> String? {
        guard let hz, hz > 0, hz.isFinite else { return nil }
        return "\(number(hz / 1000)) kHz"
    }

    static func rateShort(_ hz: Double?) -> String? {
        guard let hz, hz > 0, hz.isFinite else { return nil }
        return "\(number(hz / 1000))k"
    }

    static func number(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.0005 {
            return String(Int(value.rounded()))
        }
        var s = String(format: "%.3f", value)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    static func rateTransition(_ a: Double, _ b: Double) -> String {
        "\(number(a / 1000)) → \(number(b / 1000)) kHz"
    }

    static func bitrate(_ bps: Double?) -> String? {
        guard let bps, bps > 0 else { return nil }
        let kbps = bps / 1000
        if kbps >= 10000 {
            return String(format: "%.1f Mbps", kbps / 1000)
        }
        return String(format: "%.0f kbps", kbps)
    }

    static func db(_ value: Float?, digits: Int = 1, unit: String = "dBFS") -> String? {
        guard let value else { return nil }
        let suffix = unit.isEmpty ? "" : " \(unit)"
        if value == -.infinity || value < -300 { return "−∞\(suffix)" }
        guard value.isFinite else { return nil }
        return String(format: "%.\(digits)f", value).replacingOccurrences(of: "-", with: "−") + suffix
    }

    static func signed(_ value: Float?, digits: Int = 2) -> String? {
        guard let value, value.isFinite else { return nil }
        let s = String(format: "%+.\(digits)f", value)
        return s.replacingOccurrences(of: "-", with: "−")
    }

    static func frequency(_ hz: Double?) -> String? {
        guard let hz, hz.isFinite, hz >= 0 else { return nil }
        if hz >= 1000 {
            return String(format: "%.2f kHz", hz / 1000)
        }
        if hz >= 100 {
            return String(format: "%.0f Hz", hz)
        }
        return String(format: "%.1f Hz", hz)
    }

    static func axisFrequency(_ hz: Double) -> String {
        if hz >= 1000 {
            return "\(number(hz / 1000))k"
        }
        return number(hz)
    }

    static func duration(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    static func trackTime(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        let total = Int(seconds.rounded(.down))
        if total >= 3600 {
            return duration(seconds)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func frames(_ frames: UInt32?, rate: Double?) -> String? {
        guard let frames else { return nil }
        guard let rate, rate > 0 else { return "\(frames) frames" }
        let ms = Double(frames) / rate * 1000
        return String(format: "%u frames · %.2f ms", frames, ms)
    }

    static func percent(_ value: Float?) -> String? {
        guard let value, value.isFinite else { return nil }
        return String(format: "%.0f %%", value * 100)
    }
}

func fourCC(_ value: UInt32) -> String {
    let bytes = [UInt8((value >> 24) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)]
    if bytes.allSatisfy({ $0 >= 32 && $0 < 127 }), let s = String(bytes: bytes, encoding: .ascii) {
        return "'\(s)'"
    }
    return String(format: "0x%08X", value)
}

func statusText(_ status: OSStatus) -> String {
    "\(status) \(fourCC(UInt32(bitPattern: status)))"
}

func amplitudeDB(_ amplitude: Float) -> Float {
    amplitude > 0 ? 20 * log10(amplitude) : -.infinity
}

func powerDB(_ power: Double) -> Float {
    power > 0 ? Float(10 * log10(power)) : -.infinity
}
