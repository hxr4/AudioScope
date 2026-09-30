// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import ASRing
import CoreGraphics
import Foundation

final class MusicalAnalysisEngine {
    var onSnapshot: ((MusicalSnapshot) -> Void)?
    var onArchive: ((TrackAnalysisSummary, MusicalSnapshot) -> Void)?

    let inputRing: OpaquePointer
    private let queue = DispatchQueue(label: "in.hariforreal.audioscope.musical", qos: .utility)
    private var timer: DispatchSourceTimer?

    private var configured = false
    private var captureRate = 0.0
    private var analysisRate = 0.0
    private var pitchRate = 0.0
    private var inputDecimatorL = StreamingDecimator(factor: 1)
    private var inputDecimatorR = StreamingDecimator(factor: 1)
    private var separator: StemSeparator = DSPStemSeparator(sampleRate: 48_000)
    private var pitchDecimators: [StemKind: StreamingDecimator] = [:]
    private var trackers: [StemKind: YINPitchTracker] = [:]
    private var harmonicAnalyzer: HarmonicAnalyzer?
    private var analyzers: [StemKind: VocalAnalyzer] = [:]
    private var meters: [StemKind: StemMeter] = [:]
    private var character: [StemKind: StemCharacterAccumulator] = [:]
    private var occupancy: FrequencyOccupancy?
    private let dna = SongDNA()
    private var spectrogram: SpectrogramRenderer?
    private var spectrogramPeak: Float = 1e-12
    private var selected: StemKind = .vocals
    private var analysedFrames = 0
    private var hopSeconds = 0.0
    private var trackTitle: String?
    private var trackArtist: String?
    private var recent: [TrackAnalysisSummary] = []
    private var lastPublish = 0.0
    private var scratch: [Float]
    private var left: [Float]
    private var right: [Float]
    private var decimatedL: [Float] = []
    private var decimatedR: [Float] = []

    static let pitchedSources: [StemKind] = [.fullMix, .vocals, .bass, .other]
    private let maxRead = 1 << 15

    init() {
        guard let ring = as_ring_create(1 << 21) else { fatalError("Unable to allocate musical analysis ring") }
        inputRing = ring
        scratch = [Float](repeating: 0, count: maxRead)
        left = [Float](repeating: 0, count: maxRead / 2)
        right = [Float](repeating: 0, count: maxRead / 2)
    }

    deinit {
        timer?.cancel()
        as_ring_destroy(inputRing)
    }

    static func analysisFactor(for rate: Double) -> Int {
        if rate >= 170_000 { return 4 }
        if rate >= 80_000 { return 2 }
        return 1
    }

