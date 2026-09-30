// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreAudio
import SwiftUI

struct DeviceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let selected = model.devices.device(model.selectedDeviceID) ?? model.devices.defaultDevice
        HStack(alignment: .top, spacing: 0) {
            DeviceList(selectedID: selected?.id)
                .frame(width: 230)
            Hairline(vertical: true)
            if let device = selected {
                ScrollView {
                    DeviceInspectorView(device: device)
                        .padding(12)
                }
                Hairline(vertical: true)
                ScrollView {
                    DeviceControlView(device: device)
                        .padding(12)
                }
                .frame(width: 330)
            } else {
                EmptyNote(text: "No output devices found.").padding(20)
                Spacer()
            }
        }
    }
}

struct DeviceList: View {
    @Environment(AppModel.self) private var model
    let selectedID: AudioObjectID?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader("Output devices", detail: "\(model.devices.devices.count)")
                .padding([.horizontal, .top], 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(model.devices.devices) { device in
                        Button {
                            model.selectedDeviceID = device.id
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    StatusDot(color: device.isRunningSomewhere ? Theme.green : Theme.unknown)
                                    Text(device.name).font(Theme.ui(11.5, weight: .medium)).foregroundStyle(Theme.value).lineLimit(1)
                                    Spacer()
                                    if device.isDefaultOutput {
                                        Text("DEFAULT").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.lime)
                                    }
                                }
                                Text("\(device.transportName) · \(Fmt.rate(device.nominalRate) ?? "?") · \(device.outputChannels)ch")
                                    .font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(device.id == selectedID ? Theme.selection : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text("Updated \(Fmt.clock(model.devices.lastUpdate)) from HAL notifications")
                .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(12)
        }
        .background(Theme.panel)
    }
}

