// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import Foundation

final class BrowserProbe {
    enum Browser: String, CaseIterable {
        case safari
        case brave

        var app: SourceApp { self == .safari ? .safari : .brave }
        var bundleID: String { self == .safari ? "com.apple.Safari" : "com.brave.Browser" }
        var name: String { self == .safari ? "Safari" : "Brave" }

        var enableHint: String {
            switch self {
            case .safari: return "Enable Safari › Settings › Advanced › Show features for web developers, then Develop › Allow JavaScript from Apple Events"
            case .brave: return "Enable View › Developer › Allow JavaScript from Apple Events in Brave"
            }
        }
    }

    var onUpdate: ((NowPlayingItem) -> Void)?
    var onRemove: ((String) -> Void)?
    var onStatus: ((Browser, ProviderStatus) -> Void)?
    var isAudioActive: ((Browser) -> Bool)?

    private(set) var enabled: [Browser: Bool] = [:]
    private var known: [Browser: Set<String>] = [:]
    private var inFlight = Set<Browser>()
    private var timer: Timer?

    private static let recordSeparator = "\u{1E}"
    private static let errorSeparator = "\u{1D}"

    private static let javascript = "(function(){try{var ms=Array.prototype.slice.call(document.querySelectorAll('video,audio'));var a=null;for(var i=0;i<ms.length;i++){var e=ms[i];if(!e.paused&&!e.ended&&e.readyState>2){a=e;break;}}if(!a){return '';}var md=(navigator.mediaSession&&navigator.mediaSession.metadata)||null;var o={title:(md&&md.title)?md.title:document.title,artist:(md&&md.artist)?md.artist:'',album:(md&&md.album)?md.album:'',position:a.currentTime,duration:isFinite(a.duration)?a.duration:-1,muted:a.muted,volume:a.volume,host:location.hostname,url:location.href,tag:a.tagName.toLowerCase(),state:navigator.mediaSession?navigator.mediaSession.playbackState:''};var p=document.getElementById('movie_player');if(p&&typeof p.getStatsForNerds==='function'){var s=p.getStatsForNerds();if(s&&s.codecs){o.ytCodecs=String(s.codecs);}}return JSON.stringify(o);}catch(x){return '';}})()"

