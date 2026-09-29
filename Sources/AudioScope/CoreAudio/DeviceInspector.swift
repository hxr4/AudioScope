// Copyright © 2026 Harinarayanan R. All rights reserved.

import AudioToolbox
import CoreAudio
import Foundation

enum DeviceInspector {
    static func allDeviceIDs() -> [AudioObjectID] {
        AudioObjectID.system.readArray(kAudioHardwarePropertyDevices)
    }

    static func defaultOutputID() -> AudioObjectID? {
        guard let id = AudioObjectID.system.read(kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID.unknownObject),
              id != .unknownObject else { return nil }
        return id
    }

    static func defaultSystemOutputID() -> AudioObjectID? {
        guard let id = AudioObjectID.system.read(kAudioHardwarePropertyDefaultSystemOutputDevice, initial: AudioObjectID.unknownObject),
              id != .unknownObject else { return nil }
        return id
    }

    static func uid(of id: AudioObjectID) -> String? {
        id.readString(kAudioDevicePropertyDeviceUID)
    }

    static func snapshot(_ id: AudioObjectID, defaultOutput: AudioObjectID?, defaultSystem: AudioObjectID?) -> DeviceSnapshot? {
        guard let uid = id.readString(kAudioDevicePropertyDeviceUID) else { return nil }
        let output = kAudioObjectPropertyScopeOutput
        let outputChannels = id.channelCount(scope: output)
        let inputChannels = id.channelCount(scope: kAudioObjectPropertyScopeInput)
        let name = id.readString(kAudioObjectPropertyName) ?? uid
        let ranges: [AudioValueRange] = id.readArray(kAudioDevicePropertyAvailableNominalSampleRates)
        let hog = id.read(kAudioDevicePropertyHogMode, initial: pid_t(-1))

        var clockName: String?
        if let source = id.read(kAudioDevicePropertyClockSource, initial: UInt32(0)) {
            clockName = id.translatedName(kAudioDevicePropertyClockSourceNameForIDCFString, id: source)
        }

        var dataSourceName: String?
        if let source = id.read(kAudioDevicePropertyDataSource, scope: output, initial: UInt32(0)) {
            dataSourceName = id.translatedName(kAudioDevicePropertyDataSourceNameForIDCFString, scope: output, id: source)
        }

        var channelNames: [String] = []
        if outputChannels > 0 {
            for channel in 1...min(outputChannels, 16) {
                let label = id.readString(kAudioObjectPropertyElementName, scope: output, element: AudioObjectPropertyElement(channel))
                channelNames.append(label ?? "")
            }
        }

        return DeviceSnapshot(
            id: id,
            uid: uid,
            name: name,
            manufacturer: id.readString(kAudioObjectPropertyManufacturer),
            modelUID: id.readString(kAudioDevicePropertyModelUID),
            transportType: id.read(kAudioDevicePropertyTransportType, initial: UInt32(0)) ?? 0,
            outputChannels: outputChannels,
            inputChannels: inputChannels,
            nominalRate: id.read(kAudioDevicePropertyNominalSampleRate, initial: Float64(0)).flatMap { $0 > 0 ? $0 : nil },
            nominalRateSettable: id.isSettable(kAudioDevicePropertyNominalSampleRate),
            availableRates: ranges.map(RateRange.init),
            bufferFrames: id.read(kAudioDevicePropertyBufferFrameSize, scope: output, initial: UInt32(0)),
            bufferRange: id.read(kAudioDevicePropertyBufferFrameSizeRange, scope: output, initial: AudioValueRange()).map(RateRange.init),
            deviceLatency: id.read(kAudioDevicePropertyLatency, scope: output, initial: UInt32(0)),
            safetyOffset: id.read(kAudioDevicePropertySafetyOffset, scope: output, initial: UInt32(0)),
            streams: streams(of: id, scope: output),
            volume: volume(of: id),
            mute: id.read(kAudioDevicePropertyMute, scope: output, initial: UInt32(0)).map { $0 != 0 },
            isAlive: (id.read(kAudioDevicePropertyDeviceIsAlive, initial: UInt32(0)) ?? 0) != 0,
            isRunningSomewhere: (id.read(kAudioDevicePropertyDeviceIsRunningSomewhere, initial: UInt32(0)) ?? 0) != 0,
            hogPID: hog.flatMap { $0 == -1 ? nil : $0 },
            clockDomain: id.read(kAudioDevicePropertyClockDomain, initial: UInt32(0)),
            clockSourceName: clockName,
            dataSourceName: dataSourceName,
            jackConnected: id.read(kAudioDevicePropertyJackIsConnected, scope: output, initial: UInt32(0)).map { $0 != 0 },
            preferredStereo: id.readArray(kAudioDevicePropertyPreferredChannelsForStereo, scope: output),
            channelNames: channelNames,
            isDefaultOutput: id == defaultOutput,
            isDefaultSystemOutput: id == defaultSystem,
            capturedAt: Date()
        )
    }

