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
    private(set) var deviceUID: String?
    private(set) var deviceName: String?
    private(set) var startedAt: Date?
    private(set) var snapshot = AnalysisSnapshot.empty
    private(set) var settings = AnalyzerSettings()

    @ObservationIgnored var onEvent: ((EventDraft) -> Void)?
    @ObservationIgnored var onSnapshot: ((AnalysisSnapshot) -> Void)?
    @ObservationIgnored private let tap = TapCapture()
    @ObservationIgnored private let analyzer = SignalAnalyzer()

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
        state == .running && snapshot.levels.silentSeconds > 3
    }

    func start(target: CaptureTarget, device: DeviceSnapshot) {
        analyzer.detach()
        tap.stop()
        do {
            let format = try tap.start(target: target, outputUID: device.uid)
            self.target = target
            self.format = format
            deviceUID = device.uid
            deviceName = device.name
            startedAt = Date()
            snapshot = .empty
            analyzer.apply(settings)
            analyzer.attach(ring: tap.ring, sampleRate: format.sampleRate)
            state = .running
            onEvent?(EventDraft(
                kind: .capture,
                tag: .capture,
                title: "Capture started: \(target.label)",
                detail: "\(format.compact) · \(format.layoutLabel) · via \(device.name)",
                confidence: .direct
            ))
        } catch {
            self.target = target
            format = nil
            state = .failed(String(describing: error))
            onEvent?(EventDraft(kind: .capture, tag: .capture, title: "Capture failed", detail: String(describing: error), confidence: .direct))
        }
    }

    func stop(reason: String? = nil) {
        let wasRunning = state == .running
        analyzer.detach()
        tap.stop()
        state = .idle
        format = nil
        snapshot = .empty
        if wasRunning {
            onEvent?(EventDraft(kind: .capture, tag: .capture, title: "Capture stopped", detail: reason, confidence: .direct))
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
