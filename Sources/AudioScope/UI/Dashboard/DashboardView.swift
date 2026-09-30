// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let pipeline = model.pipeline
        ScrollView {
            VStack(spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 10) {
                        NowPlayingPanel(item: model.focusedItem)
                        ActiveSourcesPanel()
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 10) {
                        SignalSummaryPanel(snapshot: model.capture.snapshot, running: model.capture.isRunning)
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 10) {
                        DeviceSummaryPanel(device: model.devices.defaultDevice)
                        ObservabilityPanel(fields: pipeline.observability)
                    }
                    .frame(maxWidth: .infinity)
                }
                HStack(alignment: .top, spacing: 10) {
                    ResamplingPathPanel(pipeline: pipeline, device: model.devices.defaultDevice)
                        .frame(maxWidth: .infinity)
                    MusicalSummaryPanel()
                        .frame(width: 460)
                }
                PathStrip(pipeline: pipeline)
                HStack(alignment: .top, spacing: 10) {
                    Panel("Spectrum", detail: spectrumDetail) {
                        SpectrumPlot(spectrum: model.capture.snapshot.spectrum, showPeaks: true)
                            .frame(height: 190)
                    }
                    .frame(maxWidth: .infinity)
                    RecentEventsPanel(events: Array(model.log.events.suffix(12).reversed()))
                        .frame(width: 420)
                }
            }
            .padding(12)
        }
    }

    private var spectrumDetail: String {
        let s = model.capture.snapshot.spectrum
        guard s.fftSize > 0 else { return "capture off" }
        return "FFT \(s.fftSize) · \(String(format: "%.1f", s.binWidth)) Hz/bin"
    }
}

struct NowPlayingPanel: View {
    let item: NowPlayingItem?

    var body: some View {
        Panel("Now Playing", detail: item.map { "\($0.appName) · \($0.state.label)" }) {
            if let item {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayTitle)
                        .font(Theme.ui(14, weight: .semibold))
                        .foregroundStyle(Theme.value)
                        .lineLimit(2)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle).font(Theme.ui(11.5)).foregroundStyle(Theme.label).lineLimit(1)
                    }
                    if let position = item.livePosition(), let duration = item.duration, duration > 0 {
                        ProgressLine(fraction: position / duration)
                            .padding(.vertical, 6)
                        Text("\(Fmt.trackTime(position) ?? "") / \(Fmt.trackTime(duration) ?? "")")
                            .font(Theme.mono(10)).foregroundStyle(Theme.label)
                    }
                }
                .padding(.bottom, 8)
                FieldList(fields: [
                    Field("Service", item.service, format: { $0 }),
                    Field("Codec", item.codec.value.map { codec in item.container.value.map { "\(codec) / \($0)" } ?? codec }, item.codec.provenance),
                    Field("Bitrate", item.bitrate, format: { Fmt.bitrate($0) }),
                    Field("Sample rate", item.sampleRate, format: { Fmt.rate($0) }),
                    Field("Bit depth", item.bitDepth, format: { "\($0)-bit" }),
                    Field("Channels", item.channels, format: { "\($0)" })
                ], labelWidth: 84)
                if let note = item.note {
                    Text(note).font(Theme.ui(10)).foregroundStyle(Theme.faint).padding(.top, 4)
                }
            } else {
                EmptyNote(text: "No source reports playback. Music and Spotify are detected automatically; Safari and Brave need their probe enabled under Sources; Forge connects through the telemetry bridge.")
            }
        }
    }
}

struct ProgressLine: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.raised)
                Rectangle().fill(Theme.label).frame(width: geo.size.width * CGFloat(max(0, min(1, fraction))))
            }
        }
        .frame(height: 2)
    }
}

