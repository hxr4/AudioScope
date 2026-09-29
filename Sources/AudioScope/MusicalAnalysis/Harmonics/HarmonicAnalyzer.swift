// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

struct HarmonicFrame {
    var ratios: [Double]
    var h1h2: Double
    var harmonicCount: Int
}

final class HarmonicAnalyzer {
    let sampleRate: Double
    let size: Int
    let harmonics = 8
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var windowed: [Float]
    private var re: [Float]
    private var im: [Float]
    private var power: [Float]

    init(sampleRate: Double, size: Int = 2048) {
        self.sampleRate = sampleRate
        self.size = size
        log2n = vDSP_Length(log2(Double(size)).rounded())
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            fatalError("vDSP_create_fftsetup failed")
        }
        self.setup = setup
        windowed = [Float](repeating: 0, count: size)
        re = [Float](repeating: 0, count: size / 2)
        im = [Float](repeating: 0, count: size / 2)
        power = [Float](repeating: 0, count: size / 2)
    }

    deinit {
        vDSP_destroy_fftsetup(setup)
    }

    var binWidth: Double { sampleRate / Double(size) }

    func spectrum(_ frame: [Float]) -> [Float] {
        let n = min(frame.count, size)
        for i in 0..<size { windowed[i] = 0 }
        for i in 0..<n {
            let w = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n)))
            windowed[i] = frame[i] * w
        }
        let half = size / 2
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                power.withUnsafeMutableBufferPointer { pp in
                    vDSP_zvmags(&split, 1, pp.baseAddress!, 1, vDSP_Length(half))
                }
            }
        }
        power[0] = 0
        return power
    }

    func analyze(_ frame: [Float], f0: Double) -> HarmonicFrame? {
        guard f0 > 0 else { return nil }
        let spectrum = self.spectrum(frame)
        var amplitudes: [Double] = []
        for h in 1...harmonics {
            let target = Double(h) * f0 / binWidth
            guard target < Double(spectrum.count - 2) else { break }
            let span = max(1, Int((target * 0.03).rounded(.up)))
            let lo = max(1, Int(target) - span)
            let hi = min(spectrum.count - 1, Int(target) + span)
            var peak: Float = 0
            for k in lo...hi where spectrum[k] > peak { peak = spectrum[k] }
            amplitudes.append(Double(sqrt(peak)))
        }
        guard let fundamental = amplitudes.first, fundamental > 1e-9, amplitudes.count >= 2 else { return nil }
        let ratios = amplitudes.map { min(4, $0 / fundamental) }
        let h1h2 = 20 * log10(fundamental / max(amplitudes[1], 1e-12))
        let count = ratios.filter { $0 >= 0.1 }.count
        return HarmonicFrame(ratios: ratios, h1h2: h1h2, harmonicCount: count)
    }
}
