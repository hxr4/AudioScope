// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreGraphics
import Foundation

struct LevelReadout: Hashable {
    var rmsL: Float = -.infinity
    var rmsR: Float = -.infinity
    var peakL: Float = -.infinity
    var peakR: Float = -.infinity
    var holdL: Float = -.infinity
    var holdR: Float = -.infinity
    var maxPeakL: Float = -.infinity
    var maxPeakR: Float = -.infinity
    var crestL: Float?
    var crestR: Float?
    var dcL: Float?
    var dcR: Float?
    var truePeakL: Float = -.infinity
    var truePeakR: Float = -.infinity
    var maxTruePeak: Float = -.infinity
    var overs: Int = 0
    var clippedRuns: Int = 0
    var silentSeconds: Double = 0
    var correlation: Float?
    var balance: Float?
    var sideToMid: Float?
}

struct LoudnessReadout: Hashable {
    var momentary: Float?
    var shortTerm: Float?
    var integrated: Float?
    var range: Float?
    var maxMomentary: Float?
    var maxShortTerm: Float?
    var gatedSeconds: Double = 0
}

struct SpectrumReadout: Hashable {
    var frequencies: [Float] = []
    var levels: [Float] = []
    var peaks: [Float] = []
    var peakFrequency: Double?
    var peakLevel: Float?
    var binWidth: Double = 0
    var fftSize: Int = 0
    var nyquist: Double = 24000
}

struct WaveformReadout: Hashable {
    var minL: [Float] = []
    var maxL: [Float] = []
    var minR: [Float] = []
    var maxR: [Float] = []
    var window: Double = 0
}

struct BandLevel: Hashable, Identifiable {
    var id: String { label }
    let label: String
    let center: Double
    let level: Float?
    let peak: Float?
}

struct BandwidthReadout: Hashable {
    var ceilingHz: Double
    var steep: Bool
    var dropDB: Float?
    var observedSeconds: Double
    var nyquist: Double
    var referenceDB: Float
}

struct AnalysisSnapshot {
    var sampleRate: Double = 0
    var timestamp = Date()
    var active = false
    var levels = LevelReadout()
    var loudness = LoudnessReadout()
    var spectrum = SpectrumReadout()
    var octave: [BandLevel] = []
    var thirdOctave: [BandLevel] = []
    var linearSpectrum = SpectrumReadout()
    var waveform = WaveformReadout()
    var scope: [SIMD2<Float>] = []
    var spectrogram: CGImage?
    var bandwidth: BandwidthReadout?
    var dropped: UInt64 = 0
    var framesAnalysed: Int = 0
    var measuredRate: Double?

    static let empty = AnalysisSnapshot()
}

enum OctaveResolution: String, CaseIterable, Identifiable {
    case full = "1/1"
    case third = "1/3"
    var id: String { rawValue }
}

struct AnalyzerSettings: Equatable {
    var fftSize: Int = 8192
    var averaging: Float = 0.7
    var waveformWindow: Double = 0.05
    var spectrogramFloor: Float = -120
    var scopeAGC: Bool = true
}
