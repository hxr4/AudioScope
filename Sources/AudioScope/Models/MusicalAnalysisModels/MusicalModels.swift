// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreGraphics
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

    var isEstimated: Bool { self != .fullMix }

    var workspace: StemWorkspace {
        switch self {
        case .fullMix, .vocals: return .vocal
        case .bass: return .bass
        case .drums: return .percussive
        case .guitar, .piano, .other: return .tonal
        }
    }

    var pitchRange: ClosedRange<Double> {
        switch self {
        case .bass: return 30...400
        default: return 60...1400
        }
    }

    static let separated: [StemKind] = [.vocals, .bass, .drums, .guitar, .piano, .other]
}

enum StemWorkspace: Hashable {
    case vocal
    case bass
    case percussive
    case tonal
}

enum SeparatorKind: String, Hashable {
    case dsp = "DSP separation"
    case model = "Model separation"
}

struct SeparatorInfo: Hashable {
    var kind: SeparatorKind = .dsp
    var name = ""
    var method = ""
    var model: String?
    var modelVersion: String?
    var latencySeconds = 0.0

    var stemLabel: String {
        switch kind {
        case .dsp: return "ESTIMATED STEM · DSP separation · Confidence limited"
        case .model: return "ESTIMATED STEM · \(model ?? "Model") \(modelVersion ?? "")"
        }
    }
}

struct StemQuality: Hashable {
    var maskClarity: Double?
    var energyShare: Double
    var hops: Int

    var evidenceFactor: EvidenceFactor? {
        maskClarity.map { EvidenceFactor("Stem mask clarity", $0, String(format: "Energy-weighted soft-mask value %.2f over %d STFT hops; 1 means every bin was assigned exclusively to this stem", $0, hops)) }
    }
}

struct MusicalMetric: Identifiable, Hashable {
    let id: String
    let label: String
    let value: String
    let evidence: Evidence
    var emphasis: Emphasis = .normal

    init(_ label: String, _ value: String?, _ evidence: Evidence, emphasis: Emphasis = .normal) {
        self.id = label
        self.label = label
        if let value, !value.isEmpty {
            self.value = value
            self.evidence = evidence
            self.emphasis = emphasis
        } else {
            self.value = "—"
            self.evidence = evidence.invalidated("Not enough qualifying material to compute this value yet.")
            self.emphasis = .muted
        }
    }
}

enum ExtremeState: String, Hashable {
    case detected = "DETECTED"
    case sustained = "SUSTAINED"
    case confirmed = "CONFIRMED"

    var rule: String {
        switch self {
        case .detected: return "0.5th / 99.5th percentile of voiced frames"
        case .sustained: return "Lowest / highest note held ≥ 0.3 s with mean pitch confidence ≥ 0.85"
        case .confirmed: return "Sustained note repeated within ±1 semitone in ≥ 2 notes, or one note held ≥ 1 s with confidence ≥ 0.9"
        }
    }
}

struct RangeExtreme: Hashable {
    var hz: Double
    var time: Double
    var duration: Double
    var support: Int
}

struct RangeBound: Hashable, Identifiable {
    var id: ExtremeState { state }
    var state: ExtremeState
    var low: RangeExtreme?
    var high: RangeExtreme?

    var spanSemitones: Double? {
        guard let low, let high else { return nil }
        return MusicMath.midi(high.hz) - MusicMath.midi(low.hz)
    }
}

struct PitchStats: Hashable {
    var analysedFrames: Int
    var voicedFrames: Int
    var voicedSeconds: Double
    var voicedCoverage: Double
    var medianHz: Double
    var p10Hz: Double
    var p90Hz: Double
    var stdSemitones: Double
    var meanConfidence: Double
    var ranges: [RangeBound]

    func range(_ state: ExtremeState) -> RangeBound? {
        ranges.first { $0.state == state }
    }

    var bestRange: RangeBound? {
        range(.confirmed).flatMap { $0.spanSemitones == nil ? nil : $0 }
            ?? range(.sustained).flatMap { $0.spanSemitones == nil ? nil : $0 }
            ?? range(.detected)
    }
}

struct RelativePitch: Hashable {
    var currentHz: Double
    var semitonesFromMedian: Double
    var percentile: Double
    var classification: String
    var evidence: Evidence
}

struct ProfileEstimate: Hashable {
    var label: String
    var lowerShare: Double
    var midShare: Double
    var higherShare: Double
    var evidence: Evidence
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
    let evidence: Evidence
}

