// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import Foundation

final class SpotifyProvider {
    static let bundleID = "com.spotify.client"
    static let itemID = "spotify"

    var onUpdate: ((NowPlayingItem) -> Void)?
    var onRemove: ((String) -> Void)?
    var onStatus: ((ProviderStatus) -> Void)?

    private var item: NowPlayingItem?
    private var observers: [NSObjectProtocol] = []

    private let script = """
    tell application id "com.spotify.client"
        set out to {"", "", "", "", "", ""}
        set item 1 of out to (player state as text)
        try
            set item 6 of out to (player position as text)
        end try
        try
            set t to current track
            set item 2 of out to (name of t)
            set item 3 of out to (artist of t)
            set item 4 of out to (album of t)
            set item 5 of out to ((duration of t) as text)
        end try
        return out
    end tell
    """

    func start() {
        observers.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] note in
            self?.handle(note.userInfo)
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == SpotifyProvider.bundleID {
                self?.item = nil
                self?.onRemove?(SpotifyProvider.itemID)
                self?.onStatus?(ProviderStatus(health: .idle, summary: "Spotify not running"))
            }
        })
        if ScriptRunner.isRunning(Self.bundleID) {
            query()
        } else {
            onStatus?(ProviderStatus(health: .idle, summary: "Spotify not running", detail: "Listening for com.spotify.client.PlaybackStateChanged"))
        }
    }

    private func makeItem() -> NowPlayingItem {
        var item = NowPlayingItem(
            id: Self.itemID,
            app: .spotify,
            appName: "Spotify",
            bundleID: Self.bundleID,
            metadata: .direct("Spotify", "Distributed notification")
        )
        item.pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first?.processIdentifier
        item.service = Observed("Spotify", .direct("Spotify", "Desktop client"))
        item.codec = .unknown("Spotify does not expose its stream codec or quality tier to other applications")
        item.bitrate = .unknown("Spotify does not expose stream bitrate")
        item.sampleRate = .unknown("Spotify does not expose stream sample rate")
        item.note = "Spotify's own normalisation and crossfade are application-private"
        return item
    }

    private func handle(_ info: [AnyHashable: Any]?) {
        guard let info else { return }
        var next = item ?? makeItem()
        next.state = PlaybackState(text: info["Player State"] as? String)
        next.title = info["Name"] as? String ?? next.title
        next.artist = info["Artist"] as? String ?? next.artist
        next.album = info["Album"] as? String ?? next.album
        if let duration = info["Duration"] as? NSNumber, duration.doubleValue > 0 {
            next.duration = duration.doubleValue / 1000
        }
        if let position = info["Playback Position"] as? NSNumber {
            next.position = position.doubleValue
            next.positionTime = Date()
        }
        next.metadata = .direct("Spotify", "Distributed notification com.spotify.client.PlaybackStateChanged")
        next.updatedAt = Date()
        item = next
        onUpdate?(next)
        onStatus?(ProviderStatus(health: .ok, summary: "Receiving PlaybackStateChanged notifications"))
    }

    private func query() {
        ScriptRunner.shared.run(script) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let descriptor):
                let values = descriptor.strings()
                guard values.count >= 6 else { return }
                var next = self.item ?? self.makeItem()
                next.state = PlaybackState(text: values[0])
                if !values[1].isEmpty { next.title = values[1] }
                if !values[2].isEmpty { next.artist = values[2] }
                if !values[3].isEmpty { next.album = values[3] }
                if let ms = parseNumber(values[4]), ms > 0 { next.duration = ms / 1000 }
                if let p = parseNumber(values[5]) {
                    next.position = p
                    next.positionTime = Date()
                }
                next.metadata = .direct("Spotify", "AppleScript: current track")
                next.updatedAt = Date()
                self.item = next
                self.onUpdate?(next)
                self.onStatus?(ProviderStatus(health: .ok, summary: "Notifications + AppleScript"))
            case .failure(let failure):
                self.onStatus?(ProviderStatus(
                    health: failure.isPermissionDenied ? .error : .warning,
                    summary: failure.isPermissionDenied ? "Automation denied" : "AppleScript failed",
                    detail: failure.explanation
                ))
            }
        }
    }
}
