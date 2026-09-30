// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

enum SignalMode: String, CaseIterable, Identifiable {
    case fft = "FFT"
    case spectrum = "LOG SPECTRUM"
    case octave = "OCTAVE"
    case third = "1/3 OCTAVE"
    case spectrogram = "SPECTROGRAM"
    case stereo = "GONIOMETER"
    case waveform = "WAVEFORM"

    var id: String { rawValue }
}

struct SignalView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("signalMode") private var mode: SignalMode = .spectrum

    var body: some View {
        let snapshot = model.capture.snapshot
        VStack(spacing: 0) {
            SignalToolbar(mode: $mode)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Hairline()
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    plot(snapshot)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .topLeading) {
                            if !model.capture.isRunning {
                                CaptureHint().padding(20)
                            } else if model.isolatedTargetIdle {
                                IsolatedIdleHint().padding(20)
                            }
                        }
                    Hairline()
                    Text(caption(snapshot))
                        .font(Theme.mono(9.5))
                        .foregroundStyle(Theme.faint)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                Hairline(vertical: true)
                ScrollView {
                    SignalMetrics(snapshot: snapshot, running: model.capture.isRunning)
                        .padding(12)
                }
                .frame(width: 300)
            }
        }
    }

    @ViewBuilder
    private func plot(_ snapshot: AnalysisSnapshot) -> some View {
        switch mode {
        case .fft:
            SpectrumPlot(spectrum: snapshot.linearSpectrum, linear: true)
                .padding(8)
        case .spectrum:
            SpectrumPlot(spectrum: snapshot.spectrum)
                .padding(8)
        case .spectrogram:
            SpectrogramPlot(image: snapshot.spectrogram, nyquist: snapshot.spectrum.nyquist)
                .padding(8)
        case .waveform:
            WaveformPlot(waveform: snapshot.waveform)
                .padding(8)
        case .octave:
            OctavePlot(bands: snapshot.octave)
                .padding(8)
        case .third:
            OctavePlot(bands: snapshot.thirdOctave)
                .padding(8)
        case .stereo:
            HStack(spacing: 16) {
                GoniometerPlot(points: snapshot.scope)
                    .aspectRatio(1, contentMode: .fit)
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader("Phase correlation")
                    CorrelationBar(value: snapshot.levels.correlation)
                        .frame(width: 240)
                    Metric(label: "Correlation (300 ms)", value: Fmt.signed(snapshot.levels.correlation) ?? "—", confidence: .derived)
                    Metric(label: "Balance L/R", value: Fmt.db(snapshot.levels.balance, unit: "dB") ?? "—", confidence: .derived)
                    Metric(label: "Side / Mid", value: Fmt.db(snapshot.levels.sideToMid, unit: "dB") ?? "—", confidence: .derived)
                    Text("Goniometer: vertical = mid (L+R), horizontal = side (R−L). A vertical line is mono; a horizontal line is out-of-phase.")
                        .font(Theme.ui(10)).foregroundStyle(Theme.faint)
                        .frame(width: 240, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
            }
            .padding(12)
        }
    }

    private func caption(_ snapshot: AnalysisSnapshot) -> String {
        let s = snapshot.spectrum
        switch mode {
        case .fft:
            guard s.fftSize > 0 else { return "—" }
            return "Hann window · FFT \(s.fftSize) · \(String(format: "%.2f", s.binWidth)) Hz/bin · linear frequency, max of bins per column · same averaged spectrum as every other view"
        case .spectrum:
            guard s.fftSize > 0 else { return "—" }
            return "Hann window · FFT \(s.fftSize) · \(String(format: "%.2f", s.binWidth)) Hz/bin · mean of L/R power · 0 dB = full-scale sine · faint trace = peak hold"
        case .spectrogram:
            return "Instantaneous power, log frequency 20 Hz – \(Fmt.frequency(s.nyquist) ?? "") · floor \(Int(model.capture.settings.spectrogramFloor)) dBFS · newest on the right"
        case .waveform:
            return String(format: "Min/max envelope of the last %.0f ms per channel · ±1.0 = full scale", snapshot.waveform.window * 1000)
        case .octave, .third:
            return "\(mode == .octave ? "1/1" : "1/3")-octave bands summed from the averaged FFT (ENBW-corrected) · grey = narrower than two FFT bins, not resolved"
        case .stereo:
            return "Last 2048 frames · \(model.capture.settings.scopeAGC ? "auto-gain on" : "fixed scale")"
        }
    }
}

