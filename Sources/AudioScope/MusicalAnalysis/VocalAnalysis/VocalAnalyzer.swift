// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

struct VocalSummary {
    var pitch: PitchStats?
    var pitchEvidence: Evidence
    var currentF0: Double?
    var currentConfidence: Double?
    var relative: RelativePitch?
    var profile: ProfileEstimate?
    var vibratoLive: VibratoLive?
    var vibrato: [MusicalMetric] = []
    var performance: [MusicalMetric] = []
    var registers: [RegisterShare] = []
    var harmonics: HarmonicProfile?
    var formants: FormantEstimate?
    var events: [VocalEvent] = []
    var timeline: [PitchPoint] = []
    var recentContour: [PitchPoint] = []
}

final class VocalAnalyzer {
    static let validNoteConfidence = 0.85
    static let minimumVoicedSeconds = 1.0
    static let eventMinimumVoicedSeconds = 15.0
    static let harmonicCount = 8
    static let harmonicFloorDB = -60.0

    let source: StemKind
    let fps: Double
    var separation: EvidenceFactor?

    private(set) var samples: [PitchSample] = []
    private var harmonicSumsDB = [Double](repeating: 0, count: VocalAnalyzer.harmonicCount)
    private var harmonicFrames = 0
    private var harmonicHalves: [(sums: [Double], frames: Int)] = []
    private var harmonicHNR: [Double] = []
    private var formantTracks: [[Double]] = [[], [], []]
    private var formantAttempts = 0
    private var events: [VocalEvent] = []
    private var processedTime = 0.0
    private var lastEventTime: [VocalEventKind: Double] = [:]

    init(source: StemKind, fps: Double) {
        self.source = source
        self.fps = fps
    }

    func reset() {
        samples.removeAll()
        harmonicSumsDB = [Double](repeating: 0, count: VocalAnalyzer.harmonicCount)
        harmonicFrames = 0
        harmonicHalves.removeAll()
        harmonicHNR.removeAll()
        formantTracks = [[], [], []]
        formantAttempts = 0
        events.removeAll()
        processedTime = 0
        lastEventTime.removeAll()
    }

    func add(frame: PitchFrame, harmonics: HarmonicFrame?, formants: [Double]?) {
        let hnr = frame.aperiodicity > 1e-4 ? 10 * log10(max(1e-4, 1 - frame.aperiodicity) / frame.aperiodicity) : 40
        samples.append(PitchSample(
            time: frame.time,
            f0: frame.voiced ? frame.f0 : 0,
            confidence: frame.confidence,
            level: frame.levelDB,
            h1h2: harmonics?.h1h2,
            hnr: hnr,
            harmonicCount: harmonics?.harmonicCount ?? 0
        ))
        if let harmonics, frame.voiced, harmonics.levelsDB.count >= 2 {
            let levels = (0..<VocalAnalyzer.harmonicCount).map { i -> Double in
                i < harmonics.levelsDB.count ? max(VocalAnalyzer.harmonicFloorDB, harmonics.levelsDB[i]) : VocalAnalyzer.harmonicFloorDB
            }
            for i in levels.indices { harmonicSumsDB[i] += levels[i] }
            harmonicFrames += 1
            harmonicHNR.append(hnr)
            let block = Int(frame.time / 20)
            while harmonicHalves.count <= block {
                harmonicHalves.append(([Double](repeating: 0, count: VocalAnalyzer.harmonicCount), 0))
            }
            for i in levels.indices { harmonicHalves[block].sums[i] += levels[i] }
            harmonicHalves[block].frames += 1
        }
        if frame.voiced && frame.f0 < 350 {
            formantAttempts += 1
            if let formants {
                for (i, f) in formants.enumerated() where i < 3 {
                    formantTracks[i].append(f)
                }
            }
        }
    }

    var voicedSeconds: Double {
        Double(samples.lazy.filter { $0.f0 > 0 }.count) / fps
    }

    private var inputDescription: String {
        source == .fullMix
            ? "Captured system mix, mid channel, decimated for pitch analysis"
            : "Estimated \(source.name.lowercased()) stem (DSP separation), mid channel"
    }

    private var sourceLimitations: [String] {
        if source == .fullMix {
            return ["Full mix: the tracker follows the most periodic source, which is not necessarily the voice."]
        }
        return ["Estimated stem: bleed from other instruments and separation artefacts can bias every value derived from it."]
    }

    private func baseFactors(voiced: Int, coverage: Double, confidence: Double) -> [EvidenceFactor] {
        var factors: [EvidenceFactor] = [
            .frames(voiced, target: fps * 10),
            .voicedCoverage(coverage),
            .pitchConfidence(confidence)
        ]
        if let separation { factors.append(separation) }
        return factors
    }

    private func evidence(
        _ provenance: Confidence,
        algorithm: String,
        window: String,
        samples count: Int,
        minimum: Int,
        thresholds: [String] = [],
        factors: [EvidenceFactor],
        limitations: [String] = []
    ) -> Evidence {
        Evidence(
            provenance,
            algorithm: algorithm,
            input: inputDescription,
            window: window,
            samples: count,
            minimumSamples: minimum,
            thresholds: thresholds,
            factors: factors,
            limitations: limitations + sourceLimitations
        )
    }

