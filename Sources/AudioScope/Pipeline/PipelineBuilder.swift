// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreAudio
import Foundation

struct PipelineInputs {
    var item: NowPlayingItem?
    var clients: [AudioClient]
    var devices: [DeviceSnapshot]
    var device: DeviceSnapshot?
    var captureRunning: Bool
    var captureTarget: CaptureTarget
    var tapFormat: StreamFormat?
    var reportedTapFormat: StreamFormat?
    var analysis: AnalysisSnapshot
}

enum PipelineBuilder {
    static func matchClient(_ item: NowPlayingItem?, in clients: [AudioClient]) -> AudioClient? {
        guard let item else { return nil }
        var candidates: [AudioClient] = []
        if let pid = item.pid {
            candidates = clients.filter { $0.owner.pid == pid || $0.pid == pid }
        }
        if candidates.isEmpty, let bundle = item.bundleID {
            candidates = clients.filter { $0.appBundleID == bundle || $0.bundleID == bundle }
        }
        if candidates.isEmpty, item.app == .safari {
            candidates = clients.filter { $0.bundleID?.hasPrefix("com.apple.WebKit") == true }
        }
        return candidates.first { $0.isRunningOutput } ?? candidates.first
    }

    static func build(_ input: PipelineInputs) -> Pipeline {
        let item = input.item
        let device = input.device
        let client = matchClient(item, in: input.clients)
        let active: [AudioClient] = device.map { d in
            input.clients.filter { $0.isRunningOutput && ($0.outputDevices.isEmpty || $0.outputDevices.contains(d.id)) }
        } ?? input.clients.filter(\.isRunningOutput)
        let others: [AudioClient] = client.map { c in active.filter { $0.owner.pid != c.owner.pid } } ?? []

        let stages = [
            sourceStage(item),
            decoderStage(item),
            applicationStage(item, client: client, devices: input.devices, device: device),
            coreAudioStage(device: device, active: active, input: input),
            deviceStage(device),
            transportStage(device),
            dacStage(device),
            analogStage()
        ]

        return Pipeline(
            stages: stages,
            transformations: transformations(item: item, client: client, others: others, device: device, input: input),
            checklist: checklist(item: item, client: client, others: others, active: active, device: device, input: input),
            observability: observability(item: item, client: client, device: device, input: input),
            focus: item,
            client: client
        )
    }

    private static func sourceStage(_ item: NowPlayingItem?) -> PipelineStage {
        guard let item else {
            return PipelineStage(
                id: .source,
                name: "No source",
                summary: "No playing source reported",
                fields: [Field("Source", nil, .unknown("No provider reports playback"))],
                confidence: .unknown
            )
        }
        let meta = item.metadata
        var fields: [Field] = [
            Field("Service", item.service, format: { $0 }),
            Field("Title", item.title, meta),
            Field("Artist", item.artist, meta),
            Field("Album", item.album, meta),
            Field("State", item.state.label, meta, emphasis: item.state == .playing ? .good : .normal)
        ]
        if let position = item.livePosition() {
            let value = [Fmt.trackTime(position), item.duration.flatMap(Fmt.trackTime)].compactMap { $0 }.joined(separator: " / ")
            fields.append(Field("Position", value, meta))
        }
        if let url = item.url {
            fields.append(Field("URL", url, meta))
        }
        fields.append(Field("Reported by", meta.source, meta))
        let service = item.service.value ?? item.appName
        return PipelineStage(
            id: .source,
            name: service,
            summary: [item.displayTitle, item.artist].compactMap { $0 }.joined(separator: " — "),
            fields: fields,
            confidence: meta.confidence
        )
    }

