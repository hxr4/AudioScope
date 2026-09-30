// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct StemSelector: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        let snapshot = model.musical.snapshot
        HStack(spacing: 1) {
            ForEach(StemKind.allCases) { stem in
                let available = stem == .fullMix || snapshot.availableStems.contains(stem) || !snapshot.active
                let selected = model.musical.selected == stem && model.musical.viewing == nil
                Button {
                    model.musical.select(stem)
                } label: {
                    Text(stem.label)
                        .font(.system(size: compact ? 8.5 : 9, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(selected ? Theme.value : (available ? Theme.label : Theme.faint.opacity(0.5)))
                        .padding(.horizontal, compact ? 5 : 8)
                        .padding(.vertical, 4)
                        .background(selected ? Theme.selection : Theme.raised)
                        .overlay(alignment: .bottom) {
                            if selected { Rectangle().fill(Theme.lime).frame(height: 1) }
                        }
                }
                .buttonStyle(.plain)
                .disabled(!available)
                .help(available ? "Analyse \(stem.name.lowercased())" : "\(snapshot.separator.name) does not separate \(stem.name.lowercased()). A separator that provides it can be registered in StemSeparatorRegistry.")
            }
        }
        .background(Theme.separator)
    }
}

struct MusicView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var musical = model.musical
        let s = musical.displayed
        VStack(spacing: 0) {
            MusicHeader(snapshot: s)
            Hairline()
            if !s.active && !s.archived {
                VStack(alignment: .leading, spacing: 10) {
                    EmptyNote(text: "Musical analysis runs on captured audio. Start capture (⌘K) and play something.")
                    if !s.recent.isEmpty {
                        RecentTracksCell(recent: s.recent)
                    }
                }
                .padding(16)
                Spacer()
            } else {
                HStack(spacing: 1) {
                    ScrollView {
                        SeamStack {
                            switch s.source.workspace {
                            case .vocal: VocalWorkspace(s: s, cursor: $musical.cursorTime)
                            case .bass: BassWorkspace(s: s, cursor: $musical.cursorTime)
                            case .percussive: PercussiveWorkspace(s: s)
                            case .tonal: TonalWorkspace(s: s, cursor: $musical.cursorTime)
                            }
                            SharedWorkspace(s: s)
                        }
                    }
                    EvidenceInspector(inspected: musical.inspected) { musical.inspected = nil }
                        .frame(width: 300)
                }
                .background(Theme.separator)
                .environment(\.evidenceInspectorHost, true)
            }
        }
    }
}

struct MusicHeader: View {
    let snapshot: MusicalSnapshot
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = snapshot
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                StemSelector()
                VStack(alignment: .leading, spacing: 1) {
                    if s.source.isEstimated {
                        Text(s.separator.stemLabel.uppercased()).font(.system(size: 9, weight: .semibold)).tracking(0.7).foregroundStyle(Theme.amber)
                        HStack(spacing: 10) {
                            pair("MODEL", s.separator.model ?? "none (\(s.separator.name))")
                            pair("VERSION", s.separator.modelVersion ?? "—")
                            pair("SEPARATION QUALITY", s.stemQuality[s.source]?.maskClarity.map { String(format: "mask clarity %.2f", $0) } ?? "—")
                        }
                    } else {
                        Text("CAPTURED SYSTEM MIX · NOT SEPARATED").font(.system(size: 9, weight: .semibold)).tracking(0.7).foregroundStyle(Theme.label)
                        Text("Pitch follows the most periodic source, which may not be the voice.").font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
                    }
                }
                .help(s.separator.method)
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text([s.trackTitle, s.trackArtist].compactMap { $0 }.joined(separator: " — ").ifEmpty("Untitled capture"))
                        .font(Theme.ui(11, weight: .medium)).foregroundStyle(Theme.value).lineLimit(1)
                    Text(String(format: "%@ analysed · analysis %@ · pitch %@ · separation latency %.2f s%@", Fmt.duration(s.analysedSeconds) ?? "—", Fmt.rate(s.analysisRate) ?? "—", Fmt.rate(s.pitchRate) ?? "—", s.separator.latencySeconds, s.droppedSamples > 0 ? " · \(s.droppedSamples) dropped" : ""))
                        .font(Theme.mono(9)).foregroundStyle(Theme.label).lineLimit(1)
                }
                ToolbarButton(title: "Reset") { model.musical.reset() }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.panel)
            if s.archived {
                Hairline()
                HStack(spacing: 10) {
                    Text("ARCHIVED ANALYSIS").font(.system(size: 9, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.amber)
                    Text("Vocal-stem results frozen when the track changed. Live capture continues in the background.").font(Theme.ui(10)).foregroundStyle(Theme.label)
                    Spacer()
                    ToolbarButton(title: "Return to live") { model.musical.open(nil) }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Theme.raised)
            }
        }
    }

    private func pair(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            QuietLabel(label)
            Text(value).font(Theme.mono(9.5)).foregroundStyle(Theme.value)
        }
    }
}