    func summarize() -> VocalSummary {
        let voiced = samples.filter { $0.f0 > 0 }
        let midiValues = voiced.map { MusicMath.midi($0.f0) }
        let sortedMidi = midiValues.sorted()
        let voicedSeconds = Double(voiced.count) / fps
        let analysedSeconds = Double(samples.count) / fps
        let coverage = samples.isEmpty ? 0 : Double(voiced.count) / Double(samples.count)
        let meanConfidence = MusicMath.mean(voiced.map(\.confidence))
        let base = baseFactors(voiced: voiced.count, coverage: coverage, confidence: meanConfidence)
        let minimumFrames = Int(fps * VocalAnalyzer.minimumVoicedSeconds)
        let wholeTrack = String(format: "Whole track so far · %.1f s analysed, %.1f s voiced", analysedSeconds, voicedSeconds)
        let yin = "YIN F0 (threshold 0.15), voiced when confidence ≥ 0.8 and level > −55 dBFS"

        var summary = VocalSummary(
            pitch: nil,
            pitchEvidence: evidence(.derived, algorithm: yin, window: wholeTrack, samples: voiced.count, minimum: minimumFrames, factors: base, limitations: ["Fewer than \(minimumFrames) voiced frames: statistics withheld."])
        )

        if let lastTime = samples.last?.time {
            summary.recentContour = samples.suffix(Int(VibratoLive.windowSeconds * fps) + 2).filter { $0.time >= lastTime - VibratoLive.windowSeconds }.map {
                PitchPoint(time: $0.time, f0: Float($0.f0), confidence: Float($0.confidence), level: $0.level, register: nil, vibrato: false)
            }
        }
        if let last = samples.last {
            summary.currentConfidence = last.confidence
            if last.f0 > 0 { summary.currentF0 = last.f0 }
        }
        summary.vibratoLive = liveVibrato()

        guard voiced.count >= minimumFrames else {
            summary.timeline = timeline(registers: [:], vibratoRanges: [])
            return summary
        }

        let segmented = NoteSegmenter.segment(samples, fps: fps)
        let notes = segmented.notes
        let validNotes = notes.filter { $0.meanConfidence >= VocalAnalyzer.validNoteConfidence && $0.duration >= 0.15 }
        let hzSorted = voiced.map(\.f0).sorted()
        let ranges = observedRanges(hzSorted: hzSorted, notes: notes)
        let stats = PitchStats(
            analysedFrames: samples.count,
            voicedFrames: voiced.count,
            voicedSeconds: voicedSeconds,
            voicedCoverage: coverage,
            medianHz: MusicMath.percentile(hzSorted, 0.5),
            p10Hz: MusicMath.percentile(hzSorted, 0.1),
            p90Hz: MusicMath.percentile(hzSorted, 0.9),
            stdSemitones: MusicMath.standardDeviation(midiValues),
            meanConfidence: meanConfidence,
            ranges: ranges
        )
        summary.pitch = stats
        summary.pitchEvidence = evidence(
            .derived,
            algorithm: yin,
            window: wholeTrack,
            samples: voiced.count,
            minimum: minimumFrames,
            thresholds: [ExtremeState.detected.rule, ExtremeState.sustained.rule, ExtremeState.confirmed.rule],
            factors: base,
            limitations: ["Describes the pitch observed in this recording, not the singer's capability."]
        )

        if let current = summary.currentF0, let currentConfidence = summary.currentConfidence {
            let m = MusicMath.midi(current)
            let rank = MusicMath.percentileRank(sortedMidi, m)
            let label: String
            if rank >= 0.9 {
                label = "Above P90 of this recording"
            } else if rank <= 0.1 {
                label = "Below P10 of this recording"
            } else {
                label = "Within P10–P90 of this recording"
            }
            summary.relative = RelativePitch(
                currentHz: current,
                semitonesFromMedian: m - MusicMath.midi(stats.medianHz),
                percentile: rank,
                classification: label,
                evidence: evidence(.derived, algorithm: "Percentile rank of the current F0 in this recording's voiced-frame distribution", window: "Current frame against " + wholeTrack, samples: voiced.count, minimum: minimumFrames, factors: base + [.pitchConfidence(currentConfidence)])
            )
        }

        summary.profile = PitchProfileClassifier.classify(
            voicedHz: hzSorted,
            evidence: evidence(.inferred, algorithm: "Share of voiced time below 196 Hz, 196–294 Hz and above 294 Hz; label from the median F0", window: wholeTrack, samples: voiced.count, minimum: Int(fps * 10), factors: base, limitations: [PitchProfileClassifier.disclaimer])
        )

        var noteIndex: [Int: Int] = [:]
        for (n, note) in notes.enumerated() {
            for i in note.start...note.end { noteIndex[i] = n }
        }
        var registerOf: [Int: RegisterKind] = [:]
        var registerCounts: [RegisterKind: Int] = [:]
        for (i, s) in samples.enumerated() where s.f0 > 0 {
            let rank = MusicMath.percentileRank(sortedMidi, MusicMath.midi(s.f0))
            let kind = RegisterIndicators.classify(sample: s, percentile: rank, inNote: noteIndex[i] != nil)
            registerOf[i] = kind
            registerCounts[kind, default: 0] += 1
        }
        let medianHNR = MusicMath.median(voiced.map(\.hnr))
        let registerFactors = base + [.harmonicClarity(hnrDB: medianHNR)]
        summary.registers = RegisterKind.allCases.map { kind in
            RegisterShare(
                kind: kind,
                share: Double(registerCounts[kind] ?? 0) / Double(max(voiced.count, 1)),
                evidence: evidence(.inferred, algorithm: "Rule on H1−H2, HNR, harmonic count and relative pitch: \(RegisterIndicators.rules[kind] ?? "")", window: wholeTrack, samples: voiced.count, minimum: Int(fps * 5), factors: registerFactors, limitations: ["Acoustic indicator, not a physiological measurement of the voice.", "Harmonic amplitudes are altered by separation, EQ and room acoustics."])
            )
        }

        let vibrato = validatedVibrato(notes: notes)
        summary.vibrato = vibratoMetrics(vibrato, base: base, window: wholeTrack)
        summary.performance = performanceMetrics(
            notes: notes,
            validNotes: validNotes,
            transitions: segmented.transitions,
            voiced: voiced,
            midiValues: midiValues,
            stats: stats,
            vibrato: vibrato,
            registerOf: registerOf,
            base: base,
            registerFactors: registerFactors,
            window: wholeTrack
        )
        summary.harmonics = harmonicProfile(base: base, window: wholeTrack)
        summary.formants = formantEstimate(stats: stats, window: wholeTrack)

        detectEvents(notes: validNotes, sortedMidi: sortedMidi, voicedSeconds: voicedSeconds, vibrato: vibrato.accepted, registerOf: registerOf)
        summary.events = events
        summary.timeline = timeline(registers: registerOf, vibratoRanges: vibrato.accepted.map { $0.note.start...$0.note.end })
        return summary
    }

