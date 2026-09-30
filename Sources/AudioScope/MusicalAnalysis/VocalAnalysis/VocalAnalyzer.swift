// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

struct VocalSummary {
    var pitch: PitchStats?
    var pitchAssessment: Assessment
    var currentF0: Double?
    var currentConfidence: Double?
    var relative: RelativePitch?
    var profile: ProfileEstimate?
    var vibrato: [MusicalMetric]
    var agility: [MusicalMetric]
    var performance: [MusicalMetric]
    var style: [MusicalMetric]
    var signature: [MusicalMetric]
    var registers: [RegisterShare]
    var harmonics: HarmonicProfile?
    var formants: FormantEstimate?
    var events: [VocalEvent]
    var timeline: [PitchPoint]
    var recentContour: [PitchPoint] = []
}

final class VocalAnalyzer {
    let source: StemKind
    let fps: Double
    var sourceFactor: Double
    var spectralCentroid: Double?

    private(set) var samples: [PitchSample] = []
    private var harmonicSums = [Double](repeating: 0, count: 8)
    private var harmonicFrames = 0
    private var formantTracks: [[Double]] = [[], [], []]
    private var formantAttempts = 0
    private var events: [VocalEvent] = []
    private var processedTime = 0.0
    private var lastEventTime: [VocalEventKind: Double] = [:]

    init(source: StemKind, fps: Double, sourceFactor: Double) {
        self.source = source
        self.fps = fps
        self.sourceFactor = sourceFactor
    }

