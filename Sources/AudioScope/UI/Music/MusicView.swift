// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct StemSelector: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        let snapshot = model.musical.snapshot
        HStack(spacing: 0) {
            ForEach(StemKind.allCases) { stem in
                let available = stem == .fullMix || snapshot.availableStems.contains(stem) || !snapshot.active
                let selected = model.musical.selected == stem
                Button {
                    model.musical.select(stem)
                } label: {
                    Text(stem.label)
                        .font(.system(size: compact ? 8.5 : 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(selected ? Theme.background : (available ? Theme.label : Theme.faint.opacity(0.6)))
                        .padding(.horizontal, compact ? 5 : 8)
                        .padding(.vertical, 4)
                        .background(selected ? Theme.lime : Theme.raised)
                }
                .buttonStyle(.plain)
                .disabled(!available)
                .help(available ? "Analyse \(stem.name.lowercased())" : "\(snapshot.separatorName) does not separate \(stem.name.lowercased()). A separation model that provides it can be registered in StemSeparatorRegistry.")
            }
        }
        .overlay(Rectangle().stroke(Theme.separator, lineWidth: 0.5))
    }
}

struct MusicView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var musical = model.musical
        let s = musical.snapshot
        VStack(spacing: 0) {
            header(s)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Hairline()
            if !s.active {
                EmptyNote(text: "Musical analysis runs on captured audio. Start capture (⌘K) and play something.")
                    .padding(20)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        Text("Musical analysis is interpretive. Values calculated from the analysis signal are DERIVED; stems and every classification are INFERRED estimates with the basis shown on each tag. Nothing here identifies a person, their sex or gender, or their training.")
                            .font(Theme.ui(10))
                            .foregroundStyle(Theme.faint)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if s.source.isPitched {
                            pitchRow(s)
                            Panel("Performance Timeline", detail: "click to move the cursor · \(s.timeline.count) points") {
                                PerformanceTimeline(points: s.timeline, events: s.events, range: s.source.pitchRange, cursor: $musical.cursorTime)
                                    .frame(height: 230)
                                CursorReadout(snapshot: s, cursor: musical.cursorTime)
                                    .padding(.top, 6)
                            }
                            HStack(alignment: .top, spacing: 10) {
                                Panel("Vibrato", detail: "pitch trajectory") {
                                    PitchTrajectory(points: s.recentContour).frame(height: 110).padding(.bottom, 6)
                                    MetricListView(metrics: s.vibrato, labelWidth: 120)
                                }
                                Panel("Observed Vocal Agility") {
                                    MetricListView(metrics: s.agility, labelWidth: 120)
                                }
                                Panel("Register Indicators", detail: "acoustic, not physiological") {
                                    if s.registers.isEmpty {
                                        EmptyNote(text: s.source == .vocals || s.source == .fullMix ? "Waiting for enough voiced audio." : "Shown for vocals and the full mix.")
                                    } else {
                                        ForEach(s.registers) { r in
                                            ShareBar(label: r.kind.rawValue, value: r.share, text: "\(Int((r.share * 100).rounded()))%", assessment: r.assessment)
                                        }
                                    }
                                }
                            }
                            HStack(alignment: .top, spacing: 10) {
                                Panel("Vocal Performance", detail: "acoustic observations") {
                                    MetricListView(metrics: s.performance, labelWidth: 140)
                                }
                                Panel("Vocal Style Indicators") {
                                    MetricListView(metrics: s.style, labelWidth: 130)
                                    Text("Genre or training classifiers are omitted: no validated model backs them.")
                                        .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 4)
                                }
                                Panel("Vocal Signature", detail: "recording-level, not biometric") {
                                    MetricListView(metrics: s.signature, labelWidth: 120)
                                }
                            }
                            HStack(alignment: .top, spacing: 10) {
                                Panel("Harmonics", detail: s.source == .fullMix ? "full mix" : "\(s.source.name.lowercased()) (fill) vs full mix (outline)") {
                                    HarmonicBars(selected: s.harmonics, comparison: s.source == .fullMix ? nil : s.harmonicsFullMix, selectedName: s.source.name)
                                        .frame(height: 130)
                                    harmonicTable(s)
                                }
                                Panel("Formants & Spectrum") {
                                    formants(s)
                                    MetricListView(metrics: s.spectral, labelWidth: 130, empty: "Gathering spectrum.")
                                }
                                EventsPanel(events: s.events, cursor: $musical.cursorTime)
                            }
                        } else {
                            Panel(s.source.name) {
                                EmptyNote(text: "\(s.source.name) is analysed for dynamics and spectrum only; pitch analysis does not apply to a percussive stem.")
                                MetricListView(metrics: s.spectral, labelWidth: 130, empty: "Gathering spectrum.")
                            }
                        }
                        Panel("Frequency Occupancy", detail: "long-term 1/3-octave level per stem, 0 to −40 dB") {
                            OccupancyChart(bands: s.occupancyBands, rows: s.occupancy)
                                .frame(height: CGFloat(max(s.occupancy.count, 1)) * 26 + 18)
                        }
                        HStack(alignment: .top, spacing: 10) {
                            MaskingPanel(pairs: s.masking)
                            StemDynamicsPanel(rows: s.stemDynamics, quality: s.separatorQuality)
                        }
                        HStack(alignment: .top, spacing: 10) {
                            SongDNAPanel(entries: s.dna, characteristics: s.characteristics)
                            RecentAnalysesPanel(recent: s.recent)
                        }
                    }
                    .padding(12)
                }
            }
        }
    }

    private func header(_ s: MusicalSnapshot) -> some View {
        HStack(spacing: 12) {
            StemSelector()
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 6) {
                    Text("SEPARATOR").font(.system(size: 8.5, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.faint)
                    Text(s.separatorName.isEmpty ? "—" : s.separatorName).font(Theme.mono(10)).foregroundStyle(Theme.value)
                    AssessmentTag(assessment: .inferred(s.separatorQuality, s.separatorMethod + " Stem-based values inherit this ceiling."))
                }
                Text(String(format: "%@ · analysis %@ · pitch %@ · latency %.2f s · %@ analysed%@", s.trackTitle ?? "untitled capture", Fmt.rate(s.analysisRate) ?? "—", Fmt.rate(s.pitchRate) ?? "—", s.latencySeconds, Fmt.duration(s.analysedSeconds) ?? "—", s.droppedSamples > 0 ? " · \(s.droppedSamples) dropped" : ""))
                    .font(Theme.mono(9.5)).foregroundStyle(Theme.label).lineLimit(1)
            }
            ToolbarButton(title: "Reset") { model.musical.reset() }
        }
    }

    @ViewBuilder
    private func pitchRow(_ s: MusicalSnapshot) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Panel("Observed Vocal Range", detail: "in this recording") {
                if let p = s.pitch {
                    HStack(alignment: .top, spacing: 18) {
                        BigReadout(label: "Lowest detected", primary: MusicMath.noteName(p.minHz), secondary: "\(Int(p.minHz.rounded())) Hz")
                        BigReadout(label: "Highest detected", primary: MusicMath.noteName(p.maxHz), secondary: "\(Int(p.maxHz.rounded())) Hz")
                        BigReadout(label: "Observed span", primary: String(format: "%.0f st", p.spanSemitones), secondary: nil)
                    }
                    .padding(.bottom, 6)
                    MetricRowView(metric: MusicalMetric("Median F0", MusicMath.describe(p.medianHz), s.pitchAssessment))
                    MetricRowView(metric: MusicalMetric("Mean F0", MusicMath.describe(p.meanHz), s.pitchAssessment))
                    MetricRowView(metric: MusicalMetric("Voiced time", Fmt.duration(p.voicedSeconds), s.pitchAssessment))
                    Text("Observed vocal range in this recording only. A recording contains only the notes that occur in it.")
                        .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 4)
                } else {
                    EmptyNote(text: "Waiting for voiced frames (YIN confidence ≥ 0.8).")
                }
            }
            Panel("Vocal Pitch Profile") {
                if let p = s.pitch {
                    MetricRowView(metric: MusicalMetric("P10", MusicMath.describe(p.p10Hz), s.pitchAssessment))
                    MetricRowView(metric: MusicalMetric("P50", MusicMath.describe(p.medianHz), s.pitchAssessment))
                    MetricRowView(metric: MusicalMetric("P90", MusicMath.describe(p.p90Hz), s.pitchAssessment))
                    MetricRowView(metric: MusicalMetric("Pitch variability", MusicMath.level(p.stdSemitones, low: 2.5, high: 5), .derived(s.pitchAssessment.score, String(format: "F0 standard deviation %.1f semitones.", p.stdSemitones))))
                    if let profile = s.profile {
                        MetricRowView(metric: MusicalMetric("Observed profile", profile.label, profile.assessment))
                    } else if s.source == .vocals || s.source == .fullMix {
                        MetricRowView(metric: MusicalMetric("Observed profile", nil, .unknown("Needs at least 10 s of voiced frames.")))
                    }
                    Text(PitchProfileClassifier.disclaimer + " It describes this recording, not the singer.")
                        .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 4)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    EmptyNote(text: "Waiting for voiced frames.")
                }
            }
            Panel("Current Pitch", detail: "relative to this recording") {
                if let f0 = s.currentF0 {
                    BigReadout(label: "Current F0", primary: "\(Int(f0.rounded())) Hz", secondary: "≈ \(MusicMath.noteName(f0))")
                        .padding(.bottom, 6)
                    if let r = s.relative {
                        MetricRowView(metric: MusicalMetric("From median", String(format: "%+.1f semitones", r.semitonesFromMedian), r.assessment))
                        MetricRowView(metric: MusicalMetric("Recording percentile", String(format: "%.1f%%", r.percentile * 100), r.assessment))
                        MetricRowView(metric: MusicalMetric("z-score", String(format: "%+.2f", r.zScore), r.assessment))
                        MetricRowView(metric: MusicalMetric("Classification", r.classification, r.assessment, emphasis: r.classification.hasPrefix("EXTREME") ? .warning : .normal))
                    }
                } else {
                    BigReadout(label: "Current F0", primary: "unvoiced", secondary: s.currentConfidence.map { String(format: "YIN confidence %.2f", $0) })
                }
            }
        }
    }

    @ViewBuilder
    private func harmonicTable(_ s: MusicalSnapshot) -> some View {
        if let h = s.harmonics {
            let names = ["Fundamental", "2nd", "3rd", "4th", "5th", "6th", "7th", "8th"]
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(h.ratios.prefix(5).enumerated()), id: \.offset) { i, ratio in
                    MetricRowView(metric: MusicalMetric(names[i], String(format: "%.0f%%", ratio * 100), .derived(s.pitchAssessment.score, "Mean amplitude of the harmonic nearest \(i + 1) × F0 relative to the fundamental over \(h.frames) voiced frames.")), labelWidth: 100)
                }
            }
            .padding(.top, 6)
        } else {
            EmptyNote(text: "Needs voiced frames.")
        }
    }

    @ViewBuilder
    private func formants(_ s: MusicalSnapshot) -> some View {
        if let f = s.formants {
            MetricRowView(metric: MusicalMetric("F1", f.f1.flatMap { Fmt.frequency($0) }, f.assessment), labelWidth: 130)
            MetricRowView(metric: MusicalMetric("F2", f.f2.flatMap { Fmt.frequency($0) }, f.assessment), labelWidth: 130)
            MetricRowView(metric: MusicalMetric("F3", f.f3.flatMap { Fmt.frequency($0) }, f.assessment), labelWidth: 130)
        } else {
            EmptyNote(text: "Formants are estimated for vocals and the full mix.")
        }
    }
}

