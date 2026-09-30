// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

final class StemCharacterAccumulator {
    static let envelopeStep = 0.1
    static let maxEnvelope = 3000

    private var powerSum = 0.0
    private var maskWeightSum = 0.0
    private var totalEnergy = 0.0
    private var subEnergy = 0.0
    private var lowEnergy = 0.0
    private var centroidWeighted = 0.0
    private var hops = 0
    private var time = 0.0
    private var previousLog: [Float] = []
    private var fluxHistory: [Float] = []
    private var fluxWindow: [Float] = []
    private var peakEnergy: Float = 0
    private(set) var onsetTimes: [Double] = []
    private var envelope: [Float] = []
    private var envelopeStep = StemCharacterAccumulator.envelopeStep
    private var binEnergy = 0.0
    private var binTime = 0.0

    var quality: StemQuality {
        StemQuality(maskClarity: maskWeightSum > 0 ? powerSum / maskWeightSum : nil, energyShare: 0, hops: hops)
    }

    func accumulate(power: [Float], maskWeight: Double?, binWidth: Double, hopSeconds: Double) {
        var total: Float = 0
        var sub: Float = 0
        var low: Float = 0
        var weighted: Double = 0
        for k in 1..<power.count {
            let p = power[k]
            let f = Double(k) * binWidth
            total += p
            if f < 60 { sub += p }
            if f < 120 { low += p }
            weighted += Double(p) * f
        }
        if let maskWeight {
            powerSum += Double(total)
            maskWeightSum += maskWeight
        }
        totalEnergy += Double(total)
        subEnergy += Double(sub)
        lowEnergy += Double(low)
        centroidWeighted += weighted
        hops += 1
        peakEnergy = max(peakEnergy, total)

        let logs = power.map { log10($0 + 1e-10) }
        if previousLog.count == logs.count {
            var flux: Float = 0
            let start = max(1, Int(30 / binWidth))
            for k in start..<logs.count {
                let d = logs[k] - previousLog[k]
                if d > 0 { flux += d }
            }
            fluxHistory.append(flux)
            if fluxHistory.count > 3 { fluxHistory.removeFirst() }
            fluxWindow.append(flux)
            if fluxWindow.count > 16 { fluxWindow.removeFirst() }
            if fluxHistory.count == 3 && total > peakEnergy * 1e-4 {
                let mean = fluxWindow.reduce(0, +) / Float(fluxWindow.count)
                let candidate = fluxHistory[1]
                if candidate > fluxHistory[0] && candidate >= fluxHistory[2] && candidate > mean * 1.5 && candidate > Float(logs.count) * 0.02 {
                    onsetTimes.append(time - hopSeconds)
                    if onsetTimes.count > 20_000 { onsetTimes.removeFirst(onsetTimes.count - 20_000) }
                }
            }
        }
        previousLog = logs
        time += hopSeconds

        binEnergy += Double(total)
        binTime += hopSeconds
        if binTime >= envelopeStep {
            envelope.append(binEnergy > 0 ? Float(10 * log10(binEnergy / (binTime / hopSeconds))) : -200)
            binEnergy = 0
            binTime = 0
            if envelope.count >= StemCharacterAccumulator.maxEnvelope {
                envelope = stride(from: 0, to: envelope.count - 1, by: 2).map { max(envelope[$0], envelope[$0 + 1]) }
                envelopeStep *= 2
            }
        }
    }

