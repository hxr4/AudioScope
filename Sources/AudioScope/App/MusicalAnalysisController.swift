// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation
import Observation

@Observable
final class MusicalAnalysisController {
    private(set) var snapshot = MusicalSnapshot.empty
    private(set) var selected: StemKind = .vocals
    private(set) var archive: [UUID: MusicalSnapshot] = [:]
    private(set) var viewing: UUID?
    var cursorTime: Double?
    var inspected: InspectedEvidence?

    @ObservationIgnored let engine = MusicalAnalysisEngine()
    @ObservationIgnored private var currentTrackKey: String?

    init() {
        engine.onSnapshot = { [weak self] snapshot in
            DispatchQueue.main.async { self?.snapshot = snapshot }
        }
        engine.onArchive = { [weak self] summary, snapshot in
            DispatchQueue.main.async {
                guard let self else { return }
                self.archive[summary.id] = snapshot
                let kept = Set(snapshot.recent.map(\.id)).union([summary.id])
                self.archive = self.archive.filter { kept.contains($0.key) }
            }
        }
    }

    var displayed: MusicalSnapshot {
        if let viewing, var archived = archive[viewing] {
            archived.recent = snapshot.recent
            return archived
        }
        return snapshot
    }

    func open(_ id: UUID?) {
        cursorTime = nil
        inspected = nil
        viewing = id.flatMap { archive[$0] == nil ? nil : $0 }
    }

    func inspect(_ title: String, _ value: String, _ evidence: Evidence) {
        inspected = InspectedEvidence(title: title, value: value, evidence: evidence, analysedSeconds: displayed.analysedSeconds)
    }

    func select(_ stem: StemKind) {
        guard stem == .fullMix || snapshot.availableStems.contains(stem) || !snapshot.active else { return }
        viewing = nil
        inspected = nil
        selected = stem
        engine.select(stem)
    }

    func captureStarted(rate: Double, title: String?, artist: String?) {
        engine.configure(captureRate: rate, title: title, artist: artist)
        engine.select(selected)
    }

    func captureStopped() {
        engine.stop()
    }

    func trackChanged(key: String?, title: String?, artist: String?) {
        guard key != currentTrackKey else { return }
        let hadTrack = currentTrackKey != nil
        currentTrackKey = key
        cursorTime = nil
        if hadTrack || key != nil {
            engine.newTrack(title: title, artist: artist)
        }
    }

    func reset() {
        cursorTime = nil
        inspected = nil
        viewing = nil
        engine.newTrack(title: snapshot.trackTitle, artist: snapshot.trackArtist)
    }
}

struct InspectedEvidence: Equatable {
    let title: String
    let value: String
    let evidence: Evidence
    let analysedSeconds: Double
}
