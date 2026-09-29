// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreAudio
import Foundation
import Observation

@Observable
final class DeviceMonitor {
    private(set) var devices: [DeviceSnapshot] = []
    private(set) var defaultOutputID: AudioObjectID?
    private(set) var lastUpdate = Date()

    @ObservationIgnored var onEvent: ((EventDraft) -> Void)?
    @ObservationIgnored var onDefaultOutputChanged: ((DeviceSnapshot?) -> Void)?
    @ObservationIgnored var onFormatChanged: ((DeviceSnapshot) -> Void)?

    @ObservationIgnored private var systemListeners: [PropertyListener] = []
    @ObservationIgnored private var deviceListeners: [AudioObjectID: [PropertyListener]] = [:]
    @ObservationIgnored private var listenedStreams: [AudioObjectID: [AudioStreamID]] = [:]
    @ObservationIgnored private var pending = Set<AudioObjectID>()
    @ObservationIgnored private var flushScheduled = false
    @ObservationIgnored private var rebuildScheduled = false
    @ObservationIgnored private var started = false

    var defaultDevice: DeviceSnapshot? {
        guard let defaultOutputID else { return nil }
        return devices.first { $0.id == defaultOutputID }
    }

    func device(_ id: AudioObjectID?) -> DeviceSnapshot? {
        guard let id else { return nil }
        return devices.first { $0.id == id }
    }

    func device(uid: String?) -> DeviceSnapshot? {
        guard let uid else { return nil }
        return devices.first { $0.uid == uid }
    }

    func start() {
        guard !started else { return }
        started = true
        let selectors: [AudioObjectPropertySelector] = [
            kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioHardwarePropertyDefaultSystemOutputDevice
        ]
        for selector in selectors {
            if let listener = PropertyListener(object: .system, selector: selector, handler: { [weak self] in self?.scheduleRebuild() }) {
                systemListeners.append(listener)
            }
        }
        rebuild(initial: true)
    }

    func refreshNow() {
        rebuild(initial: false)
    }

