// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import Foundation
import Observation

@Observable
final class NowPlayingHub {
    private(set) var items: [NowPlayingItem] = []
    private(set) var status: [SourceApp: ProviderStatus] = [:]
    private(set) var probeEnabled: [SourceApp: Bool] = [:]

    @ObservationIgnored var onEvent: ((EventDraft) -> Void)?
    @ObservationIgnored private let music = MusicProvider()
    @ObservationIgnored private let spotify = SpotifyProvider()
    @ObservationIgnored private let browsers = BrowserProbe()
    @ObservationIgnored private weak var processes: ProcessMonitor?
    @ObservationIgnored private var forgeTimer: Timer?
    @ObservationIgnored private var started = false

    init(processes: ProcessMonitor) {
        self.processes = processes
    }

    var primary: NowPlayingItem? {
        items.first { $0.state == .playing } ?? items.first
    }

    func item(id: String?) -> NowPlayingItem? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    func start() {
        guard !started else { return }
        started = true
        music.onUpdate = { [weak self] in self?.upsert($0) }
        music.onRemove = { [weak self] in self?.remove($0) }
        music.onStatus = { [weak self] in self?.status[.appleMusic] = $0 }
        spotify.onUpdate = { [weak self] in self?.upsert($0) }
        spotify.onRemove = { [weak self] in self?.remove($0) }
        spotify.onStatus = { [weak self] in self?.status[.spotify] = $0 }
        browsers.onUpdate = { [weak self] in self?.upsert($0) }
        browsers.onRemove = { [weak self] in self?.remove($0) }
        browsers.onStatus = { [weak self] browser, value in self?.status[browser.app] = value }
        browsers.isAudioActive = { [weak self] browser in
            guard let processes = self?.processes else { return true }
            return processes.clients(bundleID: browser.bundleID).contains { $0.isRunningOutput }
                || (browser == .safari && processes.activeOutputClients.contains { $0.bundleID?.hasPrefix("com.apple.WebKit") == true })
        }
        for browser in BrowserProbe.Browser.allCases {
            probeEnabled[browser.app] = browsers.enabled[browser] ?? false
        }
        status[.forge] = ProviderStatus(health: .idle, summary: "Waiting for a producer", detail: TelemetryBridge.socketURL.path)
        music.start()
        spotify.start()
        browsers.start()
        forgeTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.expireStale() }
    }

    func setProbe(_ enabled: Bool, for app: SourceApp) {
        let browser: BrowserProbe.Browser
        switch app {
        case .safari: browser = .safari
        case .brave: browser = .brave
        default: return
        }
        probeEnabled[app] = enabled
        browsers.setEnabled(enabled, for: browser)
    }

    func ingest(_ message: TelemetryMessage) {
        let id = "\(message.producer):\(message.stream)"
        switch message.type {
        case "hello":
            status[.forge] = ProviderStatus(health: .ok, summary: "\(message.producer) connected", detail: message.producerVersion.map { "v\($0)" })
            return
        case "ended", "bye":
            if message.type == "bye" {
                items.filter { $0.id.hasPrefix("\(message.producer):") }.forEach { remove($0.id) }
            } else {
                remove(id)
            }
            return
        default:
            break
        }
        let source = "\(message.producer.capitalized) telemetry bridge"
        let method = "Producer-reported field over \(TelemetryBridge.socketURL.lastPathComponent)"
        let direct = Provenance.direct(source, method)
        var item = items.first { $0.id == id } ?? NowPlayingItem(
            id: id,
            app: message.producer.lowercased() == "forge" ? .forge : .other,
            appName: message.producer.lowercased() == "forge" ? "Forge" : message.producer,
            bundleID: message.producer.lowercased() == "forge" ? SourceApp.forge.bundleID : nil,
            metadata: direct
        )
        item.pid = message.pid ?? item.pid
        if let s = message.source { item.service = Observed(Self.prettyService(s), direct) }
        item.url = message.url ?? item.url
        item.title = message.title ?? item.title
        item.artist = message.artist ?? item.artist
        item.album = message.album ?? item.album
        if let state = message.playbackState { item.state = PlaybackState(text: state) }
        if let position = message.position {
            item.position = position
            item.positionTime = Date()
        }
        item.duration = message.duration ?? item.duration
        if let v = message.codec { item.codec = Observed(Self.prettyCodec(v), direct) }
        if let v = message.container { item.container = Observed(Self.prettyCodec(v), direct) }
        if let v = message.bitrate, v > 0 { item.bitrate = Observed(v, direct) }
        if let v = message.sampleRate, v > 0 { item.sampleRate = Observed(v, direct) }
        if let v = message.mixRate, v > 0 { item.mixRate = Observed(v, direct) }
        if let v = message.channels, v > 0 { item.channels = Observed(v, direct) }
        if let v = message.bitDepth, v > 0 { item.bitDepth = Observed(v, direct) }
        var output = item.producerOutput ?? ProducerOutputReport()
        output.device = message.outputDevice ?? output.device
        output.deviceUID = message.outputDeviceUID ?? output.deviceUID
        output.sampleRate = message.deviceRate ?? output.sampleRate
        output.bitDepth = message.bitDepth ?? output.bitDepth
        output.transport = message.transport ?? output.transport
        output.resampling = message.resampling ?? output.resampling
        item.producerOutput = output
        item.metadata = direct
        item.updatedAt = Date()
        status[item.app == .forge ? .forge : .other] = ProviderStatus(health: .ok, summary: "Receiving telemetry", detail: "Last message \(Fmt.clock(Date()))")
        upsert(item)
    }

    func producerDisconnected(_ name: String) {
        items.filter { $0.id.hasPrefix("\(name):") }.forEach { remove($0.id) }
        if name.lowercased() == "forge" {
            status[.forge] = ProviderStatus(health: .idle, summary: "Forge disconnected", detail: TelemetryBridge.socketURL.path)
        }
    }

    private func expireStale() {
        let now = Date()
        for item in items where (item.app == .forge || item.app == .other) && now.timeIntervalSince(item.updatedAt) > 30 && item.state == .playing {
            var stale = item
            stale.state = .unknown
            stale.note = "No telemetry for \(Int(now.timeIntervalSince(item.updatedAt))) s"
            replace(stale)
        }
    }

    private func replace(_ item: NowPlayingItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = item
        }
    }

    private func upsert(_ item: NowPlayingItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            let old = items[index]
            items[index] = item
            if !item.trackKey.isEmpty, item.title != nil, old.trackKey != item.trackKey {
                announceTrack(item)
            }
            if old.state != item.state, item.state == .playing || old.state == .playing {
                onEvent?(EventDraft(kind: .source, tag: .playback, title: "\(item.appName) \(item.state == .playing ? "started playback" : "playback \(item.state.rawValue)")", detail: item.service.value, confidence: item.metadata.confidence, coalesceKey: "playback.\(item.id)"))
            }
        } else {
            items.append(item)
            if item.title != nil {
                announceTrack(item)
            }
        }
        sort()
    }

    private func announceTrack(_ item: NowPlayingItem) {
        var detail = "\(item.appName)"
        if let service = item.service.value, service != item.appName { detail += " · \(service)" }
        if let format = item.formatSummary { detail += " · \(format)" }
        let artist = item.artist.map { " — \($0)" } ?? ""
        onEvent?(EventDraft(kind: .track, tag: .trackChanged, title: "\(item.displayTitle)\(artist)", detail: detail, confidence: item.metadata.confidence))
    }

    private func remove(_ id: String) {
        items.removeAll { $0.id == id }
    }

    private func sort() {
        items.sort { lhs, rhs in
            let l = lhs.state == .playing ? 0 : 1
            let r = rhs.state == .playing ? 0 : 1
            if l != r { return l < r }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    static func prettyService(_ raw: String) -> String {
        switch raw.lowercased() {
        case "youtube": return "YouTube"
        case "youtubemusic", "youtube-music", "ytmusic": return "YouTube Music"
        case "spotify": return "Spotify Web"
        case "soundcloud": return "SoundCloud"
        case "applemusic", "apple-music": return "Apple Music Web"
        default: return raw
        }
    }

    static func prettyCodec(_ raw: String) -> String {
        switch raw.lowercased() {
        case "opus": return "Opus"
        case "aac", "mp4a", "mp4a.40.2": return "AAC"
        case "webm": return "WebM"
        case "mp4", "m4a": return "MP4"
        case "flac": return "FLAC"
        case "vorbis": return "Vorbis"
        case "mp3": return "MP3"
        default: return raw
        }
    }
}
