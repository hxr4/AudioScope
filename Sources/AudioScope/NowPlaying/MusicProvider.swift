// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import Foundation

final class MusicProvider {
    static let bundleID = "com.apple.Music"
    static let itemID = "music"

    var onUpdate: ((NowPlayingItem) -> Void)?
    var onRemove: ((String) -> Void)?
    var onStatus: ((ProviderStatus) -> Void)?

    private var item: NowPlayingItem?
    private var observers: [NSObjectProtocol] = []
    private var timer: Timer?
    private var enriching = false

    private let script = """
    tell application id "com.apple.Music"
        set out to {"", "", "", "", "", "", "", "", ""}
        set item 1 of out to (player state as text)
        try
            set item 6 of out to (player position as text)
        end try
        try
            set t to current track
            try
                set item 2 of out to (name of t)
            end try
            try
                set item 3 of out to (artist of t)
            end try
            try
                set item 4 of out to (album of t)
            end try
            try
                set item 5 of out to ((duration of t) as text)
            end try
            try
                set item 7 of out to ((sample rate of t) as text)
            end try
            try
                set item 8 of out to ((bit rate of t) as text)
            end try
            try
                set item 9 of out to (kind of t)
            end try
        end try
        return out
    end tell
    """

    func start() {
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] note in
            self?.handle(note.userInfo)
        })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == MusicProvider.bundleID {
                self?.item = nil
                self?.onRemove?(MusicProvider.itemID)
                self?.onStatus?(ProviderStatus(health: .idle, summary: "Music not running"))
            }
        })
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self, self.item?.state == .playing else { return }
            self.enrich()
        }
        if ScriptRunner.isRunning(Self.bundleID) {
            enrich()
        } else {
            onStatus?(ProviderStatus(health: .idle, summary: "Music not running", detail: "Listening for com.apple.Music.playerInfo"))
        }
    }

    private func handle(_ info: [AnyHashable: Any]?) {
        guard let info else { return }
        var next = item ?? makeItem()
        let previousKey = next.trackKey
        next.state = PlaybackState(text: info["Player State"] as? String)
        next.title = info["Name"] as? String ?? next.title
        next.artist = info["Artist"] as? String ?? next.artist
        next.album = info["Album"] as? String ?? next.album
        if let total = info["Total Time"] as? NSNumber, total.doubleValue > 0 {
            next.duration = total.doubleValue / 1000
        }
        next.metadata = .direct("Music.app", "Distributed notification com.apple.Music.playerInfo")
        next.updatedAt = Date()
        item = next
        onUpdate?(next)
        onStatus?(ProviderStatus(health: .ok, summary: "Receiving playerInfo notifications"))
        if next.trackKey != previousKey || next.state == .playing {
            enrich()
        }
    }

    private func makeItem() -> NowPlayingItem {
        var item = NowPlayingItem(
            id: Self.itemID,
            app: .appleMusic,
            appName: "Music",
            bundleID: Self.bundleID,
            metadata: .direct("Music.app", "AppleScript")
        )
        item.pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.processIdentifier
        item.service = Observed("Apple Music", .inferred("Music.app", "Playback in Music.app (catalogue or local library)"))
        return item
    }

    private func enrich() {
        guard !enriching, ScriptRunner.isRunning(Self.bundleID) else { return }
        enriching = true
        ScriptRunner.shared.run(script) { [weak self] result in
            guard let self else { return }
            self.enriching = false
            switch result {
            case .success(let descriptor):
                self.apply(descriptor.strings())
            case .failure(let failure):
                self.onStatus?(ProviderStatus(
                    health: failure.isPermissionDenied ? .error : .warning,
                    summary: failure.isPermissionDenied ? "Automation denied" : "AppleScript failed",
                    detail: failure.explanation
                ))
            }
        }
    }

    private func apply(_ values: [String]) {
        guard values.count >= 9 else { return }
        var next = item ?? makeItem()
        let method = "AppleScript: current track of application \"Music\""
        next.state = PlaybackState(text: values[0])
        if !values[1].isEmpty { next.title = values[1] }
        if !values[2].isEmpty { next.artist = values[2] }
        if !values[3].isEmpty { next.album = values[3] }
        if let d = parseNumber(values[4]), d > 0 { next.duration = d }
        if let p = parseNumber(values[5]) {
            next.position = p
            next.positionTime = Date()
        }
        if let rate = parseNumber(values[6]), rate > 0 {
            next.sampleRate = Observed(rate, .direct("Music.app", "\(method) › sample rate"))
        } else {
            next.sampleRate = .unknown("Music.app reports no sample rate for this track (typical for streamed catalogue items)")
        }
        if let kbps = parseNumber(values[7]), kbps > 0 {
            next.bitrate = Observed(kbps * 1000, .direct("Music.app", "\(method) › bit rate"))
        } else {
            next.bitrate = .unknown("Music.app reports no bit rate for this track")
        }
        let kind = values[8]
        if !kind.isEmpty {
            next.note = "Kind: \(kind)"
            if let codec = Self.codec(fromKind: kind) {
                next.codec = Observed(codec, .derived("Music.app", "Parsed from track kind \"\(kind)\""))
            }
        }
        next.bitDepth = .unknown("Music.app scripting does not expose bit depth")
        next.metadata = .direct("Music.app", method)
        next.updatedAt = Date()
        item = next
        onUpdate?(next)
        onStatus?(ProviderStatus(health: .ok, summary: "Notifications + AppleScript", detail: "Last query \(Fmt.clock(Date()))"))
    }

    static func codec(fromKind kind: String) -> String? {
        let k = kind.lowercased()
        if k.contains("lossless") { return "ALAC" }
        if k.contains("aac") { return "AAC" }
        if k.contains("mpeg") || k.contains("mp3") { return "MP3" }
        if k.contains("wav") { return "WAV (PCM)" }
        if k.contains("aiff") { return "AIFF (PCM)" }
        if k.contains("flac") { return "FLAC" }
        return nil
    }
}