    func observedRanges(hzSorted: [Double], notes: [SegmentedNote]) -> [RangeBound] {
        var detected = RangeBound(state: .detected)
        if hzSorted.count >= 2 {
            let lo = MusicMath.percentile(hzSorted, 0.005)
            let hi = MusicMath.percentile(hzSorted, 0.995)
            let lowSupport = hzSorted.prefix { $0 <= lo }.count
            let highSupport = hzSorted.reversed().prefix { $0 >= hi }.count
            detected.low = RangeExtreme(hz: lo, time: 0, duration: Double(lowSupport) / fps, support: lowSupport)
            detected.high = RangeExtreme(hz: hi, time: 0, duration: Double(highSupport) / fps, support: highSupport)
        }
        let sustainedNotes = notes.filter { $0.duration >= 0.3 && $0.meanConfidence >= VocalAnalyzer.validNoteConfidence }
        var sustained = RangeBound(state: .sustained)
        if let low = sustainedNotes.min(by: { $0.medianMidi < $1.medianMidi }) {
            sustained.low = extreme(low, support: 1)
        }
        if let high = sustainedNotes.max(by: { $0.medianMidi < $1.medianMidi }) {
            sustained.high = extreme(high, support: 1)
        }
        var confirmed = RangeBound(state: .confirmed)
        func confirmation(_ note: SegmentedNote) -> Int? {
            let neighbours = sustainedNotes.filter { abs($0.medianMidi - note.medianMidi) <= 1 }.count
            if neighbours >= 2 { return neighbours }
            if note.duration >= 1 && note.meanConfidence >= 0.9 { return 1 }
            return nil
        }
        for note in sustainedNotes.sorted(by: { $0.medianMidi < $1.medianMidi }) {
            if let support = confirmation(note) {
                confirmed.low = extreme(note, support: support)
                break
            }
        }
        for note in sustainedNotes.sorted(by: { $0.medianMidi > $1.medianMidi }) {
            if let support = confirmation(note) {
                confirmed.high = extreme(note, support: support)
                break
            }
        }
        return [detected, sustained, confirmed]
    }

    private func extreme(_ note: SegmentedNote, support: Int) -> RangeExtreme {
        RangeExtreme(hz: MusicMath.hz(midi: note.medianMidi), time: note.startTime, duration: note.duration, support: support)
    }

    struct ValidatedVibrato {
        var accepted: [(note: SegmentedNote, measurement: VibratoMeasurement)]
        var examined: Int
        var rejectedUnstable: Int
        var rejectedConfidence: Int
    }

    func isStable(_ note: SegmentedNote) -> Bool {
        var previous: Double?
        for i in note.start...note.end where i < samples.count {
            let f0 = samples[i].f0
            guard f0 > 0 else { return false }
            let m = MusicMath.midi(f0)
            if let previous, abs(m - previous) > 1 { return false }
            previous = m
        }
        return true
    }

    func validatedVibrato(notes: [SegmentedNote]) -> ValidatedVibrato {
        var result = ValidatedVibrato(accepted: [], examined: 0, rejectedUnstable: 0, rejectedConfidence: 0)
        for note in notes where note.vibrato != nil {
            result.examined += 1
            guard note.meanConfidence >= VocalAnalyzer.validNoteConfidence else {
                result.rejectedConfidence += 1
                continue
            }
            guard isStable(note) else {
                result.rejectedUnstable += 1
                continue
            }
            if let v = note.vibrato, v.detected {
                result.accepted.append((note, v))
            }
        }
        return result
    }

    private func vibratoRule() -> [String] {
        [
            "Rate 3–9 Hz on the detrended F0 contour (170 ms moving average removed)",
            "Autocorrelation regularity ≥ \(VibratoAnalyzer.regularityThreshold)",
            "Depth ≥ \(Int(VibratoAnalyzer.depthThreshold)) cents (√2 × RMS deviation)",
            "Notes ≥ 0.5 s, mean pitch confidence ≥ \(VocalAnalyzer.validNoteConfidence), no frame-to-frame jump > 1 semitone"
        ]
    }

    private func vibratoMetrics(_ v: ValidatedVibrato, base: [EvidenceFactor], window: String) -> [MusicalMetric] {
        let algorithm = "Per-note autocorrelation of the detrended F0 contour"
        let rejection = "\(v.rejectedUnstable) notes rejected for unstable pitch tracking, \(v.rejectedConfidence) for low pitch confidence."
        guard !v.accepted.isEmpty else {
            let e = evidence(.derived, algorithm: algorithm, window: window, samples: v.examined, minimum: 3, thresholds: vibratoRule(), factors: base + [.count(v.examined, target: 8, label: "Notes examined")], limitations: [rejection])
            return [MusicalMetric("Vibrato", v.examined > 0 ? "NOT DETECTED" : nil, e)]
        }
        let rates = v.accepted.map(\.measurement.rate)
        let depths = v.accepted.map(\.measurement.depthCents)
        let regularity = MusicMath.mean(v.accepted.map(\.measurement.regularity))
        let total = v.accepted.reduce(0) { $0 + $1.measurement.duration }
        let rateSpread = rates.count > 1 ? MusicMath.standardDeviation(rates) : 0
        var factors = base
        factors.append(.count(v.accepted.count, target: 6, label: "Vibrato notes"))
        factors.append(EvidenceFactor("Regularity", (regularity - VibratoAnalyzer.regularityThreshold) / (1 - VibratoAnalyzer.regularityThreshold), String(format: "Mean autocorrelation peak %.2f; threshold %.2f maps to 0", regularity, VibratoAnalyzer.regularityThreshold)))
        if rates.count >= 2 {
            factors.append(EvidenceFactor("Rate consistency", 1 - rateSpread / 1.5, String(format: "Rate SD %.2f Hz across notes; 1.5 Hz maps to 0", rateSpread)))
        }
        let e = evidence(.derived, algorithm: algorithm, window: window, samples: v.accepted.count, minimum: 2, thresholds: vibratoRule(), factors: factors, limitations: [rejection])
        return [
            MusicalMetric("Rate", String(format: "%.1f Hz", MusicMath.median(rates)), e),
            MusicalMetric("Depth", String(format: "±%.0f cents", MusicMath.median(depths)), e),
            MusicalMetric("Regularity", String(format: "%.2f", regularity), e),
            MusicalMetric("Rate SD", rates.count >= 2 ? String(format: "%.2f Hz", rateSpread) : nil, e),
            MusicalMetric("Onset", String(format: "%.2f s after note start", MusicMath.median(v.accepted.map(\.measurement.onset))), e),
            MusicalMetric("Duration", String(format: "%.1f s total · longest %.1f s", total, v.accepted.map(\.measurement.duration).max() ?? 0), e),
            MusicalMetric("Notes", "\(v.accepted.count) of \(v.examined) examined", e)
        ]
    }