    private func scheduleRebuild() {
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self else { return }
            self.rebuildScheduled = false
            self.rebuild(initial: false)
        }
    }

    private func rebuild(initial: Bool) {
        let ids = DeviceInspector.allDeviceIDs()
        let defaultOutput = DeviceInspector.defaultOutputID()
        let defaultSystem = DeviceInspector.defaultSystemOutputID()
        var snapshots: [DeviceSnapshot] = []
        for id in ids {
            if let snapshot = DeviceInspector.snapshot(id, defaultOutput: defaultOutput, defaultSystem: defaultSystem), snapshot.hasOutput, !snapshot.uid.hasPrefix(TapCapture.aggregatePrefix) {
                snapshots.append(snapshot)
            }
        }
        snapshots.sort { lhs, rhs in
            if lhs.isDefaultOutput != rhs.isDefaultOutput { return lhs.isDefaultOutput }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        let previous = devices
        let previousDefault = defaultOutputID

        if !initial {
            let oldUIDs = Set(previous.map(\.uid))
            let newUIDs = Set(snapshots.map(\.uid))
            for snapshot in snapshots where !oldUIDs.contains(snapshot.uid) {
                emit(.device, .deviceConnected, "\(snapshot.name) connected", "\(snapshot.transportName) · \(snapshot.formatSummary)")
            }
            for snapshot in previous where !newUIDs.contains(snapshot.uid) {
                emit(.device, .deviceDisconnected, "\(snapshot.name) disconnected", snapshot.transportName)
            }
            for snapshot in snapshots {
                if let old = previous.first(where: { $0.uid == snapshot.uid }) {
                    diff(old: old, new: snapshot)
                }
            }
        }

        devices = snapshots
        defaultOutputID = defaultOutput
        lastUpdate = Date()
        syncListeners()

        let newDefault = snapshots.first { $0.id == defaultOutput }
        if initial {
            if let newDefault {
                emit(.device, .defaultOutputChanged, "Output device = \(newDefault.name)", "\(newDefault.transportName) · \(newDefault.formatSummary)")
            }
        } else if previousDefault != defaultOutput {
            emit(.device, .defaultOutputChanged, "Default output → \(newDefault?.name ?? "none")", newDefault.map { "\($0.transportName) · \($0.formatSummary)" })
            onDefaultOutputChanged?(newDefault)
        }
    }

    private func syncListeners() {
        let current = Set(devices.map(\.id))
        for id in deviceListeners.keys where !current.contains(id) {
            deviceListeners[id]?.forEach { $0.cancel() }
            deviceListeners[id] = nil
            listenedStreams[id] = nil
        }
        for device in devices {
            let streamIDs = device.streams.map(\.id)
            if deviceListeners[device.id] == nil || listenedStreams[device.id] != streamIDs {
                deviceListeners[device.id]?.forEach { $0.cancel() }
                deviceListeners[device.id] = makeListeners(for: device)
                listenedStreams[device.id] = streamIDs
            }
        }
    }

    private func makeListeners(for device: DeviceSnapshot) -> [PropertyListener] {
        let id = device.id
        let handler: () -> Void = { [weak self] in self?.scheduleRefresh(id) }
        var listeners: [PropertyListener] = []
        let global: [AudioObjectPropertySelector] = [
            kAudioDevicePropertyNominalSampleRate,
            kAudioDevicePropertyAvailableNominalSampleRates,
            kAudioDevicePropertyDeviceIsAlive,
            kAudioDevicePropertyDeviceIsRunningSomewhere,
            kAudioDevicePropertyHogMode,
            kAudioDevicePropertyClockSource,
            kAudioObjectPropertyName
        ]
        for selector in global {
            if let listener = PropertyListener(object: id, selector: selector, handler: handler) {
                listeners.append(listener)
            }
        }
        let output: [AudioObjectPropertySelector] = [
            kAudioDevicePropertyStreams,
            kAudioDevicePropertyStreamConfiguration,
            kAudioDevicePropertyBufferFrameSize,
            kAudioDevicePropertyMute,
            kAudioDevicePropertyDataSource,
            kAudioDevicePropertyJackIsConnected,
            kAudioDevicePropertyLatency,
            kAudioDevicePropertySafetyOffset
        ]
        for selector in output {
            if let listener = PropertyListener(object: id, selector: selector, scope: kAudioObjectPropertyScopeOutput, handler: handler) {
                listeners.append(listener)
            }
        }
        for element in [kAudioObjectPropertyElementMain, AudioObjectPropertyElement(1), AudioObjectPropertyElement(2)] {
            if let listener = PropertyListener(object: id, selector: kAudioDevicePropertyVolumeScalar, scope: kAudioObjectPropertyScopeOutput, element: element, handler: handler) {
                listeners.append(listener)
            }
        }
        for stream in device.streams {
            for selector in [kAudioStreamPropertyPhysicalFormat, kAudioStreamPropertyVirtualFormat, kAudioStreamPropertyIsActive] {
                if let listener = PropertyListener(object: stream.id, selector: selector, handler: handler) {
                    listeners.append(listener)
                }
            }
        }
        return listeners
    }

    private func scheduleRefresh(_ id: AudioObjectID) {
        pending.insert(id)
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.flushScheduled = false
            let ids = self.pending
            self.pending.removeAll()
            for id in ids {
                self.refresh(id)
            }
        }
    }

    private func refresh(_ id: AudioObjectID) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        let old = devices[index]
        guard let new = DeviceInspector.snapshot(id, defaultOutput: defaultOutputID, defaultSystem: DeviceInspector.defaultSystemOutputID()) else {
            scheduleRebuild()
            return
        }
        diff(old: old, new: new)
        devices[index] = new
        lastUpdate = Date()
        if listenedStreams[id] != new.streams.map(\.id) {
            syncListeners()
        }
        let formatChanged = old.nominalRate != new.nominalRate
            || old.primaryStream?.physicalFormat != new.primaryStream?.physicalFormat
            || old.primaryStream?.virtualFormat != new.primaryStream?.virtualFormat
        if formatChanged {
            onFormatChanged?(new)
        }
    }

    private func diff(old: DeviceSnapshot, new: DeviceSnapshot) {
        let name = new.name
        if let a = old.nominalRate, let b = new.nominalRate, abs(a - b) > 0.5 {
            emit(.rate, .rateChanged, "Output rate changed", "\(Fmt.rateTransition(a, b)) · \(name)")
        }
        if let a = old.primaryStream?.physicalFormat, let b = new.primaryStream?.physicalFormat, !a.sameEncoding(as: b) {
            emit(.format, .physicalFormatChanged, "Physical format changed", "\(a.depthLabel) \(a.channels)ch → \(b.depthLabel) \(b.channels)ch · \(name)")
        }
        if let a = old.primaryStream?.virtualFormat, let b = new.primaryStream?.virtualFormat, !a.sameEncoding(as: b) {
            emit(.format, .virtualFormatChanged, "Virtual format changed", "\(a.depthLabel) → \(b.depthLabel) · \(name)")
        }
        if old.isRunningSomewhere != new.isRunningSomewhere {
            emit(.device, .deviceIO, new.isRunningSomewhere ? "Device I/O started" : "Device I/O stopped", name)
        }
        if old.hogPID != new.hogPID {
            if let pid = new.hogPID {
                emit(.device, .deviceState, "Exclusive (hog) mode taken", "PID \(pid) · \(name)")
            } else {
                emit(.device, .deviceState, "Exclusive (hog) mode released", name)
            }
        }
        if let a = old.mute, let b = new.mute, a != b {
            emit(.device, .deviceState, b ? "Muted" : "Unmuted", name)
        }
        if let a = old.volume.scalar, let b = new.volume.scalar, abs(a - b) > 0.001 {
            var detail = "\(Fmt.percent(a) ?? "?") → \(Fmt.percent(b) ?? "?")"
            if let db = new.volume.decibels {
                detail += " (\(Fmt.db(db, unit: "dB") ?? ""))"
            }
            emit(.device, .volume, "Volume changed", "\(detail) · \(name)", coalesce: "volume.\(new.uid)")
        }
        if old.dataSourceName != new.dataSourceName, let source = new.dataSourceName {
            emit(.device, .deviceState, "Output data source → \(source)", name)
        }
        if let a = old.jackConnected, let b = new.jackConnected, a != b {
            emit(.device, .deviceState, b ? "Jack connected" : "Jack disconnected", name)
        }
        if let a = old.bufferFrames, let b = new.bufferFrames, a != b {
            emit(.format, .bufferChanged, "I/O buffer changed", "\(a) → \(b) frames · \(name)", coalesce: "buffer.\(new.uid)")
        }
        if old.isAlive && !new.isAlive {
            emit(.device, .deviceState, "Device no longer alive", name)
        }
    }

    private func emit(_ kind: EventKind, _ tag: EventTag, _ title: String, _ detail: String?, coalesce: String? = nil) {
        onEvent?(EventDraft(kind: kind, tag: tag, title: title, detail: detail, confidence: .direct, coalesceKey: coalesce))
    }
}