struct TimelineCell: View {
    let s: MusicalSnapshot
    var lanes: TimelineLanes = .vocal
    var height: CGFloat = 330
    @Binding var cursor: Double?
    @Environment(AppModel.self) private var model

    var body: some View {
        Cell("Performance Timeline", detail: "\(s.source.name.lowercased()) · F0 log scale · \(s.timeline.count) points · click to place cursor") {
            PerformanceTimeline(points: s.timeline, events: s.events, onsets: s.character.onsetTimes, lanes: lanes, cursor: $cursor) { event in
                model.musical.inspect(event.kind.rawValue, EventsCell.summary(event), event.evidence)
            }
            .frame(height: height)
            CursorReadout(snapshot: s, cursor: cursor)
                .padding(.top, 6)
        }
    }
}

struct VocalWorkspace: View {
    let s: MusicalSnapshot
    @Binding var cursor: Double?

    var body: some View {
        TimelineCell(s: s, cursor: $cursor)
        SeamRow {
            RangeCell(s: s).frame(minWidth: 330)
            DistributionCell(s: s)
            VibratoCell(s: s)
        }
        SeamRow {
            Cell("Performance Measurements", detail: "measurements, not ratings") {
                MetricColumns(metrics: s.performance, labelWidth: 150)
            }
            EventsCell(events: s.events, cursor: $cursor)
                .frame(width: 420)
        }
        SeamRow {
            HarmonicsCell(harmonics: s.harmonics)
            Cell("Formants", detail: "LPC resonances of the signal") {
                if let f = s.formants {
                    MetricRowView(metric: MusicalMetric("F1", f.f1.flatMap { Fmt.frequency($0) }, f.evidence), labelWidth: 40)
                    MetricRowView(metric: MusicalMetric("F2", f.f2.flatMap { Fmt.frequency($0) }, f.evidence), labelWidth: 40)
                    MetricRowView(metric: MusicalMetric("F3", f.f3.flatMap { Fmt.frequency($0) }, f.evidence), labelWidth: 40)
                } else {
                    EmptyNote(text: "Needs voiced frames.")
                }
            }
            .frame(width: 240)
            Cell("Dynamics", detail: "whole track") {
                MetricListView(metrics: s.character.metrics, labelWidth: 120, empty: "Gathering.")
            }
        }
        SeamRow {
            SpectrumCell(s: s)
            SpectrogramCell(s: s)
            Cell("Register Indicators", detail: "acoustic, not physiological") {
                if s.registers.isEmpty {
                    EmptyNote(text: "Needs voiced frames.")
                } else {
                    ForEach(s.registers) { r in
                        ShareBar(label: r.kind.rawValue, value: r.share, text: String(format: "%.0f %%", r.share * 100), evidence: r.evidence, labelWidth: 100)
                    }
                }
            }
        }
    }
}

struct BassWorkspace: View {
    let s: MusicalSnapshot
    @Binding var cursor: Double?