    func liveVibrato() -> VibratoLive {
        let span = VibratoLive.windowSeconds
        let algorithm = "Per-note autocorrelation of the detrended F0 contour"
        let window = String(format: "Live · last %.1f s", span)
        guard let lastTime = samples.last?.time else {
            return VibratoLive(state: .noVoiced, detail: String(format: "No voiced material in current %.1f s window", span), voicedSeconds: 0, evidence: .unknown("No pitch frames yet", algorithm: algorithm, input: inputDescription))
        }
        let firstIndex = samples.lastIndex { $0.time < lastTime - span }.map { $0 + 1 } ?? 0
        let windowSamples = Array(samples[firstIndex...])
        let voicedCount = windowSamples.filter { $0.f0 > 0 }.count
        let voicedSeconds = Double(voicedCount) / fps
        let meanConfidence = MusicMath.mean(windowSamples.filter { $0.f0 > 0 }.map(\.confidence))
        func e(_ count: Int, _ factors: [EvidenceFactor], _ limitation: String) -> Evidence {
            evidence(.derived, algorithm: algorithm, window: window, samples: count, minimum: 1, thresholds: vibratoRule(), factors: factors, limitations: [limitation])
        }
        guard voicedSeconds >= 0.5 else {
            return VibratoLive(state: .noVoiced, detail: String(format: "No voiced material in current %.1f s window", span), voicedSeconds: voicedSeconds, evidence: .unknown(String(format: "%.2f s voiced in the window; 0.5 s required", voicedSeconds), algorithm: algorithm, input: inputDescription))
        }
        let notes = NoteSegmenter.segment(windowSamples, fps: fps).notes.filter { $0.vibrato != nil }
        guard !notes.isEmpty else {
            return VibratoLive(state: .tooShort, detail: "Voiced, but no stable note of at least 0.5 s in the window", voicedSeconds: voicedSeconds, evidence: .unknown("No note long enough to measure", algorithm: algorithm, input: inputDescription))
        }
        let stable = notes.filter { note in
            guard note.meanConfidence >= VocalAnalyzer.validNoteConfidence else { return false }
            var previous: Double?
            for i in note.start...note.end where i < windowSamples.count {
                let f0 = windowSamples[i].f0
                guard f0 > 0 else { return false }
                let m = MusicMath.midi(f0)
                if let previous, abs(m - previous) > 1 { return false }
                previous = m
            }
            return true
        }
        guard !stable.isEmpty else {
            return VibratoLive(state: .unstable, detail: "Pitch tracking unstable in this window; vibrato not assessed", voicedSeconds: voicedSeconds, evidence: .unknown("\(notes.count) candidate notes all failed the stability or confidence test", algorithm: algorithm, input: inputDescription))
        }
        let factors = [EvidenceFactor.duration(voicedSeconds, target: 2, label: "Voiced time in window"), .pitchConfidence(meanConfidence)] + (separation.map { [$0] } ?? [])
        let detected = stable.compactMap { n -> VibratoMeasurement? in n.vibrato.flatMap { $0.detected ? $0 : nil } }
        guard let best = detected.max(by: { $0.duration < $1.duration }) else {
            return VibratoLive(state: .notDetected, detail: "\(stable.count) stable notes, no regular 3–9 Hz modulation", voicedSeconds: voicedSeconds, evidence: e(stable.count, factors, "Absence of vibrato is judged only on the stable notes in the window."))
        }
        return VibratoLive(
            state: .detected,
            detail: String(format: "%.1f Hz · ±%.0f cents · regularity %.2f", best.rate, best.depthCents, best.regularity),
            rate: best.rate,
            depthCents: best.depthCents,
            regularity: best.regularity,
            voicedSeconds: voicedSeconds,
            evidence: e(detected.count, factors + [EvidenceFactor("Regularity", (best.regularity - VibratoAnalyzer.regularityThreshold) / (1 - VibratoAnalyzer.regularityThreshold), String(format: "Autocorrelation peak %.2f", best.regularity))], "Values from the longest vibrato note in the window.")
        )
    }

