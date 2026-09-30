// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

final class SongDNA {
    private var mixEnergy = 0.0
    private var bassEnergy = 0.0
    private var airEnergy = 0.0
    private var sideEnergy = 0.0
    private var harmonicWeighted = 0.0
    private var vocalEnergy = 0.0
    private var previousLog: [Float] = []
    private var fluxHistory: [Float] = []
    private var fluxWindow: [Float] = []
    private var onsets = 0
    private var hops = 0
    private var hopSeconds = 0.0
    private var blockSquares = 0.0
    private var blockFrames = 0
    private var shortTerm: [Double] = []
    private var airAvailable = true

    func reset() {
        mixEnergy = 0; bassEnergy = 0; airEnergy = 0; sideEnergy = 0
        harmonicWeighted = 0; vocalEnergy = 0
        previousLog = []; fluxHistory = []; fluxWindow = []
        onsets = 0; hops = 0
        blockSquares = 0; blockFrames = 0; shortTerm = []
    }

    func accumulate(_ hop: SeparationHop, sampleRate: Double) {
        let binWidth = hop.binWidth
        let hopLength = hop.mixLeft.count
        hopSeconds = Double(hopLength) / sampleRate
        airAvailable = sampleRate / 2 > 12_000
        var total: Float = 0, bass: Float = 0, air: Float = 0, side: Float = 0
        for k in 1..<hop.mixMidPower.count {
            let f = Double(k) * binWidth
            let p = hop.mixMidPower[k]
            total += p
            if f < 250 { bass += p }
            if f >= 10_000 { air += p }
            side += hop.mixSidePower[k]
        }
        mixEnergy += Double(total)
        bassEnergy += Double(bass)
        airEnergy += Double(air)
        sideEnergy += Double(side)
        harmonicWeighted += hop.harmonicShare * Double(total)
        if let vocal = hop.stemPower[.vocals] {
            vocalEnergy += Double(vocal.reduce(0, +))
        }

        let logs = hop.mixMidPower.map { log10($0 + 1e-10) }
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
            if fluxHistory.count == 3 {
                let mean = fluxWindow.reduce(0, +) / Float(fluxWindow.count)
                let candidate = fluxHistory[1]
                if candidate > fluxHistory[0] && candidate >= fluxHistory[2] && candidate > mean * 1.5 && candidate > Float(logs.count) * 0.02 {
                    onsets += 1
                }
            }
        }
        previousLog = logs
        hops += 1

        for i in 0..<hopLength {
            let m = Double((hop.mixLeft[i] + hop.mixRight[i]) * 0.5)
            blockSquares += m * m
        }
        blockFrames += hopLength
        if Double(blockFrames) >= 3 * sampleRate {
            let meanSquare = blockSquares / Double(blockFrames)
            if meanSquare > 1e-10 { shortTerm.append(10 * log10(meanSquare)) }
            blockSquares = 0
            blockFrames = 0
        }
    }

    var seconds: Double { Double(hops) * hopSeconds }

    func entries(vocalClarity: EvidenceFactor?) -> [DNAEntry] {
        guard mixEnergy > 0, seconds >= 5 else { return [] }
        let input = "Captured system mix at the analysis rate"
        let window = String(format: "Whole track so far · %.1f s", seconds)
        let time = EvidenceFactor.duration(seconds, target: 60)
        func measured(_ algorithm: String, count: Int, minimum: Int = 1, limitations: [String] = []) -> Evidence {
            Evidence(.derived, algorithm: algorithm, input: input, window: window, samples: count, minimumSamples: minimum, factors: [time], limitations: limitations)
        }
        let sorted = shortTerm.sorted()
        let spread = sorted.count >= 3 ? MusicMath.percentile(sorted, 0.95) - MusicMath.percentile(sorted, 0.1) : nil
        let vocalShare = vocalEnergy / mixEnergy
        let bassShare = bassEnergy / mixEnergy
        let onsetRate = Double(onsets) / seconds
        let widthDB = sideEnergy > 0 ? 10 * log10(sideEnergy / mixEnergy) : nil
        let harmonic = harmonicWeighted / mixEnergy
        var entries = [
            DNAEntry(name: "LEVEL SPREAD", value: spread.map { String(format: "%.1f dB", $0) } ?? "—", evidence: spread == nil ? .unknown("Needs three 3 s blocks") : measured("P10–P95 of 3 s mean-square levels of the mid signal", count: sorted.count, minimum: 3)),
            DNAEntry(name: "LOW-FREQUENCY SHARE", value: String(format: "%.0f %% below 250 Hz", bassShare * 100), evidence: measured("Mid-signal energy below 250 Hz over total energy", count: hops)),
            DNAEntry(name: "ONSET RATE", value: String(format: "%.1f /s", onsetRate), evidence: measured("Peak-picked positive log-spectral flux, adaptive threshold 1.5 × local mean", count: hops, limitations: ["Soft onsets and dense textures are under-counted."])),
            DNAEntry(name: "SIDE / MID", value: widthDB.map { String(format: "%.1f dB", $0) } ?? "mono", evidence: measured("Side energy relative to mid energy", count: hops)),
            DNAEntry(name: "TONAL SHARE", value: String(format: "%.0f %%", harmonic * 100), evidence: Evidence(.inferred, algorithm: "Energy-weighted harmonic mask from median-filter harmonic/percussive separation", input: input, window: window, samples: hops, factors: [time], limitations: ["Depends on the median-filter context length; sustained noise counts as tonal."]))
        ]
        var vocalFactors = [time]
        if let vocalClarity { vocalFactors.append(vocalClarity) }
        entries.append(DNAEntry(name: "VOCAL-STEM SHARE", value: String(format: "%.0f %%", vocalShare * 100), evidence: Evidence(.inferred, algorithm: "Estimated vocal-stem energy over mix energy", input: "Estimated vocal stem (DSP separation)", window: window, samples: hops, factors: vocalFactors, limitations: ["Centred harmonic instruments leak into the vocal estimate."])))
        if airAvailable {
            let airDB = airEnergy > 0 ? 10 * log10(airEnergy / mixEnergy) : nil
            entries.append(DNAEntry(name: "ENERGY ABOVE 10 kHz", value: airDB.map { String(format: "%.1f dB", $0) } ?? "none", evidence: measured("Energy above 10 kHz relative to total", count: hops)))
        } else {
            entries.append(DNAEntry(name: "ENERGY ABOVE 10 kHz", value: "—", evidence: .unobservable("Analysis rate too low to observe above 10 kHz.")))
        }
        return entries
    }
}