    private static func decoderStage(_ item: NowPlayingItem?) -> PipelineStage {
        guard let item else {
            return PipelineStage(id: .decoder, name: "Decoder", summary: "unknown", fields: [Field("Codec", nil, .unknown("No source"))], confidence: .unknown)
        }
        let fields: [Field] = [
            Field("Codec", item.codec, format: { $0 }),
            Field("Container", item.container, format: { $0 }),
            Field("Bitrate", item.bitrate, format: { Fmt.bitrate($0) }),
            Field("Sample rate", item.sampleRate, format: { Fmt.rate($0) }),
            Field("Bit depth", item.bitDepth, format: { "\($0)-bit" }),
            Field("Channels", item.channels, format: { "\($0)" })
        ]
        let known = fields.filter { $0.confidence != .unknown }
        return PipelineStage(
            id: .decoder,
            name: item.codec.value ?? "Codec not exposed",
            summary: item.formatSummary ?? "\(item.appName) does not expose its stream format",
            fields: fields,
            confidence: known.isEmpty ? .unknown : (known.map(\.confidence).contains(.inferred) ? .inferred : known[0].confidence)
        )
    }

    private static func applicationStage(_ item: NowPlayingItem?, client: AudioClient?, devices: [DeviceSnapshot], device: DeviceSnapshot?) -> PipelineStage {
        let processSource = Provenance.direct("Core Audio process object", "kAudioHardwarePropertyProcessObjectList")
        var fields: [Field] = []
        fields.append(Field("Application", item?.appName ?? client?.appName, item?.metadata ?? processSource))
        if let client {
            fields.append(Field("Audio process", "\(client.executable) · PID \(client.pid)", processSource))
            fields.append(Field("Attributed to", client.appName, client.owner.provenance))
            fields.append(Field("Running output", client.isRunningOutput ? "yes" : "no", .direct("Core Audio process object", "kAudioProcessPropertyIsRunningOutput"), emphasis: client.isRunningOutput ? .good : .muted))
            let names = client.outputDevices.map { id in devices.first { $0.id == id }?.name ?? "device \(id)" }
            fields.append(Field("Output devices", names.isEmpty ? nil : names.joined(separator: ", "), .direct("Core Audio process object", "kAudioProcessPropertyDevices")))
        } else {
            fields.append(Field("Audio process", nil, .unknown("No Core Audio client matched this source")))
        }
        if let item {
            fields.append(Field("Mix rate", item.mixRate, format: { Fmt.rate($0) }))
            if let output = item.producerOutput {
                let source = item.metadata
                if let rate = output.sampleRate {
                    let consistent = device?.nominalRate.map { abs($0 - rate) < 0.5 }
                    let suffix = consistent == true ? " (matches HAL)" : consistent == false ? " (HAL disagrees)" : ""
                    fields.append(Field("Reported device rate", "\(Fmt.rate(rate) ?? "")\(suffix)", source, emphasis: consistent == false ? .warning : .normal))
                }
                if let name = output.device { fields.append(Field("Reported device", name, source)) }
                if let resampling = output.resampling { fields.append(Field("Reported resampling", resampling, source, emphasis: .warning)) }
            }
        }
        fields.append(Field("Internal DSP", nil, .unknown("Volume, normalisation, EQ and crossfade inside the application are application-private")))
        var summary: [String] = []
        if let name = item?.appName ?? client?.appName { summary.append(name) }
        if let mix = item?.mixRate.value { summary.append("\(Fmt.rate(mix) ?? "") mix") }
        if let client { summary.append(client.isRunningOutput ? "output running" : "output idle") }
        return PipelineStage(
            id: .application,
            name: item?.appName ?? client?.appName ?? "Application",
            summary: summary.isEmpty ? "unknown" : summary.joined(separator: " · "),
            fields: fields,
            confidence: client != nil ? .direct : .unknown
        )
    }

