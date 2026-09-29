// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

struct PitchSample {
    var time: Double
    var f0: Double
    var confidence: Double
    var level: Float
    var h1h2: Double?
    var hnr: Double
    var harmonicCount: Int
}

struct SegmentedNote {
    var start: Int
    var end: Int
    var startTime: Double
    var endTime: Double
    var medianMidi: Double
    var driftCents: Double
    var meanConfidence: Double
    var vibrato: VibratoMeasurement?

    var duration: Double { endTime - startTime }
}

struct VibratoMeasurement {
    var rate: Double
    var depthCents: Double
    var regularity: Double
    var onset: Double
    var duration: Double
    var detected: Bool
}

struct PitchTransition {
    var from: Double
    var to: Double
    var time: Double
    var duration: Double

    var interval: Double { to - from }
}

enum NoteSegmenter {
    static let smoothingSeconds = 0.17
    static let tolerance = 0.6
    static let minimumNote = 0.12
    static let maximumGap = 0.25

    static func smooth(_ midi: [Double], window: Int) -> [Double] {
        guard !midi.isEmpty else { return [] }
        let half = max(1, window / 2)
        var prefix = [Double](repeating: 0, count: midi.count + 1)
        for i in 0..<midi.count { prefix[i + 1] = prefix[i] + midi[i] }
        return (0..<midi.count).map { i in
            let lo = max(0, i - half)
            let hi = min(midi.count, i + half + 1)
            return (prefix[hi] - prefix[lo]) / Double(hi - lo)
        }
    }

    static func segment(_ samples: [PitchSample], fps: Double) -> (notes: [SegmentedNote], transitions: [PitchTransition]) {
        var runs: [[Int]] = []
        var current: [Int] = []
        var lastTime = -1.0
        for (i, s) in samples.enumerated() where s.f0 > 0 {
            if !current.isEmpty && s.time - lastTime > 2.5 / fps {
                runs.append(current)
                current = []
            }
            current.append(i)
            lastTime = s.time
        }
        if !current.isEmpty { runs.append(current) }

        let window = max(3, Int(smoothingSeconds * fps))
        var notes: [SegmentedNote] = []
        for run in runs {
            let midi = run.map { MusicMath.midi(samples[$0].f0) }
            let smoothed = smooth(midi, window: window)
            var startLocal = 0
            var values: [Double] = [smoothed[0]]
            func close(_ endLocal: Int) {
                guard endLocal >= startLocal else { return }
                let startIndex = run[startLocal]
                let endIndex = run[endLocal]
                let duration = samples[endIndex].time - samples[startIndex].time + 1 / fps
                guard duration >= minimumNote else { return }
                let sorted = values.sorted()
                let median = MusicMath.percentile(sorted, 0.5)
                let drift = MusicMath.standardDeviation(values) * 100
                let raw = Array(midi[startLocal...endLocal])
                let residual = zip(raw, smoothed[startLocal...endLocal]).map { ($0 - $1) * 100 }
                let confidences = run[startLocal...endLocal].map { samples[$0].confidence }
                var note = SegmentedNote(
                    start: startIndex,
                    end: endIndex,
                    startTime: samples[startIndex].time,
                    endTime: samples[endIndex].time + 1 / fps,
                    medianMidi: median,
                    driftCents: drift,
                    meanConfidence: MusicMath.mean(confidences),
                    vibrato: nil
                )
                if duration >= 0.5 {
                    note.vibrato = VibratoAnalyzer.measure(residual, fps: fps)
                }
                notes.append(note)
            }
            for j in 1..<max(smoothed.count, 1) {
                let median = MusicMath.percentile(values.sorted(), 0.5)
                if abs(smoothed[j] - median) > tolerance {
                    close(j - 1)
                    startLocal = j
                    values = [smoothed[j]]
                } else {
                    values.append(smoothed[j])
                }
            }
            close(smoothed.count - 1)
        }

        var transitions: [PitchTransition] = []
        if notes.count > 1 {
            for i in 1..<notes.count {
                let a = notes[i - 1]
                let b = notes[i]
                let gap = b.startTime - a.endTime
                guard gap <= maximumGap else { continue }
                transitions.append(PitchTransition(from: a.medianMidi, to: b.medianMidi, time: b.startTime, duration: max(gap, 1 / fps)))
            }
        }
        return (notes, transitions)
    }
}
