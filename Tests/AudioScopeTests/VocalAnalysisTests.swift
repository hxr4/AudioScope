// Copyright © 2026 Harinarayanan R. All rights reserved.

import XCTest
@testable import AudioScope

final class VocalAnalysisTests: XCTestCase {
    private let fps = 100.0

    private func feed(_ analyzer: VocalAnalyzer, seconds: Double, from start: Double = 0, confidence: Double = 0.95, contour: (Double) -> (hz: Double, level: Float)) {
        let frames = Int(seconds * fps)
        let first = Int((start * fps).rounded())
        for i in first..<(first + frames) {
            let t = Double(i) / fps
            let value = contour(t)
            analyzer.add(
                frame: PitchFrame(time: t, f0: value.hz, confidence: value.hz > 0 ? confidence : 0.2, aperiodicity: 0.05, levelDB: value.level, voiced: value.hz > 0),
                harmonics: nil,
                formants: nil
            )
        }
    }

    private func hz(_ midi: Double) -> Double { MusicMath.hz(midi: midi) }

    func testSingleOutlierFrameCannotSetSustainedOrConfirmedExtreme() throws {
        let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
        feed(analyzer, seconds: 20) { t in
            if abs(t - 10.25) < 0.005 { return (1000, -20) }
            return (Int(t / 0.5) % 2 == 0 ? self.hz(57) : self.hz(60), -20)
        }
        let pitch = try XCTUnwrap(analyzer.summarize().pitch)
        let sustained = try XCTUnwrap(pitch.range(.sustained)?.high)
        let confirmed = try XCTUnwrap(pitch.range(.confirmed)?.high)
        XCTAssertEqual(MusicMath.midi(sustained.hz), 60, accuracy: 0.5)
        XCTAssertEqual(MusicMath.midi(confirmed.hz), 60, accuracy: 0.5)
        XCTAssertLessThan(try XCTUnwrap(pitch.range(.detected)?.high).hz, 500)
    }

    func testConfirmationRequiresRepetitionOrALongConfidentNote() throws {
        let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
        feed(analyzer, seconds: 20) { t in
            if t >= 12 && t < 12.5 { return (self.hz(69), -20) }
            return (Int(t / 0.5) % 2 == 0 ? self.hz(57) : self.hz(60), -20)
        }
        var pitch = try XCTUnwrap(analyzer.summarize().pitch)
        XCTAssertEqual(MusicMath.midi(try XCTUnwrap(pitch.range(.sustained)?.high).hz), 69, accuracy: 0.5)
        XCTAssertEqual(MusicMath.midi(try XCTUnwrap(pitch.range(.confirmed)?.high).hz), 60, accuracy: 0.5)

        feed(analyzer, seconds: 1.5, from: 20) { _ in (self.hz(69), -20) }
        feed(analyzer, seconds: 1, from: 21.5) { _ in (self.hz(57), -20) }
        pitch = try XCTUnwrap(analyzer.summarize().pitch)
        XCTAssertEqual(MusicMath.midi(try XCTUnwrap(pitch.range(.confirmed)?.high).hz), 69, accuracy: 0.5)
    }

    func testVibratoIsRejectedWhenPitchTrackingIsUnstable() {
        func vibrato(glitch: Bool) -> VocalAnalyzer.ValidatedVibrato {
            let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
            feed(analyzer, seconds: 3) { t in
                var midi = 60 + 0.5 * sin(2 * Double.pi * 5.5 * t)
                if glitch && Int((t * self.fps).rounded()) % 40 == 20 { midi += 1.5 }
                return (self.hz(midi), -20)
            }
            let notes = NoteSegmenter.segment(analyzer.samples, fps: fps).notes
            return analyzer.validatedVibrato(notes: notes)
        }
        let clean = vibrato(glitch: false)
        XCTAssertEqual(clean.accepted.count, 1)
        XCTAssertEqual(clean.accepted.first?.measurement.rate ?? 0, 5.5, accuracy: 0.4)
        let unstable = vibrato(glitch: true)
        XCTAssertTrue(unstable.accepted.isEmpty)
        XCTAssertGreaterThan(unstable.rejectedUnstable, 0)
    }

    func testLiveVibratoWindowReportsMissingVoicedMaterial() {
        let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
        feed(analyzer, seconds: 5) { t in (self.hz(60 + 0.5 * sin(2 * Double.pi * 5.5 * t)), -20) }
        XCTAssertEqual(analyzer.liveVibrato().state, .detected)
        feed(analyzer, seconds: 5, from: 5) { _ in (0, -90) }
        let live = analyzer.liveVibrato()
        XCTAssertEqual(live.state, .noVoiced)
        XCTAssertEqual(live.detail, "No voiced material in current 4.0 s window")
        XCTAssertNil(live.rate)
        XCTAssertNil(live.evidence.score)
    }