    private static func coreAudioStage(device: DeviceSnapshot?, active: [AudioClient], input: PipelineInputs) -> PipelineStage {
        let processSource = Provenance.direct("Core Audio process objects", "kAudioProcessPropertyIsRunningOutput + kAudioProcessPropertyDevices")
        var fields: [Field] = []
        let names = Array(Set(active.map(\.appName))).sorted()
        fields.append(Field("Active clients", active.isEmpty ? "none" : "\(names.count) — \(names.joined(separator: ", "))", processSource))
        let virtual = device?.primaryStream?.virtualFormat
        fields.append(Field("Mix format", virtual?.compact, .hal("kAudioStreamPropertyVirtualFormat")))
        if input.captureRunning, let tap = input.tapFormat {
            fields.append(Field("Analysis stream", "\(tap.compact) · \(tap.layoutLabel)", .direct("Core Audio aggregate device", "input stream kAudioStreamPropertyVirtualFormat")))
            if let reported = input.reportedTapFormat {
                let differs = abs(reported.sampleRate - tap.sampleRate) > 0.5
                fields.append(Field("Tap object format", reported.compact + (differs ? " (differs from I/O rate)" : ""), .direct("Core Audio tap", "kAudioTapPropertyFormat"), emphasis: differs ? .warning : .normal))
            }
            fields.append(Field("Tap target", input.captureTarget.label, .direct("AudioScope", input.captureTarget.detail)))
            let levels = input.analysis.levels
            let peak = max(levels.maxPeakL, levels.maxPeakR)
            fields.append(Field("Max sample peak", Fmt.db(peak), .derived(Provenance.capture, "max |x| since reset"), emphasis: peak > 0 ? .error : .normal))
            fields.append(Field("Max true peak", Fmt.db(levels.maxTruePeak, unit: "dBTP"), .derived(Provenance.capture, "4× oversampled, BS.1770-4 style"), emphasis: levels.maxTruePeak > 0 ? .warning : .normal))
            fields.append(Field("Overs (> 0 dBFS)", "\(levels.overs)", .derived(Provenance.capture, "count |x| > 1.0"), emphasis: levels.overs > 0 ? .error : .good))
        } else {
            fields.append(Field("Tap", nil, .unknown("Capture is not running")))
        }
        var summary = active.isEmpty ? "no active clients" : "\(active.count) active client\(active.count == 1 ? "" : "s")"
        if let virtual { summary += " · \(virtual.depthLabel) mix" }
        return PipelineStage(id: .coreAudio, name: "Core Audio", summary: summary, fields: fields, confidence: .direct)
    }

    private static func deviceStage(_ device: DeviceSnapshot?) -> PipelineStage {
        guard let device else {
            return PipelineStage(id: .device, name: "No output device", summary: "unknown", fields: [Field("Device", nil, .unknown("No default output device"))], confidence: .unknown)
        }
        let stream = device.primaryStream
        var fields: [Field] = [
            Field("Name", device.name, .hal("kAudioObjectPropertyName")),
            Field("Manufacturer", device.manufacturer, .hal("kAudioObjectPropertyManufacturer")),
            Field("Nominal rate", Fmt.rate(device.nominalRate), .hal("kAudioDevicePropertyNominalSampleRate")),
            Field("Physical format", stream?.physicalFormat.map { "\($0.depthLabel) · \($0.channels)ch" }, .hal("kAudioStreamPropertyPhysicalFormat")),
            Field("Virtual format", stream?.virtualFormat.map { "\($0.depthLabel) · \($0.channels)ch" }, .hal("kAudioStreamPropertyVirtualFormat")),
            Field("I/O buffer", Fmt.frames(device.bufferFrames, rate: device.nominalRate), .hal("kAudioDevicePropertyBufferFrameSize (this process)")),
            Field("Output latency", Fmt.frames(device.totalLatencyFrames, rate: device.nominalRate), .derived(Provenance.coreAudio, "device latency + safety offset + stream latency"))
        ]
        if let scalar = device.volume.scalar {
            var text = Fmt.percent(scalar) ?? ""
            if let db = device.volume.decibels { text += " · \(Fmt.db(db, unit: "dB") ?? "")" }
            fields.append(Field("Volume", text, .hal(device.volume.method), emphasis: scalar < 0.999 ? .warning : .normal))
        } else {
            fields.append(Field("Volume", "no control exposed", .hal(device.volume.method)))
        }
        if let mute = device.mute {
            fields.append(Field("Mute", mute ? "muted" : "off", .hal("kAudioDevicePropertyMute"), emphasis: mute ? .error : .normal))
        }
        fields.append(Field("Exclusive access", device.hogPID.map { "PID \($0)" } ?? "none (shared)", .hal("kAudioDevicePropertyHogMode")))
        if let clock = device.clockSourceName {
            fields.append(Field("Clock source", clock, .hal("kAudioDevicePropertyClockSource")))
        }
        return PipelineStage(id: .device, name: device.name, summary: device.formatSummary, fields: fields, confidence: .direct)
    }