    private func performanceMetrics(
        notes: [SegmentedNote],
        validNotes: [SegmentedNote],
        transitions: [PitchTransition],
        voiced: [PitchSample],
        midiValues: [Double],
        stats: PitchStats,
        vibrato: ValidatedVibrato,
        registerOf: [Int: RegisterKind],
        base: [EvidenceFactor],
        registerFactors: [EvidenceFactor],
        window: String
    ) -> [MusicalMetric] {
        let voicedSeconds = stats.voicedSeconds
        let minutes = voicedSeconds / 60
        let smoothing = max(3, Int(NoteSegmenter.smoothingSeconds * fps))
        let moving = NoteSegmenter.smooth(midiValues, window: smoothing)
        var travel = 0.0
        if moving.count > 1 {
            for i in 1..<moving.count where voiced[i].time - voiced[i - 1].time < 2.5 / fps {
                travel += abs(moving[i] - moving[i - 1])
            }
        }
        let contour = "F0 contour smoothed over \(Int(NoteSegmenter.smoothingSeconds * 1000)) ms"
        let segmentation = "Notes: smoothed F0 stable within ±\(NoteSegmenter.tolerance) semitone for ≥ 120 ms"
        func e(_ algorithm: String, _ count: Int, minimum: Int, thresholds: [String] = [], factors extra: [EvidenceFactor] = [], limitations: [String] = [], provenance: Confidence = .derived) -> Evidence {
            evidence(provenance, algorithm: algorithm, window: window, samples: count, minimum: minimum, thresholds: thresholds, factors: (provenance == .inferred ? registerFactors : base) + extra, limitations: limitations)
        }

        let sustained = validNotes.filter { $0.duration >= 0.3 }
        let sustainedSD: [Double] = sustained.compactMap { note in
            let cents = (note.start...note.end).compactMap { i -> Double? in
                i < samples.count && samples[i].f0 > 0 ? MusicMath.midi(samples[i].f0) * 100 : nil
            }
            return cents.count >= 3 ? MusicMath.standardDeviation(cents) : nil
        }
        let transitionTimes = transitions.map { $0.duration * 1000 }.sorted()
        let largest = transitions.max { abs($0.interval) < abs($1.interval) }
        let jumps = transitions.filter { abs($0.interval) >= 7 }.count
        let rapid = transitions.filter { abs($0.interval) >= 3 && $0.duration <= 0.06 }.count
        let shortNotes = notes.filter { $0.duration < 0.15 }.count
        let portamento = transitions.filter { abs($0.interval) >= 2 && $0.duration >= 0.08 }.count
        let levels = voiced.map { Double($0.level) }.sorted()
        let dynamicRange = levels.count > 10 ? MusicMath.percentile(levels, 0.95) - MusicMath.percentile(levels, 0.1) : nil
        var excursion = 0.0
        for (i, note) in validNotes.enumerated() {
            var lo = note.medianMidi
            var hi = note.medianMidi
            for other in validNotes[i...] where other.startTime - note.startTime <= 1 {
                lo = min(lo, other.medianMidi)
                hi = max(hi, other.medianMidi)
            }
            excursion = max(excursion, hi - lo)
        }
        var registerChanges = 0
        var previous: RegisterKind?
        for note in validNotes where note.duration >= 0.3 {
            var counts: [RegisterKind: Int] = [:]
            for i in note.start...note.end { if let r = registerOf[i] { counts[r, default: 0] += 1 } }
            if let dominant = counts.max(by: { $0.value < $1.value })?.key, [.chest, .head, .falsetto].contains(dominant) {
                if let previous, previous != dominant { registerChanges += 1 }
                previous = dominant
            }
        }
        let rates = vibrato.accepted.map(\.measurement.rate)
        let depths = vibrato.accepted.map(\.measurement.depthCents)
        let range = stats.bestRange

        return [
            MusicalMetric("Pitch agility", String(format: "%.1f st/s", travel / max(voicedSeconds, 1)), e("Sum of absolute changes in the \(contour.lowercased()), divided by voiced time", voiced.count, minimum: Int(fps * 5))),
            MusicalMetric("Pitch stability", sustained.isEmpty ? nil : String(format: "%.0f cents drift (median)", MusicMath.median(sustained.map(\.driftCents))), e("Median within-note drift over sustained notes · \(segmentation)", sustained.count, minimum: 3, factors: [.count(sustained.count, target: 20, label: "Sustained notes")])),
            MusicalMetric("Sustained-note control", sustainedSD.isEmpty ? nil : String(format: "%.0f cents SD (median)", MusicMath.median(sustainedSD)), e("Median per-note standard deviation of F0 over notes ≥ 0.3 s", sustainedSD.count, minimum: 3, factors: [.count(sustainedSD.count, target: 20, label: "Sustained notes")], limitations: ["Includes vibrato modulation where present."])),
            MusicalMetric("Observed range", range?.spanSemitones.map { String(format: "%.0f st (%@)", $0, range!.state.rawValue.lowercased()) }, e("Span between the lowest and highest \(range?.state.rawValue.lowercased() ?? "") extremes", voiced.count, minimum: Int(fps * 5), thresholds: [range?.state.rule ?? ""])),
            MusicalMetric("Transition rate", String(format: "%.2f /s voiced", Double(transitions.count) / max(voicedSeconds, 1)), e("Note changes with gap ≤ 250 ms · \(segmentation)", transitions.count, minimum: 5, factors: [.count(transitions.count, target: 40, label: "Transitions")])),
            MusicalMetric("Median transition", transitionTimes.isEmpty ? nil : String(format: "%.0f ms", MusicMath.percentile(transitionTimes, 0.5)), e("Median time between the end of one note and the start of the next", transitions.count, minimum: 5, factors: [.count(transitions.count, target: 40, label: "Transitions")])),
            MusicalMetric("Rapid transitions", "\(rapid)", e("Transitions of ≥ 3 semitones completed within 60 ms", transitions.count, minimum: 5, thresholds: ["|interval| ≥ 3 st", "duration ≤ 60 ms"])),
            MusicalMetric("Interval jumps ≥ 7 st", "\(jumps)", e("Transitions of at least a perfect fifth", transitions.count, minimum: 5, thresholds: ["|interval| ≥ 7 st"])),
            MusicalMetric("Largest interval", largest.map { String(format: "%+.0f st", $0.interval) }, e("Largest interval between consecutive notes", transitions.count, minimum: 5)),
            MusicalMetric("Pitch excursion (1 s)", validNotes.isEmpty ? nil : String(format: "%.0f st", excursion), e("Largest span between valid notes starting within 1 s of each other", validNotes.count, minimum: 5, factors: [.count(validNotes.count, target: 40, label: "Valid notes")])),
            MusicalMetric("Portamento", String(format: "%.1f /min voiced", Double(portamento) / max(minutes, 1.0 / 6)), e("Glides of ≥ 2 semitones lasting ≥ 80 ms", transitions.count, minimum: 5, thresholds: ["|interval| ≥ 2 st", "duration ≥ 80 ms"])),
            MusicalMetric("Ornamentation", String(format: "%.1f short notes /min voiced", Double(shortNotes) / max(minutes, 1.0 / 6)), e("Segmented notes shorter than 150 ms", notes.count, minimum: 10, thresholds: ["duration < 150 ms"])),
            MusicalMetric("Register transitions", String(format: "%d · %.1f /min voiced", registerChanges, Double(registerChanges) / max(minutes, 1.0 / 6)), e("Changes of dominant register indicator (chest / head / falsetto-like) between consecutive notes ≥ 0.3 s", sustained.count, minimum: 5, limitations: ["Register indicators are acoustic, not physiological."], provenance: .inferred)),
            MusicalMetric("Dynamic variation", dynamicRange.map { String(format: "%.1f dB (P10–P95)", $0) }, e("Spread of frame level over voiced frames", voiced.count, minimum: Int(fps * 5), limitations: ["Level of the analysed signal after mastering, not vocal effort."])),
            MusicalMetric("Vibrato rate", rates.isEmpty ? nil : String(format: "%.1f Hz median", MusicMath.median(rates)), e("See vibrato", rates.count, minimum: 2)),
            MusicalMetric("Vibrato depth", depths.isEmpty ? nil : String(format: "±%.0f cents median", MusicMath.median(depths)), e("See vibrato", depths.count, minimum: 2)),
            MusicalMetric("Vibrato stability", rates.count < 2 ? nil : String(format: "%.2f Hz rate SD", MusicMath.standardDeviation(rates)), e("Standard deviation of vibrato rate across notes", rates.count, minimum: 3))
        ]
    }

