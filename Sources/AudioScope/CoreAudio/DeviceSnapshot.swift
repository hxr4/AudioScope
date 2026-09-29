// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreAudio
import Foundation

struct StreamInfo: Hashable, Identifiable {
    let id: AudioStreamID
    let name: String?
    let startingChannel: UInt32
    let terminalType: UInt32
    let virtualFormat: StreamFormat?
    let physicalFormat: StreamFormat?
    let availablePhysical: [RangedFormat]
    let availableVirtual: [RangedFormat]
    let latencyFrames: UInt32?
    let physicalSettable: Bool
    let isActive: Bool?

    func physicalFormats(at rate: Double?) -> [RangedFormat] {
        var seen = Set<String>()
        var result: [RangedFormat] = []
        for candidate in availablePhysical where candidate.format.isLinearPCM {
            if let rate, !candidate.rates.contains(rate) { continue }
            if seen.insert(candidate.id).inserted {
                result.append(candidate)
            }
        }
        return result.sorted {
            if $0.format.channels != $1.format.channels { return $0.format.channels < $1.format.channels }
            if $0.format.bitsPerChannel != $1.format.bitsPerChannel { return $0.format.bitsPerChannel > $1.format.bitsPerChannel }
            return !$0.format.isFloat && $1.format.isFloat
        }
    }
}

struct VolumeInfo: Hashable {
    var scalar: Float?
    var decibels: Float?
    var method: String
    var settable: Bool
}

struct DeviceSnapshot: Identifiable, Hashable {
    let id: AudioObjectID
    let uid: String
    let name: String
    let manufacturer: String?
    let modelUID: String?
    let transportType: UInt32
    let outputChannels: Int
    let inputChannels: Int
    let nominalRate: Double?
    let nominalRateSettable: Bool
    let availableRates: [RateRange]
    let bufferFrames: UInt32?
    let bufferRange: RateRange?
    let deviceLatency: UInt32?
    let safetyOffset: UInt32?
    let streams: [StreamInfo]
    let volume: VolumeInfo
    let mute: Bool?
    let isAlive: Bool
    let isRunningSomewhere: Bool
    let hogPID: pid_t?
    let clockDomain: UInt32?
    let clockSourceName: String?
    let dataSourceName: String?
    let jackConnected: Bool?
    let preferredStereo: [UInt32]
    let channelNames: [String]
    let isDefaultOutput: Bool
    let isDefaultSystemOutput: Bool
    let capturedAt: Date

    var hasOutput: Bool { outputChannels > 0 }
    var primaryStream: StreamInfo? { streams.first }
    var transportName: String { TransportType.name(transportType) }
    var discreteRates: [Double] { StandardRates.discrete(in: availableRates) }

    var totalLatencyFrames: UInt32? {
        guard let deviceLatency else { return nil }
        return deviceLatency + (safetyOffset ?? 0) + (primaryStream?.latencyFrames ?? 0)
    }

    var formatSummary: String {
        if let physical = primaryStream?.physicalFormat {
            return "\(physical.depthLabel) · \(Fmt.rate(nominalRate) ?? "?") · \(outputChannels)ch"
        }
        return "\(Fmt.rate(nominalRate) ?? "rate ?") · \(outputChannels)ch"
    }

    var menuSummary: String {
        let rate = Fmt.rateShort(nominalRate) ?? "?"
        if let physical = primaryStream?.physicalFormat, physical.isLinearPCM {
            return "\(rate)·\(physical.bitsPerChannel)\(physical.isFloat ? "f" : "")"
        }
        return rate
    }

    func sameIdentity(as other: DeviceSnapshot) -> Bool {
        uid == other.uid
    }
}
