// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import ASRing
import Foundation

final class AnalysisChain {
    let sampleRate: Double
    let maxChunk: Int
    let history: StereoHistory
    let spectrum: SpectrumAnalyzer
    let levels: LevelTracker
    let loudness: LoudnessMeter
    let truePeak: TruePeakMeter
    let spectrogram: SpectrogramRenderer
    let bandwidth: BandwidthEstimator
    let octave: OctaveBandAnalyzer
    let thirdOctave: OctaveBandAnalyzer
    private let grid: LogGrid
    private let linear: LinearGrid
    private var fftL: [Float]
    private var fftR: [Float]
    private var spectrumLevels: [Float] = []
    private var spectrumPeaks: [Float] = []
    private var linearLevels: [Float] = []
    private var linearPeaks: [Float] = []
    private var waveL: [Float]
    private var waveR: [Float]
    private var bandwidthReadout: BandwidthReadout?
    private(set) var framesAnalysed = 0

    init(sampleRate: Double, settings: AnalyzerSettings, maxChunk: Int) {
        self.sampleRate = sampleRate
        self.maxChunk = maxChunk
        history = StereoHistory(capacity: 1 << 18)
        spectrum = SpectrumAnalyzer(size: settings.fftSize, sampleRate: sampleRate)
        levels = LevelTracker(sampleRate: sampleRate)
        loudness = LoudnessMeter(sampleRate: sampleRate, maxChunk: maxChunk)
        truePeak = TruePeakMeter(maxChunk: maxChunk, sampleRate: sampleRate)
        spectrogram = SpectrogramRenderer(binWidth: spectrum.binWidth, bins: spectrum.bins, sampleRate: sampleRate)
        bandwidth = BandwidthEstimator(binWidth: spectrum.binWidth, bins: spectrum.bins, sampleRate: sampleRate)
        octave = OctaveBandAnalyzer(resolution: .full, binWidth: spectrum.binWidth, bins: spectrum.bins, sampleRate: sampleRate, enbw: spectrum.equivalentNoiseBandwidth)
        thirdOctave = OctaveBandAnalyzer(resolution: .third, binWidth: spectrum.binWidth, bins: spectrum.bins, sampleRate: sampleRate, enbw: spectrum.equivalentNoiseBandwidth)
        grid = LogGrid(points: 512, minHz: 10, maxHz: sampleRate / 2, binWidth: spectrum.binWidth, bins: spectrum.bins)
        linear = LinearGrid(points: 1024, binWidth: spectrum.binWidth, bins: spectrum.bins)
        fftL = [Float](repeating: 0, count: settings.fftSize)
        fftR = [Float](repeating: 0, count: settings.fftSize)
        waveL = [Float](repeating: 0, count: 1 << 18)
        waveR = [Float](repeating: 0, count: 1 << 18)
    }

    func process(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ count: Int) {
        history.append(l, r, count)
        levels.process(l, r, count)
        loudness.process(l, r, count)
        truePeak.process(l, r, count)
        framesAnalysed += count
    }

