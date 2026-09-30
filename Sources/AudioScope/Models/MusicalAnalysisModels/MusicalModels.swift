// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum StemKind: String, CaseIterable, Identifiable, Codable, Hashable {
    case fullMix
    case vocals
    case bass
    case drums
    case guitar
    case piano
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fullMix: return "FULL MIX"
        case .vocals: return "VOCALS"
        case .bass: return "BASS"
        case .drums: return "DRUMS"
        case .guitar: return "GUITAR"
        case .piano: return "PIANO"
        case .other: return "OTHER"
        }
    }

    var name: String {
        switch self {
        case .fullMix: return "Full mix"
        case .vocals: return "Vocals"
        case .bass: return "Bass"
        case .drums: return "Drums"
        case .guitar: return "Guitar"
        case .piano: return "Piano"
        case .other: return "Other"
        }
    }

    var isPitched: Bool { self != .drums }

    var pitchRange: ClosedRange<Double> {
        switch self {
        case .bass: return 30...400
        default: return 60...1400
        }
    }

    static let separated: [StemKind] = [.vocals, .bass, .drums, .guitar, .piano, .other]
}

struct Assessment: Hashable {
    var confidence: Confidence
    var score: Double?
    var basis: String

    static func derived(_ score: Double?, _ basis: String) -> Assessment {
        Assessment(confidence: .derived, score: score.map { max(0, min(1, $0)) }, basis: basis)
    }

    static func inferred(_ score: Double?, _ basis: String) -> Assessment {
        Assessment(confidence: .inferred, score: score.map { max(0, min(1, $0)) }, basis: basis)
    }

    static func direct(_ basis: String) -> Assessment {
        Assessment(confidence: .direct, score: nil, basis: basis)
    }

    static func unknown(_ basis: String) -> Assessment {
        Assessment(confidence: .unknown, score: nil, basis: basis)
    }

    var percent: String? {
        score.map { "\(Int(($0 * 100).rounded()))%" }
    }

    var tag: String {
        if let percent { return "\(confidence.short) \(percent)" }
        return confidence.short
    }

    var explanation: String {
        var text = confidence.label
        if let percent { text += " · \(percent)" }
        return "\(text)\n\(basis)\n\n\(confidence.meaning)"
    }
}

struct MusicalMetric: Identifiable, Hashable {
    let id: String
    let label: String
    let value: String
    let assessment: Assessment
    var emphasis: Emphasis = .normal

    init(_ label: String, _ value: String?, _ assessment: Assessment, emphasis: Emphasis = .normal) {
        self.id = label
        self.label = label
        if let value, !value.isEmpty {
            self.value = value
            self.assessment = assessment
            self.emphasis = emphasis
        } else {
            self.value = "—"
            var a = assessment
            a.confidence = .unknown
            a.score = nil
            self.assessment = a
            self.emphasis = .muted
        }
    }
}

struct PitchStats: Hashable {
    var voicedFrames: Int
    var voicedSeconds: Double
    var minHz: Double
    var maxHz: Double
    var medianHz: Double
    var meanHz: Double
    var p10Hz: Double
    var p90Hz: Double
    var stdSemitones: Double
    var spanSemitones: Double
    var meanConfidence: Double
}

struct RelativePitch: Hashable {
    var currentHz: Double
    var semitonesFromMedian: Double
    var zScore: Double
    var percentile: Double
    var classification: String
    var assessment: Assessment
}

struct ProfileEstimate: Hashable {
    var label: String
    var assessment: Assessment
}

struct PitchPoint: Hashable {
    var time: Double
    var f0: Float
    var confidence: Float
    var level: Float
    var register: RegisterKind?
    var vibrato: Bool
}

enum RegisterKind: String, CaseIterable, Identifiable, Hashable {
    case chest = "Chest-dominant"
    case mixed = "Mixed"
    case head = "Head-dominant"
    case falsetto = "Falsetto-like"
    case breathy = "Breathy"
    case speech = "Speech-like"

    var id: String { rawValue }
}

