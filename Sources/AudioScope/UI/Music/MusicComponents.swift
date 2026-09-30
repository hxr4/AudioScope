// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct AssessmentTag: View {
    let assessment: Assessment
    @State private var showing = false

    var body: some View {
        Button {
            showing.toggle()
        } label: {
            Text(assessment.tag)
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.color(assessment.confidence))
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(Theme.color(assessment.confidence).opacity(0.45), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help(assessment.explanation)
        .popover(isPresented: $showing, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(assessment.confidence.label).font(Theme.mono(11, weight: .semibold)).foregroundStyle(Theme.color(assessment.confidence))
                    if let percent = assessment.percent {
                        Text(percent).font(Theme.mono(11, weight: .semibold)).foregroundStyle(Theme.value)
                    }
                }
                Text(assessment.basis).font(Theme.ui(11)).foregroundStyle(Theme.value).fixedSize(horizontal: false, vertical: true)
                Hairline()
                Text(assessment.confidence.meaning).font(Theme.ui(10)).foregroundStyle(Theme.label).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: 320)
            .background(Theme.panel)
        }
    }
}

struct MetricRowView: View {
    let metric: MusicalMetric
    var labelWidth: CGFloat = 130

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(metric.label)
                .font(Theme.ui(11))
                .foregroundStyle(Theme.label)
                .frame(width: labelWidth, alignment: .leading)
            Text(metric.value)
                .font(Theme.mono(11.5))
                .foregroundStyle(Theme.color(metric.emphasis))
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(2)
                .textSelection(.enabled)
            AssessmentTag(assessment: metric.assessment)
        }
        .padding(.vertical, 2.5)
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

struct ShareBar: View {
    let label: String
    let value: Double
    let text: String
    var assessment: Assessment?
    var labelWidth: CGFloat = 120

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(Theme.ui(10.5)).foregroundStyle(Theme.label).frame(width: labelWidth, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.raised)
                    Rectangle().fill(Theme.lime.opacity(0.75)).frame(width: geo.size.width * CGFloat(max(0, min(1, value))))
                }
            }
            .frame(height: 7)
            Text(text).font(Theme.mono(10)).foregroundStyle(Theme.value).frame(width: 48, alignment: .trailing)
            if let assessment {
                AssessmentTag(assessment: assessment)
            }
        }
        .padding(.vertical, 2)
    }
}

struct BigReadout: View {
    let label: String
    let primary: String
    let secondary: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased()).font(.system(size: 9, weight: .semibold)).tracking(0.8).foregroundStyle(Theme.label)
            Text(primary).font(Theme.mono(15, weight: .medium)).foregroundStyle(Theme.value)
            if let secondary {
                Text(secondary).font(Theme.mono(10)).foregroundStyle(Theme.label)
            }
        }
    }
}