    func snapshot(settings: AnalyzerSettings, dt: Float, dropped: UInt64) -> AnalysisSnapshot {
        var snap = AnalysisSnapshot()
        snap.sampleRate = sampleRate
        snap.timestamp = Date()
        snap.active = true
        snap.dropped = dropped
        snap.framesAnalysed = framesAnalysed

        let size = spectrum.size
        fftL.withUnsafeMutableBufferPointer { lp in
            fftR.withUnsafeMutableBufferPointer { rp in
                history.latest(size, left: lp.baseAddress!, right: rp.baseAddress!)
            }
        }
        fftL.withUnsafeBufferPointer { lp in
            fftR.withUnsafeBufferPointer { rp in
                spectrum.analyze(left: lp.baseAddress!, right: rp.baseAddress!, averaging: settings.averaging)
            }
        }
        grid.levels(spectrum.averaged, into: &spectrumLevels)
        if spectrumPeaks.count != spectrumLevels.count {
            spectrumPeaks = spectrumLevels
        } else {
            for i in 0..<spectrumLevels.count {
                spectrumPeaks[i] = max(spectrumLevels[i], spectrumPeaks[i] - 15 * dt)
            }
        }
        let peak = spectrum.peak()
        snap.spectrum = SpectrumReadout(
            frequencies: grid.frequencies,
            levels: spectrumLevels,
            peaks: spectrumPeaks,
            peakFrequency: peak?.frequency,
            peakLevel: peak?.level,
            binWidth: spectrum.binWidth,
            fftSize: size,
            nyquist: sampleRate / 2
        )

        spectrogram.push(spectrum.instant, floor: settings.spectrogramFloor)
        snap.spectrogram = spectrogram.image()
        snap.octave = octave.compute(spectrum.averaged, dt: dt)
        snap.thirdOctave = thirdOctave.compute(spectrum.averaged, dt: dt)
        linear.levels(spectrum.averaged, into: &linearLevels)
        if linearPeaks.count != linearLevels.count {
            linearPeaks = linearLevels
        } else {
            for i in 0..<linearLevels.count {
                linearPeaks[i] = max(linearLevels[i], linearPeaks[i] - 15 * dt)
            }
        }
        snap.linearSpectrum = SpectrumReadout(
            frequencies: linear.frequencies,
            levels: linearLevels,
            peaks: linearPeaks,
            peakFrequency: peak?.frequency,
            peakLevel: peak?.level,
            binWidth: spectrum.binWidth,
            fftSize: size,
            nyquist: sampleRate / 2
        )

        snap.loudness = loudness.readout()
        let signalPresent = (snap.loudness.momentary ?? -200) > -60
        bandwidthReadout = bandwidth.accumulate(spectrum.instant, dt: Double(dt), active: signalPresent)
        snap.bandwidth = bandwidthReadout

        snap.levels = levels.readout(truePeak: truePeak)
        snap.waveform = waveform(window: settings.waveformWindow)
        snap.scope = scope(agc: settings.scopeAGC)
        return snap
    }

    private func waveform(window: Double) -> WaveformReadout {
        let columns = 420
        let frames = min(max(Int(window * sampleRate), columns), waveL.count, history.capacity)
        waveL.withUnsafeMutableBufferPointer { lp in
            waveR.withUnsafeMutableBufferPointer { rp in
                history.latest(frames, left: lp.baseAddress!, right: rp.baseAddress!)
            }
        }
        var readout = WaveformReadout()
        readout.window = Double(frames) / sampleRate
        readout.minL.reserveCapacity(columns)
        readout.maxL.reserveCapacity(columns)
        readout.minR.reserveCapacity(columns)
        readout.maxR.reserveCapacity(columns)
        let perColumn = Double(frames) / Double(columns)
        waveL.withUnsafeBufferPointer { lp in
            waveR.withUnsafeBufferPointer { rp in
                for c in 0..<columns {
                    let start = Int(Double(c) * perColumn)
                    let end = max(start + 1, min(frames, Int(Double(c + 1) * perColumn)))
                    let n = vDSP_Length(end - start)
                    var lo: Float = 0, hi: Float = 0
                    vDSP_minv(lp.baseAddress! + start, 1, &lo, n)
                    vDSP_maxv(lp.baseAddress! + start, 1, &hi, n)
                    readout.minL.append(lo)
                    readout.maxL.append(hi)
                    vDSP_minv(rp.baseAddress! + start, 1, &lo, n)
                    vDSP_maxv(rp.baseAddress! + start, 1, &hi, n)
                    readout.minR.append(lo)
                    readout.maxR.append(hi)
                }
            }
        }
        return readout
    }

