// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct SessionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader("Sessions", detail: "\(model.sessions.sessions.count) saved")
                    if let recording = model.sessions.recording {
                        RecordingCard(summary: recording)
                    }
                    ToolbarButton(title: model.sessions.isRecording ? "Stop recording" : "Start recording", active: model.sessions.isRecording, tint: Theme.red) {
                        model.toggleRecording()
                    }
                    if let error = model.sessions.lastError {
                        Text(error).font(Theme.ui(10)).foregroundStyle(Theme.red)
                    }
                }
                .padding(12)
                Hairline()
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(model.sessions.sessions) { session in
                            Button {
                                model.sessions.select(session.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Fmt.day(session.start)).font(Theme.mono(11)).foregroundStyle(Theme.value)
                                    Text("\(Fmt.duration(session.duration) ?? "") · \(session.tracks.count) tracks · \(session.events) events")
                                        .font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(model.sessions.selected?.summary.id == session.id ? Theme.selection : Color.clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text("Stored in ~/Library/Application Support/AudioScope/Sessions as JSON Lines. No audio is recorded.")
                    .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(12)
            }
            .frame(width: 280)
            .background(Theme.panel)
            Hairline(vertical: true)
            if let detail = model.sessions.selected {
                SessionDetailView(detail: detail)
            } else {
                EmptyNote(text: "Select a session, or record one. A session logs device, format and source changes, detected transformations and one-second signal statistics.")
                    .padding(20)
                Spacer()
            }
        }
    }
}

struct RecordingCard: View {
    let summary: SessionSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                StatusDot(color: Theme.red)
                Text("RECORDING").font(.system(size: 9.5, weight: .bold)).tracking(1).foregroundStyle(Theme.red)
                Spacer()
                Text(Fmt.duration(summary.duration) ?? "").font(Theme.mono(11)).foregroundStyle(Theme.value)
            }
            Text("\(summary.events) events · \(summary.rateChanges) rate changes · \(summary.overs) overs")
                .font(Theme.mono(9.5)).foregroundStyle(Theme.label)
        }
        .padding(8)
        .background(Theme.raised)
    }
}

struct SessionDetailView: View {
    @Environment(AppModel.self) private var model
    let detail: SessionDetail
    @State private var kind: EventKind?

    var body: some View {
        let s = detail.summary
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Panel("Session", detail: s.id) {
                        FieldList(fields: [
                            Field("Started", Fmt.day(s.start), .direct("AudioScope", "session clock")),
                            Field("Duration", Fmt.duration(s.duration), .direct("AudioScope", "session clock")),
                            Field("Sources", s.sources.isEmpty ? "none" : "\(s.sources.count) — \(s.sources.joined(separator: ", "))", .direct("AudioScope", "source events")),
                            Field("Tracks", "\(s.tracks.count)", .direct("AudioScope", "track events")),
                            Field("Output devices", s.devices.joined(separator: ", "), .direct(Provenance.coreAudio, "device events")),
                            Field("Events", "\(s.events)", .direct("AudioScope", "event log"))
                        ], labelWidth: 120)
                    }
                    Panel("Changes") {
                        FieldList(fields: [
                            Field("Sample-rate changes", "\(s.rateChanges)", .direct(Provenance.coreAudio, "rate.changed events")),
                            Field("Format changes", "\(s.formatChanges)", .direct(Provenance.coreAudio, "format events")),
                            Field("Device changes", "\(s.deviceChanges)", .direct(Provenance.coreAudio, "device events")),
                            Field("Transformations", "\(s.transformations)", .derived("AudioScope", "transform.detected events")),
                            Field("Overs", "\(s.overs)", .derived(Provenance.capture, "count |x| > 1.0"), emphasis: s.overs > 0 ? .error : .normal),
                            Field("Clipped runs", "\(s.clippedRuns)", .inferred(Provenance.capture, "flat-top detection"))
                        ], labelWidth: 140)
                    }
                    Panel("Loudness") {
                        FieldList(fields: [
                            Field("Integrated", Fmt.db(s.integratedLoudness, unit: "LUFS"), .derived(Provenance.capture, "BS.1770-4 gated over the session")),
                            Field("Loudness range", Fmt.db(s.loudnessRange, unit: "LU"), .derived(Provenance.capture, "EBU Tech 3342")),
                            Field("Max short-term", Fmt.db(s.maxShortTerm, unit: "LUFS"), .derived(Provenance.capture, "1 s samples")),
                            Field("Max true peak", Fmt.db(s.maxTruePeak, unit: "dBTP"), .derived(Provenance.capture, "1 s samples of windowed true peak"))
                        ], labelWidth: 110)
                    }
                }
                Panel("Timeline", detail: "short-term loudness (lime) · true peak (grey) · rate changes (amber)") {
                    SessionTimeline(stats: detail.stats, events: detail.events, start: s.start)
                        .frame(height: 150)
                }
                Panel("Events", detail: "\(filteredEvents.count)") {
                    HStack(spacing: 4) {
                        kindButton(nil, "ALL")
                        ForEach([EventKind.device, .rate, .format, .source, .track, .transform, .signal, .control], id: \.self) { k in
                            kindButton(k, k.label)
                        }
                        Spacer()
                        ToolbarButton(title: "Show in Finder") { model.sessions.reveal(s.id) }
                        ToolbarButton(title: "Move to Trash", tint: Theme.red) { model.sessions.trash(s.id) }
                    }
                    .padding(.bottom, 6)
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(filteredEvents) { event in
                            EventRow(event: event, compact: false)
                        }
                    }
                }
                if !s.tracks.isEmpty {
                    Panel("Tracks") {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(s.tracks.enumerated()), id: \.offset) { index, track in
                                Text("\(index + 1). \(track)").font(Theme.mono(10.5)).foregroundStyle(Theme.value.opacity(0.85))
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
    }

    private var filteredEvents: [AudioEvent] {
        guard let kind else { return detail.events }
        return detail.events.filter { $0.kind == kind }
    }

    private func kindButton(_ value: EventKind?, _ title: String) -> some View {
        Button {
            kind = value
        } label: {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(kind == value ? Theme.background : Theme.label)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(kind == value ? Theme.lime : Theme.raised)
        }
        .buttonStyle(.plain)
    }
}