    static func streams(of id: AudioObjectID, scope: AudioObjectPropertyScope) -> [StreamInfo] {
        let streamIDs: [AudioStreamID] = id.readArray(kAudioDevicePropertyStreams, scope: scope)
        return streamIDs.map { stream in
            let physical: [AudioStreamRangedDescription] = stream.readArray(kAudioStreamPropertyAvailablePhysicalFormats)
            let virtual: [AudioStreamRangedDescription] = stream.readArray(kAudioStreamPropertyAvailableVirtualFormats)
            return StreamInfo(
                id: stream,
                name: stream.readString(kAudioObjectPropertyName),
                startingChannel: stream.read(kAudioStreamPropertyStartingChannel, initial: UInt32(0)) ?? 0,
                terminalType: stream.read(kAudioStreamPropertyTerminalType, initial: UInt32(0)) ?? 0,
                virtualFormat: stream.read(kAudioStreamPropertyVirtualFormat, initial: AudioStreamBasicDescription()).map(StreamFormat.init),
                physicalFormat: stream.read(kAudioStreamPropertyPhysicalFormat, initial: AudioStreamBasicDescription()).map(StreamFormat.init),
                availablePhysical: physical.map(RangedFormat.init),
                availableVirtual: virtual.map(RangedFormat.init),
                latencyFrames: stream.read(kAudioStreamPropertyLatency, initial: UInt32(0)),
                physicalSettable: stream.isSettable(kAudioStreamPropertyPhysicalFormat),
                isActive: stream.read(kAudioStreamPropertyIsActive, initial: UInt32(0)).map { $0 != 0 }
            )
        }
    }

    static func volume(of id: AudioObjectID) -> VolumeInfo {
        let output = kAudioObjectPropertyScopeOutput
        var address = AudioObjectID.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: output)
        if AudioHardwareServiceHasProperty(id, &address) {
            var value = Float32(0)
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioHardwareServiceGetPropertyData(id, &address, 0, nil, &size, &value) == noErr {
                var settable: DarwinBoolean = false
                _ = AudioHardwareServiceIsPropertySettable(id, &address, &settable)
                return VolumeInfo(
                    scalar: value,
                    decibels: decibels(of: id, element: kAudioObjectPropertyElementMain) ?? decibels(of: id, element: 1),
                    method: "kAudioHardwareServiceDeviceProperty_VirtualMainVolume",
                    settable: settable.boolValue
                )
            }
        }
        for element in [kAudioObjectPropertyElementMain, AudioObjectPropertyElement(1)] {
            if let value = id.read(kAudioDevicePropertyVolumeScalar, scope: output, element: element, initial: Float32(0)) {
                return VolumeInfo(
                    scalar: value,
                    decibels: decibels(of: id, element: element),
                    method: element == kAudioObjectPropertyElementMain ? "kAudioDevicePropertyVolumeScalar (main)" : "kAudioDevicePropertyVolumeScalar (channel 1)",
                    settable: id.isSettable(kAudioDevicePropertyVolumeScalar, scope: output, element: element)
                )
            }
        }
        return VolumeInfo(scalar: nil, decibels: nil, method: "No volume control exposed by the driver", settable: false)
    }

    private static func decibels(of id: AudioObjectID, element: AudioObjectPropertyElement) -> Float? {
        id.read(kAudioDevicePropertyVolumeDecibels, scope: kAudioObjectPropertyScopeOutput, element: element, initial: Float32(0))
    }
}
