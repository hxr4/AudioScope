// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

struct SessionStatsSample: Codable, Hashable {
    let t: Double
    let momentary: Float?
    let shortTerm: Float?
    let rmsL: Float?
    let rmsR: Float?
    let peak: Float?
    let truePeak: Float?
    let correlation: Float?
    let deviceRate: Double?
}

struct SessionSummary: Codable, Hashable, Identifiable {
    let id: String
    var start: Date
    var end: Date?
    var duration: TimeInterval
    var sources: [String]
    var tracks: [String]
    var devices: [String]
    var rateChanges: Int
    var formatChanges: Int
    var deviceChanges: Int
    var transformations: Int
    var overs: Int
    var clippedRuns: Int
    var events: Int
    var integratedLoudness: Float?
    var loudnessRange: Float?
    var maxTruePeak: Float?
    var maxShortTerm: Float?

    init(id: String, start: Date) {
        self.id = id
        self.start = start
        end = nil
        duration = 0
        sources = []
        tracks = []
        devices = []
        rateChanges = 0
        formatChanges = 0
        deviceChanges = 0
        transformations = 0
        overs = 0
        clippedRuns = 0
        events = 0
    }
}

struct SessionDetail {
    let summary: SessionSummary
    let events: [AudioEvent]
    let stats: [SessionStatsSample]
}
