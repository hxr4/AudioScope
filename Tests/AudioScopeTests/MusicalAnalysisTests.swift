// Copyright © 2026 Harinarayanan R. All rights reserved.

import XCTest
@testable import AudioScope

final class MusicalAnalysisTests: XCTestCase {
    private func tone(_ f: Double, rate: Double, count: Int, harmonics: [Double] = [1]) -> [Float] {
        (0..<count).map { n in
            var v = 0.0
            for (i, a) in harmonics.enumerated() {
                v += a * sin(2 * Double.pi * f * Double(i + 1) * Double(n) / rate)
            }
            return Float(0.3 * v)
        }
    }

    func testNoteNames() {
        XCTAssertEqual(MusicMath.noteName(440), "A4")
        XCTAssertEqual(MusicMath.noteName(261.63), "C4")
        XCTAssertEqual(MusicMath.noteName(1046.5), "C6")
        XCTAssertEqual(MusicMath.midi(880) - MusicMath.midi(440), 12, accuracy: 1e-9)
    }

    func testYINTracksHarmonicTone() {
        let rate = 12_000.0
        let tracker = YINPitchTracker(sampleRate: rate, range: 60...1400)
        let frame = tone(220, rate: rate, count: tracker.frameLength, harmonics: [1, 0.6, 0.3, 0.2])
        let result = tracker.analyze(frame)
        XCTAssertTrue(result.voiced)
        XCTAssertEqual(result.f0, 220, accuracy: 0.5)
        XCTAssertGreaterThan(result.confidence, 0.9)
    }

    func testYINTracksHighNote() {
        let rate = 12_000.0
        let tracker = YINPitchTracker(sampleRate: rate, range: 60...1400)
        let result = tracker.analyze(tone(1046.5, rate: rate, count: tracker.frameLength, harmonics: [1, 0.4]))
        XCTAssertTrue(result.voiced)
        XCTAssertEqual(result.f0, 1046.5, accuracy: 3)
    }

