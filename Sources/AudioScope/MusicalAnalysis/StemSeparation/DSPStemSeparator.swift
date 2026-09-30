// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

final class DSPStemSeparator: StemSeparator {
    let name = "DSP estimate"
    let method = "Harmonic/percussive median filtering (Fitzgerald 2010) with inter-channel coherence centre extraction and frequency weighting. Not a trained model."
    let kind = SeparatorKind.dsp
    let model: String? = nil
    let modelVersion: String? = nil
    let stems: [StemKind] = [.vocals, .bass, .drums, .other]
    let sampleRate: Double

    let size: Int
    let hop: Int
    let bins: Int
    private let context = 17
    private var half: Int { context / 2 }
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    private let outputScale: Float
    private let bassWeight: [Float]
    private let vocalWeight: [Float]

    private var pendingL: [Float] = []
    private var pendingR: [Float] = []
    private var frameL: [Float]
    private var frameR: [Float]
    private var ringLr: [[Float]]
    private var ringLi: [[Float]]
    private var ringRr: [[Float]]
    private var ringRi: [[Float]]
    private var ringMag: [[Float]]
    private var frames = 0
    private var olaL: [[Float]]
    private var olaR: [[Float]]
    private var scratchRe: [Float]
    private var scratchIm: [Float]
    private var scratchTime: [Float]
    private var sortScratch: [Float]

