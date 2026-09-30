// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct RatePathNode: Identifiable {
    let id: String
    let stage: String
    let name: String
    let rate: Double?
    let depth: String?
    let channels: Int?
    let provenance: Provenance
}

enum RateHop {
    case noRateChange(String)
    case resampled(from: Double?, to: Double?, evidence: String, confidence: Confidence)
    case unknown(String)

    var label: String {
        switch self {
        case .noRateChange: return "NO RATE CONVERSION"
        case .resampled(let a, let b, _, _):
            guard let a, let b else { return "RESAMPLED" }
            return "RESAMPLED \(Fmt.number(a / 1000)) → \(Fmt.number(b / 1000))"
        case .unknown: return "UNKNOWN"
        }
    }

    var detail: String {
        switch self {
        case .noRateChange(let d), .unknown(let d): return d
        case .resampled(_, _, let evidence, _): return evidence
        }
    }

    var confidence: Confidence {
        switch self {
        case .noRateChange: return .derived
        case .resampled(_, _, _, let c): return c
        case .unknown: return .unknown
        }
    }

    var color: Color {
        switch self {
        case .noRateChange: return Theme.value
        case .resampled: return Theme.amber
        case .unknown: return Theme.unknown
        }
    }
}

enum ResamplingPath {
    static let conversionIDs: Set<String> = ["src-app", "src-hal", "src-somewhere"]

    static func nodes(item: NowPlayingItem?, device: DeviceSnapshot?) -> [RatePathNode] {
        let sourceName = [item?.service.value, item?.codec.value].compactMap { $0 }.joined(separator: " / ")
        let virtual = device?.primaryStream?.virtualFormat
        let physical = device?.primaryStream?.physicalFormat
        return [
            RatePathNode(
                id: "source",
                stage: "SOURCE",
                name: sourceName.isEmpty ? (item?.appName ?? "No source") : sourceName,
                rate: item?.sampleRate.value,
                depth: item?.bitDepth.value.map { "\($0)-bit" },
                channels: item?.channels.value,
                provenance: item?.sampleRate.value != nil ? item!.sampleRate.provenance : .unknown(item == nil ? "No source reports playback" : "\(item!.appName) does not expose its source sample rate")
            ),
            RatePathNode(
                id: "app",
                stage: "APP OUTPUT",
                name: "\(item?.appName ?? "Application") render",
                rate: item?.mixRate.value,
                depth: nil,
                channels: nil,
                provenance: item?.mixRate.value != nil ? item!.mixRate.provenance : .unknown("The application's render rate is private to the application")
            ),
            RatePathNode(
                id: "mix",
                stage: "SYSTEM MIX",
                name: "Core Audio HAL",
                rate: device?.nominalRate,
                depth: virtual?.depthLabel,
                channels: virtual.map { Int($0.channels) },
                provenance: device?.nominalRate != nil ? .hal("kAudioDevicePropertyNominalSampleRate · kAudioStreamPropertyVirtualFormat") : .unknown("No default output device")
            ),
            RatePathNode(
                id: "dac",
                stage: "DAC",
                name: device?.name ?? "Output device",
                rate: physical?.sampleRate ?? device?.nominalRate,
                depth: physical?.depthLabel,
                channels: physical.map { Int($0.channels) },
                provenance: physical != nil ? .hal("kAudioStreamPropertyPhysicalFormat") : .unknown("Physical format unreadable")
            )
        ]
    }