struct DeviceInspectorView: View {
    let device: DeviceSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Panel("Identity", detail: device.isDefaultOutput ? "default output" : nil) {
                FieldList(fields: [
                    Field("Name", device.name, .hal("kAudioObjectPropertyName")),
                    Field("Manufacturer", device.manufacturer, .hal("kAudioObjectPropertyManufacturer")),
                    Field("UID", device.uid, .hal("kAudioDevicePropertyDeviceUID")),
                    Field("Model UID", device.modelUID, .hal("kAudioDevicePropertyModelUID")),
                    Field("Object ID", "\(device.id)", .hal("AudioObjectID")),
                    Field("Transport", device.transportName, .hal("kAudioDevicePropertyTransportType")),
                    Field("Channels", "\(device.outputChannels) out · \(device.inputChannels) in", .hal("kAudioDevicePropertyStreamConfiguration")),
                    Field("Channel names", device.channelNames.contains { !$0.isEmpty } ? device.channelNames.enumerated().map { "\($0.offset + 1):\($0.element.isEmpty ? "—" : $0.element)" }.joined(separator: "  ") : nil, .hal("kAudioObjectPropertyElementName")),
                    Field("Stereo pair", device.preferredStereo.isEmpty ? nil : device.preferredStereo.map { "\($0)" }.joined(separator: " / "), .hal("kAudioDevicePropertyPreferredChannelsForStereo"))
                ], labelWidth: 130)
            }
            Panel("Clock & Rate") {
                FieldList(fields: [
                    Field("Nominal rate", Fmt.rate(device.nominalRate), .hal("kAudioDevicePropertyNominalSampleRate")),
                    Field("Rate settable", device.nominalRateSettable ? "yes" : "no (driver read-only)", .hal("AudioObjectIsPropertySettable")),
                    Field("Available rates", device.availableRates.map { $0.isDiscrete ? Fmt.number($0.minimum / 1000) : "\(Fmt.number($0.minimum / 1000))–\(Fmt.number($0.maximum / 1000))" }.joined(separator: " · ") + " kHz", .hal("kAudioDevicePropertyAvailableNominalSampleRates")),
                    Field("Clock source", device.clockSourceName, .hal("kAudioDevicePropertyClockSource")),
                    Field("Clock domain", device.clockDomain.map { $0 == 0 ? "0 (unspecified)" : "\($0)" }, .hal("kAudioDevicePropertyClockDomain"))
                ], labelWidth: 130)
            }
            ForEach(device.streams) { stream in
                Panel("Output stream \(stream.id)", detail: stream.name) {
                    FieldList(fields: [
                        Field("Physical format", stream.physicalFormat?.compact, .hal("kAudioStreamPropertyPhysicalFormat")),
                        Field("Physical flags", stream.physicalFormat?.flagSummary, .hal("mFormatFlags")),
                        Field("Virtual format", stream.virtualFormat?.compact, .hal("kAudioStreamPropertyVirtualFormat")),
                        Field("Layout", stream.virtualFormat?.layoutLabel, .hal("kAudioFormatFlagIsNonInterleaved")),
                        Field("Format ID", stream.physicalFormat?.formatName, .hal("mFormatID")),
                        Field("Starting channel", "\(stream.startingChannel)", .hal("kAudioStreamPropertyStartingChannel")),
                        Field("Terminal", TerminalType.name(stream.terminalType), .hal("kAudioStreamPropertyTerminalType")),
                        Field("Stream latency", Fmt.frames(stream.latencyFrames, rate: device.nominalRate), .hal("kAudioStreamPropertyLatency")),
                        Field("Physical formats", "\(stream.availablePhysical.count) advertised", .hal("kAudioStreamPropertyAvailablePhysicalFormats")),
                        Field("Format settable", stream.physicalSettable ? "yes" : "no", .hal("AudioObjectIsPropertySettable"))
                    ], labelWidth: 130)
                    AdvertisedFormats(stream: stream)
                        .padding(.top, 6)
                }
            }
            Panel("Timing") {
                FieldList(fields: [
                    Field("I/O buffer", Fmt.frames(device.bufferFrames, rate: device.nominalRate), .hal("kAudioDevicePropertyBufferFrameSize, as seen by this process")),
                    Field("Buffer range", device.bufferRange.map { "\(Int($0.minimum))–\(Int($0.maximum)) frames" }, .hal("kAudioDevicePropertyBufferFrameSizeRange")),
                    Field("Device latency", Fmt.frames(device.deviceLatency, rate: device.nominalRate), .hal("kAudioDevicePropertyLatency")),
                    Field("Safety offset", Fmt.frames(device.safetyOffset, rate: device.nominalRate), .hal("kAudioDevicePropertySafetyOffset")),
                    Field("Total output latency", Fmt.frames(device.totalLatencyFrames, rate: device.nominalRate), .derived(Provenance.coreAudio, "device latency + safety offset + stream latency; excludes buffer"))
                ], labelWidth: 130)
            }
            Panel("State") {
                FieldList(fields: [
                    Field("Alive", device.isAlive ? "yes" : "no", .hal("kAudioDevicePropertyDeviceIsAlive"), emphasis: device.isAlive ? .good : .error),
                    Field("Running somewhere", device.isRunningSomewhere ? "yes" : "no", .hal("kAudioDevicePropertyDeviceIsRunningSomewhere")),
                    Field("Exclusive (hog)", device.hogPID.map { "PID \($0)" } ?? "none", .hal("kAudioDevicePropertyHogMode")),
                    Field("Volume", volumeText, .hal(device.volume.method)),
                    Field("Volume settable", device.volume.scalar == nil ? nil : (device.volume.settable ? "yes" : "no"), .hal("IsPropertySettable")),
                    Field("Mute", device.mute.map { $0 ? "muted" : "off" }, .hal("kAudioDevicePropertyMute"), emphasis: device.mute == true ? .error : .normal),
                    Field("Data source", device.dataSourceName, .hal("kAudioDevicePropertyDataSource")),
                    Field("Jack", device.jackConnected.map { $0 ? "connected" : "disconnected" }, .hal("kAudioDevicePropertyJackIsConnected")),
                    Field("Snapshot", Fmt.preciseClock(device.capturedAt), .direct("AudioScope", "time of last HAL read"))
                ], labelWidth: 130)
            }
        }
    }

    private var volumeText: String? {
        guard let scalar = device.volume.scalar else { return "no control exposed" }
        var text = Fmt.percent(scalar) ?? ""
        if let db = device.volume.decibels { text += " · \(Fmt.db(db, unit: "dB") ?? "")" }
        return text
    }
}

struct AdvertisedFormats: View {
    let stream: StreamInfo

    var body: some View {
        let formats = stream.availablePhysical
        if !formats.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("ADVERTISED PHYSICAL FORMATS").font(.system(size: 8.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.faint)
                ForEach(Array(formats.enumerated()), id: \.offset) { _, f in
                    HStack {
                        Text(f.label).font(Theme.mono(10)).foregroundStyle(Theme.value.opacity(0.85))
                        Spacer()
                        Text(f.rates.isDiscrete ? (Fmt.rate(f.rates.minimum) ?? "") : "\(Fmt.rate(f.rates.minimum) ?? "")–\(Fmt.rate(f.rates.maximum) ?? "")")
                            .font(Theme.mono(10)).foregroundStyle(Theme.label)
                    }
                }
            }
        }
    }
}