    private func harmonicProfile(base: [EvidenceFactor], window: String) -> HarmonicProfile? {
        guard harmonicFrames > 0 else { return nil }
        let levels = harmonicSumsDB.map { $0 / Double(harmonicFrames) }
        let measures = HarmonicMeasures(levelsDB: levels)
        var factors = base
        factors.append(.harmonicClarity(hnrDB: MusicMath.median(harmonicHNR)))
        let blocks = harmonicHalves.filter { $0.frames >= Int(fps) }
        if blocks.count >= 2 {
            let half = blocks.count / 2
            func richness(_ part: ArraySlice<(sums: [Double], frames: Int)>) -> Double {
                let frames = part.reduce(0) { $0 + $1.frames }
                let sums = (0..<VocalAnalyzer.harmonicCount).map { i in part.reduce(0) { $0 + $1.sums[i] } / Double(max(frames, 1)) }
                return HarmonicMeasures(levelsDB: sums).richnessDB
            }
            factors.append(.consistency(richness(blocks[..<half]), richness(blocks[half...]), scale: 6, label: "Consistency across halves", unit: " dB"))
        }
        let e = evidence(
            .derived,
            algorithm: "Harmonic amplitudes at k·F0 from a Hann-windowed FFT of each voiced frame, converted to dB relative to F0 and averaged in dB",
            window: window,
            samples: harmonicFrames,
            minimum: Int(fps * 2),
            thresholds: ["Floor \(Int(VocalAnalyzer.harmonicFloorDB)) dB", "Density counts harmonics within 20 dB of the strongest"],
            factors: factors,
            limitations: [HarmonicProfile.reference, "Harmonic balance of the analysed signal, altered by EQ, separation and room acoustics."]
        )
        return HarmonicProfile(levelsDB: levels, frames: harmonicFrames, richnessDB: measures.richnessDB, decayDBPerHarmonic: measures.decay, oddEvenDB: measures.oddEvenDB, density: measures.density, evidence: e)
    }

    private func formantEstimate(stats: PitchStats, window: String) -> FormantEstimate {
        let algorithm = "LPC envelope peaks (order 2 + fs/1 kHz) between 200 and 4000 Hz"
        let limitation = "Resonances of the recorded signal, not physiological measurements."
        let minimum = 30
        if stats.medianHz > 350 {
            return FormantEstimate(evidence: .unobservable("Median F0 above 350 Hz: harmonics are too sparse to resolve the spectral envelope.", algorithm: algorithm, input: inputDescription))
        }
        let count = formantTracks[1].count
        guard count >= minimum else {
            return FormantEstimate(evidence: evidence(.inferred, algorithm: algorithm, window: window, samples: count, minimum: minimum, factors: [], limitations: [limitation]))
        }
        let medians = formantTracks.map { $0.isEmpty ? nil : MusicMath.median($0) }
        let spreads = formantTracks.prefix(2).map { track -> Double in
            let s = track.sorted()
            return (MusicMath.percentile(s, 0.75) - MusicMath.percentile(s, 0.25)) / max(MusicMath.percentile(s, 0.5), 1)
        }
        var factors: [EvidenceFactor] = [
            .frames(count, target: 100, label: "Frames with F2"),
            EvidenceFactor("Estimate yield", Double(count) / Double(max(formantAttempts, 1)), "\(count) of \(formantAttempts) eligible frames produced F1–F2"),
            EvidenceFactor("Track consistency", 1 - MusicMath.mean(spreads), String(format: "Interquartile spread %.0f%% (F1), %.0f%% (F2) of the median", spreads[0] * 100, (spreads.count > 1 ? spreads[1] : 0) * 100))
        ]
        if let separation { factors.append(separation) }
        return FormantEstimate(
            f1: medians[0],
            f2: medians[1],
            f3: medians[2],
            evidence: evidence(.inferred, algorithm: algorithm, window: window, samples: count, minimum: minimum, thresholds: ["F0 < 350 Hz", "voiced frames only"], factors: factors, limitations: [limitation])
        )
    }

    private func emit(_ event: VocalEvent, spacing: Double = 1) {
        if let last = lastEventTime[event.kind], event.time - last < spacing { return }
        lastEventTime[event.kind] = event.time
        events.append(event)
    }

    private func eventEvidence(_ algorithm: String, notes involved: [SegmentedNote], frames: Int, thresholds: [String], margin: EvidenceFactor?, provenance: Confidence = .derived) -> Evidence {
        var factors: [EvidenceFactor] = []
        if !involved.isEmpty {
            factors.append(.pitchConfidence(MusicMath.mean(involved.map(\.meanConfidence))))
        }
        if let margin { factors.append(margin) }
        if let separation { factors.append(separation) }
        return Evidence(
            provenance,
            algorithm: algorithm,
            input: inputDescription,
            window: involved.isEmpty ? "Event span" : String(format: "%.2f–%.2f s", involved.first!.startTime, involved.last!.endTime),
            samples: frames,
            minimumSamples: 1,
            thresholds: thresholds,
            factors: factors,
            limitations: sourceLimitations
        )
    }

    private func margin(_ value: Double, threshold: Double, label: String = "Threshold margin") -> EvidenceFactor {
        EvidenceFactor(label, 0.5 + (value / threshold - 1), String(format: "Value %.2f against threshold %.2f; exactly at threshold maps to 0.5", value, threshold))
    }

    private func frames(_ notes: [SegmentedNote]) -> Int {
        notes.reduce(0) { $0 + ($1.end - $1.start + 1) }
    }

