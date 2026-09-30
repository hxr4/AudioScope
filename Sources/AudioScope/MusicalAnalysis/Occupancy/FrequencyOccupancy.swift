// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

final class FrequencyOccupancy {
    static let regions: [(name: String, low: Double, high: Double)] = [
        ("SUB", 20, 60),
        ("BASS", 60, 250),
        ("LOW MID", 250, 500),
        ("MID", 500, 2000),
        ("PRESENCE", 2000, 6000),
        ("AIR", 6000, 20000)
    ]

    let centers: [Double]
    private let edges: [(Int, Int)]
    private var energy: [StemKind: [Double]] = [:]
    private var hops = 0

    init(binWidth: Double, bins: Int, nyquist: Double) {
        var centers: [Double] = []
        var edges: [(Int, Int)] = []
        for k in -17...13 {
            let c = 1000 * pow(2, Double(k) / 3)
            let upper = c * pow(2, 1.0 / 6)
            guard upper < nyquist * 0.98 else { break }
            let lower = c / pow(2, 1.0 / 6)
            let lo = max(1, Int((lower / binWidth).rounded(.up)))
            let hi = min(bins - 1, Int((upper / binWidth).rounded(.down)))
            centers.append(c)
            edges.append((lo, max(lo, hi)))
        }
        self.centers = centers
        self.edges = edges
    }

    func reset() {
        energy.removeAll()
        hops = 0
    }

    func accumulate(stem: StemKind, power: [Float]) {
        var bands = energy[stem] ?? [Double](repeating: 0, count: centers.count)
        for (i, edge) in edges.enumerated() {
            var sum: Float = 0
            for k in edge.0...edge.1 where k < power.count { sum += power[k] }
            bands[i] += Double(sum)
        }
        energy[stem] = bands
        if stem == .fullMix { hops += 1 }
    }

    var seconds: Int { hops }

    func rows(order: [StemKind]) -> [OccupancyRow] {
        order.compactMap { stem in
            guard let bands = energy[stem] else { return nil }
            let peak = bands.max() ?? 0
            let levels = bands.map { peak > 0 && $0 > 0 ? Float(10 * log10($0 / peak)) : -120 }
            let total = bands.reduce(0, +)
            let shares = FrequencyOccupancy.regions.map { region -> Double in
                guard total > 0 else { return 0 }
                var sum = 0.0
                for (i, c) in centers.enumerated() where c >= region.low && c < region.high { sum += bands[i] }
                return sum / total
            }
            return OccupancyRow(stem: stem, levels: levels, regionShares: shares)
        }
    }

    func masking(stems: [StemKind], clarity: [StemKind: EvidenceFactor], seconds: Double) -> [MaskingPair] {
        let globalPeak = stems.compactMap { energy[$0]?.max() }.max() ?? 0
        guard globalPeak > 0 else { return [] }
        let floor = globalPeak * pow(10, -40.0 / 10)
        var pairs: [MaskingPair] = []
        for i in 0..<stems.count {
            for j in (i + 1)..<stems.count {
                guard let a = energy[stems[i]], let b = energy[stems[j]] else { continue }
                var contested = [Bool](repeating: false, count: centers.count)
                var shared = 0.0
                var total = 0.0
                for k in 0..<centers.count {
                    total += a[k] + b[k]
                    guard a[k] > floor, b[k] > floor else { continue }
                    let difference = abs(10 * log10(a[k] / b[k]))
                    if difference <= 6 {
                        contested[k] = true
                        shared += a[k] + b[k]
                    }
                }
                guard total > 0 else { continue }
                let overlap = shared / total
                guard overlap >= 0.15 else { continue }
                var bestStart = 0, bestEnd = -1, bestEnergy = 0.0
                var k = 0
                while k < contested.count {
                    if contested[k] {
                        let start = k
                        var sum = 0.0
                        while k < contested.count && contested[k] {
                            sum += a[k] + b[k]
                            k += 1
                        }
                        if sum > bestEnergy {
                            bestEnergy = sum
                            bestStart = start
                            bestEnd = k - 1
                        }
                    } else {
                        k += 1
                    }
                }
                guard bestEnd >= bestStart else { continue }
                let low = centers[bestStart] / pow(2, 1.0 / 6)
                let high = centers[bestEnd] * pow(2, 1.0 / 6)
                let level = overlap >= 0.6 ? "HIGH" : overlap >= 0.3 ? "MODERATE" : "LOW"
                pairs.append(MaskingPair(
                    a: stems[i],
                    b: stems[j],
                    lowHz: low,
                    highHz: high,
                    overlap: overlap,
                    level: level,
                    evidence: Evidence(
                        .inferred,
                        algorithm: "Share of the pair's long-term energy in 1/3-octave bands where both stems are within 40 dB of the loudest band and within 6 dB of each other",
                        input: "Estimated \(stems[i].name.lowercased()) and \(stems[j].name.lowercased()) stems",
                        window: String(format: "Whole track so far · %.0f s", seconds),
                        samples: hops,
                        minimumSamples: 20,
                        thresholds: ["both bands ≥ −40 dB re loudest", "|difference| ≤ 6 dB", "overlap ≥ 15 %"],
                        factors: [.duration(seconds, target: 30)] + [clarity[stems[i]], clarity[stems[j]]].compactMap { $0 },
                        limitations: ["Potential masking between estimated stems; it says nothing about whether the mix sounds right."]
                    )
                ))
            }
        }
        return pairs.sorted { $0.overlap > $1.overlap }
    }
}
