// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreAudio
import XCTest
@testable import AudioScope

final class HardwareRateTests: XCTestCase {
    private var originalRate: Double?
    private var deviceID: AudioObjectID?

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AUDIOSCOPE_HARDWARE_TESTS"] == "1", "Set AUDIOSCOPE_HARDWARE_TESTS=1 to switch the real output device's sample rate")
        deviceID = DeviceInspector.defaultOutputID()
        originalRate = deviceID.flatMap { $0.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0)) }
    }

    override func tearDownWithError() throws {
        guard let deviceID, let originalRate, let snapshot = snapshot(deviceID) else { return }
        let control = DeviceControl()
        control.setSampleRate(originalRate, on: snapshot)
        wait(for: control)
    }

    private func snapshot(_ id: AudioObjectID) -> DeviceSnapshot? {
        DeviceInspector.snapshot(id, defaultOutput: DeviceInspector.defaultOutputID(), defaultSystem: DeviceInspector.defaultSystemOutputID())
    }

    private func wait(for control: DeviceControl, timeout: TimeInterval = 6) {
        let deadline = Date().addingTimeInterval(timeout)
        while control.pending != nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    func testRequestedRateIsAppliedAndReadBackFromTheHAL() throws {
        let id = try XCTUnwrap(deviceID, "No default output device")
        let device = try XCTUnwrap(snapshot(id))
        let targets = [44_100.0, 48_000, 96_000].filter { rate in device.availableRates.contains { $0.contains(rate) } }
        try XCTSkipIf(targets.count < 2, "\(device.name) offers fewer than two of 44.1, 48 and 96 kHz")
        try XCTSkipUnless(device.nominalRateSettable, "\(device.name) reports its nominal rate as read-only")
        for rate in targets {
            let control = DeviceControl()
            let fresh = try XCTUnwrap(snapshot(id))
            control.setSampleRate(rate, on: fresh)
            wait(for: control)
            XCTAssertNil(control.pending, "No confirmation for \(rate) Hz")
            XCTAssertEqual(control.lastOutcome?.succeeded, true, control.lastOutcome?.message ?? "no outcome")
            let applied = try XCTUnwrap(id.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0)))
            XCTAssertEqual(applied, rate, accuracy: 0.5)
            let record = try XCTUnwrap(control.record)
            XCTAssertEqual(record.requested, Fmt.rate(rate))
            XCTAssertEqual(record.applied, Fmt.rate(rate))
            XCTAssertTrue(record.verified)
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        }
    }
}
