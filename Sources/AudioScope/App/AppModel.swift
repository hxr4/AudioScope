// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import CoreAudio
import Foundation
import Observation

enum Screen: String, CaseIterable, Identifiable {
    case dashboard
    case trace
    case device
    case signal
    case music
    case sources
    case sessions
    case log

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: return "Dashboard"
        case .trace: return "Trace"
        case .device: return "Device"
        case .signal: return "Signal"
        case .music: return "Music"
        case .sources: return "Sources"
        case .sessions: return "Sessions"
        case .log: return "Event Log"
        }
    }

    var key: Character {
        switch self {
        case .dashboard: return "1"
        case .trace: return "2"
        case .device: return "3"
        case .signal: return "4"
        case .music: return "5"
        case .sources: return "6"
        case .sessions: return "7"
        case .log: return "8"
        }
    }
}

@Observable
final class AppModel {
    let log = EventLog()
    let devices = DeviceMonitor()
    let processes: ProcessMonitor
    let control = DeviceControl()
    let capture = CaptureController()
    let bridge = TelemetryBridge()
    let sessions = SessionController()
    let musical = MusicalAnalysisController()
    let nowPlaying: NowPlayingHub

    var screen: Screen = .dashboard
    var focusedItemID: String?
    var selectedDeviceID: AudioObjectID?
    var selectedStage: StageID = .source
    var autoStartCapture: Bool {
        didSet { UserDefaults.standard.set(autoStartCapture, forKey: "capture.autostart") }
    }

    @ObservationIgnored private var started = false
    @ObservationIgnored private var restartWork: DispatchWorkItem?
    @ObservationIgnored private var transformTimer: Timer?
    @ObservationIgnored private var knownTransformations = Set<String>()
    @ObservationIgnored private var idleTargetSince: Date?

    init() {
        let processes = ProcessMonitor()
        self.processes = processes
        nowPlaying = NowPlayingHub(processes: processes)
        autoStartCapture = UserDefaults.standard.object(forKey: "capture.autostart") as? Bool ?? true
    }

