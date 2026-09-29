// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import SwiftUI

struct SourcesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    NowPlayingListPanel()
                        .frame(maxWidth: .infinity)
                    ProvidersPanel()
                        .frame(width: 420)
                }
                ClientsPanel()
                BridgePanel()
            }
            .padding(12)
        }
    }
}

struct NowPlayingListPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Panel("Now Playing", detail: "\(model.nowPlaying.items.count) source\(model.nowPlaying.items.count == 1 ? "" : "s")") {
            if model.nowPlaying.items.isEmpty {
                EmptyNote(text: "No provider reports playback.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.nowPlaying.items) { item in
                        let focused = model.focusedItem?.id == item.id
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                StatusDot(color: item.state == .playing ? Theme.green : Theme.unknown)
                                Text(item.appName.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.label)
                                if let service = item.service.value, service != item.appName {
                                    Text(service).font(Theme.mono(10)).foregroundStyle(Theme.label)
                                }
                                Spacer()
                                Text(item.state.label).font(Theme.mono(9)).foregroundStyle(Theme.faint)
                                ConfidenceTag(confidence: item.metadata.confidence)
                                ToolbarButton(title: focused ? "Traced" : "Trace", active: focused) {
                                    model.focusedItemID = item.id
                                    model.screen = .trace
                                }
                            }
                            Text(item.displayTitle).font(Theme.ui(12.5, weight: .medium)).foregroundStyle(Theme.value).lineLimit(1)
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle).font(Theme.ui(11)).foregroundStyle(Theme.label).lineLimit(1)
                            }
                            Text(item.formatSummary ?? "Stream format not exposed")
                                .font(Theme.mono(10.5))
                                .foregroundStyle(item.formatSummary == nil ? Theme.unknown : Theme.value.opacity(0.85))
                            if let note = item.note {
                                Text(note).font(Theme.ui(10)).foregroundStyle(Theme.faint)
                            }
                        }
                        .padding(8)
                        .background(focused ? Theme.selection : Theme.raised)
                        .help(item.metadata.tooltip)
                    }
                }
            }
        }
    }
}

