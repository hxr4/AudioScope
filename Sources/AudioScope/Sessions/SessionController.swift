// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import Foundation
import Observation

@Observable
final class SessionController {
    private(set) var recording: SessionSummary?
    private(set) var sessions: [SessionSummary] = []
    private(set) var selected: SessionDetail?
    private(set) var lastError: String?

    @ObservationIgnored var onEvent: ((EventDraft) -> Void)?
    @ObservationIgnored var beginLoudness: (() -> Void)?
    @ObservationIgnored var endLoudness: (() -> (integrated: Float?, range: Float?))?
    @ObservationIgnored private var eventHandle: FileHandle?
    @ObservationIgnored private var statsHandle: FileHandle?
    @ObservationIgnored private var directory: URL?
    @ObservationIgnored private var lastStats = Date.distantPast
    @ObservationIgnored private var seenOvers = 0
    @ObservationIgnored private var seenRuns = 0
    @ObservationIgnored private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    @ObservationIgnored private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AudioScope/Sessions", isDirectory: true)
    }

    var isRecording: Bool { recording != nil }

    func loadIndex() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil) else {
            sessions = []
            return
        }
        sessions = entries.compactMap { url in
            guard let data = try? Data(contentsOf: url.appendingPathComponent("summary.json")) else { return nil }
            return try? decoder.decode(SessionSummary.self, from: data)
        }.sorted { $0.start > $1.start }
    }

    func start(context: [AudioEvent]) {
        guard recording == nil else { return }
        let start = Date()
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let id = formatter.string(from: start)
        let dir = Self.root.appendingPathComponent(id, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: dir.appendingPathComponent("events.jsonl").path, contents: nil)
            FileManager.default.createFile(atPath: dir.appendingPathComponent("stats.jsonl").path, contents: nil)
            eventHandle = try FileHandle(forWritingTo: dir.appendingPathComponent("events.jsonl"))
            statsHandle = try FileHandle(forWritingTo: dir.appendingPathComponent("stats.jsonl"))
        } catch {
            lastError = error.localizedDescription
            return
        }
        directory = dir
        recording = SessionSummary(id: id, start: start)
        seenOvers = 0
        seenRuns = 0
        beginLoudness?()
        onEvent?(EventDraft(kind: .session, tag: .session, title: "Session recording started", detail: id, confidence: .direct))
        for event in context {
            record(event)
        }
        writeSummary()
    }

    func stop() {
        guard var summary = recording else { return }
        let end = Date()
        summary.end = end
        summary.duration = end.timeIntervalSince(summary.start)
        if let loudness = endLoudness?() {
            summary.integratedLoudness = loudness.integrated
            summary.loudnessRange = loudness.range
        }
        recording = summary
        writeSummary()
        try? eventHandle?.close()
        try? statsHandle?.close()
        eventHandle = nil
        statsHandle = nil
        recording = nil
        directory = nil
        onEvent?(EventDraft(kind: .session, tag: .session, title: "Session recording stopped", detail: "\(summary.id) · \(Fmt.duration(summary.duration) ?? "")", confidence: .direct))
        loadIndex()
        select(summary.id)
    }

    func record(_ event: AudioEvent) {
        guard var summary = recording else { return }
        if let data = try? encoder.encode(event) {
            eventHandle?.write(data)
            eventHandle?.write(Data([0x0A]))
        }
        summary.events += 1
        switch event.tag {
        case .rateChanged: summary.rateChanges += 1
        case .physicalFormatChanged, .virtualFormatChanged: summary.formatChanges += 1
        case .deviceConnected, .deviceDisconnected, .defaultOutputChanged: summary.deviceChanges += 1
        case .transformDetected: summary.transformations += 1
        case .trackChanged:
            if !summary.tracks.contains(event.title) { summary.tracks.append(event.title) }
            if let app = event.detail?.components(separatedBy: " · ").first, !summary.sources.contains(app) {
                summary.sources.append(app)
            }
        case .outputStarted:
            let app = event.title.replacingOccurrences(of: " audio output started", with: "")
            if !summary.sources.contains(app) { summary.sources.append(app) }
        default:
            break
        }
        recording = summary
    }

    func record(snapshot: AnalysisSnapshot, device: DeviceSnapshot?) {
        guard var summary = recording else { return }
        let now = Date()
        guard now.timeIntervalSince(lastStats) >= 1 else { return }
        lastStats = now
        let levels = snapshot.levels
        func finite(_ v: Float?) -> Float? {
            guard let v, v.isFinite else { return nil }
            return (v * 100).rounded() / 100
        }
        let sample = SessionStatsSample(
            t: (now.timeIntervalSince(summary.start) * 10).rounded() / 10,
            momentary: finite(snapshot.loudness.momentary),
            shortTerm: finite(snapshot.loudness.shortTerm),
            rmsL: finite(levels.rmsL),
            rmsR: finite(levels.rmsR),
            peak: finite(max(levels.peakL, levels.peakR)),
            truePeak: finite(max(levels.truePeakL, levels.truePeakR)),
            correlation: finite(levels.correlation),
            deviceRate: device?.nominalRate
        )
        if let data = try? encoder.encode(sample) {
            statsHandle?.write(data)
            statsHandle?.write(Data([0x0A]))
        }
        if let device, !summary.devices.contains(device.name) {
            summary.devices.append(device.name)
        }
        if snapshot.active {
            if levels.overs >= seenOvers {
                summary.overs += levels.overs - seenOvers
            } else {
                summary.overs += levels.overs
            }
            seenOvers = levels.overs
            if levels.clippedRuns >= seenRuns {
                summary.clippedRuns += levels.clippedRuns - seenRuns
            } else {
                summary.clippedRuns += levels.clippedRuns
            }
            seenRuns = levels.clippedRuns
            if let tp = sample.truePeak { summary.maxTruePeak = max(summary.maxTruePeak ?? tp, tp) }
            if let st = sample.shortTerm { summary.maxShortTerm = max(summary.maxShortTerm ?? st, st) }
        }
        summary.duration = now.timeIntervalSince(summary.start)
        recording = summary
        if Int(summary.duration) % 10 == 0 {
            writeSummary()
        }
    }

    private func writeSummary() {
        guard let summary = recording, let directory else { return }
        if let data = try? encoder.encode(summary) {
            try? data.write(to: directory.appendingPathComponent("summary.json"), options: .atomic)
        }
    }

    func select(_ id: String?) {
        guard let id else {
            selected = nil
            return
        }
        let dir = Self.root.appendingPathComponent(id, isDirectory: true)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("summary.json")),
              let summary = try? decoder.decode(SessionSummary.self, from: data) else {
            selected = nil
            return
        }
        selected = SessionDetail(summary: summary, events: readLines(dir.appendingPathComponent("events.jsonl")), stats: readLines(dir.appendingPathComponent("stats.jsonl")))
    }

    private func readLines<T: Decodable>(_ url: URL) -> [T] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            try? decoder.decode(T.self, from: Data(line.utf8))
        }
    }

    func reveal(_ id: String) {
        NSWorkspace.shared.activateFileViewerSelecting([Self.root.appendingPathComponent(id, isDirectory: true)])
    }

    func trash(_ id: String) {
        let url = Self.root.appendingPathComponent(id, isDirectory: true)
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        } catch {
            lastError = error.localizedDescription
        }
        if selected?.summary.id == id { selected = nil }
        loadIndex()
    }
}