struct ActiveSourcesPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let active = model.processes.activeOutputClients
        Panel("Active Sources", detail: "Core Audio clients") {
            if active.isEmpty {
                EmptyNote(text: "No process is running audio output.")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(active) { client in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            StatusDot(color: Theme.green)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(client.appName).font(Theme.ui(11.5, weight: .medium)).foregroundStyle(Theme.value)
                                Text(client.processLabel).font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                                if let item = model.nowPlaying.items.first(where: { PipelineBuilder.matchClient($0, in: [client]) != nil }) {
                                    Text([item.service.value, item.formatSummary].compactMap { $0 }.joined(separator: " · "))
                                        .font(Theme.mono(9.5)).foregroundStyle(Theme.value.opacity(0.8)).lineLimit(1)
                                }
                            }
                            Spacer()
                            ConfidenceTag(confidence: client.owner.provenance.confidence)
                        }
                        .help(client.owner.provenance.tooltip)
                    }
                    Text("Per-client stream formats are not exposed by Core Audio.")
                        .font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
                }
            }
        }
    }
}

struct SignalSummaryPanel: View {
    let snapshot: AnalysisSnapshot
    let running: Bool

    var body: some View {
        let l = snapshot.levels
        let loud = snapshot.loudness
        Panel("Signal", detail: running ? "tap · \(Fmt.rate(snapshot.sampleRate) ?? "")" : "capture off") {
            VStack(alignment: .leading, spacing: 6) {
                meterRow("L", rms: l.rmsL, peak: l.peakL, hold: l.holdL)
                meterRow("R", rms: l.rmsR, peak: l.peakR, hold: l.holdR)
            }
            .padding(.bottom, 8)
            Group {
                Metric(label: "RMS L / R", value: "\(Fmt.db(l.rmsL, unit: "") ?? "—") / \(Fmt.db(l.rmsR, unit: "") ?? "—") dBFS", confidence: running ? .derived : nil)
                Metric(label: "Peak L / R", value: "\(Fmt.db(l.holdL, unit: "") ?? "—") / \(Fmt.db(l.holdR, unit: "") ?? "—") dBFS", color: Theme.levelColor(max(l.holdL, l.holdR)), confidence: running ? .derived : nil)
                Metric(label: "True peak", value: Fmt.db(max(l.truePeakL, l.truePeakR), unit: "dBTP") ?? "—", color: max(l.truePeakL, l.truePeakR) > 0 ? Theme.amber : Theme.value, confidence: running ? .derived : nil, help: "4× oversampled estimate; can under-read by up to ~0.5 dB")
                Metric(label: "Momentary", value: Fmt.db(loud.momentary, unit: "LUFS") ?? "—", confidence: running ? .derived : nil)
                Metric(label: "Short-term", value: Fmt.db(loud.shortTerm, unit: "LUFS") ?? "—", confidence: running ? .derived : nil)
                Metric(label: "Integrated", value: Fmt.db(loud.integrated, unit: "LUFS") ?? "—", confidence: running ? .derived : nil, help: "Gated per ITU-R BS.1770-4 since capture start or last reset")
                Metric(label: "Crest L / R", value: "\(Fmt.db(l.crestL, unit: "") ?? "—") / \(Fmt.db(l.crestR, unit: "") ?? "—") dB", confidence: running ? .derived : nil)
                Metric(label: "Correlation", value: Fmt.signed(l.correlation) ?? "—", color: (l.correlation ?? 1) < 0 ? Theme.red : Theme.value, confidence: running ? .derived : nil)
                Metric(label: "Overs > 0 dBFS", value: "\(l.overs)", color: l.overs > 0 ? Theme.red : Theme.value, confidence: running ? .derived : nil)
                Metric(label: "Clipped runs", value: "\(l.clippedRuns)", color: l.clippedRuns > 0 ? Theme.amber : Theme.value, confidence: running ? .inferred : nil)
            }
            if let bw = snapshot.bandwidth {
                Metric(label: "Content ceiling", value: "≈ \(Fmt.frequency(bw.ceilingHz) ?? "")\(bw.steep ? " (steep)" : "")", confidence: .inferred, help: "Highest band within 60 dB of the 200 Hz–5 kHz reference in the long-term spectrum")
            }
        }
    }

