// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation
import Observation

@Observable
final class EventLog {
    private(set) var events: [AudioEvent] = []

    @ObservationIgnored var onPost: ((AudioEvent) -> Void)?
    @ObservationIgnored private let capacity = 5000
    @ObservationIgnored private let coalesceWindow: TimeInterval = 2

    func post(_ draft: EventDraft) {
        let now = Date()
        if let key = draft.coalesceKey,
           let index = events.lastIndex(where: { $0.coalesceKey == key }),
           now.timeIntervalSince(events[index].time) < coalesceWindow,
           index >= events.count - 3 {
            events[index].time = now
            events[index].title = draft.title
            events[index].detail = draft.detail
            return
        }
        let event = AudioEvent(
            id: UUID(),
            time: now,
            kind: draft.kind,
            tag: draft.tag,
            title: draft.title,
            detail: draft.detail,
            confidence: draft.confidence,
            coalesceKey: draft.coalesceKey
        )
        events.append(event)
        if events.count > capacity {
            events.removeFirst(events.count - capacity)
        }
        onPost?(event)
    }

    func clear() {
        events.removeAll()
    }

    func plainText(_ subset: [AudioEvent]? = nil) -> String {
        (subset ?? events).map { event in
            var line = "\(Fmt.preciseClock(event.time))  \(event.kind.label.padding(toLength: 9, withPad: " ", startingAt: 0)) \(event.title)"
            if let detail = event.detail {
                line += " — \(detail)"
            }
            line += "  [\(event.confidence.label)]"
            return line
        }.joined(separator: "\n")
    }
}