    func configure(captureRate rate: Double, title: String?, artist: String?) {
        queue.async {
            self.captureRate = rate
            let factor = MusicalAnalysisEngine.analysisFactor(for: rate)
            self.analysisRate = rate / Double(factor)
            self.inputDecimatorL = StreamingDecimator(factor: factor)
            self.inputDecimatorR = StreamingDecimator(factor: factor)
            self.separator = StemSeparatorRegistry.makeDefault(sampleRate: self.analysisRate)
            let pitchFactor = max(1, Int((self.analysisRate / 12_000).rounded()))
            self.pitchRate = self.analysisRate / Double(pitchFactor)
            self.harmonicAnalyzer = HarmonicAnalyzer(sampleRate: self.pitchRate)
            self.pitchDecimators = [:]
            self.trackers = [:]
            for source in MusicalAnalysisEngine.pitchedSources {
                self.pitchDecimators[source] = StreamingDecimator(factor: pitchFactor)
                self.trackers[source] = YINPitchTracker(sampleRate: self.pitchRate, range: source.pitchRange)
            }
            self.configured = true
            self.resetAnalysis(title: title, artist: artist, archive: false)
            as_ring_reset(self.inputRing)
            self.startTimerIfNeeded()
        }
    }

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100), leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        queue.async {
            self.configured = false
            var snapshot = MusicalSnapshot.empty
            snapshot.recent = self.recent
            self.onSnapshot?(snapshot)
        }
    }

    func select(_ stem: StemKind) {
        queue.async {
            self.selected = stem
            self.makeSpectrogram()
            self.publish(force: true)
        }
    }

    func newTrack(title: String?, artist: String?) {
        queue.async {
            guard self.configured else {
                self.trackTitle = title
                self.trackArtist = artist
                return
            }
            self.resetAnalysis(title: title, artist: artist, archive: true)
        }
    }

    private func makeSpectrogram() {
        let size = analysisRate > 30_000 ? 4096 : 2048
        let rate = analysisRate > 0 ? analysisRate : 48_000
        spectrogram = SpectrogramRenderer(width: 360, height: 160, binWidth: rate / Double(size), bins: size / 2, sampleRate: rate)
        spectrogramPeak = 1e-12
    }

    private func resetAnalysis(title: String?, artist: String?, archive: Bool) {
        if archive, analysedFrames > 0 {
            let snapshot = snapshot(for: .vocals, archived: true)
            if let summary = trackSummary(snapshot) {
                recent.insert(summary, at: 0)
                if recent.count > 12 { recent.removeLast(recent.count - 12) }
                onArchive?(summary, snapshot)
            }
        }
        trackTitle = title
        trackArtist = artist
        separator.reset()
        inputDecimatorL.reset()
        inputDecimatorR.reset()
        for decimator in pitchDecimators.values { decimator.reset() }
        for tracker in trackers.values { tracker.reset() }
        let fps = trackers[.vocals]?.framesPerSecond ?? 94
        analyzers = [:]
        for source in MusicalAnalysisEngine.pitchedSources {
            analyzers[source] = VocalAnalyzer(source: source, fps: fps)
        }
        meters = [:]
        character = [:]
        for stem in [StemKind.fullMix] + separator.stems {
            meters[stem] = StemMeter(stem: stem, sampleRate: analysisRate > 0 ? analysisRate : 48_000)
            character[stem] = StemCharacterAccumulator()
        }
        let size = analysisRate > 30_000 ? 4096 : 2048
        occupancy = FrequencyOccupancy(binWidth: analysisRate / Double(size), bins: size / 2, nyquist: analysisRate / 2)
        dna.reset()
        makeSpectrogram()
        analysedFrames = 0
        publish(force: true)
    }

    private func trackSummary(_ s: MusicalSnapshot) -> TrackAnalysisSummary? {
        guard s.analysedSeconds >= 5 else { return nil }
        var range: String?
        if let bound = s.pitch?.bestRange, let low = bound.low, let high = bound.high, let span = bound.spanSemitones {
            range = String(format: "%@–%@ · %.0f st %@", MusicMath.noteName(low.hz), MusicMath.noteName(high.hz), span, bound.state.rawValue.lowercased())
        }
        return TrackAnalysisSummary(
            title: s.trackTitle ?? "Untitled capture",
            artist: s.trackArtist,
            analysedSeconds: s.analysedSeconds,
            observedRange: range,
            medianF0: s.pitch?.medianHz,
            vocalCoverage: s.pitch?.voicedCoverage,
            events: s.events.count,
            finishedAt: Date()
        )
    }

    private func tick() {
        guard configured else { return }
        var reads = 0
        while reads < 8 {
            let available = as_ring_available(inputRing)
            guard available >= 2 else { break }
            let want = min(available, maxRead) & ~1
            let got = scratch.withUnsafeMutableBufferPointer { as_ring_read(inputRing, $0.baseAddress!, want) }
            let frames = got / 2
            guard frames > 0 else { break }
            scratch.withUnsafeBufferPointer { source in
                source.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: frames) { complex in
                    left.withUnsafeMutableBufferPointer { lp in
                        right.withUnsafeMutableBufferPointer { rp in
                            var split = DSPSplitComplex(realp: lp.baseAddress!, imagp: rp.baseAddress!)
                            vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(frames))
                        }
                    }
                }
            }
            decimatedL.removeAll(keepingCapacity: true)
            decimatedR.removeAll(keepingCapacity: true)
            left.withUnsafeBufferPointer { inputDecimatorL.process($0.baseAddress!, frames, into: &decimatedL) }
            right.withUnsafeBufferPointer { inputDecimatorR.process($0.baseAddress!, frames, into: &decimatedR) }
            let n = min(decimatedL.count, decimatedR.count)
            if n > 0 {
                decimatedL.withUnsafeBufferPointer { l in
                    decimatedR.withUnsafeBufferPointer { r in
                        separator.process(left: l.baseAddress!, right: r.baseAddress!, count: n) { hop in
                            self.consume(hop)
                        }
                    }
                }
                analysedFrames += n
            }
            reads += 1
        }
        publish(force: false)
    }

    private func consume(_ hop: SeparationHop) {
        let mix = StereoBlock(left: hop.mixLeft, right: hop.mixRight)
        hopSeconds = Double(hop.mixLeft.count) / max(analysisRate, 1)
        meters[.fullMix]?.process(mix)
        for (stem, block) in hop.stems {
            meters[stem]?.process(block)
        }
        occupancy?.accumulate(stem: .fullMix, power: hop.mixMidPower)
        character[.fullMix]?.accumulate(power: hop.mixMidPower, maskWeight: nil, binWidth: hop.binWidth, hopSeconds: hopSeconds)
        for (stem, power) in hop.stemPower {
            occupancy?.accumulate(stem: stem, power: power)
            character[stem]?.accumulate(power: power, maskWeight: hop.stemMaskWeight[stem], binWidth: hop.binWidth, hopSeconds: hopSeconds)
        }
        dna.accumulate(hop, sampleRate: analysisRate)
        if let power = selected == .fullMix ? hop.mixMidPower : hop.stemPower[selected], let spectrogram {
            let peak = power.max() ?? 0
            spectrogramPeak = max(spectrogramPeak * 0.9995, peak)
            let scale = 1 / max(spectrogramPeak, 1e-20)
            spectrogram.push(power.map { $0 * scale }, floor: -80)
        }

        for source in MusicalAnalysisEngine.pitchedSources {
            let block: StereoBlock?
            if source == .fullMix { block = mix } else { block = hop.stems[source] }
            guard let block, let decimator = pitchDecimators[source], let tracker = trackers[source], let analyzer = analyzers[source] else { continue }
            let mid = block.mid
            var reduced: [Float] = []
            mid.withUnsafeBufferPointer { decimator.process($0.baseAddress!, mid.count, into: &reduced) }
            let wantsFormants = source == .vocals || source == .fullMix
            tracker.process(reduced) { frame, samples in
                var harmonics: HarmonicFrame?
                var formants: [Double]?
                if frame.voiced {
                    harmonics = harmonicAnalyzer?.analyze(samples, f0: frame.f0)
                    if wantsFormants && frame.f0 < 350 {
                        formants = FormantEstimator.estimate(Array(samples.suffix(tracker.window)), sampleRate: pitchRate)
                    }
                }
                analyzer.add(frame: frame, harmonics: harmonics, formants: formants)
            }
        }
    }

    private func publish(force: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        guard force || now - lastPublish >= 0.5 else { return }
        lastPublish = now
        onSnapshot?(snapshot(for: selected, archived: false))
    }

    private func clarityFactors() -> [StemKind: EvidenceFactor] {
        var factors: [StemKind: EvidenceFactor] = [:]
        for stem in separator.stems {
            if let factor = character[stem]?.quality.evidenceFactor { factors[stem] = factor }
        }
        return factors
    }

    private func snapshot(for stem: StemKind, archived: Bool) -> MusicalSnapshot {
        var s = MusicalSnapshot()
        s.active = configured
        s.archived = archived
        s.captureRate = captureRate
        s.analysisRate = analysisRate
        s.pitchRate = pitchRate
        s.separator = SeparatorInfo(kind: separator.kind, name: separator.name, method: separator.method, model: separator.model, modelVersion: separator.modelVersion, latencySeconds: separator.latencySeconds)
        s.availableStems = Set([StemKind.fullMix] + separator.stems)
        s.source = stem
        s.analysedSeconds = Double(analysedFrames) / max(analysisRate, 1)
        s.droppedSamples = as_ring_dropped(inputRing)
        s.trackTitle = trackTitle
        s.trackArtist = trackArtist
        s.recent = recent
        for (kind, accumulator) in character {
            s.stemQuality[kind] = accumulator.quality
        }
        let clarity = clarityFactors()
        for (source, analyzer) in analyzers {
            analyzer.separation = source == .fullMix ? nil : clarity[source]
        }

        let mixEnergy = meters[.fullMix]?.energy ?? 0
        s.stemDynamics = ([StemKind.fullMix] + separator.stems).compactMap { meters[$0]?.readout(mixEnergy: mixEnergy) }
        let dynamics = s.stemDynamics.first { $0.stem == stem }

        if stem.isPitched, let analyzer = analyzers[stem] {
            let v = analyzer.summarize()
            s.pitch = v.pitch
            s.pitchEvidence = v.pitchEvidence
            s.currentF0 = v.currentF0
            s.currentConfidence = v.currentConfidence
            s.relative = v.relative
            s.timeline = v.timeline
            s.recentContour = v.recentContour
            if stem.workspace == .vocal {
                s.profile = v.profile
                s.vibratoLive = v.vibratoLive
                s.vibrato = v.vibrato
                s.performance = v.performance
                s.registers = v.registers
                s.formants = v.formants
                s.events = v.events
            }
            s.harmonics = v.harmonics
        }

        if let accumulator = character[stem] {
            s.character = accumulator.character(
                stem: stem,
                dynamics: dynamics,
                pitch: s.pitch,
                notes: stem == .bass ? analyzers[.bass].map(bassNotes) : nil,
                clarity: clarity[stem],
                seconds: s.analysedSeconds
            )
        }
        if !archived { s.stemSpectrogram = spectrogram?.image() }

        if let occupancy {
            s.occupancyBands = occupancy.centers
            s.occupancy = occupancy.rows(order: [StemKind.fullMix] + separator.stems)
            s.masking = occupancy.masking(stems: separator.stems, clarity: clarity, seconds: s.analysedSeconds)
            s.character.spectrum = s.occupancy.first { $0.stem == stem }?.levels ?? []
        }
        s.dna = dna.entries(vocalClarity: clarity[.vocals])
        return s
    }

    private func bassNotes(_ analyzer: VocalAnalyzer) -> (histogram: [Double], notes: Int, voicedSeconds: Double) {
        let notes = NoteSegmenter.segment(analyzer.samples, fps: analyzer.fps).notes.filter { $0.meanConfidence >= VocalAnalyzer.validNoteConfidence }
        var histogram = [Double](repeating: 0, count: 12)
        for note in notes {
            let pc = ((Int(note.medianMidi.rounded()) % 12) + 12) % 12
            histogram[pc] += note.duration
        }
        let total = histogram.reduce(0, +)
        if total > 0 { histogram = histogram.map { $0 / total } }
        return (histogram, notes.count, analyzer.voicedSeconds)
    }
}
