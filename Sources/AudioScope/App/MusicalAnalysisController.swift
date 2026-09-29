// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation
import Observation

@Observable
final class MusicalAnalysisController {
    private(set) var snapshot = MusicalSnapshot.empty
    private(set) var selected: StemKind = .vocals
    var cursorTime: Double?

    @ObservationIgnored let engine = MusicalAnalysisEngine()
    @ObservationIgnored private var currentTrackKey: String?

    init() {
        engine.onSnapshot = { [weak self] snapshot in
            DispatchQueue.main.async { self?.snapshot = snapshot }
        }
    }

    func select(_ stem: StemKind) {
        guard stem == .fullMix || snapshot.availableStems.contains(stem) || !snapshot.active else { return }
        selected = stem
        engine.select(stem)
    }

    func captureStarted(rate: Double, title: String?) {
        engine.configure(captureRate: rate, title: title)
        engine.select(selected)
    }

    func captureStopped() {
        engine.stop()
    }

    func trackChanged(key: String?, title: String?) {
        guard key != currentTrackKey else { return }
        let hadTrack = currentTrackKey != nil
        currentTrackKey = key
        cursorTime = nil
        if hadTrack || key != nil {
            engine.newTrack(title: title)
        }
    }

    func reset() {
        cursorTime = nil
        engine.newTrack(title: snapshot.trackTitle)
    }
}
