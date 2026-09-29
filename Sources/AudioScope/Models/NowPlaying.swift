// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum SourceApp: String, Codable, CaseIterable, Hashable {
    case appleMusic
    case spotify
    case safari
    case brave
    case forge
    case other

    var name: String {
        switch self {
        case .appleMusic: return "Music"
        case .spotify: return "Spotify"
        case .safari: return "Safari"
        case .brave: return "Brave"
        case .forge: return "Forge"
        case .other: return "Other"
        }
    }

    var bundleID: String? {
        switch self {
        case .appleMusic: return "com.apple.Music"
        case .spotify: return "com.spotify.client"
        case .safari: return "com.apple.Safari"
        case .brave: return "com.brave.Browser"
        case .forge: return "com.forge.browser"
        case .other: return nil
        }
    }
}

enum PlaybackState: String, Codable, Hashable {
    case playing
    case paused
    case stopped
    case unknown

    init(text: String?) {
        switch text?.lowercased() {
        case "playing", "play": self = .playing
        case "paused", "pause": self = .paused
        case "stopped", "stop", "ended": self = .stopped
        default: self = .unknown
        }
    }

    var label: String { rawValue.uppercased() }
}

struct ProducerOutputReport: Hashable {
    var device: String?
    var deviceUID: String?
    var sampleRate: Double?
    var bitDepth: Int?
    var transport: String?
    var resampling: String?
}

struct NowPlayingItem: Identifiable, Hashable {
    let id: String
    var app: SourceApp
    var appName: String
    var bundleID: String?
    var pid: pid_t?
    var service: Observed<String>
    var title: String?
    var artist: String?
    var album: String?
    var url: String?
    var state: PlaybackState
    var position: Double?
    var positionTime: Date
    var duration: Double?
    var codec: Observed<String>
    var container: Observed<String>
    var bitrate: Observed<Double>
    var sampleRate: Observed<Double>
    var bitDepth: Observed<Int>
    var channels: Observed<Int>
    var mixRate: Observed<Double>
    var producerOutput: ProducerOutputReport?
    var metadata: Provenance
    var note: String?
    var updatedAt: Date

    init(id: String, app: SourceApp, appName: String, bundleID: String?, metadata: Provenance) {
        self.id = id
        self.app = app
        self.appName = appName
        self.bundleID = bundleID
        self.metadata = metadata
        service = .unknown("Service not reported")
        state = .unknown
        positionTime = Date()
        codec = .unknown("Codec not exposed by \(appName)")
        container = .unknown("Container not exposed by \(appName)")
        bitrate = .unknown("Bitrate not exposed by \(appName)")
        sampleRate = .unknown("Source sample rate not exposed by \(appName)")
        bitDepth = .unknown("Source bit depth not exposed by \(appName)")
        channels = .unknown("Channel count not exposed by \(appName)")
        mixRate = .unknown("\(appName)'s internal mix rate is application-private")
        updatedAt = Date()
    }

    var trackKey: String {
        "\(title ?? "")|\(artist ?? "")|\(album ?? "")"
    }

    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return "Untitled"
    }

    var subtitle: String {
        [artist, album].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
    }

    func livePosition(at date: Date = Date()) -> Double? {
        guard let position else { return nil }
        guard state == .playing else { return position }
        let value = position + date.timeIntervalSince(positionTime)
        if let duration, duration > 0 { return min(value, duration) }
        return value
    }

    var formatSummary: String? {
        var parts: [String] = []
        if let codec = codec.value {
            if let container = container.value {
                parts.append("\(codec) / \(container)")
            } else {
                parts.append(codec)
            }
        }
        if let bitrate = Fmt.bitrate(bitrate.value) { parts.append(bitrate) }
        if let rate = Fmt.rate(sampleRate.value) { parts.append(rate) }
        if let depth = bitDepth.value { parts.append("\(depth)-bit") }
        if let ch = channels.value { parts.append("\(ch)ch") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct ProviderStatus: Hashable {
    enum Health: Hashable {
        case ok
        case warning
        case error
        case idle
    }

    var health: Health
    var summary: String
    var detail: String?
    var updated = Date()
}
