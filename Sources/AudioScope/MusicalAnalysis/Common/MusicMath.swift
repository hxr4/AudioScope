// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

enum MusicMath {
    static let noteNames = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    static func midi(_ hz: Double) -> Double {
        69 + 12 * log2(hz / 440)
    }

    static func hz(midi: Double) -> Double {
        440 * pow(2, (midi - 69) / 12)
    }

    static func noteName(_ hz: Double) -> String {
        guard hz > 0, hz.isFinite else { return "—" }
        let m = Int(midi(hz).rounded())
        let name = noteNames[((m % 12) + 12) % 12]
        let octave = m / 12 - 1
        return "\(name)\(octave)"
    }

    static func cents(_ hz: Double, from reference: Double) -> Double {
        1200 * log2(hz / reference)
    }

    static func describe(_ hz: Double?) -> String? {
        guard let hz, hz > 0 else { return nil }
        return "\(noteName(hz)) · \(Int(hz.rounded())) Hz"
    }

    static func percentile(_ sorted: [Double], _ p: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let position = max(0, min(1, p)) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let t = position - Double(lower)
        return sorted[lower] * (1 - t) + sorted[upper] * t
    }

    static func percentileRank(_ sorted: [Double], _ value: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        var low = 0
        var high = sorted.count
        while low < high {
            let mid = (low + high) / 2
            if sorted[mid] < value { low = mid + 1 } else { high = mid }
        }
        return Double(low) / Double(sorted.count)
    }

    static func mean(_ values: [Double]) -> Double {
        values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    static func standardDeviation(_ values: [Double]) -> Double {
        guard values.count > 1 else { return 0 }
        let m = mean(values)
        let v = values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count - 1)
        return sqrt(v)
    }

    static func median(_ values: [Double]) -> Double {
        percentile(values.sorted(), 0.5)
    }

    static func logistic(_ x: Double, scale: Double) -> Double {
        1 / (1 + exp(-x / scale))
    }

    static func level(_ value: Double, low: Double, high: Double) -> String {
        if value >= high { return "HIGH" }
        if value >= low { return "MODERATE" }
        return "LOW"
    }

    static func lowpass(taps: Int, cutoff: Double) -> [Float] {
        let center = Double(taps - 1) / 2
        var h = [Double](repeating: 0, count: taps)
        for n in 0..<taps {
            let x = Double(n) - center
            let sinc = x == 0 ? 2 * cutoff : sin(2 * Double.pi * cutoff * x) / (Double.pi * x)
            let w = 0.42 - 0.5 * cos(2 * Double.pi * Double(n) / Double(taps - 1)) + 0.08 * cos(4 * Double.pi * Double(n) / Double(taps - 1))
            h[n] = sinc * w
        }
        let sum = h.reduce(0, +)
        return h.map { Float($0 / sum) }
    }

    static func periodicHann(_ n: Int, sqrtWindow: Bool = false) -> [Float] {
        (0..<n).map { i in
            let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n))
            return Float(sqrtWindow ? sqrt(w) : w)
        }
    }
}

final class StreamingDecimator {
    let factor: Int
    private let filter: [Float]
    private var pending: [Float] = []

    init(factor: Int) {
        self.factor = max(1, factor)
        if self.factor == 1 {
            filter = [1]
        } else {
            filter = MusicMath.lowpass(taps: 16 * self.factor + 1, cutoff: 0.45 / Double(self.factor))
        }
    }

    func process(_ input: UnsafePointer<Float>, _ count: Int, into output: inout [Float]) {
        guard count > 0 else { return }
        if factor == 1 {
            output.append(contentsOf: UnsafeBufferPointer(start: input, count: count))
            return
        }
        pending.append(contentsOf: UnsafeBufferPointer(start: input, count: count))
        let taps = filter.count
        guard pending.count >= taps else { return }
        let produced = (pending.count - taps) / factor + 1
        let start = output.count
        output.append(contentsOf: repeatElement(0, count: produced))
        pending.withUnsafeBufferPointer { src in
            filter.withUnsafeBufferPointer { f in
                output.withUnsafeMutableBufferPointer { dst in
                    vDSP_desamp(src.baseAddress!, vDSP_Stride(factor), f.baseAddress!, dst.baseAddress! + start, vDSP_Length(produced), vDSP_Length(taps))
                }
            }
        }
        pending.removeFirst(produced * factor)
    }

    func reset() {
        pending.removeAll(keepingCapacity: true)
    }
}

enum VectorOps {
    static func add(_ target: inout [Float], _ other: [Float]) {
        let n = min(target.count, other.count)
        target.withUnsafeMutableBufferPointer { t in
            other.withUnsafeBufferPointer { o in
                vDSP_vadd(t.baseAddress!, 1, o.baseAddress!, 1, t.baseAddress!, 1, vDSP_Length(n))
            }
        }
    }

    static func multiply(_ target: inout [Float], _ other: [Float]) {
        let n = min(target.count, other.count)
        target.withUnsafeMutableBufferPointer { t in
            other.withUnsafeBufferPointer { o in
                vDSP_vmul(t.baseAddress!, 1, o.baseAddress!, 1, t.baseAddress!, 1, vDSP_Length(n))
            }
        }
    }

    static func scale(_ target: inout [Float], _ factor: Float) {
        var f = factor
        target.withUnsafeMutableBufferPointer { t in
            vDSP_vsmul(t.baseAddress!, 1, &f, t.baseAddress!, 1, vDSP_Length(t.count))
        }
    }

    static func rms(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        var r: Float = 0
        vDSP_rmsqv(values, 1, &r, vDSP_Length(values.count))
        return r
    }

    static func peak(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        var m: Float = 0
        vDSP_maxmgv(values, 1, &m, vDSP_Length(values.count))
        return m
    }
}
