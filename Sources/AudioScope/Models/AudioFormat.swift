// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreAudio
import Foundation

struct StreamFormat: Hashable, Codable {
    var sampleRate: Double
    var formatID: UInt32
    var flags: UInt32
    var bytesPerPacket: UInt32
    var framesPerPacket: UInt32
    var bytesPerFrame: UInt32
    var channels: UInt32
    var bitsPerChannel: UInt32

    init(_ asbd: AudioStreamBasicDescription) {
        sampleRate = asbd.mSampleRate
        formatID = asbd.mFormatID
        flags = asbd.mFormatFlags
        bytesPerPacket = asbd.mBytesPerPacket
        framesPerPacket = asbd.mFramesPerPacket
        bytesPerFrame = asbd.mBytesPerFrame
        channels = asbd.mChannelsPerFrame
        bitsPerChannel = asbd.mBitsPerChannel
    }

    var asbd: AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: formatID,
            mFormatFlags: flags,
            mBytesPerPacket: bytesPerPacket,
            mFramesPerPacket: framesPerPacket,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: channels,
            mBitsPerChannel: bitsPerChannel,
            mReserved: 0
        )
    }

    var isLinearPCM: Bool { formatID == kAudioFormatLinearPCM }
    var isFloat: Bool { flags & kAudioFormatFlagIsFloat != 0 }
    var isSignedInteger: Bool { flags & kAudioFormatFlagIsSignedInteger != 0 }
    var isNonInterleaved: Bool { flags & kAudioFormatFlagIsNonInterleaved != 0 }
    var isBigEndian: Bool { flags & kAudioFormatFlagIsBigEndian != 0 }
    var isPacked: Bool { flags & kAudioFormatFlagIsPacked != 0 }
    var isAlignedHigh: Bool { flags & kAudioFormatFlagIsAlignedHigh != 0 }
    var isMixable: Bool { flags & kAudioFormatFlagIsNonMixable == 0 }

    var containerBits: UInt32 {
        guard bytesPerFrame > 0 else { return bitsPerChannel }
        if isNonInterleaved || channels == 0 {
            return bytesPerFrame * 8
        }
        return bytesPerFrame * 8 / channels
    }

    var formatName: String {
        switch formatID {
        case kAudioFormatLinearPCM: return "Linear PCM"
        case kAudioFormatAC3: return "AC-3"
        case kAudioFormat60958AC3: return "IEC 60958 AC-3"
        case kAudioFormatEnhancedAC3: return "E-AC-3"
        case kAudioFormatMPEG4AAC: return "AAC"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatOpus: return "Opus"
        default: return fourCC(formatID)
        }
    }

    var sampleKind: String {
        guard isLinearPCM else { return formatName }
        if isFloat { return "float" }
        return isSignedInteger ? "integer" : "unsigned integer"
    }

    var depthLabel: String {
        guard isLinearPCM else { return formatName }
        var s = "\(bitsPerChannel)-bit \(sampleKind)"
        let container = containerBits
        if container > bitsPerChannel {
            s += " in \(container)-bit"
        }
        return s
    }

    var shortDepth: String {
        guard isLinearPCM else { return formatName }
        return isFloat ? "\(bitsPerChannel)f" : "\(bitsPerChannel)i"
    }

    var layoutLabel: String {
        isNonInterleaved ? "non-interleaved" : "interleaved"
    }

    var compact: String {
        "\(depthLabel) · \(Fmt.rate(sampleRate) ?? "rate ?") · \(channels)ch"
    }

    var flagSummary: String {
        var parts: [String] = []
        if isFloat { parts.append("float") }
        if isSignedInteger { parts.append("signed") }
        if isPacked { parts.append("packed") }
        if isAlignedHigh { parts.append("aligned-high") }
        if isBigEndian { parts.append("big-endian") } else { parts.append("little-endian") }
        if isNonInterleaved { parts.append("non-interleaved") }
        if !isMixable { parts.append("non-mixable") }
        return parts.joined(separator: " · ")
    }

    func sameEncoding(as other: StreamFormat) -> Bool {
        formatID == other.formatID
            && isFloat == other.isFloat
            && bitsPerChannel == other.bitsPerChannel
            && channels == other.channels
            && containerBits == other.containerBits
    }
}

