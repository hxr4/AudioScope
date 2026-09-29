// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

final class OctaveBandAnalyzer {
    private struct Band {
        let label: String
        let center: Double
        let lowBin: Int
        let highBin: Int
        let resolved: Bool
    }

    private static let octaveLabels = ["31.5", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    private static let thirdLabels = [
        "20", "25", "31.5", "40", "50", "63", "80", "100", "125", "160",
        "200", "250", "315", "400", "500", "630", "800", "1k", "1.25k", "1.6k",
        "2k", "2.5k", "3.15k", "4k", "5k", "6.3k", "8k", "10k", "12.5k", "16k", "20k"
    ]

    let resolution: OctaveResolution
    private let bands: [Band]
    private var peaks: [Float]
    private let enbw: Float

    init(resolution: OctaveResolution, binWidth: Double, bins: Int, sampleRate: Double, enbw: Float) {
        self.resolution = resolution
        self.enbw = enbw
        let nyquist = sampleRate / 2
        var bands: [Band] = []
        let exponents: [Int]
        let labels: [String]
        let halfWidth: Double
        switch resolution {
        case .full:
            exponents = Array(-5...4)
            labels = Self.octaveLabels
            halfWidth = pow(2, 0.5)
        case .third:
            exponents = Array(-17...13)
            labels = Self.thirdLabels
            halfWidth = pow(2, 1.0 / 6.0)
        }
        for (index, k) in exponents.enumerated() {
            let center = resolution == .full ? 1000 * pow(2, Double(k)) : 1000 * pow(2, Double(k) / 3)
            let lower = center / halfWidth
            let upper = center * halfWidth
            let lowBin = Int((lower / binWidth).rounded(.up))
            let highBin = min(Int((upper / binWidth).rounded(.up)) - 1, bins - 1)
            let resolved = highBin - lowBin + 1 >= 2 && upper <= nyquist
            bands.append(Band(label: labels[index], center: center, lowBin: lowBin, highBin: highBin, resolved: resolved))
        }
        self.bands = bands
        peaks = [Float](repeating: -.infinity, count: bands.count)
    }

    func compute(_ power: [Float], dt: Float) -> [BandLevel] {
        var result: [BandLevel] = []
        result.reserveCapacity(bands.count)
        power.withUnsafeBufferPointer { p in
            for (i, band) in bands.enumerated() {
                guard band.resolved else {
                    result.append(BandLevel(label: band.label, center: band.center, level: nil, peak: nil))
                    continue
                }
                var sum: Float = 0
                for k in band.lowBin...band.highBin {
                    sum += p[k]
                }
                let level = sum > 1e-16 ? 10 * log10(sum / enbw) : -160
                peaks[i] = max(level, (peaks[i].isFinite ? peaks[i] : level) - 12 * dt)
                result.append(BandLevel(label: band.label, center: band.center, level: level, peak: peaks[i]))
            }
        }
        return result
    }
}