struct SessionTimeline: View {
    let stats: [SessionStatsSample]
    let events: [AudioEvent]
    let start: Date

    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 34
            let plot = CGRect(x: left, y: 4, width: size.width - left - 4, height: size.height - 20)
            let duration = max(stats.last?.t ?? 1, 1)
            let minDB: Float = -60
            let maxDB: Float = 3
            func x(_ t: Double) -> CGFloat { plot.minX + CGFloat(t / duration) * plot.width }
            func y(_ db: Float) -> CGFloat { plot.minY + CGFloat((maxDB - max(minDB, min(maxDB, db))) / (maxDB - minDB)) * plot.height }
            for db in stride(from: 0, through: -60, by: -12) {
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y(Float(db))))
                line.addLine(to: CGPoint(x: plot.maxX, y: y(Float(db))))
                context.stroke(line, with: .color(Theme.grid), lineWidth: 0.5)
                context.draw(Text("\(db)").font(Theme.mono(9)).foregroundStyle(Theme.faint), at: CGPoint(x: plot.minX - 4, y: y(Float(db))), anchor: .trailing)
            }
            for event in events where event.tag == .rateChanged || event.tag == .deviceConnected || event.tag == .deviceDisconnected || event.tag == .defaultOutputChanged {
                let t = event.time.timeIntervalSince(start)
                guard t >= 0, t <= duration else { continue }
                var marker = Path()
                marker.move(to: CGPoint(x: x(t), y: plot.minY))
                marker.addLine(to: CGPoint(x: x(t), y: plot.maxY))
                context.stroke(marker, with: .color(Theme.amber.opacity(0.6)), lineWidth: 1)
            }
            func series(_ value: (SessionStatsSample) -> Float?) -> Path {
                var path = Path()
                var drawing = false
                for sample in stats {
                    guard let v = value(sample) else {
                        drawing = false
                        continue
                    }
                    let point = CGPoint(x: x(sample.t), y: y(v))
                    if drawing { path.addLine(to: point) } else { path.move(to: point); drawing = true }
                }
                return path
            }
            context.stroke(series { $0.truePeak }, with: .color(Theme.faint), lineWidth: 1)
            context.stroke(series { $0.shortTerm }, with: .color(Theme.lime), lineWidth: 1)
            context.draw(Text("0").font(Theme.mono(9)).foregroundStyle(Theme.faint), at: CGPoint(x: plot.minX, y: plot.maxY + 4), anchor: .topLeading)
            context.draw(Text(Fmt.duration(duration) ?? "").font(Theme.mono(9)).foregroundStyle(Theme.faint), at: CGPoint(x: plot.maxX, y: plot.maxY + 4), anchor: .topTrailing)
        }
        .background(Theme.background)
    }
}
