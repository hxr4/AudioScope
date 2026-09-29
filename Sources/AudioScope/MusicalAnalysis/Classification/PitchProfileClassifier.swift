// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum PitchProfileClassifier {
    static let lowerBoundaryHz = 196.0
    static let upperBoundaryHz = 294.0
    static let disclaimer = "Pitch profile is an acoustic estimate and does not determine biological sex or gender."

    static func classify(stats: PitchStats, reliability: Double) -> ProfileEstimate? {
        guard stats.voicedSeconds >= 10 else { return nil }
        let median = MusicMath.midi(stats.medianHz)
        let lower = MusicMath.midi(lowerBoundaryHz)
        let upper = MusicMath.midi(upperBoundaryHz)
        let label: String
        let distance: Double
        if median < lower {
            label = "Lower-pitched vocal profile"
            distance = lower - median
        } else if median > upper {
            label = "Higher-pitched vocal profile"
            distance = median - upper
        } else {
            label = "Mid-range vocal profile"
            distance = min(median - lower, upper - median)
        }
        let separation = MusicMath.logistic(distance, scale: 1.5)
        let spread = MusicMath.midi(stats.p90Hz) - MusicMath.midi(stats.p10Hz)
        let spreadFactor = spread > 24 ? 0.85 : 1.0
        let score = separation * reliability * spreadFactor
        let basis = String(
            format: "Median F0 %.0f Hz (%@) against profile boundaries %.0f Hz and %.0f Hz, %.1f semitones from the nearest boundary; P10–P90 spread %.1f semitones; %.0f s of voiced frames; reliability %.2f from voiced time, YIN confidence and source separation. Ranges overlap and singing can cross them. %@",
            stats.medianHz, MusicMath.noteName(stats.medianHz), lowerBoundaryHz, upperBoundaryHz, distance, spread, stats.voicedSeconds, reliability, disclaimer
        )
        return ProfileEstimate(label: label, assessment: .inferred(score, basis))
    }
}