struct RateRange: Hashable, Codable {
    var minimum: Double
    var maximum: Double

    init(minimum: Double, maximum: Double) {
        self.minimum = minimum
        self.maximum = maximum
    }

    init(_ range: AudioValueRange) {
        minimum = range.mMinimum
        maximum = range.mMaximum
    }

    func contains(_ rate: Double) -> Bool {
        rate >= minimum - 0.5 && rate <= maximum + 0.5
    }

    var isDiscrete: Bool { abs(maximum - minimum) < 0.5 }
}

struct RangedFormat: Hashable, Identifiable {
    var format: StreamFormat
    var rates: RateRange

    init(_ description: AudioStreamRangedDescription) {
        format = StreamFormat(description.mFormat)
        rates = RateRange(description.mSampleRateRange)
    }

    var id: String {
        "\(format.formatID)-\(format.flags)-\(format.bitsPerChannel)-\(format.channels)-\(format.bytesPerFrame)"
    }

    var label: String {
        "\(format.depthLabel) · \(format.channels)ch"
    }
}

enum StandardRates {
    static let all: [Double] = [8000, 11025, 16000, 22050, 24000, 32000, 44100, 48000, 64000, 88200, 96000, 176400, 192000, 352800, 384000, 705600, 768000]

    static func discrete(in ranges: [RateRange]) -> [Double] {
        var result = Set<Double>()
        for range in ranges {
            if range.isDiscrete {
                result.insert(range.minimum)
            } else {
                for rate in all where range.contains(rate) {
                    result.insert(rate)
                }
            }
        }
        return result.sorted()
    }
}

enum TransportType {
    static func name(_ value: UInt32) -> String {
        switch value {
        case kAudioDeviceTransportTypeBuiltIn: return "Built-in"
        case kAudioDeviceTransportTypeAggregate: return "Aggregate"
        case kAudioDeviceTransportTypeAutoAggregate: return "Auto aggregate"
        case kAudioDeviceTransportTypeVirtual: return "Virtual"
        case kAudioDeviceTransportTypePCI: return "PCI"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeFireWire: return "FireWire"
        case kAudioDeviceTransportTypeBluetooth: return "Bluetooth"
        case kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth LE"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeAVB: return "AVB"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        case kAudioDeviceTransportTypeContinuityCaptureWired: return "Continuity (wired)"
        case kAudioDeviceTransportTypeContinuityCaptureWireless: return "Continuity (wireless)"
        case kAudioDeviceTransportTypeUnknown: return "Unknown"
        default: return fourCC(value)
        }
    }

    static func isWirelessLossy(_ value: UInt32) -> Bool {
        value == kAudioDeviceTransportTypeBluetooth || value == kAudioDeviceTransportTypeBluetoothLE || value == kAudioDeviceTransportTypeAirPlay
    }
}

enum TerminalType {
    static func name(_ value: UInt32) -> String? {
        switch value {
        case 0: return nil
        case 0x0301: return "Speaker (USB 0x0301)"
        case 0x0302: return "Headphones (USB 0x0302)"
        case 0x0304: return "Desktop speaker (USB 0x0304)"
        case 0x0402: return "Headset (USB 0x0402)"
        case 0x0603: return "Line connector (USB 0x0603)"
        case 0x0605: return "S/PDIF (USB 0x0605)"
        case 0x0601: return "Analog connector (USB 0x0601)"
        case 0x0602: return "Digital interface (USB 0x0602)"
        default:
            let code = fourCC(value)
            switch code {
            case "'line'": return "Line"
            case "'spkr'": return "Speaker"
            case "'hdph'": return "Headphones"
            case "'lfes'": return "LFE speaker"
            case "'rspk'": return "Receiver speaker"
            case "'spdf'": return "Digital audio interface"
            case "'hdmi'": return "HDMI"
            case "'dprt'": return "DisplayPort"
            default: return code
            }
        }
    }
}
