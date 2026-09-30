// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

private struct InspectorHostKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var evidenceInspectorHost: Bool {
        get { self[InspectorHostKey.self] }
        set { self[InspectorHostKey.self] = newValue }
    }
}

extension Theme {
    static func color(_ evidence: Evidence) -> Color {
        switch evidence.grade {
        case .unobservable: return faint
        case .insufficient: return unknown
        case .low: return amber
        case .moderate, .strong:
            return evidence.provenance == .inferred ? amber : (evidence.provenance == .direct ? green : value.opacity(0.85))
        }
    }
}

struct EvidenceBadge: View {
    let title: String
    let value: String
    let evidence: Evidence
    @Environment(AppModel.self) private var model
    @Environment(\.evidenceInspectorHost) private var host
    @State private var showing = false

    var body: some View {
        Button {
            if host {
                model.musical.inspect(title, value, evidence)
            } else {
                showing.toggle()
            }
        } label: {
            Text(evidence.tag)
                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.color(evidence))
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.color(evidence).opacity(0.4), lineWidth: 0.5))
                .fixedSize()
        }
        .buttonStyle(.plain)
        .help("Show how this value was obtained")
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            ScrollView {
                EvidenceDetail(title: title, value: value, evidence: evidence)
                    .padding(12)
            }
            .frame(width: 340, height: 420)
            .background(Theme.panel)
        }
    }
}

struct EvidenceDetail: View {
    let title: String
    let value: String
    let evidence: Evidence

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.label)
            Text(value).font(Theme.mono(15, weight: .medium)).foregroundStyle(Theme.value).padding(.vertical, 4).textSelection(.enabled)
            Hairline().padding(.vertical, 6)
            row("SOURCE", evidence.provenanceLabel, color: Theme.color(evidence))
            row("EVIDENCE", evidence.grade.rawValue, color: Theme.color(evidence))
            if let score = evidence.scoreText {
                row("SCORE", "\(score) · geometric mean of \(evidence.factors.count) factor\(evidence.factors.count == 1 ? "" : "s")")
            } else {
                row("SCORE", "not calculated", color: Theme.unknown)
            }
            row("ALGORITHM", evidence.algorithm)
            row("INPUT", evidence.input)
            row("WINDOW", evidence.window)
            row("VALID FRAMES", evidence.minimumSamples > 1 ? "\(evidence.samples) (minimum \(evidence.minimumSamples))" : "\(evidence.samples)")
            if !evidence.factors.isEmpty {
                QuietLabel("Factors").padding(.top, 8).padding(.bottom, 3)
                ForEach(evidence.factors) { factor in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(factor.name).font(Theme.ui(10.5)).foregroundStyle(Theme.value)
                            Spacer()
                            Text(String(format: "%.2f", factor.value)).font(Theme.mono(10)).foregroundStyle(Theme.value)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Theme.raised)
                                Rectangle().fill(Theme.label).frame(width: geo.size.width * CGFloat(factor.value))
                            }
                        }
                        .frame(height: 2)
                        Text(factor.detail).font(Theme.ui(9.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            }
            if !evidence.thresholds.isEmpty {
                QuietLabel("Thresholds").padding(.top, 8).padding(.bottom, 3)
                ForEach(evidence.thresholds, id: \.self) { t in
                    Text("· \(t)").font(Theme.mono(9.5)).foregroundStyle(Theme.label).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !evidence.limitations.isEmpty {
                QuietLabel("Limitations").padding(.top, 8).padding(.bottom, 3)
                ForEach(evidence.limitations, id: \.self) { t in
                    Text("· \(t)").font(Theme.ui(10)).foregroundStyle(Theme.label).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: String, _ text: String, color: Color = Theme.value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.system(size: 8.5, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.faint).frame(width: 86, alignment: .leading)
            Text(text).font(Theme.mono(10)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1.5)
    }
}

struct EvidenceInspector: View {
    let inspected: InspectedEvidence?
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionHeader("Evidence Inspector")
                if inspected != nil {
                    Button("✕", action: onClose).buttonStyle(.plain).font(Theme.mono(10)).foregroundStyle(Theme.faint).padding(.bottom, 7)
                }
            }
            if let inspected {
                Text("Frozen at \(Fmt.trackTime(inspected.analysedSeconds) ?? "0:00") of analysis · select the value again to refresh")
                    .font(Theme.ui(9.5)).foregroundStyle(Theme.faint).padding(.bottom, 6).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    EvidenceDetail(title: inspected.title, value: inspected.value, evidence: inspected.evidence)
                }
            } else {
                Text("Select any value or badge to see its source, algorithm, window, valid frames, evidence factors and limitations.")
                    .font(Theme.ui(10.5)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panel)
    }
}

struct MetricRowView: View {
    let metric: MusicalMetric
    var labelWidth: CGFloat = 130
    @Environment(AppModel.self) private var model
    @Environment(\.evidenceInspectorHost) private var host

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(metric.label)
                .font(Theme.ui(10.5))
                .foregroundStyle(Theme.label)
                .frame(width: labelWidth, alignment: .leading)
            Text(metric.value)
                .font(Theme.mono(11))
                .foregroundStyle(Theme.color(metric.emphasis))
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            EvidenceBadge(title: metric.label, value: metric.value, evidence: metric.evidence)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            if host { model.musical.inspect(metric.label, metric.value, metric.evidence) }
        }
    }
}

