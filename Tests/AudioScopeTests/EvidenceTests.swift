// Copyright © 2026 Harinarayanan R. All rights reserved.

import XCTest
@testable import AudioScope

final class EvidenceTests: XCTestCase {
    func testNoScoreWithoutCalculatedFactors() {
        let e = Evidence(.derived, algorithm: "a", input: "i", window: "w", samples: 500, minimumSamples: 10)
        XCTAssertNil(e.score)
        XCTAssertNil(e.scoreText)
        XCTAssertFalse(e.tag.contains("%"))
    }

    func testNoScoreWhenSamplesInsufficient() {
        let e = Evidence(.derived, algorithm: "a", input: "i", window: "w", samples: 5, minimumSamples: 10, factors: [EvidenceFactor("x", 1, "")])
        XCTAssertNil(e.score)
        XCTAssertEqual(e.grade, .insufficient)
        XCTAssertEqual(e.tag, "DERIVED · INSUFFICIENT DATA")
    }

    func testUnknownAndMeasuredCarryNoScore() {
        XCTAssertNil(Evidence.unknown("none").score)
        XCTAssertEqual(Evidence.unknown("none").tag, "INSUFFICIENT DATA")
        XCTAssertNil(Evidence.measured("m", input: "i", window: "w", samples: 10).score)
        XCTAssertEqual(Evidence.unobservable("x").grade, .unobservable)
    }

    func testScoreIsGeometricMeanOfFactors() throws {
        let e = Evidence(.inferred, algorithm: "a", input: "i", window: "w", samples: 100, minimumSamples: 10, factors: [EvidenceFactor("a", 0.81, ""), EvidenceFactor("b", 0.25, "")])
        XCTAssertEqual(try XCTUnwrap(e.score), 0.45, accuracy: 1e-9)
        XCTAssertEqual(e.grade, .low)
        XCTAssertEqual(e.tag, "INFERRED · LOW EVIDENCE")
    }

    func testWeakFactorDominates() throws {
        let e = Evidence(.derived, algorithm: "a", input: "i", window: "w", samples: 100, factors: [EvidenceFactor("a", 1, ""), EvidenceFactor("b", 1, ""), EvidenceFactor("c", 0, "")])
        XCTAssertLessThan(try XCTUnwrap(e.score), 0.25)
    }

    func testFactorFunctions() {
        XCTAssertEqual(EvidenceFactor.pitchConfidence(0.7).value, 0, accuracy: 1e-9)
        XCTAssertEqual(EvidenceFactor.pitchConfidence(1).value, 1, accuracy: 1e-9)
        XCTAssertEqual(EvidenceFactor.voicedCoverage(0.6).value, 1, accuracy: 1e-9)
        XCTAssertEqual(EvidenceFactor.harmonicClarity(hnrDB: 3).value, 0, accuracy: 1e-9)
        XCTAssertEqual(EvidenceFactor.frames(0, target: 100).value, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(EvidenceFactor.frames(300, target: 100).value, 0.9)
        XCTAssertEqual(EvidenceFactor("nan", .nan, "").value, 0)
    }

    func testEmptyMetricValueDropsScore() {
        let e = Evidence(.derived, algorithm: "a", input: "i", window: "w", samples: 100, factors: [EvidenceFactor("a", 1, "")])
        let metric = MusicalMetric("x", nil, e)
        XCTAssertEqual(metric.value, "—")
        XCTAssertNil(metric.evidence.score)
    }
}
