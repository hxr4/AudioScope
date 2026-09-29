// Copyright © 2026 Harinarayanan R. All rights reserved.

import ASRing
import CoreAudio
import Foundation

enum CaptureTarget: Hashable {
    case systemMix
    case process(objectID: AudioObjectID, pid: pid_t, name: String)

    var label: String {
        switch self {
        case .systemMix: return "System mix"
        case .process(_, _, let name): return name
        }
    }

    var detail: String {
        switch self {
        case .systemMix: return "Global stereo tap of all processes"
        case .process(_, let pid, _): return "Stereo mixdown tap of PID \(pid)"
        }
    }
}

enum CaptureError: Error, CustomStringConvertible {
    case tap(OSStatus)
    case format(String)
    case aggregate(OSStatus)
    case ioProc(OSStatus)
    case start(OSStatus)

    var description: String {
        switch self {
        case .tap(let s): return "AudioHardwareCreateProcessTap failed (\(statusText(s)))"
        case .format(let m): return m
        case .aggregate(let s): return "AudioHardwareCreateAggregateDevice failed (\(statusText(s)))"
        case .ioProc(let s): return "AudioDeviceCreateIOProcIDWithBlock failed (\(statusText(s)))"
        case .start(let s): return "AudioDeviceStart failed (\(statusText(s)))"
        }
    }
}

final class TapCapture {
    static let aggregatePrefix = "in.hariforreal.audioscope.tap."

    let ring: OpaquePointer
    private(set) var format: StreamFormat?
    private(set) var reportedTapFormat: StreamFormat?
    private var tapID = AudioObjectID.unknownObject
    private var aggregateID = AudioObjectID.unknownObject
    private var procID: AudioDeviceIOProcID?
    private let scratch: UnsafeMutablePointer<Float>
    private let scratchFrames = 16384
    private let ioQueue = DispatchQueue(label: "in.hariforreal.audioscope.tap-io", qos: .userInteractive)

    private enum Key {
        static let name = "name"
        static let uid = "uid"
        static let mainSubDevice = "master"
        static let isPrivate = "private"
        static let isStacked = "stacked"
        static let tapAutoStart = "tapautostart"
        static let subDevices = "subdevices"
        static let taps = "taps"
        static let drift = "drift"
    }

    init() {
        guard let ring = as_ring_create(1 << 19) else {
            fatalError("Unable to allocate capture ring buffer")
        }
        self.ring = ring
        scratch = UnsafeMutablePointer<Float>.allocate(capacity: scratchFrames * 2)
        scratch.initialize(repeating: 0, count: scratchFrames * 2)
    }

    deinit {
        stop()
        as_ring_destroy(ring)
        scratch.deallocate()
    }

    var isRunning: Bool { procID != nil }

    func start(target: CaptureTarget, outputUID: String) throws -> StreamFormat {
        stop()

        let description: CATapDescription
        switch target {
        case .systemMix:
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        case .process(let objectID, _, _):
            description = CATapDescription(stereoMixdownOfProcesses: [objectID])
        }
        description.uuid = UUID()
        description.name = "AudioScope"
        description.muteBehavior = .unmuted

        var tap = AudioObjectID.unknownObject
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr, tap != .unknownObject else { throw CaptureError.tap(status) }
        tapID = tap

        guard let asbd = tap.read(kAudioTapPropertyFormat, initial: AudioStreamBasicDescription()) else {
            stop()
            throw CaptureError.format("Tap format unreadable (kAudioTapPropertyFormat)")
        }
        let tapFormat = StreamFormat(asbd)
        guard tapFormat.isLinearPCM, tapFormat.isFloat, tapFormat.bitsPerChannel == 32, tapFormat.channels > 0 else {
            stop()
            throw CaptureError.format("Tap delivers \(tapFormat.compact); AudioScope analyses 32-bit float only")
        }

        let aggregateUID = "\(TapCapture.aggregatePrefix)\(UUID().uuidString)"
        let aggregate: [String: Any] = [
            Key.name: "AudioScope Tap",
            Key.uid: aggregateUID,
            Key.mainSubDevice: outputUID,
            Key.isPrivate: true,
            Key.isStacked: false,
            Key.tapAutoStart: true,
            Key.subDevices: [[Key.uid: outputUID]],
            Key.taps: [[Key.drift: true, Key.uid: description.uuid.uuidString]]
        ]
        var device = AudioObjectID.unknownObject
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device)
        guard status == noErr, device != .unknownObject else {
            stop()
            throw CaptureError.aggregate(status)
        }
        aggregateID = device

        var ioFormat = tapFormat
        if let nominal = device.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0)), nominal > 0 {
            ioFormat.sampleRate = nominal
        }

        as_ring_reset(ring)
        let ring = self.ring
        let scratch = self.scratch
        let capacity = scratchFrames
        let channels = Int(tapFormat.channels)
        let nonInterleaved = tapFormat.isNonInterleaved
        let block: AudioDeviceIOBlock = { _, input, _, _, _ in
            TapCapture.ingest(input, channels: channels, nonInterleaved: nonInterleaved, ring: ring, scratch: scratch, capacity: capacity)
        }

        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, ioQueue, block)
        guard status == noErr, let proc else {
            stop()
            throw CaptureError.ioProc(status)
        }
        procID = proc

        status = AudioDeviceStart(device, proc)
        guard status == noErr else {
            stop()
            throw CaptureError.start(status)
        }
        reportedTapFormat = tapFormat
        format = ioFormat
        return ioFormat
    }

    func stop() {
        if aggregateID != .unknownObject {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        procID = nil
        aggregateID = .unknownObject
        if tapID != .unknownObject {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = .unknownObject
        }
        format = nil
        reportedTapFormat = nil
    }

    private static func ingest(
        _ list: UnsafePointer<AudioBufferList>,
        channels: Int,
        nonInterleaved: Bool,
        ring: OpaquePointer,
        scratch: UnsafeMutablePointer<Float>,
        capacity: Int
    ) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        let count = buffers.count
        guard count > 0 else { return }

        if nonInterleaved {
            let base = max(0, count - max(1, channels))
            let left = buffers[base]
            let right = buffers[min(count - 1, base + 1)]
            guard let lp = left.mData?.assumingMemoryBound(to: Float.self),
                  let rp = right.mData?.assumingMemoryBound(to: Float.self) else { return }
            let frames = min(Int(left.mDataByteSize) / MemoryLayout<Float>.size, Int(right.mDataByteSize) / MemoryLayout<Float>.size, capacity)
            guard frames > 0 else { return }
            for i in 0..<frames {
                scratch[2 * i] = lp[i]
                scratch[2 * i + 1] = rp[i]
            }
            _ = as_ring_write(ring, scratch, frames * 2)
            return
        }

        let buffer = buffers[count - 1]
        let bufferChannels = Int(buffer.mNumberChannels)
        guard bufferChannels > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
        let frames = min(Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * bufferChannels), capacity)
        guard frames > 0 else { return }
        if bufferChannels == 2 {
            _ = as_ring_write(ring, data, frames * 2)
            return
        }
        for i in 0..<frames {
            let left = data[i * bufferChannels]
            scratch[2 * i] = left
            scratch[2 * i + 1] = bufferChannels > 1 ? data[i * bufferChannels + 1] : left
        }
        _ = as_ring_write(ring, scratch, frames * 2)
    }
}
