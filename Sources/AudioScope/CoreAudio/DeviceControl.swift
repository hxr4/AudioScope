// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreAudio
import Foundation
import Observation

enum ControlOutcome: Equatable {
    case confirmed(String)
    case rejected(String)
    case failed(String)
    case timedOut(String)

    var message: String {
        switch self {
        case .confirmed(let m), .rejected(let m), .failed(let m), .timedOut(let m): return m
        }
    }

    var succeeded: Bool {
        if case .confirmed = self { return true }
        return false
    }
}

struct ControlRecord: Equatable {
    let property: String
    let device: String
    let requested: String
    let applied: String?
    let verified: Bool
    let method: String
    let time: Date
}

@Observable
final class DeviceControl {
    private(set) var pending: String?
    private(set) var record: ControlRecord?
    private(set) var lastOutcome: ControlOutcome?
    private(set) var lastOutcomeTime: Date?

    @ObservationIgnored var onEvent: ((EventDraft) -> Void)?
    @ObservationIgnored private var waiter: PropertyListener?
    @ObservationIgnored private var timeout: DispatchWorkItem?
    @ObservationIgnored private var verify: (() -> ControlOutcome?)?
    @ObservationIgnored private var finalCheck: (() -> ControlOutcome)?
    @ObservationIgnored private var request: (property: String, device: String, requested: String, applied: () -> String?)?

    private let confirmationWindow: TimeInterval = 3

