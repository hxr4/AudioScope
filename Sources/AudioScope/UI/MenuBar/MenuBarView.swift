// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import SwiftUI

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let pipeline = model.pipeline
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("AUDIOSCOPE").font(.system(size: 10, weight: .bold, design: .monospaced)).tracking(1.6).foregroundStyle(Theme.lime)
                Spacer()
                StatusDot(color: model.capture.isRunning ? Theme.green : Theme.unknown)
            }
            if let device = model.devices.defaultDevice {
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).font(Theme.ui(11.5, weight: .medium)).foregroundStyle(Theme.value)
                    Text([Fmt.rate(device.nominalRate), device.primaryStream?.physicalFormat?.depthLabel, device.transportName].compactMap { $0 }.joined(separator: " · "))
                        .font(Theme.mono(10.5)).foregroundStyle(Theme.label)
                }
            }
            Hairline()
            if let item = model.focusedItem {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.appName.uppercased()).font(.system(size: 9, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.label)
                    Text(item.displayTitle).font(Theme.ui(11.5)).foregroundStyle(Theme.value).lineLimit(1)
                    Text(item.formatSummary ?? "format not exposed").font(Theme.mono(10)).foregroundStyle(item.formatSummary == nil ? Theme.unknown : Theme.label)
                }
            } else {
                Text("Nothing playing").font(Theme.ui(11)).foregroundStyle(Theme.unknown)
            }
            let flagged = pipeline.transformations.filter { $0.severity != .info }
            if !flagged.isEmpty {
                Hairline()
                ForEach(flagged.prefix(4)) { t in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("⚠").font(.system(size: 10)).foregroundStyle(Theme.color(t.severity))
                        Text(t.title).font(Theme.mono(10)).foregroundStyle(Theme.color(t.severity)).lineLimit(1)
                        Spacer(minLength: 0)
                        ConfidenceTag(confidence: t.confidence)
                    }
                }
            }
            if model.capture.isRunning {
                Hairline()
                let l = model.capture.snapshot.levels
                HStack {
                    Text("M \(Fmt.db(model.capture.snapshot.loudness.momentary, unit: "LUFS") ?? "—")")
                    Spacer()
                    Text("TP \(Fmt.db(max(l.truePeakL, l.truePeakR), unit: "dBTP") ?? "—")")
                }
                .font(Theme.mono(10)).foregroundStyle(Theme.label)
            }
            Hairline()
            HStack {
                Button("Open AudioScope") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .font(Theme.ui(11))
        }
        .padding(12)
        .frame(width: 300)
        .background(Theme.background)
    }
}