    static func hops(_ nodes: [RatePathNode], conversions: [Transformation]) -> [RateHop] {
        guard nodes.count > 1 else { return [] }
        return (0..<(nodes.count - 1)).map { i in
            let a = nodes[i]
            let b = nodes[i + 1]
            let evidenced: Transformation?
            switch (a.id, b.id) {
            case ("source", "app"): evidenced = conversions.first { $0.id == "src-app" }
            case ("app", "mix"): evidenced = conversions.first { $0.id == "src-hal" || $0.id == "src-somewhere" }
            default: evidenced = nil
            }
            if let evidenced {
                return .resampled(from: a.rate, to: b.rate, evidence: evidenced.evidence, confidence: evidenced.confidence)
            }
            guard let x = a.rate, let y = b.rate else {
                return .unknown("\(a.rate == nil ? a.stage : b.stage) rate is not observable, so no statement about conversion is possible here.")
            }
            if abs(x - y) > 0.5 {
                return .resampled(from: x, to: y, evidence: "Reported rates differ (\(Fmt.rate(x) ?? "") → \(Fmt.rate(y) ?? "")); a sample-rate conversion must occur between these stages.", confidence: .derived)
            }
            return .noRateChange("Both stages report \(Fmt.rate(x) ?? ""); no rate conversion is required. Word-length or level changes may still occur.")
        }
    }

    static func compact(_ nodes: [RatePathNode]) -> String {
        nodes.map { $0.rate.map { Fmt.number($0 / 1000) } ?? "?" }.joined(separator: " → ") + " kHz"
    }
}

struct ResamplingPathPanel: View {
    let pipeline: Pipeline
    let device: DeviceSnapshot?

    var body: some View {
        let nodes = ResamplingPath.nodes(item: pipeline.focus, device: device)
        let conversions = pipeline.transformations.filter { ResamplingPath.conversionIDs.contains($0.id) }
        let hops = ResamplingPath.hops(nodes, conversions: conversions)
        Cell("Signal Path", detail: ResamplingPath.compact(nodes)) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            QuietLabel(node.stage)
                            ConfidenceTag(confidence: node.rate == nil ? .unknown : node.provenance.confidence)
                        }
                        Text(node.rate.map { "\(Fmt.number($0 / 1000)) kHz" } ?? "? kHz")
                            .font(Theme.mono(16, weight: .medium))
                            .foregroundStyle(node.rate == nil ? Theme.unknown : Theme.value)
                        Text([node.depth, node.channels.map { "\($0) ch" }].compactMap { $0 }.joined(separator: " · ").ifEmpty("depth ?"))
                            .font(Theme.mono(9.5)).foregroundStyle(Theme.label).lineLimit(1)
                        Text(node.name).font(Theme.ui(10)).foregroundStyle(Theme.faint).lineLimit(1)
                    }
                    .help(node.provenance.tooltip)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if index < hops.count {
                        HopView(hop: hops[index])
                    }
                }
            }
            if let device {
                Hairline().padding(.vertical, 8)
                HStack(alignment: .top, spacing: 18) {
                    detail("TRANSPORT", device.transportName)
                    detail("CLOCK", device.clockSourceName ?? (device.clockDomain.map { "domain \($0)" } ?? "not reported"))
                    detail("BUFFER", Fmt.frames(device.bufferFrames, rate: device.nominalRate) ?? "—")
                    detail("LATENCY", Fmt.frames(device.totalLatencyFrames, rate: device.nominalRate) ?? "—")
                    detail("SAFETY", Fmt.frames(device.safetyOffset, rate: device.nominalRate) ?? "—")
                    detail("CONVERSION STAGES", conversions.isEmpty ? "none evidenced" : "\(conversions.count) evidenced")
                    Spacer(minLength: 0)
                }
            }
            Text("Bit-perfect delivery is not claimed: Core Audio mixes in 32-bit float, and application-side processing is not observable. UNKNOWN stages may convert.")
                .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            QuietLabel(label)
            Text(value).font(Theme.mono(10)).foregroundStyle(Theme.value).lineLimit(1)
        }
    }
}

struct HopView: View {
    let hop: RateHop

    var body: some View {
        VStack(spacing: 2) {
            Text("→").font(Theme.mono(13)).foregroundStyle(hop.color)
            Text(hop.label).font(.system(size: 8, weight: .semibold, design: .monospaced)).foregroundStyle(hop.color).multilineTextAlignment(.center).lineLimit(2)
            if hop.confidence != .unknown {
                ConfidenceTag(confidence: hop.confidence)
            }
        }
        .frame(width: 92)
        .padding(.top, 10)
        .help(hop.detail)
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
