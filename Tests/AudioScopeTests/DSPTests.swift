// Copyright © 2026 Harinarayanan R. All rights reserved.

import XCTest
@testable import AudioScope

final class DSPTests: XCTestCase {
    private func sine(frequency: Double, amplitude: Float, rate: Double, count: Int, phase: Double = 0) -> [Float] {
        (0..<count).map { n in amplitude * Float(sin(2 * Double.pi * frequency * Double(n) / rate + phase)) }
    }

    func testKWeightingMatchesBS1770At48k() {
        let c = LoudnessMeter.kWeightingCoefficients(sampleRate: 48_000)
        let expected = [
            1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585,
            1.0, -2.0, 1.0, -1.99004745483398, 0.99007225036621
        ]
        for (a, b) in zip(c, expected) {
            XCTAssertEqual(a, b, accuracy: 1e-5)
        }
    }

    func testLoudnessOfStereoSineAtMinus20() {
        let rate = 48_000.0
        let meter = LoudnessMeter(sampleRate: rate, maxChunk: 4800)
        let amplitude = Float(pow(10, -20.0 / 20))
        let signal = sine(frequency: 997, amplitude: amplitude, rate: rate, count: Int(rate) * 5)
        signal.withUnsafeBufferPointer { p in
            var offset = 0
            while offset < signal.count {
                let n = min(4800, signal.count - offset)
                meter.process(p.baseAddress! + offset, p.baseAddress! + offset, n)
                offset += n
            }
        }
        XCTAssertNotNil(meter.momentary)
        XCTAssertEqual(meter.momentary ?? 0, -20, accuracy: 0.1)
    }

    func testFullScaleSineReadsZeroDBInSpectrum() {
        let rate = 48_000.0
        let size = 8192
        let analyzer = SpectrumAnalyzer(size: size, sampleRate: rate)
        let bin = 512
        let frequency = Double(bin) * rate / Double(size)
        let signal = sine(frequency: frequency, amplitude: 1, rate: rate, count: size)
        signal.withUnsafeBufferPointer { p in
            analyzer.analyze(left: p.baseAddress!, right: p.baseAddress!, averaging: 0)
        }
        let level = 10 * log10(analyzer.averaged[bin])
        XCTAssertEqual(level, 0, accuracy: 0.05)
        let peak = analyzer.peak()
        XCTAssertEqual(peak?.frequency ?? 0, frequency, accuracy: 0.5)
    }

    func testTruePeakFindsInterSamplePeak() {
        let rate = 48_000.0
        let meter = TruePeakMeter(maxChunk: 4096, sampleRate: rate)
        let signal = sine(frequency: rate / 4, amplitude: 1, rate: rate, count: 4096, phase: Double.pi / 4)
        var samplePeak: Float = 0
        for v in signal { samplePeak = max(samplePeak, abs(v)) }
        XCTAssertEqual(20 * log10(samplePeak), -3.01, accuracy: 0.05)
        signal.withUnsafeBufferPointer { p in
            meter.process(p.baseAddress!, p.baseAddress!, signal.count)
        }
        XCTAssertGreaterThan(meter.maxL, -0.6)
        XCTAssertLessThan(meter.maxL, 0.3)
    }

    func testRMSOfFullScaleSine() {
        let rate = 48_000.0
        let tracker = LevelTracker(sampleRate: rate)
        let meter = TruePeakMeter(maxChunk: 48_000, sampleRate: rate)
        let signal = sine(frequency: 1000, amplitude: 1, rate: rate, count: 24_000)
        signal.withUnsafeBufferPointer { p in
            tracker.process(p.baseAddress!, p.baseAddress!, signal.count)
        }
        let readout = tracker.readout(truePeak: meter)
        XCTAssertEqual(readout.rmsL, -3.01, accuracy: 0.05)
        XCTAssertEqual(readout.correlation ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(readout.overs, 0)
    }

    func testRateFormatting() {
        XCTAssertEqual(Fmt.rate(44_100), "44.1 kHz")
        XCTAssertEqual(Fmt.rate(96_000), "96 kHz")
        XCTAssertEqual(Fmt.rate(176_400), "176.4 kHz")
        XCTAssertEqual(Fmt.rateTransition(48_000, 44_100), "48 → 44.1 kHz")
    }

    func testTelemetryMessageParsesSpecExample() {
        let json: [String: Any] = [
            "source": "youtube", "codec": "opus", "bitrate": 515000, "sampleRate": 48000,
            "mixRate": 44100, "channels": 2, "title": "t", "playbackState": "playing"
        ]
        let message = TelemetryMessage(json: json, peerPID: 42)
        XCTAssertEqual(message?.producer, "forge")
        XCTAssertEqual(message?.sampleRate, 48000)
        XCTAssertEqual(message?.mixRate, 44100)
        XCTAssertEqual(message?.pid, 42)
    }

    func testYouTubeCodecParsing() {
        let parsed = YouTubeFormats.parseAudio("vp09.00.51.08 (399) / opus (251)")
        XCTAssertEqual(parsed?.codecName, "opus")
        XCTAssertEqual(parsed?.itag, 251)
    }
}