    var body: some View {
        TimelineCell(s: s, lanes: [.onsets], height: 260, cursor: $cursor)
        SeamRow {
            Cell("Fundamental & Notes", detail: "estimated bass stem") {
                MetricListView(metrics: s.character.metrics, labelWidth: 130, empty: "Gathering.")
            }
            Cell("Bass Note Distribution", detail: "pitch class, % of confident note time") {
                PitchClassBars(histogram: s.character.noteHistogram).frame(height: 150)
            }
            HarmonicsCell(harmonics: s.harmonics)
        }
        SeamRow {
            Cell("Dynamic Envelope", detail: "dB re track peak · onsets below") {
                EnvelopePlot(envelope: s.character.envelope, step: s.character.envelopeStep, onsets: s.character.onsetTimes).frame(height: 150)
            }
            SpectrumCell(s: s)
            SpectrogramCell(s: s)
        }
    }
}

struct PercussiveWorkspace: View {
    let s: MusicalSnapshot

    var body: some View {
        Cell("Envelope & Onsets", detail: "dB re track peak · \(s.character.onsetTimes.count) onsets") {
            EnvelopePlot(envelope: s.character.envelope, step: s.character.envelopeStep, onsets: s.character.onsetTimes).frame(height: 260)
            Text("Pitch, vibrato, range and register do not apply to a percussive stem and are not computed.")
                .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 6)
        }
        SeamRow {
            Cell("Transients & Dynamics", detail: "estimated drum stem") {
                MetricListView(metrics: s.character.metrics, labelWidth: 140, empty: "Gathering.")
            }
            SpectrumCell(s: s)
            SpectrogramCell(s: s)
        }
    }
}

struct TonalWorkspace: View {
    let s: MusicalSnapshot
    @Binding var cursor: Double?

    var body: some View {
        TimelineCell(s: s, lanes: [.onsets], height: 260, cursor: $cursor)
        SeamRow {
            Cell("Spectral & Dynamic Measures", detail: "estimated \(s.source.name.lowercased()) stem") {
                MetricListView(metrics: s.character.metrics, labelWidth: 130, empty: "Gathering.")
            }
            HarmonicsCell(harmonics: s.harmonics)
        }
        SeamRow {
            SpectrumCell(s: s)
            SpectrogramCell(s: s)
        }
    }
}

struct SharedWorkspace: View {
    let s: MusicalSnapshot

    var body: some View {
        SeamRow {
            Cell("Frequency Occupancy", detail: "long-term 1/3-octave level per stem, 0 to −40 dB") {
                OccupancyChart(bands: s.occupancyBands, rows: s.occupancy)
                    .frame(height: CGFloat(max(s.occupancy.count, 1)) * 22 + 16)
            }
            MaskingCell(pairs: s.masking)
                .frame(width: 420)
        }
        StemDynamicsCell(rows: s.stemDynamics, quality: s.stemQuality)
        SeamRow {
            Cell("Observed Characteristics", detail: "measured dimensions of this recording") {
                if s.dna.isEmpty {
                    EmptyNote(text: "Needs 5 s of audio.")
                } else {
                    ForEach(s.dna) { e in
                        MetricRowView(metric: MusicalMetric(e.name.capitalized, e.value, e.evidence), labelWidth: 150)
                    }
                }
            }
            .frame(width: 420)
            RecentTracksCell(recent: s.recent)
        }
    }
}

struct RangeCell: View {
    let s: MusicalSnapshot
    @Environment(AppModel.self) private var model

