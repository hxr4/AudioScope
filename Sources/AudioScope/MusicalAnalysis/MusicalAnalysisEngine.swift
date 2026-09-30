// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import ASRing
import Foundation

final class MusicalAnalysisEngine {
    var onSnapshot: ((MusicalSnapshot) -> Void)?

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
    private var occupancy: FrequencyOccupancy?
    private let dna = SongDNA()
    private var centroid: [StemKind: (weighted: Double, energy: Double, rolloff: Double, hops: Int)] = [:]
    private var selected: StemKind = .vocals
    private var analysedFrames = 0
    private var trackTitle: String?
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

    func configure(captureRate rate: Double, title: String?) {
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
            self.resetAnalysis(title: title, archive: false)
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
            self.publish(force: true)
        }
    }

    func newTrack(title: String?) {
        queue.async {
            guard self.configured else {
                self.trackTitle = title
                return
            }
            self.resetAnalysis(title: title, archive: true)
        }
    }

    private func resetAnalysis(title: String?, archive: Bool) {
        if archive, let summary = trackSummary() {
            recent.insert(summary, at: 0)
            if recent.count > 12 { recent.removeLast(recent.count - 12) }
        }
        trackTitle = title
        separator.reset()
        inputDecimatorL.reset()
        inputDecimatorR.reset()
        for decimator in pitchDecimators.values { decimator.reset() }
        for tracker in trackers.values { tracker.reset() }
        let fps = trackers[.vocals]?.framesPerSecond ?? 94
        analyzers = [:]
        for source in MusicalAnalysisEngine.pitchedSources {
            analyzers[source] = VocalAnalyzer(source: source, fps: fps, sourceFactor: sourceFactor(source))
        }
        meters = [:]
        for stem in [StemKind.fullMix] + separator.stems {
            meters[stem] = StemMeter(stem: stem, sampleRate: analysisRate > 0 ? analysisRate : 48_000)
        }
        let size = analysisRate > 30_000 ? 4096 : 2048
        occupancy = FrequencyOccupancy(binWidth: analysisRate / Double(size), bins: size / 2, nyquist: analysisRate / 2)
        dna.reset()
        centroid = [:]
        analysedFrames = 0
        publish(force: true)
    }

    private func trackSummary() -> TrackAnalysisSummary? {
        guard analysedFrames > 0, let analyzer = analyzers[.vocals] else { return nil }
        let summary = analyzer.summarize()
        guard let stats = summary.pitch else { return nil }
        return TrackAnalysisSummary(
            title: trackTitle ?? "Untitled capture",
            analysedSeconds: Double(analysedFrames) / max(analysisRate, 1),
            medianF0: stats.medianHz,
            spanSemitones: stats.spanSemitones,
            profile: summary.profile?.label,
            events: summary.events.count,
            finishedAt: Date()
        )
    }

    private func sourceFactor(_ source: StemKind) -> Double {
        switch source {
        case .fullMix: return 0.5
        case .vocals: return 0.4 + 0.6 * separator.quality
        case .bass: return 0.3 + 0.6 * separator.quality
        default: return 0.25 + 0.5 * separator.quality
        }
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
        meters[.fullMix]?.process(mix)
        for (stem, block) in hop.stems {
            meters[stem]?.process(block)
        }
        occupancy?.accumulate(stem: .fullMix, power: hop.mixMidPower)
        for (stem, power) in hop.stemPower {
            occupancy?.accumulate(stem: stem, power: power)
        }
        dna.accumulate(hop, sampleRate: analysisRate)
        accumulateSpectral(.fullMix, power: hop.mixMidPower, binWidth: hop.binWidth)
        for (stem, power) in hop.stemPower {
            accumulateSpectral(stem, power: power, binWidth: hop.binWidth)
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

    private func accumulateSpectral(_ stem: StemKind, power: [Float], binWidth: Double) {
        var total = 0.0
        var weighted = 0.0
        for k in 1..<power.count {
            let p = Double(power[k])
            total += p
            weighted += p * Double(k) * binWidth
        }
        guard total > 1e-12 else { return }
        var cumulative = 0.0
        var rolloff = 0.0
        for k in 1..<power.count {
            cumulative += Double(power[k])
            if cumulative >= 0.85 * total {
                rolloff = Double(k) * binWidth
                break
            }
        }
        var entry = centroid[stem] ?? (0, 0, 0, 0)
        entry.weighted += weighted
        entry.energy += total
        entry.rolloff += rolloff * total
        entry.hops += 1
        centroid[stem] = entry
    }

    private func publish(force: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        guard force || now - lastPublish >= 0.5 else { return }
        lastPublish = now
        onSnapshot?(snapshot())
    }

    private func snapshot() -> MusicalSnapshot {
        var s = MusicalSnapshot()
        s.active = configured
        s.captureRate = captureRate
        s.analysisRate = analysisRate
        s.pitchRate = pitchRate
        s.separatorName = separator.name
        s.separatorMethod = separator.method
        s.separatorQuality = separator.quality
        s.availableStems = Set([StemKind.fullMix] + separator.stems)
        s.source = selected
        s.analysedSeconds = Double(analysedFrames) / max(analysisRate, 1)
        s.droppedSamples = as_ring_dropped(inputRing)
        s.latencySeconds = separator.latencySeconds
        s.trackTitle = trackTitle
        s.recent = recent

        if let spectral = centroid[selected], spectral.energy > 0 {
            let c = spectral.weighted / spectral.energy
            let r = spectral.rolloff / spectral.energy
            let quality: Assessment = selected == .fullMix
                ? .derived(min(1, s.analysedSeconds / 10), "Energy-weighted over \(spectral.hops) STFT frames of the captured mix.")
                : .inferred(separator.quality, "Energy-weighted over \(spectral.hops) STFT frames of the estimated \(selected.name.lowercased()) stem.")
            s.spectral = [
                MusicalMetric("Spectral centroid", Fmt.frequency(c), quality),
                MusicalMetric("Spectral rolloff (85%)", Fmt.frequency(r), quality)
            ]
            analyzers[selected]?.spectralCentroid = c
        }

        if selected.isPitched, let analyzer = analyzers[selected] {
            let v = analyzer.summarize()
            s.pitch = v.pitch
            s.pitchAssessment = v.pitchAssessment
            s.currentF0 = v.currentF0
            s.currentConfidence = v.currentConfidence
            s.relative = v.relative
            s.profile = (selected == .vocals || selected == .fullMix) ? v.profile : nil
            s.vibrato = v.vibrato
            s.agility = v.agility
            s.performance = v.performance
            s.style = v.style
            s.signature = v.signature
            s.registers = (selected == .vocals || selected == .fullMix) ? v.registers : []
            s.harmonics = v.harmonics
            s.formants = (selected == .vocals || selected == .fullMix) ? v.formants : nil
            s.events = v.events
            s.timeline = v.timeline
            s.recentContour = v.recentContour
        }
        if selected != .fullMix {
            s.harmonicsFullMix = analyzers[.fullMix]?.harmonicProfile
        }

        let mixEnergy = meters[.fullMix]?.energy ?? 0
        s.stemDynamics = ([StemKind.fullMix] + separator.stems).compactMap { meters[$0]?.readout(mixEnergy: mixEnergy) }
        if let occupancy {
            s.occupancyBands = occupancy.centers
            s.occupancy = occupancy.rows(order: [StemKind.fullMix] + separator.stems)
            s.masking = occupancy.masking(stems: separator.stems, quality: separator.quality, seconds: s.analysedSeconds)
        }
        let dnaResult = dna.entries(quality: separator.quality)
        s.dna = dnaResult.entries
        s.characteristics = dnaResult.characteristics
        return s
    }
}
