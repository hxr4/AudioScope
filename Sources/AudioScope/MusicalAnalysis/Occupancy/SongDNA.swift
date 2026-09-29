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

    func entries(quality: Double) -> (entries: [DNAEntry], characteristics: [String]) {
        guard mixEnergy > 0, seconds >= 5 else { return ([], []) }
        let coverage = min(1, seconds / 30)
        let sorted = shortTerm.sorted()
        let spread = sorted.count >= 3 ? MusicMath.percentile(sorted, 0.95) - MusicMath.percentile(sorted, 0.1) : 0
        let vocalShare = vocalEnergy / mixEnergy
        let bassShare = bassEnergy / mixEnergy
        let onsetRate = Double(onsets) / seconds
        let widthDB = sideEnergy > 0 ? 10 * log10(sideEnergy / mixEnergy) : -60
        let harmonic = harmonicWeighted / mixEnergy
        let airDB = airEnergy > 0 ? 10 * log10(airEnergy / mixEnergy) : -80

        func clamp(_ v: Double) -> Double { max(0, min(1, v)) }
        var entries = [
            DNAEntry(name: "DYNAMICS", value: clamp(spread / 20), detail: String(format: "3 s level spread P10–P95 %.1f dB (0–20 dB scale)", spread), assessment: .derived(coverage, "Measured on the captured mix.")),
            DNAEntry(name: "VOCAL PRESENCE", value: clamp(vocalShare / 0.4), detail: String(format: "Vocal-stem estimate holds %.0f%% of mix energy (0–40%% scale)", vocalShare * 100), assessment: .inferred(quality * coverage, "Depends on the stem separator's vocal estimate.")),
            DNAEntry(name: "BASS ENERGY", value: clamp(bassShare / 0.6), detail: String(format: "%.0f%% of energy below 250 Hz (0–60%% scale)", bassShare * 100), assessment: .derived(coverage, "Measured on the captured mix.")),
            DNAEntry(name: "TRANSIENT DENSITY", value: clamp(onsetRate / 8), detail: String(format: "%.1f spectral-flux onsets per second (0–8 scale)", onsetRate), assessment: .derived(coverage * 0.8, "Peak-picked positive spectral flux with an adaptive threshold.")),
            DNAEntry(name: "STEREO WIDTH", value: clamp((widthDB + 30) / 30), detail: String(format: "Side energy %.1f dB relative to mid (−30–0 dB scale)", widthDB), assessment: .derived(coverage, "Measured on the captured mix."))
        ]
        entries.append(DNAEntry(name: "HARMONIC DENSITY", value: clamp((harmonic - 0.3) / 0.65), detail: String(format: "%.0f%% of energy in the harmonic (tonal) component (30–95%% scale)", harmonic * 100), assessment: .derived(coverage * 0.8, "Share of the harmonic mask from median-filter separation.")))
        if airAvailable {
            entries.append(DNAEntry(name: "AIR", value: clamp((airDB + 50) / 35), detail: String(format: "Energy above 10 kHz %.1f dB relative to total (−50 to −15 dB scale)", airDB), assessment: .derived(coverage, "Measured on the captured mix.")))
        } else {
            entries.append(DNAEntry(name: "AIR", value: 0, detail: "Analysis rate too low to measure above 10 kHz", assessment: .unknown("Not observable at this analysis rate.")))
        }

        var notes: [String] = []
        if vocalShare >= 0.25 { notes.append("Dense vocal mix (centred harmonic content)") }
        if harmonic >= 0.8 { notes.append("Predominantly tonal content") } else if harmonic < 0.5 { notes.append("Strongly percussive content") }
        if widthDB > -8 { notes.append("Wide stereo field") } else if widthDB < -25 { notes.append("Narrow, near-mono stereo field") }
        if onsetRate >= 5 { notes.append("High transient activity") } else if onsetRate < 1.5 { notes.append("Low transient activity") }
        if bassShare >= 0.45 { notes.append("Strong low-end energy") } else if bassShare < 0.15 { notes.append("Light low-end energy") } else { notes.append("Moderate low-end extension") }
        if airAvailable && airDB > -22 { notes.append("Bright top end above 10 kHz") }
        if spread >= 12 { notes.append("Large level contrast between sections") } else if spread < 4 { notes.append("Consistent level throughout") }
        return (entries, notes)
    }
}
