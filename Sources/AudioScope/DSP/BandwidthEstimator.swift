// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

final class BandwidthEstimator {
    private struct Band {
        let center: Double
        let low: Int
        let high: Int
    }

    private let binWidth: Double
    private let nyquist: Double
    private var spectrum: [Double]
    private let bands: [Band]
    private var observed = 0.0
    private var sinceEstimate = 0.0
    private var last: BandwidthReadout?

    init(binWidth: Double, bins: Int, sampleRate: Double) {
        self.binWidth = binWidth
        nyquist = sampleRate / 2
        spectrum = [Double](repeating: 0, count: bins)
        var bands: [Band] = []
        let step = pow(2.0, 1.0 / 12.0)
        var center = 100.0
        while center * sqrt(step) < nyquist {
            let low = max(1, Int((center / sqrt(step) / binWidth).rounded(.up)))
            let high = min(bins - 1, Int((center * sqrt(step) / binWidth).rounded(.down)))
            if high >= low {
                bands.append(Band(center: center, low: low, high: high))
            }
            center *= step
        }
        self.bands = bands
    }

    func accumulate(_ power: [Float], dt: Double, active: Bool) -> BandwidthReadout? {
        guard active, power.count == spectrum.count else { return last }
        let alpha = exp(-dt / 4)
        for i in 0..<spectrum.count {
            spectrum[i] = alpha * spectrum[i] + (1 - alpha) * Double(power[i])
        }
        observed += dt
        sinceEstimate += dt
        if observed >= 4, sinceEstimate >= 1 {
            sinceEstimate = 0
            last = estimate()
        }
        return last
    }

    private func estimate() -> BandwidthReadout? {
        guard !bands.isEmpty else { return nil }
        var levels: [Double] = []
        levels.reserveCapacity(bands.count)
        for band in bands {
            var sum = 0.0
            for k in band.low...band.high {
                sum += spectrum[k]
            }
            let mean = sum / Double(band.high - band.low + 1)
            levels.append(mean > 1e-24 ? 10 * log10(mean) : -240)
        }
        var reference = -240.0
        for (i, band) in bands.enumerated() where band.center >= 200 && band.center <= 5000 {
            reference = max(reference, levels[i])
        }
        guard reference > -100 else { return nil }
        let threshold = reference - 60
        guard let ceilingIndex = levels.lastIndex(where: { $0 > threshold && $0 > -150 }) else { return nil }
        let ceiling = bands[ceilingIndex].center
        var drop: Float?
        var steep = false
        if ceiling < nyquist * 0.93 {
            let above = bands.indices.filter { bands[$0].center > ceiling * 1.1 && bands[$0].center < ceiling * 1.6 }
            if !above.isEmpty {
                let meanAbove = above.map { levels[$0] }.reduce(0, +) / Double(above.count)
                let d = levels[ceilingIndex] - meanAbove
                drop = Float(d)
                steep = d >= 30
            } else {
                steep = true
            }
        }
        return BandwidthReadout(
            ceilingHz: ceiling,
            steep: steep,
            dropDB: drop,
            observedSeconds: observed,
            nyquist: nyquist,
            referenceDB: Float(reference)
        )
    }

    func reset() {
        for i in 0..<spectrum.count {
            spectrum[i] = 0
        }
        observed = 0
        sinceEstimate = 0
        last = nil
    }
}
