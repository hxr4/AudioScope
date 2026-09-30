// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum PitchProfileClassifier {
    static let lowerBoundHz = 196.0
    static let upperBoundHz = 294.0
    static let disclaimer = "Acoustic pitch profile describes this recording and does not determine biological sex or gender."

    static func label(medianHz: Double) -> String {
        if medianHz < lowerBoundHz { return "Lower-frequency vocal profile" }
        if medianHz < upperBoundHz { return "Mid-frequency vocal profile" }
        return "Higher-frequency vocal profile"
    }

    static func classify(voicedHz sorted: [Double], evidence: Evidence) -> ProfileEstimate? {
        guard !sorted.isEmpty else { return nil }
        let n = Double(sorted.count)
        let lower = Double(sorted.prefix { $0 < lowerBoundHz }.count) / n
        let higher = Double(sorted.reversed().prefix { $0 >= upperBoundHz }.count) / n
        let median = MusicMath.percentile(sorted, 0.5)
        let marginSemitones = min(abs(MusicMath.midi(median) - MusicMath.midi(lowerBoundHz)), abs(MusicMath.midi(median) - MusicMath.midi(upperBoundHz)))
        let dominant = max(lower, higher, 1 - lower - higher)
        let e = evidence
            .with(EvidenceFactor("Boundary margin", marginSemitones / 2, String(format: "Median %.0f Hz lies %.1f semitones from the nearest band edge; 2 semitones maps to 1", median, marginSemitones)))
            .with(EvidenceFactor("Band dominance", (dominant - 0.34) / 0.46, String(format: "%.0f%% of voiced time in the labelled band", dominant * 100)))
        return ProfileEstimate(label: label(medianHz: median), lowerShare: lower, midShare: 1 - lower - higher, higherShare: higher, evidence: e)
    }
}
