// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation
import Observation

@Observable
final class CaptureController {
    enum State: Equatable {
        case idle
        case running
        case failed(String)

        var label: String {
            switch self {
            case .idle: return "Stopped"
            case .running: return "Running"
            case .failed: return "Failed"
            }
        }
    }

    private(set) var state: State = .idle
    private(set) var target: CaptureTarget = .systemMix
    private(set) var format: StreamFormat?
    private(set) var reportedTapFormat: StreamFormat?
    private(set) var deviceUID: String?
    private(set) var deviceName: String?
    private(set) var startedAt: Date?
    private(set) var snapshot = AnalysisSnapshot.empty
    private(set) var settings = AnalyzerSettings()

    @ObservationIgnored var onEvent: ((EventDraft) -> Void)?
    @ObservationIgnored var onSnapshot: ((AnalysisSnapshot) -> Void)?
    @ObservationIgnored private let tap = TapCapture()
    @ObservationIgnored private let analyzer = SignalAnalyzer()
    @ObservationIgnored private let controlQueue = DispatchQueue(label: "in.hariforreal.audioscope.capture-control", qos: .userInitiated)
    @ObservationIgnored var onStarted: (() -> Void)?
    @ObservationIgnored var onFormat: ((StreamFormat) -> Void)?
    @ObservationIgnored var onStopped: (() -> Void)?

    func setMusicRing(_ ring: OpaquePointer?) {
        analyzer.setMusicRing(ring)
    }

    init() {
        analyzer.onSnapshot = { [weak self] snapshot in
            DispatchQueue.main.async {
                guard let self, self.state == .running else { return }
                self.snapshot = snapshot
                self.onSnapshot?(snapshot)
            }
        }
        analyzer.onSignalEvent = { [weak self] draft in
            DispatchQueue.main.async {
                self?.onEvent?(draft)
            }
        }
    }

    var isRunning: Bool { state == .running }

    var probablyMissingPermission: Bool {
        guard state == .running else { return false }
        if snapshot.levels.silentSeconds > 3 { return true }
        guard let startedAt else { return false }
        return Date().timeIntervalSince(startedAt) > 4 && snapshot.framesAnalysed == 0
    }

    private(set) var starting = false

    func start(target: CaptureTarget, device: DeviceSnapshot) {
        starting = true
        self.target = target
        let settings = self.settings
        let tap = self.tap
        let analyzer = self.analyzer
        controlQueue.async { [weak self] in
            analyzer.detach()
            tap.stop()
            let result: Result<StreamFormat, Error>
            do {
                let format = try tap.start(target: target, outputUID: device.uid)
                analyzer.apply(settings)
                analyzer.attach(ring: tap.ring, sampleRate: format.sampleRate)
                result = .success(format)
            } catch {
                result = .failure(error)
            }
            let reported = tap.reportedTapFormat
            DispatchQueue.main.async {
                self?.finishStart(result, reported: reported, target: target, device: device)
            }
        }
    }

    private func finishStart(_ result: Result<StreamFormat, Error>, reported: StreamFormat?, target: CaptureTarget, device: DeviceSnapshot) {
        starting = false
        switch result {
        case .success(let format):
            self.format = format
            reportedTapFormat = reported
            deviceUID = device.uid
            deviceName = device.name
            startedAt = Date()
            snapshot = .empty
            state = .running
            onFormat?(format)
            let note = reported.map { abs($0.sampleRate - format.sampleRate) > 0.5 ? " · tap object reports \(Fmt.rate($0.sampleRate) ?? "")" : "" } ?? ""
            onEvent?(EventDraft(
                kind: .capture,
                tag: .capture,
                title: "Capture started: \(target.label)",
                detail: "\(format.compact) · \(format.layoutLabel) · via \(device.name)\(note)",
                confidence: .direct
            ))
        case .failure(let error):
            format = nil
            reportedTapFormat = nil
            state = .failed(String(describing: error))
            onEvent?(EventDraft(kind: .capture, tag: .capture, title: "Capture failed", detail: String(describing: error), confidence: .direct))
        }
        onStarted?()
    }

    func stop(reason: String? = nil) {
        let wasRunning = state == .running
        state = .idle
        format = nil
        reportedTapFormat = nil
        snapshot = .empty
        let tap = self.tap
        let analyzer = self.analyzer
        controlQueue.async {
            analyzer.detach()
            tap.stop()
        }
        if wasRunning {
            onEvent?(EventDraft(kind: .capture, tag: .capture, title: "Capture stopped", detail: reason, confidence: .direct))
            onStopped?()
        }
    }

    func update(_ settings: AnalyzerSettings) {
        self.settings = settings
        analyzer.apply(settings)
    }

    func resetStatistics() {
        analyzer.resetStatistics()
    }

    func beginSessionLoudness() {
        analyzer.beginSession()
    }

    func endSessionLoudness() -> (integrated: Float?, range: Float?) {
        analyzer.endSession()
    }
}
