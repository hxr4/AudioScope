// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let pipeline = model.pipeline
        let snapshot = model.capture.snapshot
        let running = model.capture.isRunning
        ScrollView {
            SeamStack {
                ResamplingPathPanel(pipeline: pipeline, device: model.devices.defaultDevice)
                SeamRow {
                    Cell("Live Spectrum", detail: spectrumDetail) {
                        SpectrumPlot(spectrum: snapshot.spectrum, showPeaks: true)
                            .frame(height: 220)
                            .overlay(alignment: .topLeading) {
                                if !running { CaptureHint().padding(12) }
                            }
                    }
                    LevelsCell(snapshot: snapshot, running: running)
                        .frame(width: 330)
                }
                SeamRow {
                    Cell("Spectrogram", detail: "log frequency · newest right") {
                        SpectrogramPlot(image: snapshot.spectrogram, nyquist: snapshot.spectrum.nyquist)
                            .frame(height: 170)
                    }
                    Cell("1/3 Octave", detail: "dBFS") {
                        OctavePlot(bands: snapshot.thirdOctave)
                            .frame(height: 170)
                    }
                    Cell("Goniometer", detail: Fmt.signed(snapshot.levels.correlation).map { "corr \($0)" } ?? "—") {
                        GoniometerPlot(points: snapshot.scope)
                            .frame(height: 170)
                    }
                    .frame(width: 210)
                    DeviceClockCell(device: model.devices.defaultDevice)
                        .frame(width: 290)
                }
                SeamRow {
                    MusicalSummaryPanel()
                    NowPlayingPanel(item: model.focusedItem)
                    ActiveSourcesPanel()
                }
                SeamRow {
                    RecentEventsPanel(events: Array(model.log.events.suffix(10).reversed()))
                    ObservabilityPanel(fields: pipeline.observability)
                        .frame(width: 330)
                }
            }
        }
    }

    private var spectrumDetail: String {
        let s = model.capture.snapshot.spectrum
        guard s.fftSize > 0 else { return "capture off" }
        return "FFT \(s.fftSize) · \(String(format: "%.1f", s.binWidth)) Hz/bin · peak hold"
    }
}

struct LevelsCell: View {
    let snapshot: AnalysisSnapshot
    let running: Bool

    var body: some View {
        let l = snapshot.levels
        let loud = snapshot.loudness
        Cell("Levels & Loudness", detail: running ? Fmt.rate(snapshot.sampleRate) : "capture off") {
            VStack(alignment: .leading, spacing: 4) {
                meter("L", rms: l.rmsL, peak: l.peakL, hold: l.holdL)
                meter("R", rms: l.rmsR, peak: l.peakR, hold: l.holdR)
            }
            .padding(.bottom, 8)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    readout("Momentary", Fmt.db(loud.momentary, unit: "LUFS"))
                    readout("Short-term", Fmt.db(loud.shortTerm, unit: "LUFS"))
                }
                GridRow {
                    readout("Integrated", Fmt.db(loud.integrated, unit: "LUFS"))
                    readout("Range", Fmt.db(loud.range, unit: "LU"))
                }
                GridRow {
                    readout("True peak", Fmt.db(max(l.truePeakL, l.truePeakR), unit: "dBTP"), color: max(l.truePeakL, l.truePeakR) > 0 ? Theme.amber : Theme.value)
                    readout("Max true peak", Fmt.db(l.maxTruePeak, unit: "dBTP"), color: l.maxTruePeak > 0 ? Theme.amber : Theme.value)
                }
                GridRow {
                    readout("RMS L / R", "\(Fmt.db(l.rmsL, unit: "") ?? "—") / \(Fmt.db(l.rmsR, unit: "") ?? "—")")
                    readout("Crest L / R", "\(Fmt.db(l.crestL, unit: "") ?? "—") / \(Fmt.db(l.crestR, unit: "") ?? "—") dB")
                }
                GridRow {
                    readout("Correlation", Fmt.signed(l.correlation), color: (l.correlation ?? 1) < 0 ? Theme.red : Theme.value)
                    readout("Overs · clipped runs", "\(l.overs) · \(l.clippedRuns)", color: l.overs > 0 ? Theme.red : (l.clippedRuns > 0 ? Theme.amber : Theme.value))
                }
            }
            Text("All values DERIVED from the tapped PCM. True peak: 4× oversampled estimate. Loudness: ITU-R BS.1770-4.")
                .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func meter(_ label: String, rms: Float, peak: Float, hold: Float) -> some View {
        HStack(spacing: 6) {
            Text(label).font(Theme.mono(9)).foregroundStyle(Theme.label).frame(width: 10)
            VStack(spacing: 2) {
                LevelBar(value: peak, hold: hold, height: 5)
                LevelBar(value: rms, height: 5)
            }
        }
    }