    private static func transportStage(_ device: DeviceSnapshot?) -> PipelineStage {
        guard let device else {
            return PipelineStage(id: .transport, name: "Transport", summary: "unknown", fields: [], confidence: .unknown)
        }
        var fields: [Field] = [
            Field("Transport", device.transportName, .hal("kAudioDevicePropertyTransportType")),
            Field("Terminal", device.primaryStream.flatMap { TerminalType.name($0.terminalType) }, .hal("kAudioStreamPropertyTerminalType")),
            Field("Output channels", "\(device.outputChannels)", .hal("kAudioDevicePropertyStreamConfiguration"))
        ]
        if device.transportType == kAudioDeviceTransportTypeBluetooth || device.transportType == kAudioDeviceTransportTypeBluetoothLE {
            fields.append(Field("Bluetooth codec", nil, .unknown("Core Audio does not expose the negotiated Bluetooth codec")))
        }
        fields.append(Field("Link timing", nil, .notObservable("Packet scheduling and clock recovery happen in the driver and device")))
        return PipelineStage(id: .transport, name: device.transportName, summary: "\(device.transportName) · \(device.outputChannels)ch", fields: fields, confidence: .direct)
    }

    private static func dacStage(_ device: DeviceSnapshot?) -> PipelineStage {
        let fields: [Field] = [
            Field("Endpoint", [device?.manufacturer, device?.name].compactMap { $0 }.joined(separator: " "), .hal("kAudioObjectPropertyName / Manufacturer")),
            Field("Internal DSP", nil, .unknown("Device-side processing is not reported to the host")),
            Field("Reconstruction filter", nil, .unknown("Not exposed by USB Audio Class or Core Audio")),
            Field("Volume implementation", nil, .unknown("Whether volume is applied digitally or in the analog stage is not exposed"))
        ]
        return PipelineStage(id: .dac, name: device?.name ?? "DAC", summary: "internals unknown", fields: fields, confidence: .unknown)
    }

    private static func analogStage() -> PipelineStage {
        let fields: [Field] = [
            Field("Output level", nil, .notObservable("No measurement device attached")),
            Field("Amplifier", nil, .notObservable("Analog domain")),
            Field("Transducer", nil, .notObservable("Headphone, IEM or speaker behaviour is acoustic"))
        ]
        return PipelineStage(id: .analog, name: "Analog output", summary: "not observable", fields: fields, confidence: .notObservable)
    }

