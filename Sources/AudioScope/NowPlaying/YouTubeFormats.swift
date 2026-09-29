// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum YouTubeFormats {
    struct AudioFormat {
        let codec: String
        let container: String
        let nominalBitrate: Double
        let sampleRate: Double
    }

    static let audio: [Int: AudioFormat] = [
        139: AudioFormat(codec: "HE-AAC", container: "MP4", nominalBitrate: 48_000, sampleRate: 44_100),
        140: AudioFormat(codec: "AAC-LC", container: "MP4", nominalBitrate: 128_000, sampleRate: 44_100),
        141: AudioFormat(codec: "AAC-LC", container: "MP4", nominalBitrate: 256_000, sampleRate: 44_100),
        249: AudioFormat(codec: "Opus", container: "WebM", nominalBitrate: 50_000, sampleRate: 48_000),
        250: AudioFormat(codec: "Opus", container: "WebM", nominalBitrate: 70_000, sampleRate: 48_000),
        251: AudioFormat(codec: "Opus", container: "WebM", nominalBitrate: 160_000, sampleRate: 48_000),
        599: AudioFormat(codec: "HE-AAC", container: "MP4", nominalBitrate: 30_000, sampleRate: 44_100),
        600: AudioFormat(codec: "Opus", container: "WebM", nominalBitrate: 35_000, sampleRate: 48_000),
        774: AudioFormat(codec: "Opus", container: "WebM", nominalBitrate: 256_000, sampleRate: 48_000)
    ]

    struct Parsed {
        let codecName: String
        let itag: Int?
    }

    static func parseAudio(_ codecs: String) -> Parsed? {
        let parts = codecs.components(separatedBy: "/").map { $0.trimmingCharacters(in: .whitespaces) }
        for part in parts.reversed() {
            let lower = part.lowercased()
            guard lower.hasPrefix("opus") || lower.hasPrefix("mp4a") || lower.hasPrefix("aac") || lower.hasPrefix("ec-3") || lower.hasPrefix("ac-3") else { continue }
            var itag: Int?
            if let open = part.firstIndex(of: "("), let close = part.firstIndex(of: ")"), open < close {
                itag = Int(part[part.index(after: open)..<close])
            }
            let name = part.split(separator: " ").first.map(String.init) ?? part
            return Parsed(codecName: name, itag: itag)
        }
        return nil
    }
}
