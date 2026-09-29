// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct TraceView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let pipeline = model.pipeline
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                SourcePicker()
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(pipeline.stages.enumerated()), id: \.element.id) { index, stage in
                            StageRow(stage: stage, selected: model.selectedStage == stage.id) {
                                model.selectedStage = stage.id
                            }
                            if index < pipeline.stages.count - 1 {
                                Connector(transformations: pipeline.transformations(after: stage.id))
                            }
                        }
                    }
                    .padding(12)
                }
            }
            .frame(width: 380)
            .background(Theme.panel)
            Hairline(vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let stage = pipeline.stage(model.selectedStage) {
                        Panel(stage.id.title, detail: stage.name) {
                            FieldList(fields: stage.fields, labelWidth: 150)
                        }
                    }
                    TransformationsPanel(transformations: pipeline.transformations)
                    ChecklistPanel(items: pipeline.checklist)
                    Panel("Observability") {
                        FieldList(fields: pipeline.observability, labelWidth: 170)
                    }
                    Legend()
                }
                .padding(12)
            }
        }
    }
}

struct SourcePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            Text("TRACE SOURCE").font(Theme.header).tracking(1.2).foregroundStyle(Theme.lime)
            Spacer()
            Menu {
                Button("Automatic (first playing)") { model.focusedItemID = nil }
                Divider()
                ForEach(model.nowPlaying.items) { item in
                    Button("\(item.appName) — \(item.displayTitle)") { model.focusedItemID = item.id }
                }
            } label: {
                Text(model.focusedItem.map { "\($0.appName) — \($0.displayTitle)" } ?? "None")
                    .font(Theme.ui(11))
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }
}

struct StageRow: View {
    let stage: PipelineStage
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Rectangle()
                    .fill(selected ? Theme.lime : Theme.color(stage.confidence).opacity(0.6))
                    .frame(width: 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(stage.id.title).font(.system(size: 9.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.label)
                        Spacer()
                        ConfidenceTag(confidence: stage.confidence, long: true)
                    }
                    Text(stage.name).font(Theme.ui(12.5, weight: .semibold)).foregroundStyle(stage.confidence == .notObservable ? Theme.unknown : Theme.value)
                    Text(stage.summary).font(Theme.mono(10.5)).foregroundStyle(Theme.label).lineLimit(3)
                }
            }
            .padding(10)
            .background(selected ? Theme.selection : Theme.raised)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Connector: View {
    let transformations: [Transformation]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                Rectangle().fill(transformations.isEmpty ? Theme.separator : Theme.amber.opacity(0.7)).frame(width: 1)
                Text("↓").font(Theme.mono(11)).foregroundStyle(transformations.isEmpty ? Theme.faint : Theme.amber)
            }
            .frame(width: 12)
            .padding(.leading, 6)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(transformations) { t in
                    HStack(spacing: 6) {
                        Text(t.title).font(Theme.mono(10.5)).foregroundStyle(Theme.color(t.severity)).lineLimit(2)
                        ConfidenceTag(confidence: t.confidence)
                    }
                    .help(t.evidence)
                }
            }
            .padding(.vertical, transformations.isEmpty ? 0 : 4)
            Spacer(minLength: 0)
        }
        .frame(minHeight: transformations.isEmpty ? 18 : 28)
    }
}

struct TransformationsPanel: View {
    let transformations: [Transformation]

    var body: some View {
        Panel("Transformations", detail: "\(transformations.count) observed or derived") {
            if transformations.isEmpty {
                EmptyNote(text: "No transformation is supported by the current evidence. That is not a claim that none occurs.")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(transformations) { t in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(t.title).font(Theme.mono(12, weight: .medium)).foregroundStyle(Theme.color(t.severity))
                                Spacer()
                                Text("after \(t.after.title)").font(Theme.mono(9)).foregroundStyle(Theme.faint)
                                ConfidenceTag(confidence: t.confidence, long: true)
                            }
                            Text(t.evidence).font(Theme.ui(10.5)).foregroundStyle(Theme.label).fixedSize(horizontal: false, vertical: true)
                        }
                        Hairline()
                    }
                }
            }
        }
    }
}

struct ChecklistPanel: View {
    let items: [ChecklistItem]

    var body: some View {
        Panel("Transparency Preconditions", detail: "bit-perfect: NOT VERIFIABLE") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(symbol(item.result)).font(Theme.mono(11, weight: .bold)).foregroundStyle(color(item.result)).frame(width: 14)
                        Text(item.label).font(Theme.ui(11)).foregroundStyle(Theme.value)
                        Spacer()
                        Text(item.detail).font(Theme.mono(10)).foregroundStyle(Theme.label).lineLimit(1)
                        ConfidenceTag(confidence: item.confidence)
                    }
                }
                Text("These are necessary conditions only. Core Audio exposes formats and client state, not a sample-exact comparison between what the application decoded and what the device received, so AudioScope never reports bit-perfect playback.")
                    .font(Theme.ui(10)).foregroundStyle(Theme.faint).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func symbol(_ result: ChecklistItem.Result) -> String {
        switch result {
        case .pass: return "✓"
        case .fail: return "✕"
        case .unknown: return "?"
        }
    }

    private func color(_ result: ChecklistItem.Result) -> Color {
        switch result {
        case .pass: return Theme.green
        case .fail: return Theme.amber
        case .unknown: return Theme.unknown
        }
    }
}

struct Legend: View {
    var body: some View {
        Panel("Confidence") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Confidence.allCases, id: \.self) { c in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        ConfidenceTag(confidence: c, long: true).frame(width: 110, alignment: .leading)
                        Text(c.meaning).font(Theme.ui(10.5)).foregroundStyle(Theme.label)
                    }
                }
            }
        }
    }
}
