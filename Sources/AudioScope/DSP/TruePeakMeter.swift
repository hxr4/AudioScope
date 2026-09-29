// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

final class TruePeakMeter {
    static let factor = 4
    static let tapsPerPhase = 12

    private let phases: [[Float]]
    private var bufferL: [Float]
    private var bufferR: [Float]
    private var output: [Float]
    private let history = TruePeakMeter.tapsPerPhase - 1
    private var windowL: [Float] = []
    private var windowR: [Float] = []
    private let windowBlocks: Int
    private(set) var maxL: Float = -.infinity
    private(set) var maxR: Float = -.infinity

    init(maxChunk: Int, sampleRate: Double) {
        phases = TruePeakMeter.designPhases()
        bufferL = [Float](repeating: 0, count: maxChunk + TruePeakMeter.tapsPerPhase)
        bufferR = [Float](repeating: 0, count: maxChunk + TruePeakMeter.tapsPerPhase)
        output = [Float](repeating: 0, count: maxChunk)
        windowBlocks = 12
    }

    static func designPhases() -> [[Float]] {
        let taps = factor * tapsPerPhase
        let center = Double(taps) / 2
        var h = [Double](repeating: 0, count: taps)
        for n in 0..<taps {
            let x = (Double(n) - center) / Double(factor)
            let sinc = x == 0 ? 1 : sin(Double.pi * x) / (Double.pi * x)
            let w = 0.42 - 0.5 * cos(2 * Double.pi * Double(n) / Double(taps)) + 0.08 * cos(4 * Double.pi * Double(n) / Double(taps))
            h[n] = sinc * w
        }
        var phases: [[Float]] = []
        for p in 0..<factor {
            var coefficients: [Double] = []
            for k in 0..<tapsPerPhase {
                coefficients.append(h[p + factor * k])
            }
            let sum = coefficients.reduce(0, +)
            let normalized = coefficients.map { Float($0 / sum) }
            phases.append(Array(normalized.reversed()))
        }
        return phases
    }

    var windowPeakL: Float { amplitudeDB(windowL.max() ?? 0) }
    var windowPeakR: Float { amplitudeDB(windowR.max() ?? 0) }

    func process(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ count: Int) {
        guard count > 0, count + history <= bufferL.count else { return }
        let peakL = run(l, count, buffer: &bufferL)
        let peakR = run(r, count, buffer: &bufferR)
        windowL.append(peakL)
        windowR.append(peakR)
        if windowL.count > windowBlocks { windowL.removeFirst(windowL.count - windowBlocks) }
        if windowR.count > windowBlocks { windowR.removeFirst(windowR.count - windowBlocks) }
        maxL = max(maxL, amplitudeDB(peakL))
        maxR = max(maxR, amplitudeDB(peakR))
    }

    private func run(_ input: UnsafePointer<Float>, _ count: Int, buffer: inout [Float]) -> Float {
        let history = self.history
        var samplePeak: Float = 0
        vDSP_maxmgv(input, 1, &samplePeak, vDSP_Length(count))
        var best = samplePeak
        buffer.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            base.advanced(by: history).update(from: input, count: count)
            output.withUnsafeMutableBufferPointer { out in
                for phase in phases {
                    phase.withUnsafeBufferPointer { filter in
                        vDSP_conv(base, 1, filter.baseAddress!, 1, out.baseAddress!, 1, vDSP_Length(count), vDSP_Length(filter.count))
                    }
                    var m: Float = 0
                    vDSP_maxmgv(out.baseAddress!, 1, &m, vDSP_Length(count))
                    best = max(best, m)
                }
            }
            for i in 0..<history {
                base[i] = base[i + count]
            }
        }
        return best
    }

    func resetStatistics() {
        maxL = -.infinity
        maxR = -.infinity
    }
}