    func testEventsWaitForFifteenVoicedSecondsAndCarryTheirEvidence() {
        let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
        let leap: (Double) -> (hz: Double, level: Float) = { t in (Int(t / 0.6) % 2 == 0 ? self.hz(57) : self.hz(66), -20) }
        feed(analyzer, seconds: 12, contour: leap)
        XCTAssertTrue(analyzer.summarize().events.isEmpty)
        feed(analyzer, seconds: 20, from: 12, contour: leap)
        let events = analyzer.summarize().events.filter { $0.kind == .largeInterval }
        XCTAssertFalse(events.isEmpty)
        for event in events {
            XCTAssertEqual(abs(event.interval ?? 0), 9, accuracy: 0.8)
            XCTAssertNotNil(event.pitchBefore)
            XCTAssertNotNil(event.pitchAfter)
            XCTAssertNotNil(event.rate)
            XCTAssertFalse(event.threshold.isEmpty)
            XCTAssertNotNil(event.evidence.score)
        }
    }

    func testLowConfidenceNotesProduceNoPitchEvents() {
        let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
        feed(analyzer, seconds: 30, confidence: 0.8) { t in (Int(t / 0.6) % 2 == 0 ? self.hz(57) : self.hz(66), -20) }
        XCTAssertTrue(analyzer.summarize().events.filter { $0.kind == .largeInterval || $0.kind == .rapidTransition }.isEmpty)
    }

    func testDynamicEventsIgnoreNoteOnsetsAfterSilence() {
        let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
        feed(analyzer, seconds: 40) { t in
            t.truncatingRemainder(dividingBy: 1.2) < 0.6 ? (self.hz(57), -20) : (0, -90)
        }
        XCTAssertTrue(analyzer.summarize().events.filter { $0.kind == .dynamicRise || $0.kind == .dynamicFall }.isEmpty)
    }

    func testDynamicEventOnSustainedVoicedLevelJump() throws {
        let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
        feed(analyzer, seconds: 30) { t in (self.hz(57), t < 20 ? -40 : -18) }
        let rise = try XCTUnwrap(analyzer.summarize().events.first { $0.kind == .dynamicRise })
        XCTAssertEqual(rise.time, 19.6, accuracy: 0.6)
        XCTAssertEqual(rise.peakLevel ?? 0, -18, accuracy: 1)
    }

    func testHarmonicMeasuresUseTheFundamentalAsReference() throws {
        let measures = HarmonicMeasures(levelsDB: [0, -6, -12, -18, -24, -30, -36, -42])
        XCTAssertEqual(measures.decay, -6, accuracy: 1e-9)
        XCTAssertEqual(measures.density, 4)
        let upper = [-6.0, -12, -18, -24, -30, -36, -42].map { pow(10, $0 / 10) }.reduce(0, +)
        XCTAssertEqual(measures.richnessDB, 10 * log10(upper), accuracy: 1e-9)
        XCTAssertLessThan(try XCTUnwrap(measures.oddEvenDB), 0)
        let strongSecond = HarmonicMeasures(levelsDB: [0, 5.1, -10, -20])
        XCTAssertGreaterThan(strongSecond.richnessDB, 0)
    }

    func testProfileNeverUsesSexOrGenderLabels() {
        for median in stride(from: 80.0, through: 900, by: 20) {
            let label = PitchProfileClassifier.label(medianHz: median).lowercased()
            for word in ["male", "female", "man", "woman", "gender", "sex"] {
                XCTAssertFalse(label.contains(word), label)
            }
        }
    }

    func testStemLabellingForDSPSeparation() {
        let info = SeparatorInfo(kind: .dsp, name: "DSP estimate", method: "", model: nil, modelVersion: nil, latencySeconds: 0.1)
        XCTAssertEqual(info.stemLabel, "ESTIMATED STEM · DSP separation · Confidence limited")
        XCTAssertFalse(StemKind.fullMix.isEstimated)
        for stem in StemKind.separated { XCTAssertTrue(stem.isEstimated) }
        XCTAssertEqual(StemKind.drums.workspace, .percussive)
        XCTAssertFalse(StemKind.drums.isPitched)
    }

    func testMetricsWithoutValuesNeverShowAScore() {
        let analyzer = VocalAnalyzer(source: .vocals, fps: fps)
        feed(analyzer, seconds: 0.5) { _ in (self.hz(57), -20) }
        let summary = analyzer.summarize()
        XCTAssertNil(summary.pitch)
        XCTAssertEqual(summary.pitchEvidence.grade, .insufficient)
        XCTAssertNil(summary.pitchEvidence.score)
    }
}