    private func readout(_ label: String, _ value: String?, color: Color = Theme.value) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            QuietLabel(label)
            Text(running ? (value ?? "—") : "—").font(Theme.mono(12)).foregroundStyle(running ? color : Theme.unknown).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DeviceClockCell: View {
    let device: DeviceSnapshot?

    var body: some View {
        Cell("Device & Clock", detail: device?.transportName) {
            if let device {
                Text(device.name).font(Theme.ui(12, weight: .semibold)).foregroundStyle(Theme.value).padding(.bottom, 4).lineLimit(1)
                FieldList(fields: [
                    Field("Nominal rate", Fmt.rate(device.nominalRate), .hal("kAudioDevicePropertyNominalSampleRate")),
                    Field("Physical", device.primaryStream?.physicalFormat?.compact, .hal("kAudioStreamPropertyPhysicalFormat")),
                    Field("Clock", device.clockSourceName ?? device.clockDomain.map { "domain \($0)" }, .hal("kAudioDevicePropertyClockSource")),
                    Field("Buffer", Fmt.frames(device.bufferFrames, rate: device.nominalRate), .hal("kAudioDevicePropertyBufferFrameSize")),
                    Field("Latency", Fmt.frames(device.totalLatencyFrames, rate: device.nominalRate), .hal("kAudioDevicePropertyLatency + stream latency")),
                    Field("Supported", device.discreteRates.map { Fmt.number($0 / 1000) }.joined(separator: " · ") + " kHz", .hal("kAudioDevicePropertyAvailableNominalSampleRates")),
                    Field("Volume", device.volume.scalar.flatMap { Fmt.percent($0) } ?? "no control", .hal(device.volume.method))
                ], labelWidth: 80)
            } else {
                EmptyNote(text: "No default output device.")
            }
        }
    }
}

struct NowPlayingPanel: View {
    let item: NowPlayingItem?

    var body: some View {
        Cell("Now Playing", detail: item.map { "\($0.appName) · \($0.state.label)" }) {
            if let item {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayTitle)
                        .font(Theme.ui(13, weight: .semibold))
                        .foregroundStyle(Theme.value)
                        .lineLimit(2)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle).font(Theme.ui(11)).foregroundStyle(Theme.label).lineLimit(1)
                    }
                    if let position = item.livePosition(), let duration = item.duration, duration > 0 {
                        ProgressLine(fraction: position / duration)
                            .padding(.vertical, 5)
                        Text("\(Fmt.trackTime(position) ?? "") / \(Fmt.trackTime(duration) ?? "")")
                            .font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                    }
                }
                .padding(.bottom, 6)
                FieldList(fields: [
                    Field("Service", item.service, format: { $0 }),
                    Field("Codec", item.codec.value.map { codec in item.container.value.map { "\(codec) / \($0)" } ?? codec }, item.codec.provenance),
                    Field("Bitrate", item.bitrate, format: { Fmt.bitrate($0) }),
                    Field("Sample rate", item.sampleRate, format: { Fmt.rate($0) }),
                    Field("Bit depth", item.bitDepth, format: { "\($0)-bit" }),
                    Field("Channels", item.channels, format: { "\($0)" })
                ], labelWidth: 80)
                if let note = item.note {
                    Text(note).font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 4)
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
        Cell("Active Sources", detail: "Core Audio clients") {
            if active.isEmpty {
                EmptyNote(text: "No process is running audio output.")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(active) { client in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            StatusDot(color: Theme.green)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(client.appName).font(Theme.ui(11, weight: .medium)).foregroundStyle(Theme.value)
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

struct ObservabilityPanel: View {
    let fields: [Field]

    var body: some View {
        Cell("Observability", detail: "what this Mac can see") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(fields) { field in
                    HStack {
                        Text(field.label).font(Theme.ui(10.5)).foregroundStyle(Theme.label)
                        Spacer()
                        ConfidenceTag(confidence: field.confidence, long: true)
                    }
                    .padding(.vertical, 2)
                    .help(field.provenance.tooltip)
                }
            }
        }
    }
}

struct RecentEventsPanel: View {
    let events: [AudioEvent]

    var body: some View {
        Cell("Events", detail: "latest") {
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