    private func detectEvents(notes: [SegmentedNote], sortedMidi: [Double], voicedSeconds: Double, vibrato: [(note: SegmentedNote, measurement: VibratoMeasurement)], registerOf: [Int: RegisterKind]) {
        guard voicedSeconds >= VocalAnalyzer.eventMinimumVoicedSeconds, let lastTime = samples.last?.time else { return }
        let horizon = lastTime - 1.5
        guard horizon > processedTime else { return }
        let p10 = MusicMath.percentile(sortedMidi, 0.1)
        let p90 = MusicMath.percentile(sortedMidi, 0.9)
        let fresh = notes.enumerated().filter { $0.element.endTime > processedTime && $0.element.endTime <= horizon }

        for (index, note) in fresh {
            let hz = MusicMath.hz(midi: note.medianMidi)
            if note.duration >= 1 && note.medianMidi >= p90 {
                emit(VocalEvent(time: note.startTime, duration: note.duration, kind: .sustainedHigh, pitchBefore: hz, pitchAfter: nil, interval: nil, rate: nil, peakLevel: nil, threshold: "Held ≥ 1 s at or above P90 (\(MusicMath.noteName(MusicMath.hz(midi: p90))))", detail: String(format: "%@ held %.1f s", MusicMath.noteName(hz), note.duration), evidence: eventEvidence("Note held above the recording's 90th percentile", notes: [note], frames: frames([note]), thresholds: ["duration ≥ 1 s", "median ≥ P90"], margin: margin(note.duration, threshold: 1, label: "Duration margin"))))
            } else if note.duration >= 1 && note.medianMidi <= p10 {
                emit(VocalEvent(time: note.startTime, duration: note.duration, kind: .sustainedLow, pitchBefore: hz, pitchAfter: nil, interval: nil, rate: nil, peakLevel: nil, threshold: "Held ≥ 1 s at or below P10 (\(MusicMath.noteName(MusicMath.hz(midi: p10))))", detail: String(format: "%@ held %.1f s", MusicMath.noteName(hz), note.duration), evidence: eventEvidence("Note held below the recording's 10th percentile", notes: [note], frames: frames([note]), thresholds: ["duration ≥ 1 s", "median ≤ P10"], margin: margin(note.duration, threshold: 1, label: "Duration margin"))))
            }

            if index + 1 < notes.count {
                let next = notes[index + 1]
                let gap = max(next.startTime - note.endTime, 1 / fps)
                let interval = next.medianMidi - note.medianMidi
                if gap <= 0.25 && abs(interval) >= 7 {
                    emit(VocalEvent(time: note.endTime, duration: gap, kind: .largeInterval, pitchBefore: hz, pitchAfter: MusicMath.hz(midi: next.medianMidi), interval: interval, rate: String(format: "%.0f st/s", abs(interval) / gap), peakLevel: nil, threshold: "|interval| ≥ 7 st within 250 ms", detail: String(format: "%@ → %@ · %+.0f st in %.0f ms", MusicMath.noteName(hz), MusicMath.noteName(MusicMath.hz(midi: next.medianMidi)), interval, gap * 1000), evidence: eventEvidence("Interval between consecutive valid notes", notes: [note, next], frames: frames([note, next]), thresholds: ["|interval| ≥ 7 st", "gap ≤ 250 ms"], margin: margin(abs(interval), threshold: 7))))
                } else if gap <= 0.06 && abs(interval) >= 3 {
                    emit(VocalEvent(time: note.endTime, duration: gap, kind: .rapidTransition, pitchBefore: hz, pitchAfter: MusicMath.hz(midi: next.medianMidi), interval: interval, rate: String(format: "%.0f st/s", abs(interval) / gap), peakLevel: nil, threshold: "|interval| ≥ 3 st within 60 ms", detail: String(format: "%+.0f st in %.0f ms", interval, gap * 1000), evidence: eventEvidence("Transition between consecutive valid notes", notes: [note, next], frames: frames([note, next]), thresholds: ["|interval| ≥ 3 st", "gap ≤ 60 ms"], margin: margin(abs(interval), threshold: 3))))
                }
                if note.duration >= 0.3 && next.duration >= 0.3 && gap <= 0.25,
                   let a = dominantRegister(note, registerOf), let b = dominantRegister(next, registerOf), a != b {
                    emit(VocalEvent(time: next.startTime, duration: gap, kind: .registerTransition, pitchBefore: hz, pitchAfter: MusicMath.hz(midi: next.medianMidi), interval: interval, rate: nil, peakLevel: nil, threshold: "Dominant indicator changes between notes ≥ 0.3 s", detail: "\(a.rawValue) → \(b.rawValue)", evidence: eventEvidence("Dominant register indicator per note", notes: [note, next], frames: frames([note, next]), thresholds: ["notes ≥ 0.3 s", "gap ≤ 250 ms"], margin: nil, provenance: .inferred).limited("Register indicators are acoustic, not physiological.")), spacing: 2)
                }
            }

            let group = notes.filter { $0.startTime >= note.startTime && $0.startTime - note.startTime <= 1 }
            if let low = group.min(by: { $0.medianMidi < $1.medianMidi }), let high = group.max(by: { $0.medianMidi < $1.medianMidi }), high.medianMidi - low.medianMidi >= 12 {
                let first = low.startTime < high.startTime ? low : high
                let second = low.startTime < high.startTime ? high : low
                let span = second.medianMidi - first.medianMidi
                let duration = second.endTime - first.startTime
                emit(VocalEvent(time: first.startTime, duration: duration, kind: .excursion, pitchBefore: MusicMath.hz(midi: first.medianMidi), pitchAfter: MusicMath.hz(midi: second.medianMidi), interval: span, rate: String(format: "%.0f st/s", abs(span) / max(duration, 1 / fps)), peakLevel: nil, threshold: "Span ≥ 12 st between valid notes within 1 s", detail: String(format: "%@ → %@ · %+.0f st", MusicMath.noteName(MusicMath.hz(midi: first.medianMidi)), MusicMath.noteName(MusicMath.hz(midi: second.medianMidi)), span), evidence: eventEvidence("Pitch span across valid notes within one second", notes: group, frames: frames(group), thresholds: ["span ≥ 12 st", "window 1 s"], margin: margin(abs(span), threshold: 12))), spacing: 3)
            }
        }

        for (note, v) in vibrato where note.endTime > processedTime && note.endTime <= horizon && (v.rate > 7 || v.depthCents > 100) {
            let reason = v.rate > 7 ? margin(v.rate, threshold: 7) : margin(v.depthCents, threshold: 100)
            emit(VocalEvent(time: note.startTime, duration: v.duration, kind: .highVibrato, pitchBefore: MusicMath.hz(midi: note.medianMidi), pitchAfter: nil, interval: nil, rate: String(format: "%.1f Hz", v.rate), peakLevel: nil, threshold: "rate > 7 Hz or depth > ±100 cents", detail: String(format: "%.1f Hz · ±%.0f cents · regularity %.2f", v.rate, v.depthCents, v.regularity), evidence: eventEvidence("Validated vibrato note", notes: [note], frames: frames([note]), thresholds: ["rate > 7 Hz", "depth > 100 cents"], margin: reason)), spacing: 2)
        }

        detectDynamics(horizon: horizon)
        processedTime = horizon
        events.sort { $0.time < $1.time }
        if events.count > 400 { events.removeFirst(events.count - 400) }
    }

    private func dominantRegister(_ note: SegmentedNote, _ registerOf: [Int: RegisterKind]) -> RegisterKind? {
        var counts: [RegisterKind: Int] = [:]
        for i in note.start...note.end { if let r = registerOf[i] { counts[r, default: 0] += 1 } }
        guard let top = counts.max(by: { $0.value < $1.value }), [.chest, .head, .falsetto].contains(top.key) else { return nil }
        return Double(top.value) / Double(note.end - note.start + 1) >= 0.6 ? top.key : nil
    }