    var body: some View {
        Cell("Observed Range", detail: "in this recording, not the singer's range") {
            if let p = s.pitch {
                HStack(alignment: .top, spacing: 16) {
                    InspectableReadout(label: "Voiced", primary: Fmt.duration(p.voicedSeconds) ?? "—", secondary: String(format: "%.0f %% of analysed time", p.voicedCoverage * 100), evidence: s.pitchEvidence)
                    InspectableReadout(label: "Valid frames", primary: "\(p.voicedFrames)", secondary: "of \(p.analysedFrames)", evidence: s.pitchEvidence)
                    InspectableReadout(label: "Pitch conf.", primary: String(format: "%.2f", p.meanConfidence), secondary: "mean YIN", evidence: s.pitchEvidence)
                }
                .padding(.bottom, 8)
                HStack(spacing: 0) {
                    ForEach(["STATE", "LOW", "HIGH", "SPAN", "SUPPORT"], id: \.self) { h in
                        QuietLabel(h).frame(maxWidth: .infinity, alignment: h == "STATE" ? .leading : .trailing)
                    }
                }
                .padding(.bottom, 3)
                ForEach(p.ranges) { bound in
                    Button {
                        model.musical.inspect("\(bound.state.rawValue) extreme", describe(bound), s.pitchEvidence.limited("State rule: \(bound.state.rule)."))
                    } label: {
                        HStack(spacing: 0) {
                            Text(bound.state.rawValue).font(.system(size: 9, weight: .semibold)).foregroundStyle(bound.state == .confirmed ? Theme.value : Theme.label).frame(maxWidth: .infinity, alignment: .leading)
                            cell(bound.low.map { MusicMath.noteName($0.hz) })
                            cell(bound.high.map { MusicMath.noteName($0.hz) })
                            cell(bound.spanSemitones.map { String(format: "%.0f st", $0) })
                            cell(support(bound))
                        }
                        .padding(.vertical, 2.5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(bound.state.rule)
                }
                Text("A single frame cannot set a sustained or confirmed extreme. Detected extremes are frame percentiles and may include tracking errors.")
                    .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 5).fixedSize(horizontal: false, vertical: true)
            } else {
                EmptyNote(text: "Waiting for 1 s of voiced frames (YIN confidence ≥ 0.8).")
                EvidenceBadge(title: "Observed range", value: "—", evidence: s.pitchEvidence)
            }
        }
    }

    private func describe(_ bound: RangeBound) -> String {
        let low = bound.low.map { "\(MusicMath.noteName($0.hz)) \(Int($0.hz.rounded())) Hz" } ?? "—"
        let high = bound.high.map { "\(MusicMath.noteName($0.hz)) \(Int($0.hz.rounded())) Hz" } ?? "—"
        return "\(low) – \(high)"
    }

    private func support(_ bound: RangeBound) -> String? {
        switch bound.state {
        case .detected:
            guard let low = bound.low, let high = bound.high else { return nil }
            return "\(low.support)/\(high.support) fr"
        default:
            guard let low = bound.low, let high = bound.high else { return nil }
            return String(format: "%.1f/%.1f s", low.duration, high.duration)
        }
    }

    private func cell(_ text: String?) -> some View {
        Text(text ?? "—").font(Theme.mono(10.5)).foregroundStyle(text == nil ? Theme.unknown : Theme.value).frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct DistributionCell: View {
    let s: MusicalSnapshot

    var body: some View {
        Cell("Pitch Distribution", detail: "voiced frames") {
            if let p = s.pitch {
                HStack(alignment: .top, spacing: 16) {
                    InspectableReadout(label: "P10", primary: MusicMath.noteName(p.p10Hz), secondary: "\(Int(p.p10Hz.rounded())) Hz", evidence: s.pitchEvidence)
                    InspectableReadout(label: "P50", primary: MusicMath.noteName(p.medianHz), secondary: "\(Int(p.medianHz.rounded())) Hz", evidence: s.pitchEvidence)
                    InspectableReadout(label: "P90", primary: MusicMath.noteName(p.p90Hz), secondary: "\(Int(p.p90Hz.rounded())) Hz", evidence: s.pitchEvidence)
                }
                .padding(.bottom, 8)
                if let f0 = s.currentF0, let r = s.relative {
                    MetricRowView(metric: MusicalMetric("Current F0", "\(Int(f0.rounded())) Hz · \(MusicMath.noteName(f0))", r.evidence), labelWidth: 100)
                    MetricRowView(metric: MusicalMetric("From median", String(format: "%+.1f st · P%.0f", r.semitonesFromMedian, r.percentile * 100), r.evidence), labelWidth: 100)
                    MetricRowView(metric: MusicalMetric("Position", r.classification, r.evidence), labelWidth: 100)
                } else {
                    MetricRowView(metric: MusicalMetric("Current F0", s.currentConfidence.map { String(format: "unvoiced · YIN %.2f", $0) } ?? "unvoiced", .measured("YIN", input: s.source.name, window: "Current frame", samples: 1)), labelWidth: 100)
                }
                if let profile = s.profile {
                    Hairline().padding(.vertical, 6)
                    MetricRowView(metric: MusicalMetric("Profile", profile.label, profile.evidence), labelWidth: 60)
                    ShareBar(label: "< 196 Hz", value: profile.lowerShare, text: String(format: "%.0f %%", profile.lowerShare * 100), labelWidth: 70)
                    ShareBar(label: "196–294 Hz", value: profile.midShare, text: String(format: "%.0f %%", profile.midShare * 100), labelWidth: 70)
                    ShareBar(label: "≥ 294 Hz", value: profile.higherShare, text: String(format: "%.0f %%", profile.higherShare * 100), labelWidth: 70)
                    Text(PitchProfileClassifier.disclaimer)
                        .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                EmptyNote(text: "Waiting for voiced frames.")
            }
        }
    }
}

struct VibratoCell: View {
    let s: MusicalSnapshot

    var body: some View {
        Cell("Vibrato", detail: "live window and track aggregate") {
            HStack(spacing: 6) {
                QuietLabel(String(format: "Live window · %.1f s", VibratoLive.windowSeconds))
                Spacer()
                if let live = s.vibratoLive {
                    EvidenceBadge(title: "Live vibrato", value: live.detail, evidence: live.evidence)
                }
            }
            if let live = s.vibratoLive {
                Text(live.state.rawValue).font(.system(size: 10, weight: .semibold)).foregroundStyle(live.state == .detected ? Theme.value : Theme.label).padding(.top, 2)
                Text(live.detail).font(Theme.mono(9.5)).foregroundStyle(Theme.label).lineLimit(2)
            }
            PitchTrajectory(points: s.recentContour, emptyText: String(format: "No voiced material in current %.1f s window", VibratoLive.windowSeconds))
                .frame(height: 70)
                .padding(.vertical, 5)
            QuietLabel("Track aggregate").padding(.top, 2).padding(.bottom, 2)
            MetricListView(metrics: s.vibrato, labelWidth: 80, empty: "Needs 1 s of voiced frames.")
        }
    }
}

struct HarmonicsCell: View {
    let harmonics: HarmonicProfile?

    var body: some View {
        Cell("Harmonics", detail: "dB re fundamental (F0 = 0.0 dB)") {
            if let h = harmonics {
                HarmonicBars(levels: h.levelsDB).frame(height: 110)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), alignment: .leading, spacing: 2) {
                    ForEach(Array(h.levelsDB.enumerated()), id: \.offset) { i, level in
                        HStack(spacing: 4) {
                            Text(i == 0 ? "F0" : "H\(i + 1)").font(Theme.mono(9)).foregroundStyle(Theme.faint)
                            Text(String(format: "%+.1f dB", level)).font(Theme.mono(9.5)).foregroundStyle(Theme.value)
                        }
                    }
                }
                .padding(.vertical, 5)
                .help(HarmonicProfile.reference)
                MetricRowView(metric: MusicalMetric("Richness", String(format: "%+.1f dB (H2–H8 re F0)", h.richnessDB), h.evidence), labelWidth: 90)
                MetricRowView(metric: MusicalMetric("Decay", String(format: "%+.1f dB / harmonic", h.decayDBPerHarmonic), h.evidence), labelWidth: 90)
                MetricRowView(metric: MusicalMetric("Odd / even", h.oddEvenDB.map { String(format: "%+.1f dB", $0) }, h.evidence), labelWidth: 90)
                MetricRowView(metric: MusicalMetric("Density", "\(h.density) of \(h.levelsDB.count) within 20 dB of strongest", h.evidence), labelWidth: 90)
            } else {
                EmptyNote(text: "Needs voiced frames.")
            }
        }
    }
}

struct SpectrumCell: View {
    let s: MusicalSnapshot

    var body: some View {
        Cell("Long-term Spectrum", detail: "1/3 octave · dB re loudest band") {
            BandSpectrum(bands: s.occupancyBands, levels: s.character.spectrum).frame(height: 140)
        }
    }
}

struct SpectrogramCell: View {
    let s: MusicalSnapshot

    var body: some View {
        Cell("Spectrogram", detail: "\(s.source.name.lowercased()) · log frequency · 80 dB") {
            if let image = s.stemSpectrogram {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .frame(height: 140)
            } else {
                EmptyNote(text: s.archived ? "Not kept for archived tracks." : "Gathering.")
                    .frame(height: 140)
            }
        }
    }
}

struct CursorReadout: View {
    let snapshot: MusicalSnapshot
    let cursor: Double?

    var body: some View {
        if let cursor, let point = snapshot.timeline.min(by: { abs($0.time - cursor) < abs($1.time - cursor) }) {
            let nearby = snapshot.events.filter { abs($0.time - cursor) < 1.5 }
            HStack(spacing: 16) {
                Text("CURSOR \(Fmt.trackTime(cursor) ?? "")").font(Theme.mono(9.5, weight: .semibold)).foregroundStyle(Theme.value)
                Text(point.f0 > 0 ? "\(Int(point.f0.rounded())) Hz · \(MusicMath.noteName(Double(point.f0))) · conf \(String(format: "%.2f", point.confidence))" : "unvoiced").font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                Text(String(format: "level %.1f dBFS", point.level)).font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                Text(point.register?.rawValue ?? "—").font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                if point.vibrato { Text("vibrato").font(Theme.mono(9.5)).foregroundStyle(Theme.value) }
                ForEach(nearby) { e in
                    Text(e.kind.rawValue).font(Theme.mono(9.5)).foregroundStyle(Theme.amber)
                }
                Spacer()
            }
        } else {
            Text("Lanes: F0 (bright = YIN confidence ≥ 0.9), vibrato on validated notes, level (48 dB span), register indicator (shade), events. Click to inspect a moment.")
                .font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
        }
    }
}

struct EventsCell: View {
    let events: [VocalEvent]
    @Binding var cursor: Double?
    @Environment(AppModel.self) private var model

    static func summary(_ e: VocalEvent) -> String {
        var parts: [String] = [String(format: "at %@ for %.2f s", Fmt.trackTime(e.time) ?? "", e.duration)]
        if let a = e.pitchBefore { parts.append("before \(MusicMath.noteName(a)) \(Int(a.rounded())) Hz") }
        if let b = e.pitchAfter { parts.append("after \(MusicMath.noteName(b)) \(Int(b.rounded())) Hz") }
        if let i = e.interval { parts.append(String(format: "interval %+.1f st", i)) }
        if let r = e.rate { parts.append("rate \(r)") }
        if let p = e.peakLevel { parts.append(String(format: "peak %.1f dBFS", p)) }
        parts.append("threshold \(e.threshold)")
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Cell("Events", detail: "\(events.count) · evidence-gated") {
            if events.isEmpty {
                EmptyNote(text: "Events are evaluated after 15 s of voiced audio, on notes with confidence ≥ 0.85.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(events.reversed()) { e in
                            Button {
                                cursor = e.time
                                model.musical.inspect(e.kind.rawValue, EventsCell.summary(e), e.evidence)
                            } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(Fmt.trackTime(e.time) ?? "").font(Theme.mono(9.5)).foregroundStyle(Theme.faint).frame(width: 34, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(e.kind.rawValue).font(.system(size: 9, weight: .semibold)).tracking(0.4).foregroundStyle(Theme.amber)
                                        Text(e.detail).font(Theme.mono(9.5)).foregroundStyle(Theme.label).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    EvidenceBadge(title: e.kind.rawValue, value: EventsCell.summary(e), evidence: e.evidence)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 230)
            }
        }
    }
}

struct MaskingCell: View {
    let pairs: [MaskingPair]

    var body: some View {
        Cell("Potential Masking", detail: "estimated stems") {
            if pairs.isEmpty {
                EmptyNote(text: "No stem pair shares ≥ 15 % of its energy in contested bands.")
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(pairs) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(p.a.label) ↔ \(p.b.label)").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Theme.value).frame(width: 120, alignment: .leading)
                            Text("\(Fmt.axisFrequency(p.lowHz))–\(Fmt.axisFrequency(p.highHz)) Hz").font(Theme.mono(9.5)).foregroundStyle(Theme.label)
                            Spacer()
                            Text(String(format: "%.0f %% overlap", p.overlap * 100)).font(Theme.mono(9.5)).foregroundStyle(Theme.value)
                            EvidenceBadge(title: "\(p.a.name) ↔ \(p.b.name)", value: String(format: "%.0f %% overlap", p.overlap * 100), evidence: p.evidence)
                        }
                    }
                    Text("Overlap does not mean the mix is wrong.").font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
                }
            }
        }
    }
}