struct HarmonicProfile: Hashable {
    var levelsDB: [Double]
    var frames: Int
    var richnessDB: Double
    var decayDBPerHarmonic: Double
    var oddEvenDB: Double?
    var density: Int
    var evidence: Evidence

    static let reference = "Each harmonic is averaged in dB relative to the fundamental (F0 = 0.0 dB) of the same analysis frame. Positive values mean that harmonic was stronger than F0."
}

struct FormantEstimate: Hashable {
    var f1: Double?
    var f2: Double?
    var f3: Double?
    var evidence: Evidence
}

enum VibratoLiveState: String, Hashable {
    case noVoiced = "NO VOICED MATERIAL"
    case unstable = "PITCH TRACKING UNSTABLE"
    case tooShort = "NO NOTE ≥ 0.5 s"
    case notDetected = "NOT DETECTED"
    case detected = "DETECTED"
}

struct VibratoLive: Hashable {
    static let windowSeconds = 4.0
    var state: VibratoLiveState
    var detail: String
    var rate: Double?
    var depthCents: Double?
    var regularity: Double?
    var voicedSeconds: Double
    var evidence: Evidence
}

enum VocalEventKind: String, CaseIterable, Hashable {
    case rapidTransition = "RAPID PITCH TRANSITION"
    case largeInterval = "LARGE PITCH INTERVAL"
    case sustainedHigh = "SUSTAINED HIGH NOTE"
    case sustainedLow = "SUSTAINED LOW NOTE"
    case excursion = "EXTREME PITCH EXCURSION"
    case highVibrato = "HIGH VIBRATO"
    case dynamicRise = "LARGE DYNAMIC INCREASE"
    case dynamicFall = "LARGE DYNAMIC DECREASE"
    case registerTransition = "REGISTER TRANSITION"
}

struct VocalEvent: Identifiable, Hashable {
    let id = UUID()
    let time: Double
    let duration: Double
    let kind: VocalEventKind
    let pitchBefore: Double?
    let pitchAfter: Double?
    let interval: Double?
    let rate: String?
    let peakLevel: Double?
    let threshold: String
    let detail: String
    let evidence: Evidence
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
    let evidence: Evidence
}

struct DNAEntry: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let value: String
    let evidence: Evidence
}

struct StemCharacter: Hashable {
    var metrics: [MusicalMetric] = []
    var onsetTimes: [Double] = []
    var envelope: [Float] = []
    var envelopeStep = 0.1
    var noteHistogram: [Double] = []
    var spectrum: [Float] = []
}

struct TrackAnalysisSummary: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let artist: String?
    let analysedSeconds: Double
    let observedRange: String?
    let medianF0: Double?
    let vocalCoverage: Double?
    let events: Int
    let finishedAt: Date

    static func == (a: TrackAnalysisSummary, b: TrackAnalysisSummary) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct MusicalSnapshot {
    var active = false
    var archived = false
    var captureRate: Double = 0
    var analysisRate: Double = 0
    var pitchRate: Double = 0
    var separator = SeparatorInfo()
    var stemQuality: [StemKind: StemQuality] = [:]
    var availableStems: Set<StemKind> = []
    var source: StemKind = .vocals
    var analysedSeconds: Double = 0
    var droppedSamples: UInt64 = 0
    var trackTitle: String?
    var trackArtist: String?

    var pitch: PitchStats?
    var pitchEvidence = Evidence.unknown("No voiced frames yet")
    var currentF0: Double?
    var currentConfidence: Double?
    var relative: RelativePitch?
    var profile: ProfileEstimate?
    var vibratoLive: VibratoLive?
    var vibrato: [MusicalMetric] = []
    var performance: [MusicalMetric] = []
    var spectral: [MusicalMetric] = []
    var registers: [RegisterShare] = []
    var harmonics: HarmonicProfile?
    var formants: FormantEstimate?
    var events: [VocalEvent] = []
    var timeline: [PitchPoint] = []
    var recentContour: [PitchPoint] = []
    var character = StemCharacter()
    var stemSpectrogram: CGImage?
    var stemDynamics: [StemDynamicsReadout] = []
    var occupancyBands: [Double] = []
    var occupancy: [OccupancyRow] = []
    var masking: [MaskingPair] = []
    var dna: [DNAEntry] = []
    var recent: [TrackAnalysisSummary] = []

    static let empty = MusicalSnapshot()
}
