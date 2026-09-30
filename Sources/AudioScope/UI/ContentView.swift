// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            TopBar()
            Hairline()
            HStack(spacing: 0) {
                Sidebar()
                    .frame(width: 148)
                Hairline(vertical: true)
                screen
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Hairline()
            StatusBar()
        }
        .background(Theme.background)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var screen: some View {
        switch model.screen {
        case .dashboard: DashboardView()
        case .trace: TraceView()
        case .device: DeviceView()
        case .signal: SignalView()
        case .music: MusicView()
        case .sources: SourcesView()
        case .sessions: SessionsView()
        case .log: LogView()
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Screen.allCases) { screen in
                Button {
                    model.screen = screen
                } label: {
                    HStack(spacing: 8) {
                        Rectangle()
                            .fill(model.screen == screen ? Theme.lime : Color.clear)
                            .frame(width: 2, height: 14)
                        Text(screen.title.uppercased())
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.9)
                            .foregroundStyle(model.screen == screen ? Theme.value : Theme.label)
                        Spacer()
                        Text("⌘\(String(screen.key))")
                            .font(Theme.mono(9))
                            .foregroundStyle(Theme.faint)
                    }
                    .padding(.vertical, 7)
                    .padding(.trailing, 10)
                    .contentShape(Rectangle())
                    .background(model.screen == screen ? Theme.selection : Color.clear)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(screen.key), modifiers: .command)
            }
            Spacer()
            VStack(alignment: .leading, spacing: 4) {
                Text("AUDIOSCOPE 0.1")
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(1)
                    .foregroundStyle(Theme.faint)
                Text("© 2026 Harinarayanan R")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.faint)
            }
            .padding(10)
        }
        .padding(.top, 8)
        .background(Theme.panel)
    }
}

struct TopBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 20, height: 20)
                .padding(.trailing, -8)
            Text("AUDIOSCOPE")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .tracking(2)
                .foregroundStyle(Theme.lime)
            Hairline(vertical: true).frame(height: 16)
            if let device = model.devices.defaultDevice {
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).font(Theme.ui(11, weight: .medium)).foregroundStyle(Theme.value)
                    Text("\(device.transportName) · \(device.formatSummary)").font(Theme.mono(10)).foregroundStyle(Theme.label)
                }
            } else {
                Text("No output device").font(Theme.ui(11)).foregroundStyle(Theme.unknown)
            }
            Hairline(vertical: true).frame(height: 16)
            if let item = model.focusedItem {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayTitle).font(Theme.ui(11, weight: .medium)).foregroundStyle(Theme.value).lineLimit(1)
                    Text([item.appName, item.service.value, item.formatSummary].compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.mono(10)).foregroundStyle(Theme.label).lineLimit(1)
                }
            } else {
                Text("Nothing playing").font(Theme.ui(11)).foregroundStyle(Theme.unknown)
            }
            Spacer()
            let transformCount = model.pipeline.transformations.filter { $0.severity != .info }.count
            if transformCount > 0 {
                Button {
                    model.screen = .trace
                } label: {
                    Text("⚠ \(transformCount) TRANSFORMATION\(transformCount == 1 ? "" : "S")")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(Theme.amber)
                }
                .buttonStyle(.plain)
            }
            if model.capture.target != .systemMix {
                ToolbarButton(title: "Tap: \(model.capture.target.label) ✕", active: true, tint: model.isolatedTargetIdle ? Theme.amber : Theme.value) {
                    model.tapSystemMix()
                }
                .help("Analysis is isolated to \(model.capture.target.label). Click to tap the system mix again.")
            }
            ToolbarButton(title: model.capture.starting ? "Starting…" : (model.capture.isRunning ? "Capture on" : "Capture off"), active: model.capture.isRunning) {
                model.toggleCapture()
            }
            ToolbarButton(title: model.sessions.isRecording ? "● Recording" : "Record", active: model.sessions.isRecording, tint: Theme.red) {
                model.toggleRecording()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Theme.panel)
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            status(captureColor, captureText)
            if let format = model.capture.format {
                Text("TAP \(format.compact)").font(Theme.mono(9.5)).foregroundStyle(Theme.label)
            }
            if model.capture.snapshot.dropped > 0 {
                Text("DROPPED \(model.capture.snapshot.dropped)").font(Theme.mono(9.5)).foregroundStyle(Theme.amber)
            }
            status(bridgeColor, bridgeText)
            Text("CLIENTS \(model.processes.activeOutputClients.count)").font(Theme.mono(9.5)).foregroundStyle(Theme.label)
            Spacer()
            if model.capture.probablyMissingPermission {
                Text(model.capture.snapshot.framesAnalysed == 0 ? "TAP DELIVERING NO AUDIO — allow AudioScope under Privacy & Security › Screen & System Audio Recording" : "TAP SILENT — if audio is playing, allow AudioScope under Privacy & Security › Screen & System Audio Recording")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Theme.amber)
                    .lineLimit(1)
            }
            Text("EVENTS \(model.log.events.count)").font(Theme.mono(9.5)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Theme.panel)
    }

    private var captureColor: Color {
        if model.capture.starting { return Theme.amber }
        switch model.capture.state {
        case .running: return Theme.green
        case .idle: return Theme.unknown
        case .failed: return Theme.red
        }
    }

    private var captureText: String {
        if model.capture.starting { return "CAPTURE STARTING — waiting for Core Audio (a permission prompt may be open)" }
        switch model.capture.state {
        case .running: return "CAPTURE \(model.capture.target.label.uppercased())"
        case .idle: return "CAPTURE OFF"
        case .failed(let message): return "CAPTURE FAILED — \(message)"
        }
    }

    private var bridgeColor: Color {
        switch model.bridge.state {
        case .listening: return model.bridge.producers.isEmpty ? Theme.unknown : Theme.green
        case .stopped: return Theme.unknown
        case .failed: return Theme.red
        }
    }

    private var bridgeText: String {
        switch model.bridge.state {
        case .listening:
            if model.bridge.producers.isEmpty { return "BRIDGE LISTENING" }
            return "BRIDGE " + model.bridge.producers.map { $0.name.uppercased() }.joined(separator: ", ")
        case .stopped: return "BRIDGE OFF"
        case .failed: return "BRIDGE FAILED"
        }
    }

    private func status(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            StatusDot(color: color)
            Text(text).font(Theme.mono(9.5)).foregroundStyle(Theme.label).lineLimit(1)
        }
    }
}