    func reset() {
        samples.removeAll()
        harmonicSums = [Double](repeating: 0, count: 8)
        harmonicFrames = 0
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
        if let harmonics, frame.voiced {
            for (i, ratio) in harmonics.ratios.enumerated() where i < harmonicSums.count {
                harmonicSums[i] += ratio
            }
            harmonicFrames += 1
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

    var harmonicProfile: HarmonicProfile? {
        harmonicFrames > 0 ? HarmonicProfile(ratios: harmonicSums.map { $0 / Double(harmonicFrames) }, frames: harmonicFrames) : nil
    }

    var voicedSeconds: Double {
        Double(samples.lazy.filter { $0.f0 > 0 }.count) / fps
    }

    func summarize() -> VocalSummary {
        let voiced = samples.filter { $0.f0 > 0 }
        let midiValues = voiced.map { MusicMath.midi($0.f0) }
        let sortedMidi = midiValues.sorted()
        let voicedSeconds = Double(voiced.count) / fps
        let meanConfidence = MusicMath.mean(voiced.map(\.confidence))
        let coverage = min(1, voicedSeconds / 30)
        let reliability = coverage * (0.5 + 0.5 * meanConfidence) * sourceFactor

        var summary = VocalSummary(
            pitch: nil,
            pitchAssessment: .unknown("No voiced frames with YIN confidence ≥ 0.8 yet"),
            currentF0: nil,
            currentConfidence: nil,
            relative: nil,
            profile: nil,
            vibrato: [],
            agility: [],
            performance: [],
            style: [],
            signature: [],
            registers: [],
            harmonics: nil,
            formants: nil,
            events: events,
            timeline: []
        )

        if let lastTime = samples.last?.time {
            summary.recentContour = samples.suffix(Int(4 * fps)).filter { $0.time >= lastTime - 4 }.map {
                PitchPoint(time: $0.time, f0: Float($0.f0), confidence: Float($0.confidence), level: $0.level, register: nil, vibrato: false)
            }
        }
        if let last = samples.last {
            summary.currentConfidence = last.confidence
            if last.f0 > 0 { summary.currentF0 = last.f0 }
        }

        guard voiced.count >= Int(fps) else {
            summary.timeline = timeline(noteIndex: [:], registers: [:])
            return summary
        }

        let hzSorted = voiced.map(\.f0).sorted()
        let stats = PitchStats(
            voicedFrames: voiced.count,
            voicedSeconds: voicedSeconds,
            minHz: MusicMath.percentile(hzSorted, 0.005),
            maxHz: MusicMath.percentile(hzSorted, 0.995),
            medianHz: MusicMath.percentile(hzSorted, 0.5),
            meanHz: MusicMath.mean(hzSorted),
            p10Hz: MusicMath.percentile(hzSorted, 0.1),
            p90Hz: MusicMath.percentile(hzSorted, 0.9),
            stdSemitones: MusicMath.standardDeviation(midiValues),
            spanSemitones: MusicMath.midi(MusicMath.percentile(hzSorted, 0.995)) - MusicMath.midi(MusicMath.percentile(hzSorted, 0.005)),
            meanConfidence: meanConfidence
        )
        summary.pitch = stats
        summary.pitchAssessment = .derived(
            reliability,
            String(format: "YIN F0 on %@: %d voiced frames (%.0f s) with confidence ≥ 0.8, mean confidence %.2f. Extremes use the 0.5th and 99.5th percentiles so isolated octave errors do not set the range. Source factor %.2f reflects how the audio was isolated.", source.name.lowercased(), voiced.count, voicedSeconds, meanConfidence, sourceFactor)
        )

        if let current = summary.currentF0 {
            let m = MusicMath.midi(current)
            let median = MusicMath.midi(stats.medianHz)
            let meanMidi = MusicMath.mean(midiValues)
            let z = stats.stdSemitones > 0 ? (m - meanMidi) / stats.stdSemitones : 0
            let rank = MusicMath.percentileRank(sortedMidi, m)
            let label: String
            if (rank >= 0.99 || rank <= 0.01) && abs(z) >= 2.33 {
                label = rank >= 0.5 ? "EXTREME RELATIVE PITCH (HIGH)" : "EXTREME RELATIVE PITCH (LOW)"
            } else if rank >= 0.9 {
                label = "High relative to this recording"
            } else if rank <= 0.1 {
                label = "Low relative to this recording"
            } else {
                label = "Within this recording's typical range"
            }
            summary.relative = RelativePitch(
                currentHz: current,
                semitonesFromMedian: m - median,
                zScore: z,
                percentile: rank,
                classification: label,
                assessment: .derived(reliability * (summary.currentConfidence ?? 0), "Compared with the F0 distribution of this recording so far (\(voiced.count) voiced frames), not with any population norm.")
            )
        }

        summary.profile = PitchProfileClassifier.classify(stats: stats, reliability: reliability)

        let segmented = NoteSegmenter.segment(samples, fps: fps)
        let notes = segmented.notes
        let transitions = segmented.transitions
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
        let registerScore = min(0.55, 0.15 + sourceFactor * 0.5) * coverage
        summary.registers = RegisterKind.allCases.map { kind in
            RegisterShare(
                kind: kind,
                share: Double(registerCounts[kind] ?? 0) / Double(max(voiced.count, 1)),
                assessment: .inferred(registerScore, "Acoustic indicator, not a physiological measurement. Rule: \(RegisterIndicators.rules[kind] ?? ""). Harmonic amplitudes are taken from the \(source.name.lowercased()) signal, which separation and room acoustics distort.")
            )
        }

        let sustained = notes.filter { $0.duration >= 0.3 }
        let vibratoNotes = notes.compactMap { note -> (SegmentedNote, VibratoMeasurement)? in
            guard let v = note.vibrato, v.detected else { return nil }
            return (note, v)
        }
        if vibratoNotes.isEmpty {
            let measured = notes.filter { $0.vibrato != nil }.count
            summary.vibrato = [MusicalMetric("Vibrato", measured > 0 ? "not detected" : "no notes ≥ 0.5 s yet", .derived(nil, "\(measured) notes of at least 0.5 s examined; vibrato requires autocorrelation regularity ≥ \(VibratoAnalyzer.regularityThreshold) and depth ≥ \(Int(VibratoAnalyzer.depthThreshold)) cents at 3–9 Hz."))]
        } else {
            let rates = vibratoNotes.map(\.1.rate).sorted()
            let depths = vibratoNotes.map(\.1.depthCents).sorted()
            let regularity = MusicMath.mean(vibratoNotes.map(\.1.regularity))
            let duration = vibratoNotes.reduce(0) { $0 + $1.1.duration }
            let onset = MusicMath.median(vibratoNotes.map(\.1.onset))
            let longest = vibratoNotes.map(\.1.duration).max() ?? 0
            let score = regularity * min(1, duration / 3) * (0.6 + 0.4 * sourceFactor)
            let basis = "Detrended F0 contour (170 ms moving average removed) autocorrelated at 3–9 Hz within \(vibratoNotes.count) of \(notes.filter { $0.vibrato != nil }.count) notes ≥ 0.5 s. Depth = √2 × RMS deviation."
            let a = Assessment.derived(score, basis)
            summary.vibrato = [
                MusicalMetric("Rate", String(format: "%.1f Hz", MusicMath.percentile(rates, 0.5)), a),
                MusicalMetric("Depth", String(format: "±%.0f cents", MusicMath.percentile(depths, 0.5)), a),
                MusicalMetric("Regularity", String(format: "%.2f", regularity), a),
                MusicalMetric("Onset (median)", String(format: "%.2f s after note start", onset), a),
                MusicalMetric("Longest vibrato", String(format: "%.1f s", longest), a),
                MusicalMetric("Total duration", String(format: "%.1f s", duration), a),
                MusicalMetric("Notes with vibrato", "\(vibratoNotes.count)", a)
            ]
        }

        let movingMidi = NoteSegmenter.smooth(midiValues, window: max(3, Int(NoteSegmenter.smoothingSeconds * fps)))
        var travel = 0.0
        if movingMidi.count > 1 {
            for i in 1..<movingMidi.count where voiced[i].time - voiced[i - 1].time < 2.5 / fps {
                travel += abs(movingMidi[i] - movingMidi[i - 1])
            }
        }
        let durations = transitions.map { $0.duration * 1000 }.sorted()
        let largest = transitions.max { abs($0.interval) < abs($1.interval) }
        let agilityBasis = "Notes segmented from the smoothed F0 contour (stable within ±\(NoteSegmenter.tolerance) semitone for ≥ 120 ms); a transition is a note change with a gap ≤ 250 ms. Observed vocal agility in this recording, not a skill rating."
        let agilityScore = reliability * min(1, Double(transitions.count) / 40)
        summary.agility = [
            MusicalMetric("Transitions", String(format: "%.1f / s voiced", Double(transitions.count) / max(voicedSeconds, 1)), .derived(agilityScore, agilityBasis)),
            MusicalMetric("Median transition", durations.isEmpty ? nil : String(format: "%.0f ms", MusicMath.percentile(durations, 0.5)), .derived(agilityScore, agilityBasis)),
            MusicalMetric("Fastest transition", durations.first.map { String(format: "%.0f ms", $0) }, .derived(agilityScore, agilityBasis)),
            MusicalMetric("Largest interval", largest.map { String(format: "%+.0f semitones", $0.interval) }, .derived(agilityScore, agilityBasis)),
            MusicalMetric("Pitch movement", String(format: "%.1f semitones / s", travel / max(voicedSeconds, 1)), .derived(reliability, "Sum of absolute changes in the 170 ms smoothed contour over voiced time."))
        ]

        let levels = voiced.map { Double($0.level) }.sorted()
        let dynamicRange = levels.count > 10 ? MusicMath.percentile(levels, 0.95) - MusicMath.percentile(levels, 0.1) : 0
        let medianDrift = MusicMath.median(sustained.map(\.driftCents))
        let stability = sustained.isEmpty ? "—" : (medianDrift < 15 ? "HIGH" : medianDrift < 35 ? "MODERATE" : "LOW")
        let controlled = sustained.isEmpty ? 0 : Double(sustained.filter { $0.driftCents < 20 }.count) / Double(sustained.count)
        var registerChanges = 0
        var previousRegister: RegisterKind?
        for note in notes {
            var counts: [RegisterKind: Int] = [:]
            for i in note.start...note.end { if let r = registerOf[i] { counts[r, default: 0] += 1 } }
            if let dominant = counts.max(by: { $0.value < $1.value })?.key, [.chest, .head, .falsetto, .mixed].contains(dominant) {
                if let previousRegister, previousRegister != dominant { registerChanges += 1 }
                previousRegister = dominant
            }
        }
        let minutes = max(voicedSeconds / 60, 1.0 / 6)
        let shortNotes = notes.filter { $0.duration < 0.15 }.count
        let ornamentRate = Double(shortNotes) / minutes
        let portamento = transitions.filter { abs($0.interval) >= 2 && $0.duration >= 0.08 }.count
        let sustainedShare = notes.filter { $0.duration >= 1 }.reduce(0) { $0 + $1.duration } / max(voicedSeconds, 1)
        let vibratoStability = vibratoNotes.isEmpty ? nil : MusicMath.standardDeviation(vibratoNotes.map(\.1.rate))
        summary.performance = [
            MusicalMetric("Pitch agility", MusicMath.level(travel / max(voicedSeconds, 1), low: 4, high: 9), .derived(reliability, "Smoothed pitch movement: LOW < 4, MODERATE 4–9, HIGH ≥ 9 semitones per voiced second.")),
            MusicalMetric("Observed range", String(format: "%.0f semitones", stats.spanSemitones), summary.pitchAssessment),
            MusicalMetric("Pitch stability", stability, .derived(reliability, String(format: "Median within-note drift %.0f cents across %d sustained notes: HIGH < 15, MODERATE < 35.", medianDrift, sustained.count))),
            MusicalMetric("Vibrato stability", vibratoStability.map { $0 < 0.5 ? "HIGH" : $0 < 1.2 ? "MODERATE" : "LOW" }, .derived(reliability, "Standard deviation of vibrato rate across notes: HIGH < 0.5 Hz, MODERATE < 1.2 Hz.")),
            MusicalMetric("Dynamic variation", MusicMath.level(dynamicRange, low: 8, high: 15), .derived(reliability, String(format: "Level P10–P95 over voiced frames %.1f dB: MODERATE ≥ 8, HIGH ≥ 15.", dynamicRange))),
            MusicalMetric("Sustained-note control", sustained.isEmpty ? nil : MusicMath.level(controlled, low: 0.4, high: 0.7), .derived(reliability, String(format: "%.0f%% of sustained notes drift < 20 cents: MODERATE ≥ 40%%, HIGH ≥ 70%%.", controlled * 100))),
            MusicalMetric("Register transitions", registerChanges == 0 ? "NONE" : (Double(registerChanges) / minutes >= 6 ? "FREQUENT" : "OCCASIONAL"), .inferred(registerScore, "Changes of dominant register indicator between consecutive notes (\(registerChanges) total); FREQUENT ≥ 6 per voiced minute.")),
            MusicalMetric("Ornamentation", MusicMath.level(ornamentRate, low: 10, high: 30), .derived(reliability, String(format: "%.0f notes shorter than 150 ms per voiced minute: MODERATE ≥ 10, HIGH ≥ 30.", ornamentRate)))
        ]

        let density = harmonicFrames > 0 ? harmonicSums.filter { $0 / Double(harmonicFrames) >= 0.1 }.count : 0
        summary.style = [
            MusicalMetric("Sustained phrases", MusicMath.level(sustainedShare, low: 0.25, high: 0.5), .derived(reliability, String(format: "%.0f%% of voiced time in notes ≥ 1 s.", sustainedShare * 100))),
            MusicalMetric("Vibrato", vibratoNotes.isEmpty ? "NOT DETECTED" : "DETECTED", .derived(reliability, "\(vibratoNotes.count) notes with regular 3–9 Hz modulation.")),
            MusicalMetric("Pitch stability", stability, .derived(reliability, "See Vocal Performance.")),
            MusicalMetric("Dynamic contrast", MusicMath.level(dynamicRange, low: 8, high: 15), .derived(reliability, String(format: "%.1f dB P10–P95.", dynamicRange))),
            MusicalMetric("Portamento", Double(portamento) / minutes >= 3 ? "DETECTED" : "NOT DETECTED", .derived(reliability, "\(portamento) glides of ≥ 2 semitones lasting ≥ 80 ms; DETECTED at ≥ 3 per voiced minute.")),
            MusicalMetric("Ornamentation", MusicMath.level(ornamentRate, low: 10, high: 30), .derived(reliability, "Short-note rate, see Vocal Performance.")),
            MusicalMetric("Harmonic density", harmonicFrames > 0 ? MusicMath.level(Double(density), low: 3, high: 6) : nil, .derived(reliability * 0.8, "\(density) of the first 8 harmonics average ≥ 10% of the fundamental amplitude."))
        ]

        if harmonicFrames > 0 {
            summary.harmonics = HarmonicProfile(ratios: harmonicSums.map { $0 / Double(harmonicFrames) }, frames: harmonicFrames)
        }

        let formantMinimum = 30
        if stats.medianHz > 350 {
            summary.formants = FormantEstimate(f1: nil, f2: nil, f3: nil, assessment: .unknown("Median F0 above 350 Hz: harmonics are too sparse for reliable LPC formant estimates."))
        } else if formantTracks[1].count >= formantMinimum {
            let medians = formantTracks.map { $0.isEmpty ? nil : MusicMath.median($0) }
            let spreads = formantTracks.map { track -> Double in
                guard track.count >= formantMinimum else { return 1 }
                let s = track.sorted()
                let m = MusicMath.percentile(s, 0.5)
                return (MusicMath.percentile(s, 0.75) - MusicMath.percentile(s, 0.25)) / max(m, 1)
            }
            let consistency = max(0, 1 - MusicMath.mean(Array(spreads.prefix(2))))
            let yield = Double(formantTracks[1].count) / Double(max(formantAttempts, 1))
            let score = min(0.7, consistency * yield * (0.5 + 0.5 * sourceFactor))
            summary.formants = FormantEstimate(
                f1: medians[0],
                f2: medians[1],
                f3: medians[2],
                assessment: .inferred(score, String(format: "Median of LPC envelope peaks (order 2 + fs/1 kHz) over %d voiced frames with F0 below 350 Hz; interquartile spread %.0f%% / %.0f%% for F1 / F2. Formants of the recorded signal, not physiological measurements.", formantTracks[1].count, spreads[0] * 100, spreads[1] * 100))
            )
        } else {
            summary.formants = FormantEstimate(f1: nil, f2: nil, f3: nil, assessment: .unknown("Too few voiced frames below 350 Hz F0 for formant estimates (\(formantTracks[1].count) of \(formantMinimum))."))
        }

        summary.signature = [
            MusicalMetric("Median F0", MusicMath.describe(stats.medianHz), summary.pitchAssessment),
            MusicalMetric("F0 variation", MusicMath.level(stats.stdSemitones, low: 2.5, high: 5), .derived(reliability, String(format: "Standard deviation %.1f semitones: MODERATE ≥ 2.5, HIGH ≥ 5.", stats.stdSemitones))),
            MusicalMetric("Vibrato", vibratoNotes.isEmpty ? "not detected" : String(format: "%.1f Hz", MusicMath.median(vibratoNotes.map(\.1.rate))), summary.vibrato.first?.assessment ?? .unknown("")),
            MusicalMetric("Dynamic range", String(format: "%.1f dB", dynamicRange), .derived(reliability, "Level P10–P95 over voiced frames.")),
            MusicalMetric("Harmonic richness", harmonicFrames > 0 ? MusicMath.level(Double(density), low: 3, high: 6) : nil, .derived(reliability * 0.8, "Harmonics ≥ 10% of the fundamental.")),
            MusicalMetric("Spectral centroid", spectralCentroid.map { Fmt.frequency($0) ?? "" }, .derived(reliability, "Power-weighted mean frequency of the \(source.name.lowercased()) spectrum while voiced.")),
            MusicalMetric("Breathiness", MusicMath.level(summary.registers.first { $0.kind == .breathy }?.share ?? 0, low: 0.15, high: 0.35), .inferred(registerScore, "Share of voiced frames with HNR < 8 dB: MODERATE ≥ 15%, HIGH ≥ 35%."))
        ]

        detectEvents(notes: notes, transitions: transitions, sortedMidi: sortedMidi, stats: stats, voicedSeconds: voicedSeconds, registerOf: registerOf)
        summary.events = events
        summary.timeline = timeline(noteIndex: noteIndex, registers: registerOf, vibratoNotes: Set(vibratoNotes.map { $0.0.start }), notes: notes)
        return summary
    }

    private func emit(_ kind: VocalEventKind, at time: Double, _ detail: String, _ assessment: Assessment, spacing: Double = 2) {
        if let last = lastEventTime[kind], time - last < spacing { return }
        lastEventTime[kind] = time
        events.append(VocalEvent(time: time, kind: kind, detail: detail, assessment: assessment))
    }

    private func detectEvents(notes: [SegmentedNote], transitions: [PitchTransition], sortedMidi: [Double], stats: PitchStats, voicedSeconds: Double, registerOf: [Int: RegisterKind]) {
        guard voicedSeconds >= 10, let lastTime = samples.last?.time else { return }
        let horizon = lastTime - 1.5
        let medianMidi = MusicMath.midi(stats.medianHz)
        let std = max(stats.stdSemitones, 0.1)
        let meanMidi = MusicMath.percentile(sortedMidi, 0.5)
        func describe(_ midi: Double) -> String {
            let hz = MusicMath.hz(midi: midi)
            return "\(MusicMath.noteName(hz)) · \(Int(hz.rounded())) Hz"
        }
        let fresh = notes.filter { $0.endTime > processedTime && $0.endTime <= horizon }
        for note in fresh {
            let rank = MusicMath.percentileRank(sortedMidi, note.medianMidi)
            let z = (note.medianMidi - meanMidi) / std
            let score = note.meanConfidence * sourceFactor * min(1, voicedSeconds / 30)
            let relative = String(format: "%+.1f semitones from median · P%.1f · z %.1f", note.medianMidi - medianMidi, rank * 100, z)
            if rank >= 0.99 && z >= 2.33 {
                emit(.extremeHigh, at: note.startTime, "\(describe(note.medianMidi)) · \(relative)", .derived(score, "Note median at or above the recording's 99th percentile and ≥ 2.33 SD above the mean."))
            } else if rank <= 0.01 && z <= -2.33 {
                emit(.extremeLow, at: note.startTime, "\(describe(note.medianMidi)) · \(relative)", .derived(score, "Note median at or below the recording's 1st percentile and ≥ 2.33 SD below the mean."))
            }
            if rank >= 0.9 && note.duration >= 1 {
                emit(.sustainedHigh, at: note.startTime, String(format: "%@ held %.1f s", describe(note.medianMidi), note.duration), .derived(score, "Note ≥ 1 s at or above the recording's 90th percentile."))
            } else if rank <= 0.1 && note.duration >= 1 {
                emit(.sustainedLow, at: note.startTime, String(format: "%@ held %.1f s", describe(note.medianMidi), note.duration), .derived(score, "Note ≥ 1 s at or below the recording's 10th percentile."))
            }
            if note.duration >= 2.5 {
                emit(.longNote, at: note.startTime, String(format: "%@ held %.1f s", describe(note.medianMidi), note.duration), .derived(score, "Stable note (±\(NoteSegmenter.tolerance) semitone) lasting ≥ 2.5 s."), spacing: 0.5)
            }
            if let v = note.vibrato, v.detected {
                if v.rate > 7.5 {
                    emit(.fastVibrato, at: note.startTime, String(format: "%.1f Hz · ±%.0f cents", v.rate, v.depthCents), .derived(score * v.regularity, "Vibrato rate above 7.5 Hz."))
                }
                if v.depthCents > 80 {
                    emit(.deepVibrato, at: note.startTime, String(format: "±%.0f cents at %.1f Hz", v.depthCents, v.rate), .derived(score * v.regularity, "Vibrato depth above ±80 cents."))
                }
            }
            let window = notes.filter { $0.endTime <= note.endTime && $0.startTime >= note.endTime - 1 }
            if let low = window.min(by: { $0.medianMidi < $1.medianMidi }), let high = window.max(by: { $0.medianMidi < $1.medianMidi }), high.medianMidi - low.medianMidi >= 12 {
                let first = low.startTime < high.startTime ? low : high
                let second = low.startTime < high.startTime ? high : low
                emit(.excursion, at: first.startTime, String(format: "%@ → %@ · %+.0f semitones in %.2f s", MusicMath.noteName(MusicMath.hz(midi: first.medianMidi)), MusicMath.noteName(MusicMath.hz(midi: second.medianMidi)), second.medianMidi - first.medianMidi, second.endTime - first.startTime), .derived(score, "Pitch span of ≥ 12 semitones between notes within 1 s."), spacing: 3)
            }
            let shorts = notes.filter { $0.duration < 0.15 && $0.startTime >= note.endTime - 1 && $0.endTime <= note.endTime }
            if shorts.count >= 5 {
                emit(.ornamentation, at: shorts[0].startTime, "\(shorts.count) notes shorter than 150 ms within 1 s", .derived(score, "At least five short notes inside one second."), spacing: 3)
            }
        }
        for t in transitions where t.time > processedTime && t.time <= horizon {
            let score = sourceFactor * min(1, voicedSeconds / 30)
            if abs(t.interval) >= 7 && t.duration <= 0.2 {
                emit(.leap, at: t.time, String(format: "%@ → %@ · %+.0f semitones in %.0f ms", MusicMath.noteName(MusicMath.hz(midi: t.from)), MusicMath.noteName(MusicMath.hz(midi: t.to)), t.interval, t.duration * 1000), .derived(score, "Interval of ≥ 7 semitones between consecutive notes within 200 ms."), spacing: 1)
            } else if abs(t.interval) >= 3 && t.duration <= 0.06 {
                emit(.rapidTransition, at: t.time, String(format: "%+.0f semitones in %.0f ms", t.interval, t.duration * 1000), .derived(score, "Interval of ≥ 3 semitones within 60 ms."), spacing: 1)
            }
        }
        var previousDominant: RegisterKind?
        for note in fresh {
            var counts: [RegisterKind: Int] = [:]
            for i in note.start...note.end { if let r = registerOf[i] { counts[r, default: 0] += 1 } }
            guard let dominant = counts.max(by: { $0.value < $1.value })?.key else { continue }
            if let previousDominant, previousDominant != dominant,
               Set([previousDominant, dominant]).isSubset(of: [.chest, .head, .falsetto]) {
                emit(.registerTransition, at: note.startTime, "\(previousDominant.rawValue) → \(dominant.rawValue)", .inferred(min(0.5, sourceFactor * 0.6), "Dominant register indicator changes between consecutive notes. Acoustic indicator only."), spacing: 2)
            }
            previousDominant = dominant
        }
        let startIndex = samples.firstIndex { $0.time > processedTime - 0.5 } ?? 0
        let window = max(3, Int(0.3 * fps))
        let lag = max(1, Int(0.5 * fps))
        if samples.count > startIndex + lag + window {
            var smoothedLevels: [Double] = []
            var sum = 0.0
            var voicedRun: [Bool] = []
            for i in startIndex..<samples.count {
                sum += Double(samples[i].level)
                if i - startIndex >= window { sum -= Double(samples[i - window].level) }
                smoothedLevels.append(sum / Double(min(i - startIndex + 1, window)))
                voicedRun.append(samples[i].f0 > 0)
            }
            for j in lag..<smoothedLevels.count where samples[startIndex + j].time <= horizon && voicedRun[j] {
                let change = smoothedLevels[j] - smoothedLevels[j - lag]
                if change >= 12 {
                    emit(.dynamicRise, at: samples[startIndex + j].time, String(format: "+%.0f dB in 0.5 s", change), .derived(sourceFactor, "Smoothed level (300 ms) rises by ≥ 12 dB within 500 ms while voiced."))
                } else if change <= -12 {
                    emit(.dynamicFall, at: samples[startIndex + j].time, String(format: "%.0f dB in 0.5 s", change), .derived(sourceFactor, "Smoothed level (300 ms) falls by ≥ 12 dB within 500 ms while voiced."))
                }
            }
        }
        processedTime = max(processedTime, horizon)
        events.sort { $0.time < $1.time }
        if events.count > 400 { events.removeFirst(events.count - 400) }
    }

    private func timeline(noteIndex: [Int: Int], registers: [Int: RegisterKind], vibratoNotes: Set<Int> = [], notes: [SegmentedNote] = []) -> [PitchPoint] {
        guard !samples.isEmpty else { return [] }
        let maxPoints = 1800
        let stride = max(1, samples.count / maxPoints)
        var vibratoIndex = Set<Int>()
        for note in notes where vibratoNotes.contains(note.start) {
            for i in note.start...note.end { vibratoIndex.insert(i) }
        }
        var points: [PitchPoint] = []
        points.reserveCapacity(samples.count / stride + 1)
        var i = 0
        while i < samples.count {
            let end = min(samples.count, i + stride)
            let bucket = (i..<end).filter { samples[$0].f0 > 0 }
            let pick = bucket.isEmpty ? i : bucket[bucket.count / 2]
            let s = samples[pick]
            points.append(PitchPoint(
                time: s.time,
                f0: Float(s.f0),
                confidence: Float(s.confidence),
                level: s.level,
                register: registers[pick],
                vibrato: vibratoIndex.contains(pick)
            ))
            i = end
        }
        return points
    }
}