struct CursorReadout: View {
    let snapshot: MusicalSnapshot
    let cursor: Double?

    var body: some View {
        if let cursor, let point = snapshot.timeline.min(by: { abs($0.time - cursor) < abs($1.time - cursor) }) {
            let nearby = snapshot.events.filter { abs($0.time - cursor) < 1.5 }
            HStack(spacing: 18) {
                Text("CURSOR \(Fmt.trackTime(cursor) ?? "")").font(Theme.mono(10, weight: .semibold)).foregroundStyle(Theme.value)
                Text(point.f0 > 0 ? "\(Int(point.f0.rounded())) Hz · \(MusicMath.noteName(Double(point.f0)))" : "unvoiced").font(Theme.mono(10)).foregroundStyle(Theme.label)
                Text(String(format: "level %.1f dBFS", point.level)).font(Theme.mono(10)).foregroundStyle(Theme.label)
                Text(point.register?.rawValue ?? "—").font(Theme.mono(10)).foregroundStyle(Theme.label)
                if point.vibrato { Text("vibrato").font(Theme.mono(10)).foregroundStyle(Theme.value) }
                ForEach(nearby) { e in
                    Text("▲ \(e.kind.rawValue)").font(Theme.mono(10)).foregroundStyle(Theme.amber)
                }
                Spacer()
            }
        } else {
            Text("Click the timeline or an event to inspect a moment. Lanes: F0 (log scale), vibrato, level, register indicator (shade), events.")
                .font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
        }
    }
}