struct StemDynamicsCell: View {
    let rows: [StemDynamicsReadout]
    let quality: [StemKind: StemQuality]

    var body: some View {
        Cell("Stem Dynamics", detail: "since track start · dBFS / LUFS / dB") {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(["STEM", "RMS", "PEAK", "TRUE PK", "LUFS", "CREST", "RANGE", "SHARE", "MASK CLARITY"], id: \.self) { h in
                        QuietLabel(h).frame(maxWidth: .infinity, alignment: h == "STEM" ? .leading : .trailing)
                    }
                }
                .padding(.bottom, 3)
                ForEach(rows) { r in
                    HStack(spacing: 0) {
                        Text(r.stem.label).font(.system(size: 9, weight: .semibold)).foregroundStyle(r.stem.isEstimated ? Theme.label : Theme.value).frame(maxWidth: .infinity, alignment: .leading)
                        cell(Fmt.db(r.rmsDB, unit: ""))
                        cell(Fmt.db(r.peakDB, unit: ""))
                        cell(Fmt.db(r.truePeakDB, unit: ""))
                        cell(Fmt.db(r.loudness, unit: ""))
                        cell(Fmt.db(r.crestDB, unit: ""))
                        cell(Fmt.db(r.dynamicRangeDB, unit: ""))
                        cell(String(format: "%.0f %%", r.energyShare * 100))
                        cell(r.stem.isEstimated ? quality[r.stem]?.maskClarity.map { String(format: "%.2f", $0) } : "n/a")
                    }
                    .padding(.vertical, 2)
                }
                Text("Stems are estimates from DSP separation; their meters describe the estimate. Mask clarity is the energy-weighted soft-mask value (1 = exclusive assignment).")
                    .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 4)
            }
        }
    }

    private func cell(_ text: String?) -> some View {
        Text(text ?? "—").font(Theme.mono(10)).foregroundStyle(Theme.value).frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct RecentTracksCell: View {
    let recent: [TrackAnalysisSummary]
    @Environment(AppModel.self) private var model

    var body: some View {
        Cell("Recent Tracks", detail: "click to reopen the analysis") {
            if recent.isEmpty {
                EmptyNote(text: "A track's analysis is archived here when the track changes.")
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        QuietLabel("Track").frame(maxWidth: .infinity, alignment: .leading)
                        QuietLabel("Duration").frame(width: 60, alignment: .trailing)
                        QuietLabel("Observed range").frame(width: 170, alignment: .trailing)
                        QuietLabel("Median F0").frame(width: 70, alignment: .trailing)
                        QuietLabel("Vocal cov.").frame(width: 66, alignment: .trailing)
                        QuietLabel("Events").frame(width: 50, alignment: .trailing)
                    }
                    .padding(.bottom, 3)
                    ForEach(recent) { r in
                        let open = model.musical.viewing == r.id
                        Button {
                            model.musical.open(open ? nil : r.id)
                        } label: {
                            HStack(spacing: 0) {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(r.title).font(Theme.ui(10.5, weight: .medium)).foregroundStyle(Theme.value).lineLimit(1)
                                    Text(r.artist ?? "—").font(Theme.ui(9.5)).foregroundStyle(Theme.label).lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                mono(Fmt.duration(r.analysedSeconds), 60)
                                mono(r.observedRange, 170)
                                mono(r.medianF0.map { MusicMath.noteName($0) }, 70)
                                mono(r.vocalCoverage.map { String(format: "%.0f %%", $0 * 100) }, 66)
                                mono("\(r.events)", 50)
                            }
                            .padding(.vertical, 3)
                            .padding(.horizontal, 3)
                            .background(open ? Theme.selection : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.musical.archive[r.id] == nil)
                    }
                }
            }
        }
    }

    private func mono(_ text: String?, _ width: CGFloat) -> some View {
        Text(text ?? "—").font(Theme.mono(9.5)).foregroundStyle(Theme.value).lineLimit(1).frame(width: width, alignment: .trailing)
    }
}