    static let dynamicThresholdDB = 12.0
    static let dynamicFloorDB = -45.0
    static let dynamicVoicedShare = 0.8
    static let dynamicHoldToleranceDB = 6.0

    private func detectDynamics(horizon: Double) {
        let startIndex = samples.firstIndex { $0.time > processedTime - 0.8 } ?? 0
        let window = max(3, Int(0.3 * fps))
        let lag = max(1, Int(0.5 * fps))
        guard samples.count > startIndex + lag + window else { return }
        var smoothed: [Double] = []
        var voicedPrefix: [Int] = [0]
        var sum = 0.0
        for i in startIndex..<samples.count {
            sum += Double(samples[i].level)
            if i - startIndex >= window { sum -= Double(samples[i - window].level) }
            smoothed.append(sum / Double(min(i - startIndex + 1, window)))
            voicedPrefix.append(voicedPrefix.last! + (samples[i].f0 > 0 ? 1 : 0))
        }
        for j in (lag + window)..<smoothed.count {
            let time = samples[startIndex + j].time
            guard time > processedTime, time <= horizon else { continue }
            let change = smoothed[j] - smoothed[j - lag]
            guard abs(change) >= VocalAnalyzer.dynamicThresholdDB else { continue }
            let voicedShare = Double(voicedPrefix[j + 1] - voicedPrefix[j - lag - window + 1]) / Double(lag + window)
            let loud = max(smoothed[j], smoothed[j - lag])
            guard voicedShare >= VocalAnalyzer.dynamicVoicedShare, loud >= VocalAnalyzer.dynamicFloorDB else { continue }
            let holdEnd = min(smoothed.count - 1, j + lag)
            guard holdEnd > j else { continue }
            let after = smoothed[j...holdEnd]
            let held = change > 0 ? (after.min() ?? -200) >= smoothed[j] - VocalAnalyzer.dynamicHoldToleranceDB : (after.max() ?? 0) <= smoothed[j] + VocalAnalyzer.dynamicHoldToleranceDB
            guard held else { continue }
            let kind: VocalEventKind = change > 0 ? .dynamicRise : .dynamicFall
            let spanEnd = min(samples.count - 1, startIndex + j + lag)
            let peak = samples[(startIndex + j - lag)...spanEnd].map { Double($0.level) }.max() ?? loud
            let e = Evidence(
                .derived,
                algorithm: "Frame level smoothed over 300 ms, compared across 500 ms",
                input: inputDescription,
                window: String(format: "%.2f–%.2f s", samples[startIndex + j - lag].time, time),
                samples: lag + 1,
                minimumSamples: 1,
                thresholds: [String(format: "|Δ| ≥ %.0f dB within 0.5 s", VocalAnalyzer.dynamicThresholdDB), String(format: "≥ %.0f%% voiced frames across the span and its 300 ms smoothing window", VocalAnalyzer.dynamicVoicedShare * 100), String(format: "louder side ≥ %.0f dBFS", VocalAnalyzer.dynamicFloorDB), String(format: "new level held within %.0f dB for 0.5 s", VocalAnalyzer.dynamicHoldToleranceDB)],
                factors: [margin(abs(change), threshold: VocalAnalyzer.dynamicThresholdDB), EvidenceFactor("Voiced share", (voicedShare - 0.5) / 0.5, String(format: "%.0f%% of frames voiced in the span and smoothing window", voicedShare * 100))] + (separation.map { [$0] } ?? []),
                limitations: sourceLimitations + ["Level changes include mix automation and mastering, not only vocal dynamics."]
            )
            emit(VocalEvent(time: samples[startIndex + j - lag].time, duration: 0.5, kind: kind, pitchBefore: nil, pitchAfter: nil, interval: nil, rate: String(format: "%+.0f dB/s", change / 0.5), peakLevel: peak, threshold: "|Δ| ≥ 12 dB in 0.5 s, voiced ≥ 80 %, louder side ≥ −45 dBFS, held 0.5 s", detail: String(format: "%+.1f dB in 0.5 s · peak %.1f dBFS", change, peak), evidence: e), spacing: 2)
        }
    }

    private func timeline(registers: [Int: RegisterKind], vibratoRanges: [ClosedRange<Int>]) -> [PitchPoint] {
        guard !samples.isEmpty else { return [] }
        let maxPoints = 2400
        let stride = max(1, samples.count / maxPoints)
        var vibratoIndex = Set<Int>()
        for range in vibratoRanges { for i in range { vibratoIndex.insert(i) } }
        var points: [PitchPoint] = []
        points.reserveCapacity(samples.count / stride + 1)
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + stride)
            let bucket = (i..<end).filter { samples[$0].f0 > 0 }
            let pick = bucket.isEmpty ? i : bucket[bucket.count / 2]
            let s = samples[pick]
            points.append(PitchPoint(time: s.time, f0: Float(s.f0), confidence: Float(s.confidence), level: s.level, register: registers[pick], vibrato: vibratoIndex.contains(pick)))
            i = end
        }
        return points
    }
}

struct HarmonicMeasures {
    var richnessDB: Double
    var decay: Double
    var oddEvenDB: Double?
    var density: Int

    init(levelsDB: [Double]) {
        let powers = levelsDB.map { pow(10, $0 / 10) }
        let upper = powers.dropFirst().reduce(0, +)
        richnessDB = 10 * log10(max(upper, 1e-9))
        let n = Double(levelsDB.count)
        let xs = (1...levelsDB.count).map(Double.init)
        let mx = xs.reduce(0, +) / n
        let my = levelsDB.reduce(0, +) / n
        var num = 0.0
        var den = 0.0
        for (x, y) in zip(xs, levelsDB) {
            num += (x - mx) * (y - my)
            den += (x - mx) * (x - mx)
        }
        decay = den > 0 ? num / den : 0
        var odd = 0.0
        var even = 0.0
        for (i, p) in powers.enumerated() where i >= 1 {
            if (i + 1) % 2 == 0 { even += p } else { odd += p }
        }
        oddEvenDB = odd > 0 && even > 0 ? 10 * log10(odd / even) : nil
        let strongest = levelsDB.max() ?? 0
        density = levelsDB.filter { $0 >= strongest - 20 }.count
    }
}