    var latencySeconds: Double { Double(size + half * hop) / sampleRate }

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        size = sampleRate > 30_000 ? 4096 : 2048
        hop = size / 4
        bins = size / 2
        log2n = vDSP_Length(log2(Double(size)).rounded())
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            fatalError("vDSP_create_fftsetup failed")
        }
        self.setup = setup
        window = MusicMath.periodicHann(size, sqrtWindow: true)
        outputScale = 1 / Float(4 * size)
        let binWidth = sampleRate / Double(size)
        var bass = [Float](repeating: 0, count: size / 2)
        var vocal = [Float](repeating: 0, count: size / 2)
        for k in 0..<(size / 2) {
            let f = Double(k) * binWidth
            bass[k] = DSPStemSeparator.taper(f, fullBelow: 150, zeroAbove: 300)
            let rise = 1 - DSPStemSeparator.taper(f, fullBelow: 90, zeroAbove: 180)
            let fall = DSPStemSeparator.taper(f, fullBelow: 7000, zeroAbove: 12_000)
            vocal[k] = rise * fall
        }
        bassWeight = bass
        vocalWeight = vocal
        frameL = [Float](repeating: 0, count: size)
        frameR = [Float](repeating: 0, count: size)
        let empty = [Float](repeating: 0, count: size / 2)
        ringLr = Array(repeating: empty, count: context)
        ringLi = Array(repeating: empty, count: context)
        ringRr = Array(repeating: empty, count: context)
        ringRi = Array(repeating: empty, count: context)
        ringMag = Array(repeating: empty, count: context)
        let zeros = [Float](repeating: 0, count: size)
        olaL = Array(repeating: zeros, count: 4)
        olaR = Array(repeating: zeros, count: 4)
        scratchRe = empty
        scratchIm = empty
        scratchTime = zeros
        sortScratch = [Float](repeating: 0, count: context)
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    static func taper(_ f: Double, fullBelow: Double, zeroAbove: Double) -> Float {
        if f <= fullBelow { return 1 }
        if f >= zeroAbove { return 0 }
        let t = (f - fullBelow) / (zeroAbove - fullBelow)
        return Float(0.5 + 0.5 * cos(Double.pi * t))
    }

    func reset() {
        pendingL.removeAll()
        pendingR.removeAll()
        frames = 0
        for i in 0..<size {
            frameL[i] = 0
            frameR[i] = 0
        }
        for s in 0..<4 {
            for i in 0..<size {
                olaL[s][i] = 0
                olaR[s][i] = 0
            }
        }
    }

    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int, emit: (SeparationHop) -> Void) {
        pendingL.append(contentsOf: UnsafeBufferPointer(start: left, count: count))
        pendingR.append(contentsOf: UnsafeBufferPointer(start: right, count: count))
        var consumed = 0
        while pendingL.count - consumed >= hop {
            frameL.removeFirst(hop)
            frameR.removeFirst(hop)
            frameL.append(contentsOf: pendingL[consumed..<(consumed + hop)])
            frameR.append(contentsOf: pendingR[consumed..<(consumed + hop)])
            consumed += hop
            analyzeFrame()
            if frames > half {
                emit(synthesize())
            }
        }
        if consumed > 0 {
            pendingL.removeFirst(consumed)
            pendingR.removeFirst(consumed)
        }
    }

    private func slot(_ frameIndex: Int) -> Int {
        ((frameIndex % context) + context) % context
    }

    private func forward(_ input: [Float], re: inout [Float], im: inout [Float]) {
        var windowed = [Float](repeating: 0, count: size)
        vDSP_vmul(input, 1, window, 1, &windowed, 1, vDSP_Length(size))
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: bins) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(bins))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
            }
        }
    }

    private func analyzeFrame() {
        let s = slot(frames)
        forward(frameL, re: &ringLr[s], im: &ringLi[s])
        forward(frameR, re: &ringRr[s], im: &ringRi[s])
        for k in 0..<bins {
            let mr = (ringLr[s][k] + ringRr[s][k]) * 0.5
            let mi = (ringLi[s][k] + ringRi[s][k]) * 0.5
            ringMag[s][k] = sqrt(mr * mr + mi * mi)
        }
        frames += 1
    }

    private func synthesize() -> SeparationHop {
        let center = frames - 1 - half
        let c = slot(center)
        let available = min(context, frames)
        let oldest = frames - available
        var masks = [[Float]](repeating: [Float](repeating: 0, count: bins), count: 4)
        var midPower = [Float](repeating: 0, count: bins)
        var sidePower = [Float](repeating: 0, count: bins)
        var harmonicEnergy: Double = 0
        var totalEnergy: Double = 0

        for k in 0..<bins {
            var n = 0
            for f in oldest..<frames {
                sortScratch[n] = ringMag[slot(f)][k]
                n += 1
            }
            let harmonic = DSPStemSeparator.median(&sortScratch, n)
            n = 0
            let lo = max(0, k - half)
            let hi = min(bins - 1, k + half)
            for j in lo...hi {
                sortScratch[n] = ringMag[c][j]
                n += 1
            }
            let percussive = DSPStemSeparator.median(&sortScratch, n)
            let h2 = harmonic * harmonic
            let p2 = percussive * percussive
            let mh = h2 / (h2 + p2 + 1e-20)
            let mp = 1 - mh

            let lr = ringLr[c][k], li = ringLi[c][k], rr = ringRr[c][k], ri = ringRi[c][k]
            let pl = lr * lr + li * li
            let pr = rr * rr + ri * ri
            let crossRe = lr * rr + li * ri
            let crossIm = li * rr - lr * ri
            let coherence = 2 * sqrt(crossRe * crossRe + crossIm * crossIm) / (pl + pr + 1e-20)
            let al = sqrt(pl), ar = sqrt(pr)
            let pan = abs(al - ar) / (al + ar + 1e-20)
            var centre = coherence * (1 - pan)
            centre *= centre

            let wb = bassWeight[k]
            let wv = vocalWeight[k]
            let vocalMask = mh * (1 - wb) * centre * wv
            masks[0][k] = vocalMask
            masks[1][k] = mh * wb
            masks[2][k] = mp
            masks[3][k] = mh * (1 - wb) * (1 - centre * wv)

            let mr = (lr + rr) * 0.5, mi = (li + ri) * 0.5
            let sr = (lr - rr) * 0.5, si = (li - ri) * 0.5
            let mp2 = mr * mr + mi * mi
            midPower[k] = mp2
            sidePower[k] = sr * sr + si * si
            harmonicEnergy += Double(mh * mp2)
            totalEnergy += Double(mp2)
        }

        var stemsOut: [StemKind: StereoBlock] = [:]
        var stemPower: [StemKind: [Float]] = [:]
        var stemMaskWeight: [StemKind: Double] = [:]
        var mixL = [Float](repeating: 0, count: hop)
        var mixR = [Float](repeating: 0, count: hop)
        for (index, stem) in stems.enumerated() {
            let mask = masks[index]
            let left = overlapAdd(re: ringLr[c], im: ringLi[c], mask: mask, buffer: &olaL[index])
            let right = overlapAdd(re: ringRr[c], im: ringRi[c], mask: mask, buffer: &olaR[index])
            VectorOps.add(&mixL, left)
            VectorOps.add(&mixR, right)
            stemsOut[stem] = StereoBlock(left: left, right: right)
            var power = [Float](repeating: 0, count: bins)
            var weight: Double = 0
            for k in 0..<bins {
                power[k] = mask[k] * mask[k] * midPower[k]
                weight += Double(mask[k] * midPower[k])
            }
            stemPower[stem] = power
            stemMaskWeight[stem] = weight
        }

        return SeparationHop(
            mixLeft: mixL,
            mixRight: mixR,
            stems: stemsOut,
            mixMidPower: midPower,
            mixSidePower: sidePower,
            stemPower: stemPower,
            stemMaskWeight: stemMaskWeight,
            harmonicShare: totalEnergy > 0 ? harmonicEnergy / totalEnergy : 0,
            binWidth: sampleRate / Double(size)
        )
    }

    private func overlapAdd(re: [Float], im: [Float], mask: [Float], buffer: inout [Float]) -> [Float] {
        vDSP_vmul(re, 1, mask, 1, &scratchRe, 1, vDSP_Length(bins))
        vDSP_vmul(im, 1, mask, 1, &scratchIm, 1, vDSP_Length(bins))
        scratchRe.withUnsafeMutableBufferPointer { rp in
            scratchIm.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                scratchTime.withUnsafeMutableBufferPointer { tp in
                    tp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: bins) { cp in
                        vDSP_ztoc(&split, 1, cp, 2, vDSP_Length(bins))
                    }
                }
            }
        }
        VectorOps.multiply(&scratchTime, window)
        VectorOps.scale(&scratchTime, outputScale)
        VectorOps.add(&buffer, scratchTime)
        let output = Array(buffer[0..<hop])
        buffer.removeFirst(hop)
        buffer.append(contentsOf: repeatElement(0, count: hop))
        return output
    }

    private static func median(_ values: inout [Float], _ count: Int) -> Float {
        guard count > 0 else { return 0 }
        for i in 1..<max(count, 1) {
            let key = values[i]
            var j = i - 1
            while j >= 0 && values[j] > key {
                values[j + 1] = values[j]
                j -= 1
            }
            values[j + 1] = key
        }
        return values[count / 2]
    }
}