    func setSampleRate(_ rate: Double, on device: DeviceSnapshot) {
        let id = device.id
        let label = "Sample rate → \(Fmt.rate(rate) ?? "?") on \(device.name)"
        request = ("kAudioDevicePropertyNominalSampleRate", device.name, Fmt.rate(rate) ?? "?", {
            id.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0)).flatMap { Fmt.rate($0) }
        })
        guard pending == nil else { return reject("Another change is still awaiting confirmation") }
        guard DeviceInspector.uid(of: id) == device.uid else { return reject("Device identity changed; refusing to write") }
        guard (id.read(kAudioDevicePropertyDeviceIsAlive, initial: UInt32(0)) ?? 0) != 0 else { return reject("\(device.name) is no longer alive") }
        let ranges: [AudioValueRange] = id.readArray(kAudioDevicePropertyAvailableNominalSampleRates)
        guard ranges.map(RateRange.init).contains(where: { $0.contains(rate) }) else {
            return reject("\(Fmt.rate(rate) ?? "?") is not in the device's available nominal rates")
        }
        guard id.isSettable(kAudioDevicePropertyNominalSampleRate) else {
            return reject("The driver reports the nominal sample rate as read-only")
        }
        if let hog = id.read(kAudioDevicePropertyHogMode, initial: pid_t(-1)), hog != -1, hog != getpid() {
            return reject("Device is in exclusive (hog) mode owned by PID \(hog)")
        }
        let readBack: () -> Double? = { id.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0)) }
        if let current = readBack(), abs(current - rate) < 0.5 {
            return finish(.confirmed("\(device.name) already reports \(Fmt.rate(current) ?? "")"), label: label)
        }
        begin(label)
        verify = {
            guard let now = readBack(), abs(now - rate) < 0.5 else { return nil }
            return .confirmed("\(device.name) confirms \(Fmt.rate(now) ?? "")")
        }
        finalCheck = {
            let now = readBack()
            return .timedOut("No confirmation within \(Int(self.confirmationWindow)) s; device reports \(Fmt.rate(now) ?? "unknown")")
        }
        waiter = PropertyListener(object: id, selector: kAudioDevicePropertyNominalSampleRate) { [weak self] in self?.check(label: label) }
        let status = id.write(kAudioDevicePropertyNominalSampleRate, value: Float64(rate))
        guard status == noErr else {
            return finish(.failed("HAL rejected the write: \(statusText(status))"), label: label)
        }
        armTimeout(label: label)
        check(label: label)
    }

    func setPhysicalFormat(_ candidate: RangedFormat, stream: StreamInfo, on device: DeviceSnapshot) {
        let id = device.id
        let label = "Physical format → \(candidate.label) on \(device.name)"
        request = ("kAudioStreamPropertyPhysicalFormat", device.name, candidate.label, {
            stream.id.read(kAudioStreamPropertyPhysicalFormat, initial: AudioStreamBasicDescription()).map { StreamFormat($0).depthLabel }
        })
        guard pending == nil else { return reject("Another change is still awaiting confirmation") }
        guard DeviceInspector.uid(of: id) == device.uid else { return reject("Device identity changed; refusing to write") }
        let streams: [AudioStreamID] = id.readArray(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        guard streams.contains(stream.id) else { return reject("Stream no longer belongs to \(device.name)") }
        guard let rate = id.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0)), rate > 0 else {
            return reject("Device nominal rate is unreadable")
        }
        let available: [AudioStreamRangedDescription] = stream.id.readArray(kAudioStreamPropertyAvailablePhysicalFormats)
        guard available.map(RangedFormat.init).contains(where: { $0.format.sameEncoding(as: candidate.format) && $0.rates.contains(rate) }) else {
            return reject("\(candidate.label) is not offered at \(Fmt.rate(rate) ?? "the current rate")")
        }
        guard stream.id.isSettable(kAudioStreamPropertyPhysicalFormat) else {
            return reject("The driver reports the physical format as read-only")
        }
        var target = candidate.format
        target.sampleRate = rate
        let readBack: () -> StreamFormat? = {
            stream.id.read(kAudioStreamPropertyPhysicalFormat, initial: AudioStreamBasicDescription()).map(StreamFormat.init)
        }
        if let current = readBack(), current.sameEncoding(as: target) {
            return finish(.confirmed("Stream already reports \(current.depthLabel)"), label: label)
        }
        begin(label)
        verify = {
            guard let now = readBack(), now.sameEncoding(as: target) else { return nil }
            return .confirmed("Stream confirms \(now.depthLabel) · \(now.channels)ch · \(Fmt.rate(now.sampleRate) ?? "")")
        }
        finalCheck = {
            .timedOut("No confirmation; stream reports \(readBack()?.depthLabel ?? "unknown")")
        }
        waiter = PropertyListener(object: stream.id, selector: kAudioStreamPropertyPhysicalFormat) { [weak self] in self?.check(label: label) }
        let status = stream.id.write(kAudioStreamPropertyPhysicalFormat, value: target.asbd)
        guard status == noErr else {
            return finish(.failed("HAL rejected the write: \(statusText(status))"), label: label)
        }
        armTimeout(label: label)
        check(label: label)
    }

    func setDefaultOutput(_ device: DeviceSnapshot) {
        let label = "Default output → \(device.name)"
        request = ("kAudioHardwarePropertyDefaultOutputDevice", "System", device.name, {
            DeviceInspector.defaultOutputID().map { id in id.readString(kAudioObjectPropertyName) ?? "device \(id)" }
        })
        guard pending == nil else { return reject("Another change is still awaiting confirmation") }
        guard DeviceInspector.uid(of: device.id) == device.uid else { return reject("Device identity changed; refusing to write") }
        guard AudioObjectID.system.isSettable(kAudioHardwarePropertyDefaultOutputDevice) else {
            return reject("Default output device is not settable")
        }
        if DeviceInspector.defaultOutputID() == device.id {
            return finish(.confirmed("\(device.name) is already the default output"), label: label)
        }
        begin(label)
        verify = {
            guard DeviceInspector.defaultOutputID() == device.id else { return nil }
            return .confirmed("System confirms \(device.name) as default output")
        }
        finalCheck = {
            .timedOut("Default output did not change")
        }
        waiter = PropertyListener(object: .system, selector: kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in self?.check(label: label) }
        let status = AudioObjectID.system.write(kAudioHardwarePropertyDefaultOutputDevice, value: device.id)
        guard status == noErr else {
            return finish(.failed("HAL rejected the write: \(statusText(status))"), label: label)
        }
        armTimeout(label: label)
        check(label: label)
    }

    private func begin(_ label: String) {
        pending = label
        onEvent?(EventDraft(kind: .control, tag: .controlRequested, title: "Requested: \(label)", detail: "Awaiting confirmation from Core Audio", confidence: .direct))
    }

    private func armTimeout(label: String) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pending != nil else { return }
            if let outcome = self.verify?() {
                self.finish(outcome, label: label)
            } else {
                self.finish(self.finalCheck?() ?? .timedOut("No confirmation"), label: label)
            }
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + confirmationWindow, execute: work)
    }

    private func check(label: String) {
        guard pending != nil, let outcome = verify?() else { return }
        finish(outcome, label: label)
    }

    private func settle(verified: Bool, method: String) {
        guard let request else { return }
        record = ControlRecord(property: request.property, device: request.device, requested: request.requested, applied: request.applied(), verified: verified, method: method, time: Date())
        self.request = nil
    }

    private func reject(_ reason: String) {
        settle(verified: false, method: "Not written: \(reason)")
        lastOutcome = .rejected(reason)
        lastOutcomeTime = Date()
        onEvent?(EventDraft(kind: .control, tag: .controlFailed, title: "Change refused", detail: reason, confidence: .direct))
    }

    private func finish(_ outcome: ControlOutcome, label: String) {
        waiter?.cancel()
        waiter = nil
        timeout?.cancel()
        timeout = nil
        verify = nil
        finalCheck = nil
        pending = nil
        settle(verified: outcome.succeeded, method: outcome.succeeded ? "HAL read-back" : "HAL read-back after \(Int(confirmationWindow)) s")
        lastOutcome = outcome
        lastOutcomeTime = Date()
        let tag: EventTag = outcome.succeeded ? .controlConfirmed : .controlFailed
        let title = outcome.succeeded ? "Confirmed: \(label)" : "Not applied: \(label)"
        onEvent?(EventDraft(kind: .control, tag: tag, title: title, detail: outcome.message, confidence: .direct))
    }
}
