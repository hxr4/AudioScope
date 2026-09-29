// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum VibratoAnalyzer {
    static let minimumRate = 3.0
    static let maximumRate = 9.0
    static let depthThreshold = 15.0
    static let regularityThreshold = 0.45

    static func measure(_ residualCents: [Double], fps: Double) -> VibratoMeasurement {
        let n = residualCents.count
        let mean = MusicMath.mean(residualCents)
        let x = residualCents.map { $0 - mean }
        let energy = x.reduce(0) { $0 + $1 * $1 }
        let rms = n > 0 ? sqrt(energy / Double(n)) : 0
        let depth = rms * sqrt(2)
        let minLag = max(2, Int((fps / maximumRate).rounded(.down)))
        let maxLag = min(n - 2, Int((fps / minimumRate).rounded(.up)))
        var bestLag = 0
        var bestValue = 0.0
        if maxLag > minLag, energy > 0 {
            var values = [Double](repeating: 0, count: maxLag + 2)
            for lag in minLag...(maxLag + 1) where lag < n {
                var sum = 0.0
                for i in 0..<(n - lag) { sum += x[i] * x[i + lag] }
                values[lag] = sum / energy * Double(n) / Double(n - lag)
            }
            for lag in minLag...maxLag where values[lag] > values[lag - 1] && values[lag] >= values[lag + 1] && values[lag] > bestValue {
                bestValue = values[lag]
                bestLag = lag
            }
            if bestLag > 0 {
                let a = values[bestLag - 1], b = values[bestLag], c = values[bestLag + 1]
                let d = a - 2 * b + c
                let offset = abs(d) > 1e-12 ? max(-0.5, min(0.5, 0.5 * (a - c) / d)) : 0
                let refined = Double(bestLag) + offset
                let rate = fps / refined
                let regularity = max(0, min(1, bestValue))
                let detected = regularity >= regularityThreshold && depth >= depthThreshold
                var onset = 0.0
                if detected {
                    let windowSize = max(4, Int(0.25 * fps))
                    var i = 0
                    while i + windowSize <= n {
                        let slice = x[i..<(i + windowSize)]
                        let local = sqrt(slice.reduce(0) { $0 + $1 * $1 } / Double(windowSize)) * sqrt(2)
                        if local >= depthThreshold { break }
                        i += windowSize / 2
                    }
                    onset = Double(min(i, n)) / fps
                }
                let duration = detected ? max(0, Double(n) / fps - onset) : 0
                return VibratoMeasurement(rate: rate, depthCents: depth, regularity: regularity, onset: onset, duration: duration, detected: detected)
            }
        }
        return VibratoMeasurement(rate: 0, depthCents: depth, regularity: 0, onset: 0, duration: 0, detected: false)
    }
}