struct ProvidersPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Panel("Providers") {
            VStack(alignment: .leading, spacing: 8) {
                providerRow(.appleMusic, method: "Distributed notifications + AppleScript")
                providerRow(.spotify, method: "Distributed notifications + AppleScript")
                providerRow(.safari, method: "Page JavaScript via Apple Events", toggle: true)
                providerRow(.brave, method: "Page JavaScript via Apple Events", toggle: true)
                providerRow(.forge, method: "Telemetry bridge (Unix socket)")
                Text("AudioScope never scrapes application UI. MediaRemote is not used: since macOS 15.4 it only serves entitled Apple processes.")
                    .font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func providerRow(_ app: SourceApp, method: String, toggle: Bool = false) -> some View {
        let status = model.nowPlaying.status[app]
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                StatusDot(color: Theme.color(status?.health ?? .idle))
                Text(app.name).font(Theme.ui(11.5, weight: .medium)).foregroundStyle(Theme.value)
                Text(status?.summary ?? "—").font(Theme.mono(10)).foregroundStyle(Theme.label).lineLimit(1)
                Spacer()
                if toggle {
                    let enabled = model.nowPlaying.probeEnabled[app] ?? false
                    ToolbarButton(title: enabled ? "Probe on" : "Probe off", active: enabled) {
                        model.nowPlaying.setProbe(!enabled, for: app)
                    }
                }
            }
            Text(method).font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
            if let detail = status?.detail {
                Text(detail).font(Theme.ui(9.5)).foregroundStyle(Theme.label).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ClientsPanel: View {
    @Environment(AppModel.self) private var model
    @State private var showIdle = false

    var body: some View {
        let clients = model.processes.clients
        let active = clients.filter(\.isRunningOutput)
        let idle = clients.filter { !$0.isRunningOutput }
        Panel("Core Audio Clients", detail: "\(active.count) running output · \(idle.count) idle") {
            VStack(alignment: .leading, spacing: 0) {
                header
                ForEach(active) { client in
                    ClientRow(client: client, devices: model.devices.devices) {
                        model.analyze(client: client)
                    }
                }
                if !idle.isEmpty {
                    Button {
                        showIdle.toggle()
                    } label: {
                        Text(showIdle ? "HIDE IDLE CLIENTS" : "SHOW \(idle.count) IDLE CLIENTS")
                            .font(.system(size: 9, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.label)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    if showIdle {
                        ForEach(idle) { client in
                            ClientRow(client: client, devices: model.devices.devices, analyze: nil)
                        }
                    }
                }
                Text("Core Audio exposes which processes run audio I/O and on which devices. It does not expose each client's stream format, so none is shown.")
                    .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 6)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("APPLICATION").frame(width: 170, alignment: .leading)
            Text("PROCESS").frame(width: 220, alignment: .leading)
            Text("BUNDLE").frame(maxWidth: .infinity, alignment: .leading)
            Text("DEVICES").frame(width: 200, alignment: .leading)
            Text("").frame(width: 80)
        }
        .font(.system(size: 8.5, weight: .semibold))
        .tracking(0.8)
        .foregroundStyle(Theme.faint)
        .padding(.bottom, 4)
    }
}

struct ClientRow: View {
    let client: AudioClient
    let devices: [DeviceSnapshot]
    let analyze: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                StatusDot(color: client.isRunningOutput ? Theme.green : Theme.unknown)
                Text(client.appName).font(Theme.ui(11, weight: .medium)).foregroundStyle(Theme.value).lineLimit(1)
                ConfidenceTag(confidence: client.owner.provenance.confidence)
            }
            .frame(width: 170, alignment: .leading)
            .help(client.owner.provenance.tooltip)
            Text("\(client.executable) · \(client.pid)").font(Theme.mono(10)).foregroundStyle(Theme.label).lineLimit(1).frame(width: 220, alignment: .leading)
            Text(client.bundleID ?? "—").font(Theme.mono(10)).foregroundStyle(Theme.label).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(client.outputDevices.map { id in devices.first { $0.id == id }?.name ?? "#\(id)" }.joined(separator: ", ").ifEmpty("—"))
                .font(Theme.mono(10)).foregroundStyle(Theme.label).lineLimit(1).frame(width: 200, alignment: .leading)
            Group {
                if let analyze {
                    ToolbarButton(title: "Analyze", action: analyze)
                } else {
                    Text("")
                }
            }
            .frame(width: 80, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }
}

extension String {
    func ifEmpty(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }
}

struct BridgePanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Panel("Telemetry Bridge", detail: "newline-delimited JSON over a Unix domain socket") {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    FieldList(fields: [
                        Field("State", stateText, .direct("AudioScope", "socket listener"), emphasis: model.bridge.state == .listening ? .good : .error),
                        Field("Socket", model.bridge.socketPath, .direct("AudioScope", "Application Support, mode 0600, same-user peers only")),
                        Field("Producers", model.bridge.producers.isEmpty ? "none connected" : model.bridge.producers.map { p in "\(p.name)\(p.version.map { " \($0)" } ?? "") · PID \(p.pid.map { "\($0)" } ?? "?") · \(p.messages) msgs" }.joined(separator: "\n"), .direct("AudioScope", "LOCAL_PEERPID + hello message")),
                        Field("Rejected lines", "\(model.bridge.rejectedLines)", .direct("AudioScope", "lines that were not valid JSON objects"))
                    ], labelWidth: 110)
                    HStack(spacing: 6) {
                        ToolbarButton(title: "Copy socket path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(model.bridge.socketPath, forType: .string)
                        }
                        ToolbarButton(title: "Copy test command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(testCommand, forType: .string)
                        }
                    }
                    .padding(.top, 8)
                }
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 4) {
                    Text("EXAMPLE MESSAGE").font(.system(size: 8.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.faint)
                    Text(example)
                        .font(Theme.mono(10))
                        .foregroundStyle(Theme.value.opacity(0.85))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.background)
                    Text("Full schema: docs/TELEMETRY.md")
                        .font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
                }
                .frame(width: 420)
            }
        }
    }

    private var stateText: String {
        switch model.bridge.state {
        case .listening: return "listening"
        case .stopped: return "stopped"
        case .failed(let message): return "failed — \(message)"
        }
    }

    private var example: String {
        """
        {"v":1,"type":"telemetry","producer":"forge",
         "stream":"tab-12","source":"youtube",
         "codec":"opus","container":"webm",
         "bitrate":515000,"sampleRate":48000,
         "mixRate":44100,"channels":2,
         "title":"…","artist":"…",
         "playbackState":"playing"}
        """
    }

    private var testCommand: String {
        "(printf '%s\\n' '{\"v\":1,\"type\":\"telemetry\",\"producer\":\"forge\",\"stream\":\"test\",\"source\":\"youtube\",\"codec\":\"opus\",\"container\":\"webm\",\"bitrate\":160000,\"sampleRate\":48000,\"mixRate\":44100,\"channels\":2,\"title\":\"Bridge test\",\"playbackState\":\"playing\"}'; sleep 30) | nc -U \"\(model.bridge.socketPath)\""
    }
}