struct IsolatedIdleHint: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("TAPPED APP IS SILENT").font(Theme.header).tracking(1.2).foregroundStyle(Theme.amber)
            Text("The tap is isolated to \(model.capture.target.label), which is not running audio output. Other apps are not measured while a single app is tapped.")
                .font(Theme.ui(11)).foregroundStyle(Theme.label)
                .fixedSize(horizontal: false, vertical: true)
            ToolbarButton(title: "Tap system mix", active: true) {
                model.tapSystemMix()
            }
        }
        .padding(12)
        .frame(maxWidth: 360, alignment: .leading)
        .background(Theme.panel)
        .overlay(Rectangle().stroke(Theme.separator, lineWidth: 0.5))
    }
}

struct CaptureHint: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("CAPTURE IS OFF").font(Theme.header).tracking(1.2).foregroundStyle(Theme.amber)
            if case .failed(let message) = model.capture.state {
                Text(message).font(Theme.mono(10.5)).foregroundStyle(Theme.red)
            }
            Text("AudioScope analyses PCM from a Core Audio process tap. macOS asks once for System Audio Recording permission.")
                .font(Theme.ui(11)).foregroundStyle(Theme.label)
            ToolbarButton(title: "Start system mix capture", active: true) {
                model.startCapture(.systemMix)
            }
        }
        .padding(12)
        .frame(maxWidth: 360, alignment: .leading)
        .background(Theme.panel)
        .overlay(Rectangle().stroke(Theme.separator, lineWidth: 0.5))
    }
}

struct AveragingOption: Identifiable {
    let name: String
    let value: Float
    var id: String { name }

    static let all = [
        AveragingOption(name: "Off", value: 0),
        AveragingOption(name: "Fast", value: 0.5),
        AveragingOption(name: "Medium", value: 0.7),
        AveragingOption(name: "Slow", value: 0.9)
    ]
}

struct SignalToolbar: View {
    @Environment(AppModel.self) private var model
    @Binding var mode: SignalMode