struct MetricListView: View {
    let metrics: [MusicalMetric]
    var labelWidth: CGFloat = 130
    var empty = "Waiting for enough voiced audio."

    var body: some View {
        if metrics.isEmpty {
            EmptyNote(text: empty)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(metrics) { MetricRowView(metric: $0, labelWidth: labelWidth) }
            }
        }
    }
}

struct MetricColumns: View {
    let metrics: [MusicalMetric]
    var labelWidth: CGFloat = 140

    var body: some View {
        let half = (metrics.count + 1) / 2
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) {
                MetricListView(metrics: Array(metrics.prefix(half)), labelWidth: labelWidth)
                    .frame(minWidth: labelWidth + 250)
                MetricListView(metrics: Array(metrics.dropFirst(half)), labelWidth: labelWidth)
                    .frame(minWidth: labelWidth + 250)
            }
            MetricListView(metrics: metrics, labelWidth: labelWidth)
        }
    }
}

struct ShareBar: View {
    let label: String
    let value: Double
    let text: String
    var evidence: Evidence?
    var labelWidth: CGFloat = 120

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(Theme.ui(10.5)).foregroundStyle(Theme.label).frame(width: labelWidth, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.raised)
                    Rectangle().fill(Theme.label).frame(width: geo.size.width * CGFloat(max(0, min(1, value))))
                }
            }
            .frame(height: 5)
            Text(text).font(Theme.mono(10)).foregroundStyle(Theme.value).frame(width: 44, alignment: .trailing)
            if let evidence {
                EvidenceBadge(title: label, value: text, evidence: evidence)
            }
        }
        .padding(.vertical, 2)
    }
}

struct BigReadout: View {
    let label: String
    let primary: String
    let secondary: String?
    var color: Color = Theme.value

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            QuietLabel(label)
            Text(primary).font(Theme.mono(15, weight: .medium)).foregroundStyle(color).monospacedDigit()
            if let secondary {
                Text(secondary).font(Theme.mono(9.5)).foregroundStyle(Theme.label)
            }
        }
    }
}

struct InspectableReadout: View {
    let label: String
    let primary: String
    let secondary: String?
    let evidence: Evidence
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.musical.inspect(label, [primary, secondary].compactMap { $0 }.joined(separator: " · "), evidence)
        } label: {
            BigReadout(label: label, primary: primary, secondary: secondary, color: evidence.grade == .insufficient ? Theme.unknown : Theme.value)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