struct EventsPanel: View {
    let events: [VocalEvent]
    @Binding var cursor: Double?

    var body: some View {
        Panel("Extreme Vocal Events", detail: "\(events.count)") {
            if events.isEmpty {
                EmptyNote(text: "Relative events start after 10 s of voiced audio.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(events.reversed()) { e in
                            Button {
                                cursor = e.time
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(Fmt.trackTime(e.time) ?? "").font(Theme.mono(9.5)).foregroundStyle(Theme.faint).frame(width: 36, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(e.kind.rawValue.uppercased()).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Theme.amber)
                                        Text(e.detail).font(Theme.mono(9.5)).foregroundStyle(Theme.label).lineLimit(2)
                                    }
                                    Spacer(minLength: 0)
                                    AssessmentTag(assessment: e.assessment)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
    }
}

struct MaskingPanel: View {
    let pairs: [MaskingPair]

    var body: some View {
        Panel("Potential Masking", detail: "estimated stems") {
            if pairs.isEmpty {
                EmptyNote(text: "No stem pair shares ≥ 15% of its energy in contested bands.")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(pairs) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(p.a.label) ↔ \(p.b.label)").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.value).frame(width: 150, alignment: .leading)
                            Text("\(Fmt.axisFrequency(p.lowHz))–\(Fmt.axisFrequency(p.highHz)) Hz").font(Theme.mono(10)).foregroundStyle(Theme.label).frame(width: 110, alignment: .leading)
                            Text(String(format: "overlap %.0f%%", p.overlap * 100)).font(Theme.mono(10)).foregroundStyle(Theme.label)
                            Spacer()
                            Text(p.level).font(.system(size: 9.5, weight: .bold)).foregroundStyle(p.level == "HIGH" ? Theme.amber : Theme.value)
                            AssessmentTag(assessment: p.assessment)
                        }
                    }
                    Text("Potential masking only; overlap does not mean the mix is wrong.").font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
                }
            }
        }
    }
}

