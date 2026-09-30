// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct RatePathNode: Identifiable {
    let id: String
    let stage: String
    let name: String
    let rate: Double?
    let detail: String?
    let provenance: Provenance
}

enum ResamplingPath {
    static let conversionIDs: Set<String> = ["src-app", "src-hal", "src-somewhere"]

    static func nodes(item: NowPlayingItem?, device: DeviceSnapshot?) -> [RatePathNode] {
        var nodes: [RatePathNode] = []
        let sourceName = [item?.service.value, item?.codec.value].compactMap { $0 }.joined(separator: " / ")
        nodes.append(RatePathNode(
            id: "source",
            stage: "SOURCE",
            name: sourceName.isEmpty ? (item?.appName ?? "No source") : sourceName,
            rate: item?.sampleRate.value,
            detail: item?.container.value,
            provenance: item?.sampleRate.value != nil ? item!.sampleRate.provenance : .unknown(item == nil ? "No source reports playback" : "\(item!.appName) does not expose its source sample rate")
        ))
        nodes.append(RatePathNode(
            id: "mix",
            stage: "MIX",
            name: "\(item?.appName ?? "Application") mix",
            rate: item?.mixRate.value,
            detail: nil,
            provenance: item?.mixRate.value != nil ? item!.mixRate.provenance : .unknown("The application's internal mix rate is not exposed")
        ))
        nodes.append(RatePathNode(
            id: "output",
            stage: "OUTPUT",
            name: "Core Audio",
            rate: device?.nominalRate,
            detail: device?.primaryStream?.virtualFormat?.depthLabel,
            provenance: device?.nominalRate != nil ? .hal("kAudioDevicePropertyNominalSampleRate") : .unknown("No default output device")
        ))
        nodes.append(RatePathNode(
            id: "device",
            stage: "DEVICE",
            name: device?.name ?? "Output device",
            rate: device?.primaryStream?.physicalFormat?.sampleRate ?? device?.nominalRate,
            detail: device?.primaryStream?.physicalFormat?.depthLabel,
            provenance: device?.primaryStream?.physicalFormat != nil ? .hal("kAudioStreamPropertyPhysicalFormat") : .unknown("Physical format unreadable")
        ))
        return nodes
    }
}

struct ResamplingPathPanel: View {
    let pipeline: Pipeline
    let device: DeviceSnapshot?
    @State private var expanded = false