    private static func transformations(item: NowPlayingItem?, client: AudioClient?, others: [AudioClient], device: DeviceSnapshot?, input: PipelineInputs) -> [Transformation] {
        var result: [Transformation] = []
        let appName = item?.appName ?? "The application"

        if let src = item?.sampleRate.value, let mix = item?.mixRate.value, abs(src - mix) > 0.5 {
            result.append(Transformation(
                id: "src-app",
                after: .decoder,
                title: "Rate conversion \(Fmt.rateTransition(src, mix))",
                evidence: "\(appName) reports the decoded stream at \(Fmt.rate(src) ?? "") and its mixer at \(Fmt.rate(mix) ?? "") for the same stream.",
                confidence: .derived,
                severity: .attention
            ))
        }

        if let device, let rate = device.nominalRate {
            let routed = client.map { $0.outputDevices.isEmpty || $0.outputDevices.contains(device.id) } ?? true
            let confirmed = client?.outputDevices.contains(device.id) == true
            if let mix = item?.mixRate.value {
                if abs(mix - rate) > 0.5 && routed {
                    result.append(Transformation(
                        id: "src-hal",
                        after: .application,
                        title: "Rate conversion \(Fmt.rateTransition(mix, rate))",
                        evidence: "Application mix rate differs from the device nominal rate; Core Audio converts each client stream to the device rate before mixing." + (confirmed ? " Core Audio reports the client running output on \(device.name)." : " The client's output device could not be confirmed."),
                        confidence: confirmed ? .derived : .inferred,
                        severity: .attention
                    ))
                }
            } else if let src = item?.sampleRate.value, item?.state == .playing, abs(src - rate) > 0.5, routed {
                result.append(Transformation(
                    id: "src-somewhere",
                    after: .application,
                    title: "Rate conversion \(Fmt.rateTransition(src, rate)) · location unknown",
                    evidence: "The source reports \(Fmt.rate(src) ?? "") and \(device.name) runs at \(Fmt.rate(rate) ?? ""), so a conversion must happen between decoder and device. Whether \(appName) or Core Audio performs it is not observable.",
                    confidence: .inferred,
                    severity: .attention
                ))
            }
            if let reported = item?.producerOutput?.sampleRate, abs(reported - rate) > 0.5 {
                result.append(Transformation(
                    id: "producer-mismatch",
                    after: .application,
                    title: "Producer and HAL disagree on device rate",
                    evidence: "\(appName) reports \(Fmt.rate(reported) ?? "") while Core Audio reports \(Fmt.rate(rate) ?? "") for \(device.name).",
                    confidence: .derived,
                    severity: .attention
                ))
            }
        }

        if let client, client.isRunningOutput, !others.isEmpty {
            let names = Array(Set(others.map(\.appName))).sorted()
            result.append(Transformation(
                id: "mix",
                after: .coreAudio,
                title: "Mixed with \(names.count) other client\(names.count == 1 ? "" : "s")",
                evidence: "Core Audio reports running output for \(names.joined(separator: ", ")). Whether those clients are producing non-silent audio is not observable per client.",
                confidence: .direct,
                severity: .attention
            ))
        }

        if let stream = device?.primaryStream, let virtual = stream.virtualFormat, let physical = stream.physicalFormat, virtual.isLinearPCM, physical.isLinearPCM {
            if virtual.isFloat && !physical.isFloat {
                result.append(Transformation(
                    id: "quantise",
                    after: .coreAudio,
                    title: "\(virtual.depthLabel) → \(physical.depthLabel)",
                    evidence: "The mix is carried in the virtual format and the stream's physical format is integer; the HAL or driver quantises on output.",
                    confidence: .derived,
                    severity: .info
                ))
            }
            if let depth = item?.bitDepth.value, Int(physical.bitsPerChannel) < depth {
                result.append(Transformation(
                    id: "wordlength",
                    after: .coreAudio,
                    title: "Word length reduced \(depth) → \(physical.bitsPerChannel)-bit",
                    evidence: "The source reports \(depth)-bit and the device's physical format is \(physical.depthLabel).",
                    confidence: .derived,
                    severity: .problem
                ))
            }
        }

        if let device, let scalar = device.volume.scalar, scalar < 0.999 {
            var title = "Device volume \(Fmt.percent(scalar) ?? "")"
            if let db = device.volume.decibels { title += " (\(Fmt.db(db, unit: "dB") ?? ""))" }
            result.append(Transformation(
                id: "volume",
                after: .device,
                title: title,
                evidence: "Reported through \(device.volume.method). Where the attenuation happens (host, device DSP or analog stage) is not exposed.",
                confidence: .direct,
                severity: .attention
            ))
        }
        if device?.mute == true {
            result.append(Transformation(id: "mute", after: .device, title: "Device muted", evidence: "kAudioDevicePropertyMute = 1", confidence: .direct, severity: .problem))
        }

        if let device {
            if device.transportType == kAudioDeviceTransportTypeBluetooth || device.transportType == kAudioDeviceTransportTypeBluetoothLE {
                result.append(Transformation(
                    id: "bluetooth",
                    after: .transport,
                    title: "Lossy re-encode for Bluetooth",
                    evidence: "Bluetooth audio profiles carry audio through a perceptual codec. The codec negotiated for this link is not exposed by Core Audio.",
                    confidence: .inferred,
                    severity: .attention
                ))
            } else if device.transportType == kAudioDeviceTransportTypeAirPlay {
                result.append(Transformation(
                    id: "airplay",
                    after: .transport,
                    title: "Re-encoded for AirPlay",
                    evidence: "AirPlay re-packetises and re-encodes audio for network transport; its format is not exposed by Core Audio.",
                    confidence: .inferred,
                    severity: .attention
                ))
            }
        }

        if input.captureRunning {
            let levels = input.analysis.levels
            let isolated: Bool
            switch input.captureTarget {
            case .systemMix:
                isolated = client?.isRunningOutput == true && others.isEmpty
            case .process(let objectID, let pid, _):
                isolated = client.map { $0.id == objectID || $0.pid == pid || $0.owner.pid == pid } ?? false
            }
            let sourceStage: StageID = isolated ? .decoder : .coreAudio
            let prefix = isolated ? "" : "In the tapped \(input.captureTarget == .systemMix ? "system mix" : input.captureTarget.label): "
            let titled: (String) -> String = { text in
                prefix.isEmpty ? text.prefix(1).uppercased() + text.dropFirst() : prefix + text
            }
            let mixNote = isolated ? "" : " Measured on the tap, which does not isolate the traced source, so this is not attributed to it."
            if levels.overs > 0 {
                result.append(Transformation(
                    id: "overs",
                    after: .coreAudio,
                    title: "\(levels.overs) samples above 0 dBFS in the mix",
                    evidence: "Measured on the tap. Samples beyond ±1.0 clip when the float mix is converted to an integer physical format." + mixNote,
                    confidence: .derived,
                    severity: .problem
                ))
            }
            if levels.clippedRuns > 0 {
                result.append(Transformation(
                    id: "clipped-runs",
                    after: sourceStage,
                    title: titled("\(levels.clippedRuns) flat-topped runs at full scale"),
                    evidence: "Runs of three or more identical samples above −0.1 dBFS, consistent with clipping already present in the source material." + mixNote,
                    confidence: .inferred,
                    severity: .attention
                ))
            }
            if let bandwidth = input.analysis.bandwidth {
                let rate = input.tapFormat?.sampleRate ?? device?.nominalRate ?? 0
                if rate >= 88_200, bandwidth.ceilingHz < 24_500 {
                    result.append(Transformation(
                        id: "band-limited",
                        after: .coreAudio,
                        title: titled("content band-limited to ≈\(Fmt.frequency(bandwidth.ceilingHz) ?? "") at \(Fmt.rate(rate) ?? "")"),
                        evidence: String(format: "Long-term spectrum shows nothing within 60 dB of the 200 Hz–5 kHz reference above the ceiling over %.0f s. Consistent with material that originated at 48 kHz or below being upsampled; it does not show where.", bandwidth.observedSeconds) + mixNote,
                        confidence: .inferred,
                        severity: .info
                    ))
                }
                if bandwidth.steep, bandwidth.ceilingHz >= 14_000, bandwidth.ceilingHz <= 20_600 {
                    let drop = bandwidth.dropDB.map { String(format: "%.0f dB", $0) } ?? "a large step"
                    result.append(Transformation(
                        id: "lowpass",
                        after: sourceStage,
                        title: titled("steep low-pass at ≈\(Fmt.frequency(bandwidth.ceilingHz) ?? "")"),
                        evidence: "The long-term spectrum falls by \(drop) within half an octave above the cutoff. Typical of perceptual (lossy) encoders; deliberate filtering produces the same shape." + mixNote,
                        confidence: .inferred,
                        severity: .info
                    ))
                }
            }
        }
        return result
    }