    func testYINRejectsNoise() {
        let rate = 12_000.0
        let tracker = YINPitchTracker(sampleRate: rate, range: 60...1400)
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<tracker.frameLength).map { _ in Float.random(in: -0.3...0.3, using: &generator) }
        XCTAssertFalse(tracker.analyze(noise).voiced)
    }

    func testVibratoRateAndDepth() {
        let fps = 94.0
        let residual = (0..<Int(2 * fps)).map { 40 * sin(2 * Double.pi * 6 * Double($0) / fps) }
        let v = VibratoAnalyzer.measure(residual, fps: fps)
        XCTAssertTrue(v.detected)
        XCTAssertEqual(v.rate, 6, accuracy: 0.3)
        XCTAssertEqual(v.depthCents, 40, accuracy: 6)
        XCTAssertGreaterThan(v.regularity, 0.7)
    }

    func testFlatContourHasNoVibrato() {
        let v = VibratoAnalyzer.measure([Double](repeating: 0, count: 120), fps: 94)
        XCTAssertFalse(v.detected)
    }

    func testNoteSegmentationFindsTwoNotesAndAFifth() {
        let fps = 94.0
        var samples: [PitchSample] = []
        for i in 0..<Int(fps) {
            let f0 = i < Int(fps / 2) ? 220.0 : 329.63
            samples.append(PitchSample(time: Double(i) / fps, f0: f0, confidence: 0.95, level: -20, h1h2: 3, hnr: 20, harmonicCount: 6))
        }
        let result = NoteSegmenter.segment(samples, fps: fps)
        XCTAssertEqual(result.notes.count, 2)
        XCTAssertEqual(result.notes.first?.medianMidi ?? 0, MusicMath.midi(220), accuracy: 0.3)
        XCTAssertEqual(result.transitions.first?.interval ?? 0, 7, accuracy: 0.6)
    }

    func testPitchProfileUsesNeutralLabels() {
        func hz(_ median: Double) -> [Double] {
            (0..<2000).map { median * pow(2, (Double($0 % 200) - 100) / 600) }.sorted()
        }
        let base = Evidence(.inferred, algorithm: "a", input: "i", window: "w", samples: 3000, minimumSamples: 900, factors: [EvidenceFactor("x", 0.9, "")])
        let low = PitchProfileClassifier.classify(voicedHz: hz(140), evidence: base)
        let mid = PitchProfileClassifier.classify(voicedHz: hz(240), evidence: base)
        let high = PitchProfileClassifier.classify(voicedHz: hz(420), evidence: base)
        XCTAssertEqual(low?.label, "Lower-frequency vocal profile")
        XCTAssertEqual(mid?.label, "Mid-frequency vocal profile")
        XCTAssertEqual(high?.label, "Higher-frequency vocal profile")
        for profile in [low, mid, high].compactMap({ $0 }) {
            XCTAssertEqual(profile.evidence.provenance, .inferred)
            XCTAssertFalse(profile.label.lowercased().contains("male"))
            XCTAssertEqual(profile.lowerShare + profile.midShare + profile.higherShare, 1, accuracy: 1e-9)
        }
        XCTAssertEqual(low?.lowerShare ?? 0, 1, accuracy: 1e-9)
        XCTAssertTrue(PitchProfileClassifier.disclaimer.contains("does not determine biological sex or gender"))
        let nearBoundary = PitchProfileClassifier.classify(voicedHz: hz(205), evidence: base)
        XCTAssertEqual(nearBoundary?.label, "Mid-frequency vocal profile")
        XCTAssertGreaterThan(high?.evidence.score ?? 0, nearBoundary?.evidence.score ?? 1)
        XCTAssertNil(PitchProfileClassifier.classify(voicedHz: [], evidence: base))
    }

    func testHarmonicLevelsAreRelativeToFundamental() {
        let rate = 12_000.0
        let analyzer = HarmonicAnalyzer(sampleRate: rate)
        let frame = tone(200, rate: rate, count: 1024, harmonics: [1, 0.5, 0.25])
        let result = analyzer.analyze(frame, f0: 200)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.levelsDB[0] ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(result?.levelsDB[1] ?? 0, -6.02, accuracy: 0.8)
        XCTAssertEqual(result?.levelsDB[2] ?? 0, -12.04, accuracy: 0.8)
        XCTAssertEqual(result?.h1h2 ?? 0, 6.02, accuracy: 0.8)
        let loud = tone(200, rate: rate, count: 1024, harmonics: [1, 2])
        XCTAssertEqual(analyzer.analyze(loud, f0: 200)?.levelsDB[1] ?? 0, 6.02, accuracy: 0.8)
    }

    func testFormantsOfSyntheticVowel() {
        let rate = 11_025.0
        let count = 4096
        var source = [Double](repeating: 0, count: count)
        let period = Int(rate / 120)
        for i in Swift.stride(from: 0, to: count, by: period) { source[i] = 1 }
        var signal = source
        for (f, bw) in [(700.0, 90.0), (1220.0, 110.0), (2600.0, 160.0)] {
            let r = exp(-Double.pi * bw / rate)
            let theta = 2 * Double.pi * f / rate
            let a1 = 2 * r * cos(theta), a2 = -r * r
            var y1 = 0.0, y2 = 0.0
            for i in 0..<count {
                let y = signal[i] + a1 * y1 + a2 * y2
                y2 = y1
                y1 = y
                signal[i] = y
            }
        }
        let peak = signal.map { abs($0) }.max() ?? 1
        let frame = signal.suffix(1024).map { Float($0 / peak) }
        let formants = FormantEstimator.estimate(Array(frame), sampleRate: rate)
        XCTAssertNotNil(formants)
        XCTAssertEqual(formants?[0] ?? 0, 700, accuracy: 700 * 0.12)
        XCTAssertEqual(formants?[1] ?? 0, 1220, accuracy: 1220 * 0.12)
    }

    private func separate(_ left: [Float], _ right: [Float], rate: Double) -> (separator: DSPStemSeparator, mix: [Float], stems: [StemKind: [Float]]) {
        let separator = DSPStemSeparator(sampleRate: rate)
        var mix: [Float] = []
        var stems: [StemKind: [Float]] = [:]
        left.withUnsafeBufferPointer { l in
            right.withUnsafeBufferPointer { r in
                separator.process(left: l.baseAddress!, right: r.baseAddress!, count: left.count) { hop in
                    mix.append(contentsOf: hop.mixLeft)
                    for (stem, block) in hop.stems { stems[stem, default: []].append(contentsOf: block.left) }
                }
            }
        }
        return (separator, mix, stems)
    }

    func testSeparatorStemsReconstructTheInput() {
        let rate = 48_000.0
        var generator = SystemRandomNumberGenerator()
        let count = Int(rate)
        let left = (0..<count).map { n in Float(0.2 * sin(2 * Double.pi * 440 * Double(n) / rate)) + Float.random(in: -0.05...0.05, using: &generator) }
        let right = left.map { $0 * 0.8 }
        let result = separate(left, right, rate: rate)
        let delay = result.separator.size - result.separator.hop
        var maxError: Float = 0
        for k in (result.separator.size * 2)..<result.mix.count {
            maxError = max(maxError, abs(result.mix[k] - left[k - delay]))
        }
        XCTAssertLessThan(maxError, 1e-3)
    }

    func testSeparatorRoutesCentredToneAndClicks() {
        let rate = 48_000.0
        let count = Int(rate)
        let toneSignal = tone(1000, rate: rate, count: count)
        let toneResult = separate(toneSignal, toneSignal, rate: rate)
        let energy: ([Float]) -> Float = { $0.reduce(0) { $0 + $1 * $1 } }
        let toneTotal = StemKind.separated.compactMap { toneResult.stems[$0] }.map(energy).reduce(0, +)
        XCTAssertGreaterThan(energy(toneResult.stems[.vocals] ?? []) / toneTotal, 0.7)

        var clicks = [Float](repeating: 0, count: count)
        for i in Swift.stride(from: 1000, to: count, by: 4800) { clicks[i] = 0.9 }
        let clickResult = separate(clicks, clicks, rate: rate)
        let clickTotal = StemKind.separated.compactMap { clickResult.stems[$0] }.map(energy).reduce(0, +)
        XCTAssertGreaterThan(energy(clickResult.stems[.drums] ?? []) / clickTotal, 0.6)
    }

    func testMaskingDetectsSharedBandsOnly() {
        let occupancy = FrequencyOccupancy(binWidth: 48_000.0 / 4096, bins: 2048, nyquist: 24_000)
        var low = [Float](repeating: 0, count: 2048)
        var high = [Float](repeating: 0, count: 2048)
        for k in 5..<40 { low[k] = 1 }
        for k in 300..<600 { high[k] = 1 }
        occupancy.accumulate(stem: .bass, power: low)
        occupancy.accumulate(stem: .other, power: low)
        occupancy.accumulate(stem: .vocals, power: high)
        let pairs = occupancy.masking(stems: [.bass, .other, .vocals], clarity: [:], seconds: 30)
        XCTAssertEqual(pairs.count, 1)
        XCTAssertEqual(pairs.first?.a, .bass)
        XCTAssertEqual(pairs.first?.b, .other)
        XCTAssertEqual(pairs.first?.level, "HIGH")
        XCTAssertEqual(pairs.first?.evidence.provenance, .inferred)
    }

    func testPercentileRank() {
        let values = (0..<100).map(Double.init)
        XCTAssertEqual(MusicMath.percentileRank(values, 99.5), 1.0, accuracy: 1e-9)
        XCTAssertEqual(MusicMath.percentileRank(values, 50), 0.5, accuracy: 1e-9)
        XCTAssertEqual(MusicMath.percentile(values, 0.9), 89.1, accuracy: 1e-9)
    }

    func testDecimatorPreservesLowFrequencyTone() {
        let decimator = StreamingDecimator(factor: 4)
        let input = tone(200, rate: 48_000, count: 48_000)
        var output: [Float] = []
        input.withUnsafeBufferPointer { decimator.process($0.baseAddress!, input.count, into: &output) }
        XCTAssertEqual(Double(output.count), 12_000, accuracy: 40)
        let tracker = YINPitchTracker(sampleRate: 12_000, range: 60...1400)
        let result = tracker.analyze(Array(output[2000..<(2000 + tracker.frameLength)]))
        XCTAssertEqual(result.f0, 200, accuracy: 0.5)
    }
}
