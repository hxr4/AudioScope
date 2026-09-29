// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

struct LoudnessIntegrator {
    private(set) var blocks: [Float] = []
    private(set) var shortTerm: [Float] = []

    static let absoluteGate = pow(10, (-70 + 0.691) / 10)

    mutating func add(block: Double) {
        blocks.append(Float(block))
    }

    mutating func add(shortTerm value: Double) {
        shortTerm.append(Float(value))
    }

    var gatedSeconds: Double {
        Double(blocks.filter { Double($0) > Self.absoluteGate }.count) * 0.1
    }

    func integrated() -> Float? {
        var sum = 0.0
        var count = 0
        for p in blocks where Double(p) > Self.absoluteGate {
            sum += Double(p)
            count += 1
        }
        guard count > 0 else { return nil }
        let relative = sum / Double(count) * 0.1
        var gatedSum = 0.0
        var gatedCount = 0
        for p in blocks where Double(p) > Self.absoluteGate && Double(p) > relative {
            gatedSum += Double(p)
            gatedCount += 1
        }
        guard gatedCount > 0 else { return nil }
        return LoudnessMeter.lufs(gatedSum / Double(gatedCount))
    }

    func loudnessRange() -> Float? {
        let gated = shortTerm.filter { Double($0) > Self.absoluteGate }
        guard gated.count >= 10 else { return nil }
        let mean = gated.reduce(0.0) { $0 + Double($1) } / Double(gated.count)
        let relative = mean * 0.01
        let values = gated.filter { Double($0) > relative }.compactMap { LoudnessMeter.lufs(Double($0)) }.sorted()
        guard values.count >= 2 else { return nil }
        let low = values[Int((Double(values.count - 1) * 0.10).rounded())]
        let high = values[Int((Double(values.count - 1) * 0.95).rounded())]
        return high - low
    }
}

final class LoudnessMeter {
    let sampleRate: Double
    private let setup: vDSP_biquad_Setup
    private var delayL = [Float](repeating: 0, count: 6)
    private var delayR = [Float](repeating: 0, count: 6)
    private var filteredL: [Float]
    private var filteredR: [Float]
    private let subBlockFrames: Int
    private var accumulatorL = 0.0
    private var accumulatorR = 0.0
    private var accumulatedFrames = 0
    private var subBlocks: [Double] = []
    private var subBlockCounter = 0

    private var main = LoudnessIntegrator()
    private var session: LoudnessIntegrator?

    private(set) var momentary: Float?
    private(set) var shortTerm: Float?
    private(set) var maxMomentary: Float?
    private(set) var maxShortTerm: Float?
    private(set) var integrated: Float?
    private(set) var range: Float?
    private(set) var gatedSeconds: Double = 0

    static func lufs(_ power: Double) -> Float? {
        power > 0 ? Float(-0.691 + 10 * log10(power)) : nil
    }

    static func kWeightingCoefficients(sampleRate: Double) -> [Double] {
        var f0 = 1681.974450955533
        let gain = 3.999843853973347
        var q = 0.7071752369554196
        var k = tan(Double.pi * f0 / sampleRate)
        let vh = pow(10, gain / 20)
        let vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q + k * k
        let shelf = [
            (vh + vb * k / q + k * k) / a0,
            2 * (k * k - vh) / a0,
            (vh - vb * k / q + k * k) / a0,
            2 * (k * k - 1) / a0,
            (1 - k / q + k * k) / a0
        ]
        f0 = 38.13547087602444
        q = 0.5003270373238773
        k = tan(Double.pi * f0 / sampleRate)
        a0 = 1 + k / q + k * k
        let highPass = [
            1.0,
            -2.0,
            1.0,
            2 * (k * k - 1) / a0,
            (1 - k / q + k * k) / a0
        ]
        return shelf + highPass
    }

    init(sampleRate: Double, maxChunk: Int) {
        self.sampleRate = sampleRate
        let coefficients = LoudnessMeter.kWeightingCoefficients(sampleRate: sampleRate)
        guard let setup = vDSP_biquad_CreateSetup(coefficients, 2) else {
            fatalError("vDSP_biquad_CreateSetup failed")
        }
        self.setup = setup
        filteredL = [Float](repeating: 0, count: maxChunk)
        filteredR = [Float](repeating: 0, count: maxChunk)
        subBlockFrames = max(1, Int((sampleRate * 0.1).rounded()))
    }

    deinit {
        vDSP_biquad_DestroySetup(setup)
    }

    func process(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ count: Int) {
        guard count > 0, count <= filteredL.count else { return }
        let n = vDSP_Length(count)
        delayL.withUnsafeMutableBufferPointer { d in
            filteredL.withUnsafeMutableBufferPointer { y in
                vDSP_biquad(setup, d.baseAddress!, l, 1, y.baseAddress!, 1, n)
            }
        }
        delayR.withUnsafeMutableBufferPointer { d in
            filteredR.withUnsafeMutableBufferPointer { y in
                vDSP_biquad(setup, d.baseAddress!, r, 1, y.baseAddress!, 1, n)
            }
        }
        var offset = 0
        while offset < count {
            let take = min(count - offset, subBlockFrames - accumulatedFrames)
            var sl: Float = 0
            var sr: Float = 0
            filteredL.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress!.advanced(by: offset), 1, &sl, vDSP_Length(take)) }
            filteredR.withUnsafeBufferPointer { vDSP_svesq($0.baseAddress!.advanced(by: offset), 1, &sr, vDSP_Length(take)) }
            accumulatorL += Double(sl)
            accumulatorR += Double(sr)
            accumulatedFrames += take
            offset += take
            if accumulatedFrames >= subBlockFrames {
                completeSubBlock()
            }
        }
    }

    private func completeSubBlock() {
        let frames = Double(accumulatedFrames)
        let z = accumulatorL / frames + accumulatorR / frames
        accumulatorL = 0
        accumulatorR = 0
        accumulatedFrames = 0
        subBlocks.append(z.isFinite ? z : 0)
        if subBlocks.count > 30 {
            subBlocks.removeFirst(subBlocks.count - 30)
        }
        if subBlocks.count >= 4 {
            let block = subBlocks.suffix(4).reduce(0, +) / 4
            momentary = Self.lufs(block)
            if let m = momentary { maxMomentary = max(maxMomentary ?? m, m) }
            main.add(block: block)
            session?.add(block: block)
        }
        if subBlocks.count >= 30 {
            let st = subBlocks.reduce(0, +) / 30
            shortTerm = Self.lufs(st)
            if let s = shortTerm { maxShortTerm = max(maxShortTerm ?? s, s) }
            main.add(shortTerm: st)
            session?.add(shortTerm: st)
        }
        subBlockCounter += 1
        if subBlockCounter % 5 == 0 {
            integrated = main.integrated()
            gatedSeconds = main.gatedSeconds
            if subBlockCounter % 10 == 0 {
                range = main.loudnessRange()
            }
        }
    }

    func readout() -> LoudnessReadout {
        LoudnessReadout(
            momentary: momentary,
            shortTerm: shortTerm,
            integrated: integrated,
            range: range,
            maxMomentary: maxMomentary,
            maxShortTerm: maxShortTerm,
            gatedSeconds: gatedSeconds
        )
    }

    func beginSession() {
        session = LoudnessIntegrator()
    }

    func endSession() -> (integrated: Float?, range: Float?) {
        defer { session = nil }
        return (session?.integrated(), session?.loudnessRange())
    }

    func resetStatistics() {
        main = LoudnessIntegrator()
        integrated = nil
        range = nil
        maxMomentary = nil
        maxShortTerm = nil
        gatedSeconds = 0
    }
}