    private func scope(agc: Bool) -> [SIMD2<Float>] {
        let count = 2048
        var l = [Float](repeating: 0, count: count)
        var r = [Float](repeating: 0, count: count)
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                history.latest(count, left: lp.baseAddress!, right: rp.baseAddress!)
            }
        }
        let root2: Float = 0.70710677
        var points: [SIMD2<Float>] = []
        points.reserveCapacity(count)
        var maxMagnitude: Float = 0
        for i in 0..<count {
            let side = (r[i] - l[i]) * root2
            let mid = (l[i] + r[i]) * root2
            maxMagnitude = max(maxMagnitude, abs(side), abs(mid))
            points.append(SIMD2(side, mid))
        }
        let gain: Float = agc ? 1 / max(maxMagnitude, 0.001) : 1 / 1.41421356
        return points.map { $0 * gain }
    }

    func resetStatistics() {
        levels.resetStatistics()
        loudness.resetStatistics()
        truePeak.resetStatistics()
        bandwidth.reset()
        spectrum.reset()
        spectrumPeaks = []
    }
}

final class SignalAnalyzer {
    var onSnapshot: ((AnalysisSnapshot) -> Void)?
    var onSignalEvent: ((EventDraft) -> Void)?

    private let queue = DispatchQueue(label: "in.hariforreal.audioscope.analysis", qos: .userInitiated)
    private let maxChunk = 16384
    private var timer: DispatchSourceTimer?
    private var ring: OpaquePointer?
    private var musicRing: OpaquePointer?
    private var chain: AnalysisChain?
    private var settings = AnalyzerSettings()
    private var interleaved: [Float]
    private var left: [Float]
    private var right: [Float]
    private var lastTick = CFAbsoluteTimeGetCurrent()
    private var reportedOvers = 0
    private var reportedRuns = 0
    private var lastSignalEvent = 0.0
    private var silenceReported = false
    private var rateWindowStart = CFAbsoluteTimeGetCurrent()
    private var rateWindowFrames = 0
    private var measuredRate: Double?
    private var rateMismatchReported = false
    private var rateMismatchWindows = 0

    init() {
        interleaved = [Float](repeating: 0, count: maxChunk * 2)
        left = [Float](repeating: 0, count: maxChunk)
        right = [Float](repeating: 0, count: maxChunk)
    }

