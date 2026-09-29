// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

enum FormantEstimator {
    static func lpc(_ signal: [Double], order: Int) -> [Double]? {
        let n = signal.count
        guard n > order + 1 else { return nil }
        var r = [Double](repeating: 0, count: order + 1)
        for lag in 0...order {
            var sum = 0.0
            for i in 0..<(n - lag) { sum += signal[i] * signal[i + lag] }
            r[lag] = sum
        }
        guard r[0] > 1e-12 else { return nil }
        r[0] *= 1.0001
        var a = [Double](repeating: 0, count: order + 1)
        a[0] = 1
        var error = r[0]
        for i in 1...order {
            var acc = r[i]
            for j in 1..<i { acc += a[j] * r[i - j] }
            let k = -acc / error
            var next = a
            for j in 1..<i { next[j] = a[j] + k * a[i - j] }
            next[i] = k
            a = next
            error *= (1 - k * k)
            if error <= 0 { return nil }
        }
        return a
    }

    static func envelope(_ a: [Double], sampleRate: Double, points: Int) -> [Double] {
        (0..<points).map { i in
            let omega = Double.pi * Double(i) / Double(points - 1)
            var re = 0.0, im = 0.0
            for (k, coefficient) in a.enumerated() {
                re += coefficient * cos(omega * Double(k))
                im -= coefficient * sin(omega * Double(k))
            }
            let magnitude = sqrt(re * re + im * im)
            return magnitude > 1e-12 ? -20 * log10(magnitude) : 240
        }
    }

    static func estimate(_ frame: [Float], sampleRate: Double) -> [Double]? {
        guard frame.count > 64 else { return nil }
        var x = [Double](repeating: 0, count: frame.count)
        var previous = 0.0
        for i in 0..<frame.count {
            let v = Double(frame[i])
            x[i] = v - 0.97 * previous
            previous = v
        }
        let n = x.count
        for i in 0..<n {
            x[i] *= 0.54 - 0.46 * cos(2 * Double.pi * Double(i) / Double(n - 1))
        }
        let order = min(18, 2 + Int(sampleRate / 1000))
        guard let a = lpc(x, order: order) else { return nil }
        let points = 512
        let env = envelope(a, sampleRate: sampleRate, points: points)
        let hzPerPoint = sampleRate / 2 / Double(points - 1)
        var peaks: [Double] = []
        for i in 1..<(points - 1) {
            let f = Double(i) * hzPerPoint
            guard f >= 200, f <= 4000 else { continue }
            if env[i] > env[i - 1] && env[i] >= env[i + 1] {
                let alpha = env[i - 1], beta = env[i], gamma = env[i + 1]
                let d = alpha - 2 * beta + gamma
                let offset = abs(d) > 1e-12 ? 0.5 * (alpha - gamma) / d : 0
                peaks.append((Double(i) + offset) * hzPerPoint)
            }
        }
        return peaks.count >= 2 ? Array(peaks.prefix(3)) : nil
    }
}