    init() {
        for browser in Browser.allCases {
            enabled[browser] = UserDefaults.standard.bool(forKey: "probe.\(browser.rawValue)")
        }
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.poll() }
        for browser in Browser.allCases {
            reportIdle(browser)
        }
    }

    func setEnabled(_ value: Bool, for browser: Browser) {
        enabled[browser] = value
        UserDefaults.standard.set(value, forKey: "probe.\(browser.rawValue)")
        if !value {
            clear(browser)
        }
        reportIdle(browser)
        if value { probe(browser) }
    }

    private func reportIdle(_ browser: Browser) {
        if enabled[browser] != true {
            onStatus?(browser, ProviderStatus(health: .idle, summary: "Probe off", detail: "Opt-in: runs page JavaScript through Apple Events to read media state. \(browser.enableHint)."))
        } else if !ScriptRunner.isRunning(browser.bundleID) {
            onStatus?(browser, ProviderStatus(health: .idle, summary: "\(browser.name) not running"))
        }
    }

    private func poll() {
        for browser in Browser.allCases where enabled[browser] == true {
            guard ScriptRunner.isRunning(browser.bundleID) else {
                clear(browser)
                continue
            }
            let active = isAudioActive?(browser) ?? true
            if active || !(known[browser] ?? []).isEmpty {
                probe(browser)
            }
        }
    }

    private func clear(_ browser: Browser) {
        for id in known[browser] ?? [] {
            onRemove?(id)
        }
        known[browser] = []
    }

    private func script(for browser: Browser) -> String {
        let js = Self.javascript.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let execute: String
        switch browser {
        case .safari: execute = "set r to do JavaScript \"\(js)\" in t"
        case .brave: execute = "set r to execute t javascript \"\(js)\""
        }
        return """
        set results to {}
        set errs to ""
        tell application id "\(browser.bundleID)"
            set wi to 0
            repeat with w in windows
                set wi to wi + 1
                set ti to 0
                repeat with t in tabs of w
                    set ti to ti + 1
                    try
                        \(execute)
                        if r is not missing value and r is not "" then
                            set end of results to ((wi as text) & ":" & (ti as text) & "|" & r)
                        end if
                    on error m
                        set errs to m
                    end try
                end repeat
            end repeat
        end tell
        set AppleScript's text item delimiters to (character id 30)
        set joined to results as text
        set AppleScript's text item delimiters to ""
        return joined & (character id 29) & errs
        """
    }

    private func probe(_ browser: Browser) {
        guard !inFlight.contains(browser) else { return }
        inFlight.insert(browser)
        ScriptRunner.shared.run(script(for: browser)) { [weak self] result in
            guard let self else { return }
            self.inFlight.remove(browser)
            switch result {
            case .success(let descriptor):
                self.apply(descriptor.stringValue ?? "", browser: browser)
            case .failure(let failure):
                self.clear(browser)
                self.onStatus?(browser, ProviderStatus(
                    health: .error,
                    summary: failure.isPermissionDenied ? "Automation denied" : "Probe failed",
                    detail: failure.explanation
                ))
            }
        }
    }

    private func apply(_ raw: String, browser: Browser) {
        let halves = raw.components(separatedBy: Self.errorSeparator)
        let records = (halves.first ?? "").components(separatedBy: Self.recordSeparator).filter { !$0.isEmpty }
        let error = halves.count > 1 ? halves[1] : ""
        var seen = Set<String>()
        for record in records {
            guard let bar = record.firstIndex(of: "|") else { continue }
            let key = String(record[..<bar])
            let json = String(record[record.index(after: bar)...])
            guard let data = json.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let id = "\(browser.rawValue):\(key)"
            seen.insert(id)
            onUpdate?(item(from: object, id: id, browser: browser))
        }
        for id in (known[browser] ?? []).subtracting(seen) {
            onRemove?(id)
        }
        known[browser] = seen
        if records.isEmpty && error.localizedCaseInsensitiveContains("javascript") {
            onStatus?(browser, ProviderStatus(health: .warning, summary: "JavaScript from Apple Events is off", detail: browser.enableHint))
        } else {
            onStatus?(browser, ProviderStatus(health: .ok, summary: seen.isEmpty ? "No playing media element" : "\(seen.count) playing tab\(seen.count == 1 ? "" : "s")", detail: "Last probe \(Fmt.clock(Date()))"))
        }
    }

    private func item(from object: [String: Any], id: String, browser: Browser) -> NowPlayingItem {
        let source = "\(browser.name) page script"
        var item = NowPlayingItem(
            id: id,
            app: browser.app,
            appName: browser.name,
            bundleID: browser.bundleID,
            metadata: .direct(source, "navigator.mediaSession.metadata / document.title via Apple Events")
        )
        item.pid = NSRunningApplication.runningApplications(withBundleIdentifier: browser.bundleID).first?.processIdentifier
        let host = object["host"] as? String ?? ""
        item.url = object["url"] as? String
        item.service = Observed(Self.serviceName(host: host), .direct(source, "location.hostname"))
        item.title = (object["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        item.artist = (object["artist"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        item.album = (object["album"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        item.state = .playing
        if let position = object["position"] as? NSNumber {
            item.position = position.doubleValue
            item.positionTime = Date()
        }
        if let duration = object["duration"] as? NSNumber, duration.doubleValue > 0 {
            item.duration = duration.doubleValue
        }
        item.codec = .unknown("The page does not expose its decoder")
        if let codecs = object["ytCodecs"] as? String, let parsed = YouTubeFormats.parseAudio(codecs) {
            let codecSource = "YouTube player getStatsForNerds()"
            item.codec = Observed(parsed.codecName, .direct(codecSource, "codecs = \(codecs)"))
            if let itag = parsed.itag, let known = YouTubeFormats.audio[itag] {
                item.codec = Observed(known.codec, .direct(codecSource, "codecs = \(codecs)"))
                item.container = Observed(known.container, .inferred("YouTube format table", "itag \(itag)"))
                item.bitrate = Observed(known.nominalBitrate, .inferred("YouTube format table", "Nominal bitrate for itag \(itag); actual stream is VBR"))
                item.sampleRate = Observed(known.sampleRate, .inferred("YouTube format table", "Encoded rate for itag \(itag)"))
                item.channels = Observed(2, .inferred("YouTube format table", "itag \(itag) is stereo"))
            }
        }
        var notes: [String] = []
        if let muted = object["muted"] as? Bool, muted { notes.append("element muted") }
        if let volume = object["volume"] as? NSNumber, volume.doubleValue < 0.999 {
            notes.append(String(format: "element volume %.0f %%", volume.doubleValue * 100))
        }
        if !notes.isEmpty { item.note = notes.joined(separator: " · ") }
        item.updatedAt = Date()
        return item
    }

    static func serviceName(host: String) -> String {
        let h = host.lowercased()
        if h.hasPrefix("music.youtube.") { return "YouTube Music" }
        if h.contains("youtube.") || h.hasSuffix("youtu.be") { return "YouTube" }
        if h.contains("open.spotify.") { return "Spotify Web" }
        if h.contains("music.apple.") { return "Apple Music Web" }
        if h.contains("soundcloud.") { return "SoundCloud" }
        if h.contains("tidal.") { return "TIDAL" }
        if h.contains("bandcamp.") { return "Bandcamp" }
        if h.contains("qobuz.") { return "Qobuz" }
        if h.contains("deezer.") { return "Deezer" }
        if h.contains("twitch.") { return "Twitch" }
        return host.isEmpty ? "Web page" : host
    }
}
