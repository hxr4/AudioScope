// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum EventKind: String, Codable, CaseIterable, Hashable {
    case device
    case rate
    case format
    case source
    case track
    case transform
    case signal
    case capture
    case bridge
    case control
    case session

    var label: String { rawValue.uppercased() }
}

enum EventTag: String, Codable, Hashable {
    case deviceConnected = "device.connected"
    case deviceDisconnected = "device.disconnected"
    case defaultOutputChanged = "device.default"
    case deviceIO = "device.io"
    case deviceState = "device.state"
    case volume = "device.volume"
    case rateChanged = "rate.changed"
    case physicalFormatChanged = "format.physical"
    case virtualFormatChanged = "format.virtual"
    case bufferChanged = "format.buffer"
    case outputStarted = "source.output.started"
    case outputStopped = "source.output.stopped"
    case playback = "source.playback"
    case trackChanged = "track.changed"
    case transformDetected = "transform.detected"
    case overs = "signal.overs"
    case clippedRun = "signal.clipped-run"
    case silence = "signal.silence"
    case capture = "capture.state"
    case bridge = "bridge.state"
    case controlRequested = "control.requested"
    case controlConfirmed = "control.confirmed"
    case controlFailed = "control.failed"
    case session = "session.state"
}

struct AudioEvent: Identifiable, Codable, Hashable {
    let id: UUID
    var time: Date
    let kind: EventKind
    let tag: EventTag
    var title: String
    var detail: String?
    let confidence: Confidence
    let coalesceKey: String?
}

struct EventDraft {
    var kind: EventKind
    var tag: EventTag
    var title: String
    var detail: String?
    var confidence: Confidence = .direct
    var coalesceKey: String?
}
