// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreAudio
import Foundation
import Observation

struct AudioClient: Identifiable, Hashable {
    let id: AudioObjectID
    let pid: pid_t
    let bundleID: String?
    let executable: String
    let owner: ProcessAttribution.Owner
    let isRunningOutput: Bool
    let isRunningInput: Bool
    let outputDevices: [AudioObjectID]
    let changedAt: Date

    var appName: String { owner.name }
    var appBundleID: String? { owner.bundleID }
    var isHelper: Bool { owner.pid != pid }

    var processLabel: String {
        isHelper ? "\(executable) · PID \(pid)" : "PID \(pid)"
    }
}

@Observable
final class ProcessMonitor {
    private(set) var clients: [AudioClient] = []

    @ObservationIgnored var onEvent: ((EventDraft) -> Void)?
    @ObservationIgnored private var listListener: PropertyListener?
    @ObservationIgnored private var perProcess: [AudioObjectID: [PropertyListener]] = [:]
    @ObservationIgnored private var owners: [pid_t: ProcessAttribution.Owner] = [:]
    @ObservationIgnored private let ownPID = getpid()
    @ObservationIgnored private var scheduled = false
    @ObservationIgnored private var started = false

    var activeOutputClients: [AudioClient] {
        clients.filter(\.isRunningOutput)
    }

    func activeClients(on device: AudioObjectID?) -> [AudioClient] {
        guard let device else { return activeOutputClients }
        return activeOutputClients.filter { $0.outputDevices.isEmpty || $0.outputDevices.contains(device) }
    }

    func clients(bundleID: String) -> [AudioClient] {
        clients.filter { $0.appBundleID == bundleID || $0.bundleID == bundleID }
    }

    func clients(ownerPID: pid_t) -> [AudioClient] {
        clients.filter { $0.owner.pid == ownerPID || $0.pid == ownerPID }
    }

    func start() {
        guard !started else { return }
        started = true
        listListener = PropertyListener(object: .system, selector: kAudioHardwarePropertyProcessObjectList) { [weak self] in
            self?.schedule()
        }
        refresh(initial: true)
    }

    private func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.refresh(initial: false)
        }
    }

    private func refresh(initial: Bool) {
        let objects: [AudioObjectID] = AudioObjectID.system.readArray(kAudioHardwarePropertyProcessObjectList)
        var next: [AudioClient] = []
        for object in objects {
            guard let pid = object.read(kAudioProcessPropertyPID, initial: pid_t(0)), pid > 0, pid != ownPID else { continue }
            let bundleID = object.readString(kAudioProcessPropertyBundleID)
            let owner: ProcessAttribution.Owner
            if let cached = owners[pid] {
                owner = cached
            } else {
                owner = ProcessAttribution.owner(of: pid, bundleID: bundleID)
                owners[pid] = owner
            }
            let runningOutput = (object.read(kAudioProcessPropertyIsRunningOutput, initial: UInt32(0)) ?? 0) != 0
            let runningInput = (object.read(kAudioProcessPropertyIsRunningInput, initial: UInt32(0)) ?? 0) != 0
            let devices: [AudioObjectID] = object.readArray(kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            let previous = clients.first { $0.id == object }
            let changed = previous == nil || previous?.isRunningOutput != runningOutput
            next.append(AudioClient(
                id: object,
                pid: pid,
                bundleID: bundleID,
                executable: ProcessAttribution.command(of: pid) ?? bundleID ?? "PID \(pid)",
                owner: owner,
                isRunningOutput: runningOutput,
                isRunningInput: runningInput,
                outputDevices: devices,
                changedAt: changed ? Date() : (previous?.changedAt ?? Date())
            ))
        }
        next.sort { lhs, rhs in
            if lhs.isRunningOutput != rhs.isRunningOutput { return lhs.isRunningOutput }
            return lhs.appName.localizedCaseInsensitiveCompare(rhs.appName) == .orderedAscending
        }

        if !initial {
            for client in next {
                let before = clients.first { $0.id == client.id }?.isRunningOutput ?? false
                if client.isRunningOutput != before {
                    let detail = client.isHelper ? "\(client.executable) (PID \(client.pid))" : "PID \(client.pid)"
                    onEvent?(EventDraft(
                        kind: .source,
                        tag: client.isRunningOutput ? .outputStarted : .outputStopped,
                        title: client.isRunningOutput ? "\(client.appName) audio output started" : "\(client.appName) audio output stopped",
                        detail: detail,
                        confidence: .direct,
                        coalesceKey: "output.\(client.id)"
                    ))
                }
            }
        }

        let live = Set(next.map(\.id))
        for id in perProcess.keys where !live.contains(id) {
            perProcess[id]?.forEach { $0.cancel() }
            perProcess[id] = nil
        }
        let livePIDs = Set(next.map(\.pid))
        owners = owners.filter { livePIDs.contains($0.key) }
        for client in next where perProcess[client.id] == nil {
            var listeners: [PropertyListener] = []
            let handler: () -> Void = { [weak self] in self?.schedule() }
            if let l = PropertyListener(object: client.id, selector: kAudioProcessPropertyIsRunningOutput, handler: handler) { listeners.append(l) }
            if let l = PropertyListener(object: client.id, selector: kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput, handler: handler) { listeners.append(l) }
            perProcess[client.id] = listeners
        }
        clients = next
    }
}