    private static func checklist(item: NowPlayingItem?, client: AudioClient?, others: [AudioClient], active: [AudioClient], device: DeviceSnapshot?, input: PipelineInputs) -> [ChecklistItem] {
        var items: [ChecklistItem] = []

        if let src = item?.sampleRate.value, let rate = device?.nominalRate {
            let pass = abs(src - rate) < 0.5
            items.append(ChecklistItem(id: "rate", label: "Source rate equals device rate", result: pass ? .pass : .fail, detail: "\(Fmt.rate(src) ?? "") vs \(Fmt.rate(rate) ?? "")", confidence: item?.sampleRate.confidence ?? .unknown))
        } else {
            items.append(ChecklistItem(id: "rate", label: "Source rate equals device rate", result: .unknown, detail: "Source sample rate not exposed", confidence: .unknown))
        }

        if client != nil {
            items.append(ChecklistItem(id: "clients", label: "No other clients running output", result: others.isEmpty ? .pass : .fail, detail: others.isEmpty ? "Only this source is running output" : Array(Set(others.map(\.appName))).sorted().joined(separator: ", "), confidence: .direct))
        } else {
            items.append(ChecklistItem(id: "clients", label: "No other clients running output", result: active.count <= 1 ? .pass : .fail, detail: "\(active.count) client(s) running output", confidence: .direct))
        }

        if let device {
            if let hog = device.hogPID, let client, hog == client.pid || hog == client.owner.pid {
                items.append(ChecklistItem(id: "exclusive", label: "Source holds exclusive access", result: .pass, detail: "Hog mode owned by PID \(hog)", confidence: .direct))
            } else {
                items.append(ChecklistItem(id: "exclusive", label: "Source holds exclusive access", result: .fail, detail: "Device is shared; audio passes through the Core Audio mixer", confidence: .direct))
            }
            if let scalar = device.volume.scalar {
                items.append(ChecklistItem(id: "volume", label: "Device volume at 100 %", result: scalar >= 0.999 ? .pass : .fail, detail: Fmt.percent(scalar) ?? "", confidence: .direct))
            } else {
                items.append(ChecklistItem(id: "volume", label: "Device volume at 100 %", result: .pass, detail: "No volume control exposed", confidence: .direct))
            }
            if let depth = item?.bitDepth.value, let physical = device.primaryStream?.physicalFormat {
                items.append(ChecklistItem(id: "depth", label: "Physical word length ≥ source bit depth", result: Int(physical.bitsPerChannel) >= depth ? .pass : .fail, detail: "\(depth)-bit source, \(physical.depthLabel) device", confidence: .derived))
            } else {
                items.append(ChecklistItem(id: "depth", label: "Physical word length ≥ source bit depth", result: .unknown, detail: "Source bit depth not exposed", confidence: .unknown))
            }
        }

        if input.captureRunning {
            let overs = input.analysis.levels.overs
            items.append(ChecklistItem(id: "overs", label: "No samples above 0 dBFS in the mix", result: overs == 0 ? .pass : .fail, detail: "\(overs) overs since reset", confidence: .derived))
        } else {
            items.append(ChecklistItem(id: "overs", label: "No samples above 0 dBFS in the mix", result: .unknown, detail: "Capture not running", confidence: .unknown))
        }

        items.append(ChecklistItem(id: "app-dsp", label: "No processing inside the application", result: .unknown, detail: "Application-internal processing is not observable", confidence: .unknown))
        return items
    }

