// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

final class SpectrumAnalyzer {
    let size: Int
    let bins: Int
    let sampleRate: Double
    let windowSum: Float
    let equivalentNoiseBandwidth: Float = 1.5

    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imaginary: [Float]
    private var magnitudes: [Float]
    private(set) var instant: [Float]
    private(set) var averaged: [Float]
    private var primed = false

    init(size: Int, sampleRate: Double) {
        self.size = size
        self.bins = size / 2
        self.sampleRate = sampleRate
        log2n = vDSP_Length(log2(Double(size)).rounded())
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            fatalError("vDSP_create_fftsetup failed for size \(size)")
        }
        self.setup = setup
        var window = [Float](repeating: 0, count: size)
        for n in 0..<size {
            window[n] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(n) / Double(size)))
        }
        self.window = window
        windowSum = window.reduce(0, +)
        windowed = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        imaginary = [Float](repeating: 0, count: size / 2)
        magnitudes = [Float](repeating: 0, count: size / 2)
        instant = [Float](repeating: 0, count: size / 2)
        averaged = [Float](repeating: 0, count: size / 2)
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    var binWidth: Double { sampleRate / Double(size) }

    func analyze(left: UnsafePointer<Float>, right: UnsafePointer<Float>, averaging: Float) {
        let n = vDSP_Length(bins)
        instant.withUnsafeMutableBufferPointer { vDSP_vclr($0.baseAddress!, 1, n) }
        accumulate(left)
        accumulate(right)
        var scale = 0.5 / (windowSum * windowSum)
        instant.withUnsafeMutableBufferPointer { p in
            vDSP_vsmul(p.baseAddress!, 1, &scale, p.baseAddress!, 1, n)
        }
        if !primed || averaging <= 0 {
            averaged = instant
            primed = true
            return
        }
        var t = min(max(averaging, 0), 0.99)
        instant.withUnsafeBufferPointer { a in
            averaged.withUnsafeMutableBufferPointer { b in
                vDSP_vintb(a.baseAddress!, 1, b.baseAddress!, 1, &t, b.baseAddress!, 1, n)
            }
        }
    }

    private func accumulate(_ input: UnsafePointer<Float>) {
        let half = bins
        let count = vDSP_Length(size)
        window.withUnsafeBufferPointer { w in
            windowed.withUnsafeMutableBufferPointer { out in
                vDSP_vmul(input, 1, w.baseAddress!, 1, out.baseAddress!, 1, count)
            }
        }
        real.withUnsafeMutableBufferPointer { rp in
            imaginary.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { complex in
                        vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                let dc = rp[0] * 0.5
                magnitudes.withUnsafeMutableBufferPointer { mp in
                    vDSP_zvmags(&split, 1, mp.baseAddress!, 1, vDSP_Length(half))
                    mp[0] = dc * dc
                }
            }
        }
        magnitudes.withUnsafeBufferPointer { m in
            instant.withUnsafeMutableBufferPointer { acc in
                vDSP_vadd(m.baseAddress!, 1, acc.baseAddress!, 1, acc.baseAddress!, 1, vDSP_Length(half))
            }
        }
    }

    func peak(minimumHz: Double = 15) -> (frequency: Double, level: Float)? {
        let start = max(1, Int(minimumHz / binWidth))
        guard bins - 2 > start else { return nil }
        var maxValue: Float = 0
        var maxIndex: vDSP_Length = 0
        averaged.withUnsafeBufferPointer { p in
            vDSP_maxvi(p.baseAddress!.advanced(by: start), 1, &maxValue, &maxIndex, vDSP_Length(bins - 1 - start))
        }
        let k = start + Int(maxIndex)
        guard maxValue > 1e-14, k > 0, k < bins - 1 else { return nil }
        let a = 10 * log10(max(averaged[k - 1], 1e-30))
        let b = 10 * log10(max(averaged[k], 1e-30))
        let c = 10 * log10(max(averaged[k + 1], 1e-30))
        let denominator = a - 2 * b + c
        let delta = denominator != 0 ? 0.5 * (a - c) / denominator : 0
        let clamped = max(-0.5, min(0.5, delta))
        return ((Double(k) + Double(clamped)) * binWidth, b - 0.25 * (a - c) * clamped)
    }

    func reset() {
        primed = false
        for i in 0..<bins {
            averaged[i] = 0
        }
    }
}
