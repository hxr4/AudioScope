// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

struct LogGrid {
    let frequencies: [Float]
    private let low: [Int]
    private let high: [Int]
    private let fraction: [Float]

    init(points: Int, minHz: Double, maxHz: Double, binWidth: Double, bins: Int) {
        let upper = max(maxHz, minHz * 2)
        let step = pow(upper / minHz, 1 / Double(max(points - 1, 1)))
        var frequencies: [Float] = []
        var low: [Int] = []
        var high: [Int] = []
        var fraction: [Float] = []
        for i in 0..<points {
            let f = minHz * pow(step, Double(i))
            let lowerEdge = f / sqrt(step)
            let upperEdge = f * sqrt(step)
            let a = Int((lowerEdge / binWidth).rounded(.up))
            let b = Int((upperEdge / binWidth).rounded(.down))
            frequencies.append(Float(f))
            if b >= a {
                low.append(max(0, min(a, bins - 1)))
                high.append(max(0, min(b, bins - 1)))
                fraction.append(-1)
            } else {
                let exact = f / binWidth
                let i0 = max(0, min(Int(exact.rounded(.down)), bins - 1))
                let i1 = min(i0 + 1, bins - 1)
                low.append(i0)
                high.append(i1)
                fraction.append(Float(exact - Double(i0)))
            }
        }
        self.frequencies = frequencies
        self.low = low
        self.high = high
        self.fraction = fraction
    }

    var count: Int { frequencies.count }

    func power(_ spectrum: UnsafeBufferPointer<Float>, at index: Int) -> Float {
        let lo = low[index]
        let hi = high[index]
        let t = fraction[index]
        if t < 0 {
            var value: Float = 0
            for k in lo...hi where spectrum[k] > value {
                value = spectrum[k]
            }
            return value
        }
        return spectrum[lo] * (1 - t) + spectrum[hi] * t
    }

    func levels(_ spectrum: [Float], into output: inout [Float]) {
        if output.count != count {
            output = [Float](repeating: -160, count: count)
        }
        spectrum.withUnsafeBufferPointer { pointer in
            for i in 0..<count {
                let p = power(pointer, at: i)
                output[i] = p > 1e-16 ? max(-160, 10 * log10(p)) : -160
            }
        }
    }
}

struct LinearGrid {
    let frequencies: [Float]
    private let low: [Int]
    private let high: [Int]

    init(points: Int, binWidth: Double, bins: Int) {
        let columns = max(1, min(points, bins - 1))
        let perColumn = Double(bins - 1) / Double(columns)
        var frequencies: [Float] = []
        var low: [Int] = []
        var high: [Int] = []
        for i in 0..<columns {
            let a = 1 + Int((Double(i) * perColumn).rounded(.down))
            let b = max(a, min(bins - 1, Int((Double(i + 1) * perColumn).rounded(.down))))
            low.append(a)
            high.append(b)
            frequencies.append(Float(Double(a + b) / 2 * binWidth))
        }
        self.frequencies = frequencies
        self.low = low
        self.high = high
    }

    var count: Int { frequencies.count }

    func levels(_ spectrum: [Float], into output: inout [Float]) {
        if output.count != count {
            output = [Float](repeating: -160, count: count)
        }
        spectrum.withUnsafeBufferPointer { pointer in
            for i in 0..<count {
                var value: Float = 0
                for k in low[i]...high[i] where k < pointer.count && pointer[k] > value {
                    value = pointer[k]
                }
                output[i] = value > 1e-16 ? max(-160, 10 * log10(value)) : -160
            }
        }
    }
}