    private static func observability(item: NowPlayingItem?, client: AudioClient?, device: DeviceSnapshot?, input: PipelineInputs) -> [Field] {
        [
            Field("Source metadata", item?.metadata.source, item?.metadata ?? .unknown("No provider reports playback")),
            Field("Source codec", item?.codec.value.map { _ in item?.codec.provenance.source ?? "" }, item?.codec.provenance ?? .unknown("No source")),
            Field("Application mix", item?.mixRate.value.map { _ in item?.mixRate.provenance.source ?? "" }, item?.mixRate.provenance ?? .unknown("Application-private")),
            Field("Core Audio clients", "process objects", .direct(Provenance.coreAudio, "kAudioHardwarePropertyProcessObjectList")),
            Field("Device formats", device.map { _ in "HAL properties" }, .direct(Provenance.coreAudio, "stream and device properties")),
            Field("Mix PCM", input.captureRunning ? "process tap" : nil, input.captureRunning ? .derived(Provenance.capture, "DSP on tapped samples") : .unknown("Capture not running")),
            Field("Transport link", nil, .notObservable("Driver and device internals")),
            Field("DAC internal DSP", nil, .unknown("Not reported to the host")),
            Field("DAC reconstruction filter", nil, .unknown("Not reported to the host")),
            Field("Analog output", nil, .notObservable("Requires an external measurement device")),
            Field("Amplifier / transducer", nil, .notObservable("Acoustic domain"))
        ]
    }
}