    private func meterRow(_ label: String, rms: Float, peak: Float, hold: Float) -> some View {
        HStack(spacing: 6) {
            Text(label).font(Theme.mono(9.5)).foregroundStyle(Theme.label).frame(width: 10)
            VStack(spacing: 2) {
                LevelBar(value: peak, hold: hold, height: 5)
                LevelBar(value: rms, height: 5)
            }
        }
    }
}

struct DeviceSummaryPanel: View {
    let device: DeviceSnapshot?

    var body: some View {
        Panel("Audio Device", detail: device?.transportName) {
            if let device {
                Text(device.name).font(Theme.ui(13, weight: .semibold)).foregroundStyle(Theme.value).padding(.bottom, 6)
                FieldList(fields: [
                    Field("Manufacturer", device.manufacturer, .hal("kAudioObjectPropertyManufacturer")),
                    Field("Current format", device.primaryStream?.physicalFormat?.depthLabel, .hal("kAudioStreamPropertyPhysicalFormat")),
                    Field("Sample rate", Fmt.rate(device.nominalRate), .hal("kAudioDevicePropertyNominalSampleRate")),
                    Field("Output", "\(device.outputChannels) channels", .hal("kAudioDevicePropertyStreamConfiguration")),
                    Field("Buffer", Fmt.frames(device.bufferFrames, rate: device.nominalRate), .hal("kAudioDevicePropertyBufferFrameSize")),
                    Field("Supported rates", device.discreteRates.map { Fmt.number($0 / 1000) }.joined(separator: " · ") + " kHz", .hal("kAudioDevicePropertyAvailableNominalSampleRates")),
                    Field("Volume", device.volume.scalar.flatMap { Fmt.percent($0) } ?? "no control", .hal(device.volume.method))
                ], labelWidth: 96)
            } else {
                EmptyNote(text: "No default output device.")
            }
        }
    }
}

struct ObservabilityPanel: View {
    let fields: [Field]

    var body: some View {
        Panel("Observability") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(fields) { field in
                    HStack {
                        Text(field.label).font(Theme.ui(11)).foregroundStyle(Theme.label)
                        Spacer()
                        ConfidenceTag(confidence: field.confidence, long: true)
                    }
                    .padding(.vertical, 2.5)
                    .help(field.provenance.tooltip)
                }
            }
        }
    }
}

struct PathStrip: View {
    let pipeline: Pipeline
    @Environment(AppModel.self) private var model

    var body: some View {
        Panel("Path", detail: "click a stage for TRACE") {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(pipeline.stages.enumerated()), id: \.element.id) { index, stage in
                        Button {
                            model.selectedStage = stage.id
                            model.screen = .trace
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 4) {
                                    Text(stage.id.title).font(.system(size: 9, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.label)
                                    ConfidenceTag(confidence: stage.confidence)
                                }
                                Text(stage.name).font(Theme.ui(11, weight: .medium)).foregroundStyle(Theme.value).lineLimit(1)
                                Text(stage.summary).font(Theme.mono(9.5)).foregroundStyle(Theme.label).lineLimit(2)
                            }
                            .frame(width: 150, alignment: .leading)
                            .padding(8)
                            .background(Theme.raised)
                        }
                        .buttonStyle(.plain)
                        if index < pipeline.stages.count - 1 {
                            let transforms = pipeline.transformations(after: stage.id)
                            VStack(spacing: 2) {
                                Text("→").font(Theme.mono(12)).foregroundStyle(transforms.isEmpty ? Theme.faint : Theme.amber)
                                if !transforms.isEmpty {
                                    Text("\(transforms.count)").font(Theme.mono(9)).foregroundStyle(Theme.amber)
                                }
                            }
                            .frame(width: 24)
                            .padding(.top, 18)
                        }
                    }
                }
            }
        }
    }
}

struct RecentEventsPanel: View {
    let events: [AudioEvent]

    var body: some View {
        Panel("Events", detail: "latest") {
            if events.isEmpty {
                EmptyNote(text: "No events yet.")
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(events) { event in
                        EventRow(event: event, compact: true)
                    }
                }
            }
        }
    }
}