struct StemDynamicsPanel: View {
    let rows: [StemDynamicsReadout]
    let quality: Double

    var body: some View {
        Panel("Stem Dynamics", detail: "since track start") {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(["STEM", "RMS", "PEAK", "TRUE PK", "LUFS", "CREST", "RANGE", "SHARE"], id: \.self) { h in
                        Text(h).font(.system(size: 8.5, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.faint)
                            .frame(maxWidth: .infinity, alignment: h == "STEM" ? .leading : .trailing)
                    }
                    Text("").frame(width: 50)
                }
                .padding(.bottom, 4)
                ForEach(rows) { r in
                    HStack(spacing: 0) {
                        Text(r.stem.label).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Theme.value).frame(maxWidth: .infinity, alignment: .leading)
                        cell(Fmt.db(r.rmsDB, unit: ""))
                        cell(Fmt.db(r.peakDB, unit: ""))
                        cell(Fmt.db(r.truePeakDB, unit: ""))
                        cell(Fmt.db(r.loudness, unit: ""))
                        cell(Fmt.db(r.crestDB, unit: ""))
                        cell(Fmt.db(r.dynamicRangeDB, unit: ""))
                        cell(String(format: "%.0f%%", r.energyShare * 100))
                        AssessmentTag(assessment: r.stem == .fullMix
                            ? .derived(nil, "Measured on the analysis-rate mix (sum of stems, equal to the input).")
                            : .inferred(quality, "Measured on the estimated \(r.stem.name.lowercased()) stem; accuracy depends on the separator."))
                            .frame(width: 50, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                }
                Text("dBFS / LUFS / dB. Range = P10–P95 of 400 ms levels. Share = energy relative to the mix.").font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 4)
            }
        }
    }

    private func cell(_ text: String?) -> some View {
        Text(text ?? "—").font(Theme.mono(10.5)).foregroundStyle(Theme.value).frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct SongDNAPanel: View {
    let entries: [DNAEntry]
    let characteristics: [String]
    var compact = false

    var body: some View {
        Panel("Song DNA", detail: "observations, not quality judgments") {
            if entries.isEmpty {
                EmptyNote(text: "Needs 5 s of audio.")
            } else {
                ForEach(entries) { e in
                    ShareBar(label: e.name, value: e.value, text: e.assessment.confidence == .unknown ? "—" : "\(Int((e.value * 100).rounded()))", assessment: compact ? nil : e.assessment)
                        .help(e.detail)
                }
                if !compact && !characteristics.isEmpty {
                    Text("OBSERVED CHARACTERISTICS").font(.system(size: 8.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.faint).padding(.top, 6)
                    ForEach(characteristics, id: \.self) { c in
                        Text(c).font(Theme.ui(11)).foregroundStyle(Theme.value)
                    }
                }
            }
        }
    }
}

struct RecentAnalysesPanel: View {
    let recent: [TrackAnalysisSummary]

    var body: some View {
        Panel("Recent Tracks", detail: "cached summaries") {
            if recent.isEmpty {
                EmptyNote(text: "Summaries appear here when the track changes.")
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(recent) { r in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.title).font(Theme.ui(11, weight: .medium)).foregroundStyle(Theme.value).lineLimit(1)
                            Text([
                                Fmt.duration(r.analysedSeconds),
                                r.medianF0.map { "median \(MusicMath.noteName($0))" },
                                r.spanSemitones.map { String(format: "%.0f st span", $0) },
                                r.profile,
                                "\(r.events) events"
                            ].compactMap { $0 }.joined(separator: " · "))
                            .font(Theme.mono(9.5)).foregroundStyle(Theme.label).lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}