    func character(stem: StemKind, dynamics: StemDynamicsReadout?, pitch: PitchStats?, notes: (histogram: [Double], notes: Int, voicedSeconds: Double)?, clarity: EvidenceFactor?, seconds: Double) -> StemCharacter {
        var result = StemCharacter()
        let peak = envelope.max() ?? 0
        result.envelope = envelope.map { max(-60, $0 - peak) }
        result.envelopeStep = envelopeStep
        result.onsetTimes = onsetTimes
        guard hops > 0, totalEnergy > 0 else { return result }

        let input = stem == .fullMix ? "Captured system mix" : "Estimated \(stem.name.lowercased()) stem (DSP separation)"
        let window = String(format: "Whole track so far · %.1f s", seconds)
        let limitations = stem == .fullMix ? [] : ["Estimated stem: bleed from other instruments biases every value."]
        func e(_ algorithm: String, samples: Int = hops, minimum: Int = 40, thresholds: [String] = []) -> Evidence {
            var factors: [EvidenceFactor] = [.duration(seconds, target: 30)]
            if let clarity { factors.append(clarity) }
            return Evidence(.derived, algorithm: algorithm, input: input, window: window, samples: samples, minimumSamples: minimum, thresholds: thresholds, factors: factors, limitations: limitations)
        }

        let onsetRate = seconds > 0 ? Double(onsetTimes.count) / seconds : 0
        var intervals: [Double] = []
        if onsetTimes.count > 1 {
            for i in 1..<onsetTimes.count { intervals.append(onsetTimes[i] - onsetTimes[i - 1]) }
        }
        let onsetAlgorithm = "Peak-picked positive log-spectral flux above 30 Hz, adaptive threshold 1.5 × mean of the last 16 hops"
        let onsets = MusicalMetric("Onset rate", String(format: "%.2f /s", onsetRate), e(onsetAlgorithm, thresholds: ["peak > 1.5 × local mean", "hop energy ≥ −40 dB re track peak"]))
        let ioi = MusicalMetric("Inter-onset interval", intervals.count >= 4 ? String(format: "%.0f ms median", MusicMath.median(intervals) * 1000) : nil, e("Median time between detected onsets", samples: intervals.count, minimum: 4))
        let centroid = MusicalMetric("Spectral centroid", Fmt.frequency(centroidWeighted / totalEnergy), e("Energy-weighted mean frequency over all STFT hops"))
        let sub = MusicalMetric("Sub-bass share", String(format: "%.1f %% below 60 Hz", subEnergy / totalEnergy * 100), e("Energy below 60 Hz over the stem's total energy"))
        let low = MusicalMetric("Low-frequency share", String(format: "%.1f %% below 120 Hz", lowEnergy / totalEnergy * 100), e("Energy below 120 Hz over the stem's total energy"))
        let crest = MusicalMetric("Crest factor", dynamics?.crestDB.flatMap { Fmt.db($0, unit: "dB") }, e("Sample peak minus RMS since track start"))
        let range = MusicalMetric("Dynamic range", dynamics?.dynamicRangeDB.flatMap { Fmt.db($0, unit: "dB") }, e("P10–P95 of 400 ms block levels within 40 dB of the loudest block", samples: Int(seconds / 0.4), minimum: 5))
        let share = MusicalMetric("Energy share", dynamics.map { String(format: "%.1f %% of mix", $0.energyShare * 100) }, e("Stem energy relative to the mix"))

        switch stem.workspace {
        case .bass:
            var list: [MusicalMetric] = []
            if let pitch {
                let pe = e("YIN F0 on the bass stem (30–400 Hz)", samples: pitch.voicedFrames, minimum: 94)
                list.append(MusicalMetric("F0 P10 / P50 / P90", "\(MusicMath.noteName(pitch.p10Hz)) / \(MusicMath.noteName(pitch.medianHz)) / \(MusicMath.noteName(pitch.p90Hz))", pe))
                list.append(MusicalMetric("Median F0", MusicMath.describe(pitch.medianHz), pe))
            } else {
                list.append(MusicalMetric("Fundamental", nil, e("YIN F0 on the bass stem", samples: 0)))
            }
            if let notes {
                result.noteHistogram = notes.histogram
                list.append(MusicalMetric("Note density", notes.voicedSeconds > 0 ? String(format: "%.2f notes /s voiced", Double(notes.notes) / notes.voicedSeconds) : nil, e("Segmented notes with mean confidence ≥ 0.85 per voiced second", samples: notes.notes, minimum: 8)))
            }
            result.metrics = list + [sub, low, onsets, crest, range, share]
        case .percussive:
            result.metrics = [onsets, ioi, centroid, low, crest, range, share]
        case .tonal:
            result.metrics = [centroid, onsets, low, crest, range, share]
        case .vocal:
            result.metrics = [centroid, crest, range, share]
        }
        return result
    }
}