    var body: some View {
        HStack(spacing: 10) {
            SegmentPicker(options: SignalMode.allCases, selection: $mode) { $0.rawValue }
            Spacer()
            Menu {
                Button("System mix") { model.startCapture(.systemMix) }
                Divider()
                ForEach(model.processes.activeOutputClients) { client in
                    Button("\(client.appName) — \(client.processLabel)") { model.analyze(client: client) }
                }
            } label: {
                Text("TAP: \(model.capture.target.label.uppercased())").font(.system(size: 9.5, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            settingsMenus
            ToolbarButton(title: "Reset stats") {
                model.capture.resetStatistics()
            }
        }
    }

    @ViewBuilder
    private var settingsMenus: some View {
        let settings = model.capture.settings
        switch mode {
        case .fft, .spectrum, .spectrogram, .octave, .third:
            Menu {
                ForEach([4096, 8192, 16384, 32768], id: \.self) { size in
                    Button("\(size)\(size == settings.fftSize ? " ✓" : "")") { update { $0.fftSize = size } }
                }
            } label: {
                Text("FFT \(settings.fftSize)").font(.system(size: 9.5, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Menu {
                ForEach(AveragingOption.all) { option in
                    Button("\(option.name)\(abs(option.value - settings.averaging) < 0.01 ? " ✓" : "")") { update { $0.averaging = option.value } }
                }
            } label: {
                Text("AVG \(averagingName(settings.averaging))").font(.system(size: 9.5, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            if mode == .spectrogram {
                Menu {
                    ForEach([-90, -120, -140], id: \.self) { floor in
                        Button("\(floor) dBFS") { update { $0.spectrogramFloor = Float(floor) } }
                    }
                } label: {
                    Text("FLOOR \(Int(settings.spectrogramFloor))").font(.system(size: 9.5, weight: .semibold))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        case .waveform:
            SegmentPicker(options: [0.01, 0.05, 0.25, 1.0], selection: Binding(get: { settings.waveformWindow }, set: { value in update { $0.waveformWindow = value } })) { value in
                value < 1 ? "\(Int(value * 1000)) MS" : "1 S"
            }
        case .stereo:
            ToolbarButton(title: settings.scopeAGC ? "AGC on" : "AGC off", active: settings.scopeAGC) {
                update { $0.scopeAGC.toggle() }
            }
        }
    }

    private func averagingName(_ value: Float) -> String {
        switch value {
        case ..<0.05: return "OFF"
        case ..<0.6: return "FAST"
        case ..<0.8: return "MEDIUM"
        default: return "SLOW"
        }
    }

    private func update(_ change: (inout AnalyzerSettings) -> Void) {
        var settings = model.capture.settings
        change(&settings)
        model.capture.update(settings)
    }
}

struct SignalMetrics: View {
    let snapshot: AnalysisSnapshot
    let running: Bool

    private var rateMismatch: Bool {
        guard let measured = snapshot.measuredRate, snapshot.sampleRate > 0 else { return false }
        return abs(measured / snapshot.sampleRate - 1) > 0.1
    }

    var body: some View {
        let l = snapshot.levels
        let loud = snapshot.loudness
        let c: Confidence? = running ? .derived : nil
        VStack(alignment: .leading, spacing: 10) {
            Panel("Levels", detail: "dBFS") {
                VStack(spacing: 4) {
                    HStack(spacing: 6) {
                        Text("L").font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                        LevelBar(value: l.peakL, hold: l.holdL)
                    }
                    HStack(spacing: 6) {
                        Text("R").font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                        LevelBar(value: l.peakR, hold: l.holdR)
                    }
                }
                .padding(.bottom, 6)
                Metric(label: "RMS L", value: Fmt.db(l.rmsL) ?? "—", confidence: c, help: "Unweighted RMS over 300 ms; a full-scale sine reads −3.01 dBFS (no AES17 offset)")
                Metric(label: "RMS R", value: Fmt.db(l.rmsR) ?? "—", confidence: c)
                Metric(label: "Peak L", value: Fmt.db(l.holdL) ?? "—", color: Theme.levelColor(l.holdL), confidence: c, help: "Sample peak with 1.5 s hold")
                Metric(label: "Peak R", value: Fmt.db(l.holdR) ?? "—", color: Theme.levelColor(l.holdR), confidence: c)
                Metric(label: "Max peak", value: Fmt.db(max(l.maxPeakL, l.maxPeakR)) ?? "—", color: Theme.levelColor(max(l.maxPeakL, l.maxPeakR)), confidence: c, help: "Since capture start or reset")
                Metric(label: "True peak", value: Fmt.db(max(l.truePeakL, l.truePeakR), unit: "dBTP") ?? "—", confidence: c, help: "4× oversampled windowed-sinc interpolation; an estimate that can under-read by about 0.5 dB")
                Metric(label: "Max true peak", value: Fmt.db(l.maxTruePeak, unit: "dBTP") ?? "—", color: l.maxTruePeak > 0 ? Theme.amber : Theme.value, confidence: c)
                Metric(label: "Crest L / R", value: "\(Fmt.db(l.crestL, unit: "") ?? "—") / \(Fmt.db(l.crestR, unit: "") ?? "—") dB", confidence: c, help: "Peak-to-RMS ratio over 3 s")
                Metric(label: "DC L / R", value: "\(Fmt.signed(l.dcL, digits: 5) ?? "—") / \(Fmt.signed(l.dcR, digits: 5) ?? "—")", confidence: c, help: "Mean sample value over 3 s, full scale = 1.0")
            }
            Panel("Loudness", detail: "ITU-R BS.1770-4") {
                Metric(label: "Momentary (400 ms)", value: Fmt.db(loud.momentary, unit: "LUFS") ?? "—", confidence: c)
                Metric(label: "Short-term (3 s)", value: Fmt.db(loud.shortTerm, unit: "LUFS") ?? "—", confidence: c)
                Metric(label: "Integrated", value: Fmt.db(loud.integrated, unit: "LUFS") ?? "—", confidence: c, help: "Absolute −70 LUFS and relative −10 LU gates")
                Metric(label: "Loudness range", value: Fmt.db(loud.range, unit: "LU") ?? "—", confidence: c, help: "EBU Tech 3342: 10th–95th percentile of gated short-term loudness")
                Metric(label: "Max momentary", value: Fmt.db(loud.maxMomentary, unit: "LUFS") ?? "—", confidence: c)
                Metric(label: "Gated time", value: Fmt.duration(loud.gatedSeconds) ?? "—", confidence: c)
            }
            Panel("Clipping") {
                Metric(label: "Overs (> 0 dBFS)", value: "\(l.overs)", color: l.overs > 0 ? Theme.red : Theme.value, confidence: c, help: "Float samples beyond ±1.0 in the tapped mix")
                Metric(label: "Clipped runs", value: "\(l.clippedRuns)", color: l.clippedRuns > 0 ? Theme.amber : Theme.value, confidence: running ? .inferred : nil, help: "Runs of ≥3 identical samples above −0.1 dBFS: clipping baked into the source")
                Metric(label: "Silent for", value: l.silentSeconds > 0 ? String(format: "%.1f s", l.silentSeconds) : "—", confidence: c)
            }
            Panel("Spectral") {
                Metric(label: "Peak frequency", value: Fmt.frequency(snapshot.spectrum.peakFrequency) ?? "—", confidence: c, help: "Log-parabolic interpolation of the averaged spectrum")
                Metric(label: "Peak level", value: Fmt.db(snapshot.spectrum.peakLevel) ?? "—", confidence: c)
                if let bw = snapshot.bandwidth {
                    Metric(label: "Content ceiling", value: "≈ \(Fmt.frequency(bw.ceilingHz) ?? "")", confidence: .inferred, help: "Highest 1/12-octave band within 60 dB of the 200 Hz–5 kHz reference in the long-term spectrum")
                    Metric(label: "Cutoff shape", value: bw.steep ? "steep\(bw.dropDB.map { String(format: " (%.0f dB)", $0) } ?? "")" : "gradual", confidence: .inferred)
                    Metric(label: "Observed", value: String(format: "%.0f s", bw.observedSeconds), confidence: .derived)
                } else {
                    Metric(label: "Content ceiling", value: running ? "gathering" : "—", confidence: running ? .unknown : nil)
                }
            }
            Panel("Capture") {
                Metric(label: "Sample rate", value: Fmt.rate(snapshot.sampleRate) ?? "—", confidence: running ? .direct : nil, help: "Nominal rate of the tap's aggregate device")
                Metric(label: "Measured rate", value: snapshot.measuredRate.map { String(format: "%.0f frames/s", $0) } ?? "—", color: rateMismatch ? Theme.red : Theme.value, confidence: snapshot.measuredRate == nil ? nil : .derived, help: "Frames drained from the ring per wall-clock second; a sanity check on the nominal rate")
                Metric(label: "Frames analysed", value: "\(snapshot.framesAnalysed)", confidence: c)
                Metric(label: "Dropped samples", value: "\(snapshot.dropped)", color: snapshot.dropped > 0 ? Theme.amber : Theme.value, confidence: c)
            }
        }
    }
}