    func attach(ring: OpaquePointer, sampleRate: Double) {
        queue.sync {
            self.ring = ring
            self.chain = AnalysisChain(sampleRate: sampleRate, settings: settings, maxChunk: maxChunk)
            self.reportedOvers = 0
            self.reportedRuns = 0
            self.silenceReported = false
            self.lastTick = CFAbsoluteTimeGetCurrent()
            self.rateWindowStart = self.lastTick
            self.rateWindowFrames = 0
            self.measuredRate = nil
            self.rateMismatchReported = false
            self.rateMismatchWindows = 0
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(33), repeating: .milliseconds(33), leeway: .milliseconds(4))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer?.cancel()
            self.timer = timer
            timer.resume()
        }
    }

    func setMusicRing(_ ring: OpaquePointer?) {
        queue.async { self.musicRing = ring }
    }

    func detach() {
        queue.sync {
            timer?.cancel()
            timer = nil
            ring = nil
            chain = nil
        }
    }

    func apply(_ newSettings: AnalyzerSettings) {
        queue.async {
            let old = self.settings
            self.settings = newSettings
            guard let chain = self.chain else { return }
            if old.fftSize != newSettings.fftSize {
                self.chain = AnalysisChain(sampleRate: chain.sampleRate, settings: newSettings, maxChunk: self.maxChunk)
            }
        }
    }

    func resetStatistics() {
        queue.async {
            self.chain?.resetStatistics()
            self.reportedOvers = 0
            self.reportedRuns = 0
        }
    }

    func beginSession() {
        queue.async { self.chain?.loudness.beginSession() }
    }

    func endSession() -> (integrated: Float?, range: Float?) {
        queue.sync { self.chain?.loudness.endSession() ?? (nil, nil) }
    }

    private func tick() {
        guard let ring, let chain else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let dt = Float(min(max(now - lastTick, 0.001), 0.5))
        lastTick = now

        var iterations = 0
        while iterations < 32 {
            let available = as_ring_available(ring)
            guard available >= 2 else { break }
            let want = min(available, maxChunk * 2) & ~1
            let got = interleaved.withUnsafeMutableBufferPointer { as_ring_read(ring, $0.baseAddress!, want) }
            let frames = got / 2
            guard frames > 0 else { break }
            if let musicRing {
                interleaved.withUnsafeBufferPointer { _ = as_ring_write(musicRing, $0.baseAddress!, frames * 2) }
            }
            interleaved.withUnsafeBufferPointer { source in
                source.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: frames) { complex in
                    left.withUnsafeMutableBufferPointer { lp in
                        right.withUnsafeMutableBufferPointer { rp in
                            var split = DSPSplitComplex(realp: lp.baseAddress!, imagp: rp.baseAddress!)
                            vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(frames))
                        }
                    }
                }
            }
            left.withUnsafeBufferPointer { lp in
                right.withUnsafeBufferPointer { rp in
                    chain.process(lp.baseAddress!, rp.baseAddress!, frames)
                }
            }
            rateWindowFrames += frames
            iterations += 1
        }

        let elapsed = now - rateWindowStart
        if elapsed >= 2 {
            let rate = Double(rateWindowFrames) / elapsed
            if rateWindowFrames > 0 { measuredRate = rate }
            rateWindowStart = now
            rateWindowFrames = 0
            if let measured = measuredRate, measured > 1000, abs(measured / chain.sampleRate - 1) > 0.1 {
                rateMismatchWindows += 1
            } else {
                rateMismatchWindows = 0
            }
            if let measured = measuredRate, rateMismatchWindows >= 2, !rateMismatchReported {
                rateMismatchReported = true
                onSignalEvent?(EventDraft(
                    kind: .capture,
                    tag: .capture,
                    title: "Tap delivery rate differs from the assumed rate",
                    detail: String(format: "Measured %.0f frames/s against %.0f Hz; frequency readings are scaled incorrectly until capture is re-armed.", measured, chain.sampleRate),
                    confidence: .derived
                ))
            }
        }

        var snapshot = chain.snapshot(settings: settings, dt: dt, dropped: as_ring_dropped(ring))
        snapshot.measuredRate = measuredRate
        emitSignalEvents(snapshot.levels, now: now)
        onSnapshot?(snapshot)
    }

    private func emitSignalEvents(_ levels: LevelReadout, now: Double) {
        if levels.overs > reportedOvers, now - lastSignalEvent > 1 {
            let added = levels.overs - reportedOvers
            reportedOvers = levels.overs
            lastSignalEvent = now
            onSignalEvent?(EventDraft(
                kind: .signal,
                tag: .overs,
                title: "Samples above 0 dBFS in the mix",
                detail: "+\(added) (total \(levels.overs)); max sample peak \(Fmt.db(max(levels.maxPeakL, levels.maxPeakR)) ?? "?"). These clip when converted to the device's integer format.",
                confidence: .derived,
                coalesceKey: "overs"
            ))
        }
        if levels.clippedRuns > reportedRuns, now - lastSignalEvent > 1 {
            let added = levels.clippedRuns - reportedRuns
            reportedRuns = levels.clippedRuns
            lastSignalEvent = now
            onSignalEvent?(EventDraft(
                kind: .signal,
                tag: .clippedRun,
                title: "Flat-topped runs at full scale",
                detail: "+\(added) runs of ≥3 identical samples above −0.1 dBFS (total \(levels.clippedRuns)); consistent with clipping already present in the source.",
                confidence: .inferred,
                coalesceKey: "clipped-runs"
            ))
        }
        if levels.silentSeconds > 5, !silenceReported {
            silenceReported = true
            onSignalEvent?(EventDraft(kind: .signal, tag: .silence, title: "Digital silence on the tap", detail: "Every sample has been exactly 0.0 for over 5 s", confidence: .derived))
        } else if levels.silentSeconds == 0 {
            silenceReported = false
        }
    }
}