    func start() {
        guard !started else { return }
        started = true
        let post: (EventDraft) -> Void = { [weak self] draft in self?.log.post(draft) }
        devices.onEvent = post
        processes.onEvent = post
        control.onEvent = post
        capture.onEvent = post
        bridge.onEvent = post
        sessions.onEvent = post
        nowPlaying.onEvent = post

        log.onPost = { [weak self] event in self?.sessions.record(event) }
        capture.onSnapshot = { [weak self] snapshot in
            guard let self else { return }
            self.sessions.record(snapshot: snapshot, device: self.devices.device(uid: self.capture.deviceUID))
        }
        sessions.beginLoudness = { [weak self] in self?.capture.beginSessionLoudness() }
        sessions.endLoudness = { [weak self] in self?.capture.endSessionLoudness() ?? (nil, nil) }

        devices.onDefaultOutputChanged = { [weak self] _ in
            guard let self, self.capture.isRunning || self.autoStartCapture else { return }
            self.scheduleCaptureRestart(reason: "Default output changed")
        }
        devices.onFormatChanged = { [weak self] device in
            guard let self, self.capture.isRunning, self.capture.deviceUID == device.uid else { return }
            self.scheduleCaptureRestart(reason: "Device format changed")
        }

        capture.setMusicRing(musical.engine.inputRing)
        capture.onFormat = { [weak self] format in
            guard let self else { return }
            self.musical.captureStarted(rate: format.sampleRate, title: self.focusedItem.map { "\($0.displayTitle)\($0.artist.map { " — \($0)" } ?? "")" })
        }
        capture.onStopped = { [weak self] in self?.musical.captureStopped() }

        bridge.onMessage = { [weak self] message in self?.nowPlaying.ingest(message) }
        bridge.onDisconnect = { [weak self] producer in self?.nowPlaying.producerDisconnected(producer.name) }

        devices.start()
        processes.start()
        nowPlaying.start()
        bridge.start()
        sessions.loadIndex()
        selectedDeviceID = devices.defaultOutputID

        if autoStartCapture {
            startCapture(.systemMix)
        }

        transformTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.trackTransformations()
            self?.checkIsolatedTarget()
            self?.followTrack()
        }
    }

    var focusedItem: NowPlayingItem? {
        nowPlaying.item(id: focusedItemID) ?? nowPlaying.primary
    }

    var pipeline: Pipeline {
        PipelineBuilder.build(PipelineInputs(
            item: focusedItem,
            clients: processes.clients,
            devices: devices.devices,
            device: devices.defaultDevice,
            captureRunning: capture.isRunning,
            captureTarget: capture.target,
            tapFormat: capture.format,
            reportedTapFormat: capture.reportedTapFormat,
            analysis: capture.snapshot
        ))
    }

    func startCapture(_ target: CaptureTarget) {
        guard let device = devices.defaultDevice else {
            log.post(EventDraft(kind: .capture, tag: .capture, title: "Capture not started", detail: "No default output device", confidence: .direct))
            return
        }
        capture.start(target: target, device: device)
    }

    func toggleCapture() {
        if capture.isRunning {
            capture.stop(reason: "Stopped by user")
        } else {
            startCapture(capture.target)
        }
    }

    private func followTrack() {
        let item = nowPlaying.items.first { $0.state == .playing }
        let key = item.map { "\($0.id)|\($0.trackKey)" }
        guard let key else { return }
        musical.trackChanged(key: key, title: item.map { "\($0.displayTitle)\($0.artist.map { " — \($0)" } ?? "")" })
    }

    var isolatedTargetIdle: Bool {
        guard case .process(let objectID, _, _) = capture.target, capture.isRunning else { return false }
        let tapped = processes.clients.first { $0.id == objectID }
        return tapped?.isRunningOutput != true
    }

    func tapSystemMix() {
        startCapture(.systemMix)
    }

    private func checkIsolatedTarget() {
        guard case .process(_, _, let name) = capture.target, capture.isRunning, isolatedTargetIdle else {
            idleTargetSince = nil
            return
        }
        let others = processes.activeOutputClients
        guard !others.isEmpty else {
            idleTargetSince = nil
            return
        }
        let since = idleTargetSince ?? Date()
        idleTargetSince = since
        guard Date().timeIntervalSince(since) >= 5 else { return }
        idleTargetSince = nil
        let playing = Array(Set(others.map(\.appName))).sorted().joined(separator: ", ")
        log.post(EventDraft(
            kind: .capture,
            tag: .capture,
            title: "Tap returned to system mix",
            detail: "\(name) has not been running output for 5 s while \(playing) is",
            confidence: .direct
        ))
        startCapture(.systemMix)
    }

    func analyze(client: AudioClient) {
        startCapture(.process(objectID: client.id, pid: client.pid, name: client.appName))
        screen = .signal
    }

    func toggleRecording() {
        if sessions.isRecording {
            sessions.stop()
        } else {
            sessions.start(context: contextEvents())
        }
    }

    private func contextEvents() -> [AudioEvent] {
        var context: [AudioEvent] = []
        let now = Date()
        if let device = devices.defaultDevice {
            context.append(AudioEvent(id: UUID(), time: now, kind: .device, tag: .deviceState, title: "Output device = \(device.name)", detail: "\(device.transportName) · \(device.formatSummary)", confidence: .direct, coalesceKey: nil))
        }
        for item in nowPlaying.items where item.state == .playing {
            var detail = item.appName
            if let format = item.formatSummary { detail += " · \(format)" }
            context.append(AudioEvent(id: UUID(), time: now, kind: .track, tag: .trackChanged, title: item.displayTitle + (item.artist.map { " — \($0)" } ?? ""), detail: detail, confidence: item.metadata.confidence, coalesceKey: nil))
        }
        for client in processes.activeOutputClients {
            context.append(AudioEvent(id: UUID(), time: now, kind: .source, tag: .outputStarted, title: "\(client.appName) audio output started", detail: "Already running when recording began", confidence: .direct, coalesceKey: nil))
        }
        return context
    }

    private func scheduleCaptureRestart(reason: String, attempt: Int = 1) {
        restartWork?.cancel()
        let target = capture.target
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            var resolved = target
            if case .process(let objectID, _, _) = target, !self.processes.clients.contains(where: { $0.id == objectID }) {
                resolved = .systemMix
            }
            self.capture.onStarted = { [weak self] in
                guard let self else { return }
                self.capture.onStarted = nil
                if self.capture.isRunning {
                    self.log.post(EventDraft(kind: .capture, tag: .capture, title: "Capture re-armed", detail: attempt > 1 ? "\(reason) · attempt \(attempt)" : reason, confidence: .direct))
                } else if attempt < 5 {
                    self.scheduleCaptureRestart(reason: reason, attempt: attempt + 1)
                }
            }
            self.startCapture(resolved)
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 * Double(attempt), execute: work)
    }

    private func trackTransformations() {
        let current = pipeline.transformations
        let ids = Set(current.map(\.id))
        for transformation in current where !knownTransformations.contains(transformation.id) {
            guard transformation.id != "overs", transformation.id != "clipped-runs" else { continue }
            log.post(EventDraft(
                kind: .transform,
                tag: .transformDetected,
                title: transformation.title,
                detail: transformation.evidence,
                confidence: transformation.confidence,
                coalesceKey: "transform.\(transformation.id)"
            ))
        }
        knownTransformations = ids
    }

    var menuBarTitle: String {
        guard let device = devices.defaultDevice else { return "AudioScope" }
        return device.menuSummary
    }
}