struct RegisterShare: Identifiable, Hashable {
    var id: RegisterKind { kind }
    let kind: RegisterKind
    let share: Double
    let assessment: Assessment
}

struct HarmonicProfile: Hashable {
    var ratios: [Double]
    var frames: Int
}

struct FormantEstimate: Hashable {
    var f1: Double?
    var f2: Double?
    var f3: Double?
    var assessment: Assessment
}

enum VocalEventKind: String, CaseIterable, Hashable {
    case extremeHigh = "Extreme high note"
    case extremeLow = "Extreme low note"
    case excursion = "Extreme pitch excursion"
    case leap = "Large interval leap"
    case rapidTransition = "Rapid pitch transition"
    case sustainedHigh = "Sustained high note"
    case sustainedLow = "Sustained low note"
    case longNote = "Long sustained note"
    case dynamicRise = "Large dynamic increase"
    case dynamicFall = "Large dynamic decrease"
    case fastVibrato = "High vibrato rate"
    case deepVibrato = "Unusually deep vibrato"
    case ornamentation = "Rapid ornamentation"
    case registerTransition = "Register transition"
}

struct VocalEvent: Identifiable, Hashable {
    let id = UUID()
    let time: Double
    let kind: VocalEventKind
    let detail: String
    let assessment: Assessment
}

struct StemDynamicsReadout: Identifiable, Hashable {
    var id: StemKind { stem }
    let stem: StemKind
    let rmsDB: Float
    let peakDB: Float
    let truePeakDB: Float
    let loudness: Float?
    let crestDB: Float?
    let dynamicRangeDB: Float?
    let overs: Int
    let energyShare: Double
}

struct OccupancyRow: Identifiable, Hashable {
    var id: StemKind { stem }
    let stem: StemKind
    let levels: [Float]
    let regionShares: [Double]
}

struct MaskingPair: Identifiable, Hashable {
    var id: String { "\(a.rawValue)-\(b.rawValue)" }
    let a: StemKind
    let b: StemKind
    let lowHz: Double
    let highHz: Double
    let overlap: Double
    let level: String
    let assessment: Assessment
}

struct DNAEntry: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let value: Double
    let detail: String
    let assessment: Assessment
}

struct TrackAnalysisSummary: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let analysedSeconds: Double
    let medianF0: Double?
    let spanSemitones: Double?
    let profile: String?
    let events: Int
    let finishedAt: Date
}

struct MusicalSnapshot {
    var active = false
    var captureRate: Double = 0
    var analysisRate: Double = 0
    var pitchRate: Double = 0
    var separatorName = ""
    var separatorMethod = ""
    var separatorQuality: Double = 0
    var availableStems: Set<StemKind> = []
    var source: StemKind = .vocals
    var analysedSeconds: Double = 0
    var droppedSamples: UInt64 = 0
    var latencySeconds: Double = 0
    var trackTitle: String?

    var pitch: PitchStats?
    var pitchAssessment = Assessment.unknown("No voiced frames yet")
    var currentF0: Double?
    var currentConfidence: Double?
    var relative: RelativePitch?
    var profile: ProfileEstimate?
    var vibrato: [MusicalMetric] = []
    var agility: [MusicalMetric] = []
    var performance: [MusicalMetric] = []
    var style: [MusicalMetric] = []
    var signature: [MusicalMetric] = []
    var spectral: [MusicalMetric] = []
    var registers: [RegisterShare] = []
    var harmonics: HarmonicProfile?
    var harmonicsFullMix: HarmonicProfile?
    var formants: FormantEstimate?
    var events: [VocalEvent] = []
    var timeline: [PitchPoint] = []
    var recentContour: [PitchPoint] = []
    var stemDynamics: [StemDynamicsReadout] = []
    var occupancyBands: [Double] = []
    var occupancy: [OccupancyRow] = []
    var masking: [MaskingPair] = []
    var dna: [DNAEntry] = []
    var characteristics: [String] = []
    var recent: [TrackAnalysisSummary] = []

    static let empty = MusicalSnapshot()
}
