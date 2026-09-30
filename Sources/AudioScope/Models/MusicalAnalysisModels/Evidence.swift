// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum EvidenceGrade: String, Hashable {
    case strong = "STRONG"
    case moderate = "MODERATE"
    case low = "LOW EVIDENCE"
    case insufficient = "INSUFFICIENT DATA"
    case unobservable = "NOT OBSERVABLE"

    static func grade(_ score: Double) -> EvidenceGrade {
        if score >= 0.75 { return .strong }
        if score >= 0.5 { return .moderate }
        return .low
    }
}

struct EvidenceFactor: Hashable, Identifiable {
    var id: String { name }
    let name: String
    let value: Double
    let detail: String

    init(_ name: String, _ value: Double, _ detail: String) {
        self.name = name
        self.value = value.isFinite ? max(0, min(1, value)) : 0
        self.detail = detail
    }

    static func frames(_ count: Int, target: Double, label: String = "Valid frames") -> EvidenceFactor {
        EvidenceFactor(label, 1 - exp(-Double(count) / max(target, 1)), "\(count) frames; saturates around \(Int(target * 3))")
    }

    static func voicedCoverage(_ coverage: Double, full: Double = 0.3) -> EvidenceFactor {
        EvidenceFactor("Voiced coverage", coverage / full, String(format: "%.0f%% of analysed time voiced; full weight at %.0f%%", coverage * 100, full * 100))
    }

    static func pitchConfidence(_ mean: Double) -> EvidenceFactor {
        EvidenceFactor("Pitch confidence", (mean - 0.7) / 0.3, String(format: "Mean YIN confidence %.2f; 0.70 maps to 0, 1.00 to 1", mean))
    }

    static func harmonicClarity(hnrDB: Double) -> EvidenceFactor {
        EvidenceFactor("Harmonic clarity", (hnrDB - 3) / 17, String(format: "Median harmonic-to-noise ratio %.1f dB; 3 dB maps to 0, 20 dB to 1", hnrDB))
    }

    static func separation(_ clarity: Double, stem: StemKind) -> EvidenceFactor {
        EvidenceFactor("Stem mask clarity", clarity, String(format: "Energy-weighted mean soft-mask value %.2f for the estimated %@ stem; 1 means every bin was assigned exclusively", clarity, stem.name.lowercased()))
    }

    static func duration(_ seconds: Double, target: Double, label: String = "Temporal coverage") -> EvidenceFactor {
        EvidenceFactor(label, seconds / max(target, 1e-6), String(format: "%.1f s observed; full weight at %.0f s", seconds, target))
    }

    static func count(_ n: Int, target: Int, label: String) -> EvidenceFactor {
        EvidenceFactor(label, Double(n) / Double(max(target, 1)), "\(n) observed; full weight at \(target)")
    }

    static func consistency(_ a: Double, _ b: Double, scale: Double, label: String = "Consistency across windows", unit: String = "") -> EvidenceFactor {
        EvidenceFactor(label, 1 - abs(a - b) / max(scale, 1e-9), String(format: "First half %.2f%@, second half %.2f%@; disagreement of %.2f%@ maps to 0", a, unit, b, unit, scale, unit))
    }
}

struct Evidence: Hashable {
    var provenance: Confidence
    var algorithm: String
    var input: String
    var window: String
    var samples: Int
    var minimumSamples: Int
    var thresholds: [String]
    var factors: [EvidenceFactor]
    var limitations: [String]

    init(
        _ provenance: Confidence,
        algorithm: String,
        input: String,
        window: String,
        samples: Int,
        minimumSamples: Int = 1,
        thresholds: [String] = [],
        factors: [EvidenceFactor] = [],
        limitations: [String] = []
    ) {
        self.provenance = provenance
        self.algorithm = algorithm
        self.input = input
        self.window = window
        self.samples = samples
        self.minimumSamples = minimumSamples
        self.thresholds = thresholds
        self.factors = factors
        self.limitations = limitations
    }

    static func unknown(_ reason: String, algorithm: String = "—", input: String = "—") -> Evidence {
        Evidence(.unknown, algorithm: algorithm, input: input, window: "—", samples: 0, minimumSamples: 1, limitations: [reason])
    }

    static func unobservable(_ reason: String, algorithm: String = "—", input: String = "—") -> Evidence {
        Evidence(.notObservable, algorithm: algorithm, input: input, window: "—", samples: 0, minimumSamples: 1, limitations: [reason])
    }

    static func measured(_ algorithm: String, input: String, window: String, samples: Int) -> Evidence {
        Evidence(.direct, algorithm: algorithm, input: input, window: window, samples: samples)
    }

    var sufficient: Bool { samples >= minimumSamples && samples > 0 }

    var score: Double? {
        guard sufficient, !factors.isEmpty else { return nil }
        switch provenance {
        case .derived, .inferred: break
        default: return nil
        }
        let logs = factors.map { log(max($0.value, 0.01)) }
        return exp(logs.reduce(0, +) / Double(logs.count))
    }

    var grade: EvidenceGrade {
        if provenance == .notObservable { return .unobservable }
        guard sufficient, provenance != .unknown else { return .insufficient }
        guard let score else { return .strong }
        return EvidenceGrade.grade(score)
    }

    var provenanceLabel: String { provenance.evidenceLabel }

    var tag: String {
        switch provenance {
        case .direct: return "MEASURED"
        case .unknown: return grade == .insufficient ? "INSUFFICIENT DATA" : "UNKNOWN"
        case .notObservable: return "NOT OBSERVABLE"
        default: return "\(provenance.evidenceLabel) · \(grade.rawValue)"
        }
    }

    var scoreText: String? {
        score.map { String(format: "%.2f", $0) }
    }

    func invalidated(_ reason: String) -> Evidence {
        var copy = self
        copy.provenance = .unknown
        copy.factors = []
        copy.limitations.insert(reason, at: 0)
        return copy
    }

    func with(_ factor: EvidenceFactor) -> Evidence {
        var copy = self
        copy.factors.append(factor)
        return copy
    }

    func limited(_ text: String) -> Evidence {
        var copy = self
        copy.limitations.append(text)
        return copy
    }
}

extension Confidence {
    var evidenceLabel: String {
        switch self {
        case .direct: return "MEASURED"
        case .derived: return "DERIVED"
        case .inferred: return "INFERRED"
        case .unknown: return "UNKNOWN"
        case .notObservable: return "NOT OBSERVABLE"
        }
    }
}