    var body: some View {
        let nodes = ResamplingPath.nodes(item: pipeline.focus, device: device)
        let conversions = pipeline.transformations.filter { ResamplingPath.conversionIDs.contains($0.id) }
        let unknownStages = nodes.filter { $0.rate == nil }.count
        Panel("Resampling", detail: expanded ? "collapse" : "expand") {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(node.stage).font(.system(size: 8.5, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.label)
                            ConfidenceTag(confidence: node.rate == nil ? .unknown : node.provenance.confidence)
                        }
                        Text(node.rate.map { String(format: "%.1f kHz", $0 / 1000) } ?? "? kHz")
                            .font(Theme.mono(15, weight: .medium))
                            .foregroundStyle(node.rate == nil ? Theme.unknown : Theme.value)
                        Text(node.name).font(Theme.ui(10)).foregroundStyle(Theme.label).lineLimit(1)
                    }
                    .help(node.provenance.tooltip)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if index < nodes.count - 1 {
                        arrow(between: nodes[index], and: nodes[index + 1], conversions: conversions)
                    }
                }
            }
            HStack(spacing: 8) {
                Text(conversions.isEmpty ? "NO CONVERSION SUPPORTED BY EVIDENCE" : "\(conversions.count) FORMAT CONVERSION\(conversions.count == 1 ? "" : "S")")
                    .font(.system(size: 10, weight: .bold)).tracking(0.8)
                    .foregroundStyle(conversions.isEmpty ? Theme.green : Theme.amber)
                if unknownStages > 0 {
                    Text("· \(unknownStages) stage\(unknownStages == 1 ? "" : "s") not observable, so this is a lower bound")
                        .font(Theme.ui(10)).foregroundStyle(Theme.faint)
                }
                Spacer()
                Button(expanded ? "Hide format path" : "Show format path") { expanded.toggle() }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Theme.lime)
            }
            .padding(.top, 8)
            if expanded {
                Hairline().padding(.vertical, 8)
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("FORMAT PATH").font(.system(size: 8.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.faint)
                        ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                            HStack(spacing: 8) {
                                Text(node.name).font(Theme.ui(11)).foregroundStyle(Theme.value).frame(width: 170, alignment: .leading)
                                Text(node.rate.map { "\(Int($0.rounded())) Hz" } ?? "unknown").font(Theme.mono(11)).foregroundStyle(node.rate == nil ? Theme.unknown : Theme.value)
                                if let detail = node.detail { Text(detail).font(Theme.mono(10)).foregroundStyle(Theme.label) }
                                Spacer()
                                ConfidenceTag(confidence: node.rate == nil ? .unknown : node.provenance.confidence, long: true)
                            }
                            if index < nodes.count - 1 {
                                Text("↓").font(Theme.mono(10)).foregroundStyle(Theme.faint).padding(.leading, 60)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CONVERSIONS").font(.system(size: 8.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.faint)
                        if conversions.isEmpty {
                            Text("None supported by the available evidence. Unknown stages may still convert.").font(Theme.ui(10.5)).foregroundStyle(Theme.label)
                        }
                        ForEach(conversions) { t in
                            VStack(alignment: .leading, spacing: 1) {
                                HStack {
                                    Text(t.title).font(Theme.mono(11, weight: .medium)).foregroundStyle(Theme.amber)
                                    Spacer()
                                    ConfidenceTag(confidence: t.confidence, long: true)
                                }
                                Text(t.evidence).font(Theme.ui(10)).foregroundStyle(Theme.label).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func arrow(between a: RatePathNode, and b: RatePathNode, conversions: [Transformation]) -> some View {
        let changed: Bool
        if let x = a.rate, let y = b.rate { changed = abs(x - y) > 0.5 } else { changed = false }
        let evidenced: Transformation?
        switch (a.id, b.id) {
        case ("source", "mix"): evidenced = conversions.first { $0.id == "src-app" }
        case ("mix", "output"): evidenced = conversions.first { $0.id == "src-hal" || $0.id == "src-somewhere" }
        default: evidenced = nil
        }
        let color = evidenced != nil ? Theme.amber : (changed ? Theme.label : Theme.faint)
        return VStack(spacing: 2) {
            Text("───→").font(Theme.mono(11)).foregroundStyle(color)
            if let evidenced {
                Text(evidenced.confidence.short).font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.color(evidenced.confidence))
            } else if a.rate == nil || b.rate == nil {
                Text("?").font(Theme.mono(9)).foregroundStyle(Theme.faint)
            }
        }
        .frame(width: 48)
        .padding(.top, 14)
        .help(evidenced?.evidence ?? (a.rate == nil || b.rate == nil ? "At least one rate is not observable; no conversion can be claimed here." : "Rates match; no conversion is required at this step."))
    }
}

struct MusicalSummaryPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = model.musical.snapshot
        Cell("Music", detail: s.active ? s.source.name.lowercased() : "capture off") {
            if s.active {
                HStack(alignment: .top, spacing: 16) {
                    BigReadout(label: "Current F0", primary: s.currentF0.map { "\(Int($0.rounded())) Hz" } ?? "—", secondary: s.currentF0.map { MusicMath.noteName($0) } ?? "unvoiced")
                    BigReadout(label: "P50", primary: s.pitch.map { MusicMath.noteName($0.medianHz) } ?? "—", secondary: s.pitch.map { "\(Int($0.medianHz.rounded())) Hz" })
                    if let bound = s.pitch?.bestRange, let low = bound.low, let high = bound.high {
                        BigReadout(label: "Observed \(bound.state.rawValue.lowercased())", primary: "\(MusicMath.noteName(low.hz))–\(MusicMath.noteName(high.hz))", secondary: bound.spanSemitones.map { String(format: "%.0f st", $0) })
                    } else {
                        BigReadout(label: "Observed range", primary: "—", secondary: "insufficient data")
                    }
                    Spacer()
                }
                .padding(.bottom, 6)
                if let profile = s.profile {
                    MetricRowView(metric: MusicalMetric("Profile", profile.label, profile.evidence), labelWidth: 70)
                }
                if let live = s.vibratoLive {
                    MetricRowView(metric: MusicalMetric("Vibrato", live.state == .detected ? live.detail : live.state.rawValue.lowercased(), live.evidence), labelWidth: 70)
                }
                if let last = s.events.last {
                    MetricRowView(metric: MusicalMetric("Last event", "\(last.kind.rawValue.lowercased()) · \(Fmt.trackTime(last.time) ?? "")", last.evidence), labelWidth: 70)
                }
                Button("Open Music workspace (⌘5)") { model.screen = .music }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Theme.label)
                    .padding(.top, 4)
            } else {
                EmptyNote(text: "Start capture to analyse pitch and stems.")
            }
        }
    }
}