struct DeviceControlView: View {
    @Environment(AppModel.self) private var model
    let device: DeviceSnapshot
    @State private var chosenRate: Double?
    @State private var chosenFormat: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Panel("Sample Rate", detail: device.nominalRateSettable ? "settable" : "locked") {
                if device.discreteRates.isEmpty {
                    EmptyNote(text: "The driver advertises no nominal rates.")
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(device.discreteRates, id: \.self) { rate in
                            let current = device.nominalRate.map { abs($0 - rate) < 0.5 } ?? false
                            ChoiceRow(
                                title: Fmt.rate(rate) ?? "",
                                current: current,
                                chosen: chosenRate == rate,
                                enabled: device.nominalRateSettable && model.control.pending == nil
                            ) {
                                chosenRate = current ? nil : rate
                            }
                        }
                    }
                    if !device.nominalRateSettable {
                        Text("The driver reports kAudioDevicePropertyNominalSampleRate as not settable.")
                            .font(Theme.ui(10)).foregroundStyle(Theme.faint).padding(.top, 4)
                    }
                    if let rate = chosenRate {
                        ApplyBar(text: "Set \(device.name) to \(Fmt.rate(rate) ?? "")?") {
                            model.control.setSampleRate(rate, on: device)
                            chosenRate = nil
                        } cancel: {
                            chosenRate = nil
                        }
                    }
                }
            }

            if let stream = device.primaryStream {
                let formats = stream.physicalFormats(at: device.nominalRate)
                Panel("Physical Format", detail: stream.physicalSettable ? "at \(Fmt.rate(device.nominalRate) ?? "")" : "locked") {
                    if formats.isEmpty {
                        EmptyNote(text: "No linear PCM formats advertised at the current rate.")
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(formats) { candidate in
                                let current = stream.physicalFormat.map { $0.sameEncoding(as: candidate.format) } ?? false
                                ChoiceRow(
                                    title: candidate.label,
                                    current: current,
                                    chosen: chosenFormat == candidate.id,
                                    enabled: stream.physicalSettable && model.control.pending == nil
                                ) {
                                    chosenFormat = current ? nil : candidate.id
                                }
                            }
                        }
                        if let id = chosenFormat, let candidate = formats.first(where: { $0.id == id }) {
                            ApplyBar(text: "Set physical format to \(candidate.label)?") {
                                model.control.setPhysicalFormat(candidate, stream: stream, on: device)
                                chosenFormat = nil
                            } cancel: {
                                chosenFormat = nil
                            }
                        }
                    }
                    Text("Channel configuration is fixed by the formats the driver advertises; only those are offered.")
                        .font(Theme.ui(10)).foregroundStyle(Theme.faint).padding(.top, 4)
                }
            }

            Panel("Routing") {
                if device.isDefaultOutput {
                    Text("This is the default output device.").font(Theme.ui(11)).foregroundStyle(Theme.green)
                } else {
                    ToolbarButton(title: "Make default output") {
                        model.control.setDefaultOutput(device)
                    }
                }
            }

            Panel("Control Status") {
                if let pending = model.control.pending {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(pending).font(Theme.ui(11)).foregroundStyle(Theme.amber)
                    }
                    Text("Waiting for Core Audio to confirm. The UI does not show the new value until the HAL reports it.")
                        .font(Theme.ui(10)).foregroundStyle(Theme.faint)
                } else if let outcome = model.control.lastOutcome {
                    if let record = model.control.record {
                        RequestedAppliedTable(record: record).padding(.bottom, 6)
                    }
                    Text(outcome.succeeded ? "CONFIRMED" : "NOT APPLIED")
                        .font(.system(size: 9.5, weight: .bold)).tracking(1)
                        .foregroundStyle(outcome.succeeded ? Theme.green : Theme.red)
                    Text(outcome.message).font(Theme.ui(11)).foregroundStyle(Theme.value)
                    if let time = model.control.lastOutcomeTime {
                        Text(Fmt.preciseClock(time)).font(Theme.mono(9.5)).foregroundStyle(Theme.faint)
                    }
                } else {
                    EmptyNote(text: "No changes requested.")
                }
            }
        }
    }
}

struct ChoiceRow: View {
    let title: String
    let current: Bool
    let chosen: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(Theme.mono(11.5)).foregroundStyle(enabled || current ? Theme.value : Theme.unknown)
                Spacer()
                if current {
                    Text("● CURRENT").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.green)
                } else if chosen {
                    Text("SELECTED").font(.system(size: 8.5, weight: .bold)).foregroundStyle(Theme.amber)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(chosen ? Theme.selection : (current ? Theme.raised : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled && !current)
    }
}

struct ApplyBar: View {
    let text: String
    let apply: () -> Void
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text).font(Theme.ui(11)).foregroundStyle(Theme.value)
            HStack(spacing: 6) {
                ToolbarButton(title: "Apply", active: true, action: apply)
                ToolbarButton(title: "Cancel", action: cancel)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised)
        .padding(.top, 6)
    }
}

struct RequestedAppliedTable: View {
    let record: ControlRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            row("PROPERTY", record.property, Theme.label)
            row("DEVICE", record.device, Theme.value)
            row("REQUESTED", record.requested, Theme.value)
            row("APPLIED", record.applied ?? "unreadable", record.applied == nil ? Theme.unknown : Theme.value)
            row("VERIFIED", record.verified ? "\(record.method) ✓" : record.method, record.verified ? Theme.green : Theme.amber)
        }
    }

    private func row(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            QuietLabel(label).frame(width: 76, alignment: .leading)
            Text(value).font(Theme.mono(10.5)).foregroundStyle(color).lineLimit(2).textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
