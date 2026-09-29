// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum RegisterIndicators {
    static let rules: [RegisterKind: String] = [
        .falsetto: "F0 at or above the recording's 75th percentile, H1−H2 ≥ 10 dB and at most 3 harmonics within 20 dB of the fundamental",
        .breathy: "Harmonics-to-noise ratio below 8 dB from YIN aperiodicity",
        .head: "F0 at or above the 60th percentile with H1−H2 between 4 and 10 dB",
        .chest: "F0 at or below the median with H1−H2 below 4 dB and at least 5 strong harmonics",
        .mixed: "Voiced frames within a note that meet none of the other rules",
        .speech: "Voiced frames outside any stable note (pitch never settles for 120 ms)"
    ]

    static func classify(sample: PitchSample, percentile: Double, inNote: Bool) -> RegisterKind {
        if !inNote { return .speech }
        let h1h2 = sample.h1h2 ?? 6
        if percentile >= 0.75 && h1h2 >= 10 && sample.harmonicCount <= 3 { return .falsetto }
        if sample.hnr < 8 { return .breathy }
        if percentile >= 0.6 && h1h2 >= 4 && h1h2 < 10 { return .head }
        if percentile <= 0.5 && h1h2 < 4 && sample.harmonicCount >= 5 { return .chest }
        return .mixed
    }
}
