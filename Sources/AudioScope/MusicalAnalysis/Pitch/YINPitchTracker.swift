// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

struct PitchFrame {
    var time: Double
    var f0: Double
    var confidence: Double
    var aperiodicity: Double
    var levelDB: Float
    var voiced: Bool
}

final class YINPitchTracker {
    let sampleRate: Double
    let range: ClosedRange<Double>
    let window: Int
    let tauMin: Int
    let tauMax: Int
    let hop: Int
    let threshold: Float = 0.15
    let minimumConfidence: Double = 0.8
    let gateDB: Float = -55

    private var buffer: [Float]
    private var pending: [Float] = []
    private var correlation: [Float]
    private var prefix: [Float]
    private var cmnd: [Float]
    private var frameIndex = 0

    var frameLength: Int { window + tauMax }
    var framesPerSecond: Double { sampleRate / Double(hop) }

    init(sampleRate: Double, range: ClosedRange<Double>) {
        self.sampleRate = sampleRate
        self.range = range
        tauMin = max(2, Int((sampleRate / range.upperBound).rounded(.down)))
        tauMax = Int((sampleRate / range.lowerBound).rounded(.up))
        window = max(Int(0.04 * sampleRate), tauMax / 2, 256)
        hop = max(64, Int(0.0107 * sampleRate))
        buffer = [Float](repeating: 0, count: window + tauMax)
        correlation = [Float](repeating: 0, count: tauMax + 1)
        prefix = [Float](repeating: 0, count: window + tauMax + 1)
        cmnd = [Float](repeating: 1, count: tauMax + 1)
    }

    func reset() {
        pending.removeAll()
        frameIndex = 0
        for i in 0..<buffer.count { buffer[i] = 0 }
    }

    func process(_ samples: [Float], emit: (PitchFrame, [Float]) -> Void) {
        pending.append(contentsOf: samples)
        var consumed = 0
        while pending.count - consumed >= hop {
            buffer.removeFirst(hop)
            buffer.append(contentsOf: pending[consumed..<(consumed + hop)])
            consumed += hop
            frameIndex += 1
            if frameIndex * hop >= buffer.count {
                emit(analyze(), buffer)
            }
        }
        if consumed > 0 { pending.removeFirst(consumed) }
    }

    func analyze(_ frame: [Float]) -> PitchFrame {
        buffer = frame
        return analyze()
    }

    private func analyze() -> PitchFrame {
        let time = Double(frameIndex * hop) / sampleRate
        var rms: Float = 0
        buffer.withUnsafeBufferPointer { b in
            vDSP_rmsqv(b.baseAddress!, 1, &rms, vDSP_Length(window))
        }
        let level = rms > 0 ? 20 * log10(rms) : -200
        buffer.withUnsafeBufferPointer { b in
            correlation.withUnsafeMutableBufferPointer { c in
                vDSP_conv(b.baseAddress!, 1, b.baseAddress!, 1, c.baseAddress!, 1, vDSP_Length(tauMax + 1), vDSP_Length(window))
            }
        }
        prefix[0] = 0
        for i in 0..<buffer.count {
            prefix[i + 1] = prefix[i] + buffer[i] * buffer[i]
        }
        let e0 = correlation[0]
        cmnd[0] = 1
        var running: Float = 0
        for tau in 1...tauMax {
            let energy = prefix[tau + window] - prefix[tau]
            let d = max(0, e0 + energy - 2 * correlation[tau])
            running += d
            cmnd[tau] = running > 0 ? d * Float(tau) / running : 1
        }
        var best = -1
        var tau = tauMin
        while tau < tauMax {
            if cmnd[tau] < threshold {
                while tau + 1 < tauMax && cmnd[tau + 1] < cmnd[tau] { tau += 1 }
                best = tau
                break
            }
            tau += 1
        }
        if best < 0 {
            var minValue: Float = .greatestFiniteMagnitude
            for t in tauMin..<tauMax where cmnd[t] < minValue {
                minValue = cmnd[t]
                best = t
            }
        }
        guard best > 0 else {
            return PitchFrame(time: time, f0: 0, confidence: 0, aperiodicity: 1, levelDB: level, voiced: false)
        }
        var refined = Double(best)
        if best > 1 && best < tauMax {
            let a = Double(cmnd[best - 1]), b = Double(cmnd[best]), c = Double(cmnd[best + 1])
            let denominator = a - 2 * b + c
            if abs(denominator) > 1e-12 {
                refined += max(-0.5, min(0.5, 0.5 * (a - c) / denominator))
            }
        }
        let aperiodicity = Double(max(0, min(1, cmnd[best])))
        let f0 = sampleRate / refined
        let confidence = 1 - aperiodicity
        let voiced = confidence >= minimumConfidence && level > gateDB && range.contains(f0)
        return PitchFrame(time: time, f0: voiced ? f0 : 0, confidence: confidence, aperiodicity: aperiodicity, levelDB: level, voiced: voiced)
    }
}
