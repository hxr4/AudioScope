// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import SwiftUI

struct LogView: View {
    @Environment(AppModel.self) private var model
    @State private var hidden: Set<EventKind> = []
    @State private var search = ""

    var body: some View {
        let events = filtered
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(EventKind.allCases, id: \.self) { kind in
                    let on = !hidden.contains(kind)
                    Button {
                        if on { hidden.insert(kind) } else { hidden.remove(kind) }
                    } label: {
                        Text(kind.label)
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.6)
                            .foregroundStyle(on ? Theme.value : Theme.faint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(on ? Theme.raised : Color.clear)
                            .overlay(Rectangle().stroke(Theme.separator, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                TextField("Filter", text: $search)
                    .textFieldStyle(.plain)
                    .font(Theme.mono(11))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .frame(width: 180)
                    .background(Theme.raised)
                ToolbarButton(title: "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.log.plainText(events), forType: .string)
                }
                ToolbarButton(title: "Clear") {
                    model.log.clear()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Hairline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(events.reversed()) { event in
                        EventRow(event: event, compact: false)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                        Hairline()
                    }
                }
            }
            Hairline()
            Text("\(events.count) of \(model.log.events.count) events · every entry comes from a Core Audio notification, a provider report, the bridge, or measured PCM")
                .font(Theme.ui(9.5)).foregroundStyle(Theme.faint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
        }
    }

    private var filtered: [AudioEvent] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return model.log.events.filter { event in
            guard !hidden.contains(event.kind) else { return false }
            guard !query.isEmpty else { return true }
            return event.title.lowercased().contains(query) || (event.detail?.lowercased().contains(query) ?? false)
        }
    }
}

struct EventRow: View {
    let event: AudioEvent
    let compact: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(compact ? Fmt.clock(event.time) : Fmt.preciseClock(event.time))
                .font(Theme.mono(10))
                .foregroundStyle(Theme.faint)
                .frame(width: compact ? 56 : 86, alignment: .leading)
            if !compact {
                Text(event.kind.label)
                    .font(.system(size: 8.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(color)
                    .frame(width: 70, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(Theme.ui(compact ? 11 : 11.5, weight: .medium))
                    .foregroundStyle(Theme.value)
                    .lineLimit(compact ? 1 : 2)
                if let detail = event.detail {
                    Text(detail)
                        .font(Theme.mono(compact ? 9.5 : 10))
                        .foregroundStyle(Theme.label)
                        .lineLimit(compact ? 1 : 4)
                }
            }
            Spacer(minLength: 4)
            ConfidenceTag(confidence: event.confidence)
        }
        .textSelection(.enabled)
    }

    private var color: Color {
        switch event.kind {
        case .signal: return event.tag == .overs ? Theme.red : Theme.amber
        case .transform: return Theme.amber
        case .control: return event.tag == .controlFailed ? Theme.red : (event.tag == .controlConfirmed ? Theme.green : Theme.label)
        case .rate, .format: return Theme.value
        default: return Theme.label
        }
    }
}
