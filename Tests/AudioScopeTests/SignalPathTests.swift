// Copyright © 2026 Harinarayanan R. All rights reserved.

import XCTest
@testable import AudioScope

final class SignalPathTests: XCTestCase {
    private func node(_ id: String, _ rate: Double?) -> RatePathNode {
        RatePathNode(id: id, stage: id.uppercased(), name: id, rate: rate, depth: nil, channels: nil, provenance: rate == nil ? .unknown("not exposed") : .hal("test"))
    }

    func testHopsOnlyClaimWhatTheRatesSupport() {
        let nodes = [node("source", 44_100), node("app", nil), node("mix", 48_000), node("dac", 48_000)]
        let hops = ResamplingPath.hops(nodes, conversions: [])
        XCTAssertEqual(hops.count, 3)
        guard case .unknown = hops[0], case .unknown = hops[1], case .noRateChange = hops[2] else {
            return XCTFail("Unexpected hops \(hops.map(\.label))")
        }
        XCTAssertEqual(hops[2].label, "NO RATE CONVERSION")
    }

    func testDifferingRatesAreReportedAsResampled() {
        let hops = ResamplingPath.hops([node("mix", 48_000), node("dac", 96_000)], conversions: [])
        XCTAssertEqual(hops.first?.label, "RESAMPLED 48 → 96")
        XCTAssertEqual(hops.first?.confidence, .derived)
    }

    func testEvidencedConversionCarriesItsConfidence() {
        let conversion = Transformation(id: "src-hal", after: .coreAudio, title: "Resampled", evidence: "Client 44.1 kHz, device 48 kHz", confidence: .inferred, severity: .attention)
        let hops = ResamplingPath.hops([node("app", 44_100), node("mix", 48_000)], conversions: [conversion])
        XCTAssertEqual(hops.first?.confidence, .inferred)
        XCTAssertEqual(hops.first?.detail, "Client 44.1 kHz, device 48 kHz")
    }

    func testNothingClaimsBitPerfectDelivery() {
        let hops = ResamplingPath.hops([node("source", 48_000), node("app", 48_000), node("mix", 48_000), node("dac", 48_000)], conversions: [])
        for hop in hops {
            XCTAssertFalse(hop.label.lowercased().contains("bit-perfect"))
            XCTAssertFalse(hop.detail.lowercased().contains("bit-perfect"))
        }
        XCTAssertEqual(ResamplingPath.compact([node("source", 48_000), node("app", nil), node("dac", 96_000)]), "48 → ? → 96 kHz")
    }

    func testAnalysisRestartsAtTheNewCaptureRate() {
        XCTAssertEqual(MusicalAnalysisEngine.analysisFactor(for: 44_100), 1)
        XCTAssertEqual(MusicalAnalysisEngine.analysisFactor(for: 48_000), 1)
        XCTAssertEqual(MusicalAnalysisEngine.analysisFactor(for: 96_000), 2)
        XCTAssertEqual(MusicalAnalysisEngine.analysisFactor(for: 192_000), 4)
        let engine = MusicalAnalysisEngine()
        var rates: [(Double, Double)] = []
        let done = expectation(description: "snapshots")
        done.expectedFulfillmentCount = 3
        engine.onSnapshot = { s in
            guard s.active else { return }
            DispatchQueue.main.async {
                if rates.last?.0 != s.captureRate {
                    rates.append((s.captureRate, s.analysisRate))
                    done.fulfill()
                }
            }
        }
        engine.configure(captureRate: 44_100, title: nil, artist: nil)
        engine.configure(captureRate: 96_000, title: nil, artist: nil)
        engine.configure(captureRate: 48_000, title: nil, artist: nil)
        wait(for: [done], timeout: 5)
        engine.stop()
        XCTAssertEqual(rates.map(\.0), [44_100, 96_000, 48_000])
        XCTAssertEqual(rates.map(\.1), [44_100, 48_000, 48_000])
    }
}
