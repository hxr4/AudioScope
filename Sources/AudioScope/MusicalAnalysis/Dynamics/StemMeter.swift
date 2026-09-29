// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

final class StemMeter {
    let stem: StemKind
    let sampleRate: Double
    private let loudness: LoudnessMeter
    private let truePeak: TruePeakMeter
    private var sumSquares = 0.0
    private var frames = 0
    private var peak: Float = 0
    private var overs = 0
    private var blockSquares = 0.0
    private var blockFrames = 0
    private var blockLevels: [Double] = []
    private let blockLength: Int

    init(stem: StemKind, sampleRate: Double, maxChunk: Int = 8192) {
        self.stem = stem
        self.sampleRate = sampleRate
        loudness = LoudnessMeter(sampleRate: sampleRate, maxChunk: maxChunk)
        truePeak = TruePeakMeter(maxChunk: maxChunk, sampleRate: sampleRate)
        blockLength = Int(0.4 * sampleRate)
    }

    var energy: Double { sumSquares }

    func process(_ block: StereoBlock) {
        let n = min(block.left.count, block.right.count)
        guard n > 0 else { return }
        var sl: Float = 0, sr: Float = 0, pl: Float = 0, pr: Float = 0
        vDSP_svesq(block.left, 1, &sl, vDSP_Length(n))
        vDSP_svesq(block.right, 1, &sr, vDSP_Length(n))
        vDSP_maxmgv(block.left, 1, &pl, vDSP_Length(n))
        vDSP_maxmgv(block.right, 1, &pr, vDSP_Length(n))
        let squares = Double(sl + sr) / 2
        sumSquares += squares
        frames += n
        peak = max(peak, pl, pr)
        if pl > 1 || pr > 1 {
            overs += block.left.filter { abs($0) > 1 }.count + block.right.filter { abs($0) > 1 }.count
        }
        blockSquares += squares
        blockFrames += n
        if blockFrames >= blockLength {
            let meanSquare = blockSquares / Double(blockFrames)
            if meanSquare > 1e-10 { blockLevels.append(10 * log10(meanSquare)) }
            blockSquares = 0
            blockFrames = 0
        }
        block.left.withUnsafeBufferPointer { l in
            block.right.withUnsafeBufferPointer { r in
                loudness.process(l.baseAddress!, r.baseAddress!, n)
                truePeak.process(l.baseAddress!, r.baseAddress!, n)
            }
        }
    }

    func readout(mixEnergy: Double) -> StemDynamicsReadout {
        let meanSquare = frames > 0 ? sumSquares / Double(frames) : 0
        let rms = meanSquare > 0 ? Float(10 * log10(meanSquare)) : -.infinity
        let peakDB = amplitudeDB(peak)
        let sorted = blockLevels.sorted()
        let active = sorted.filter { $0 > (sorted.last ?? 0) - 40 }
        let range = active.count >= 5 ? Float(MusicMath.percentile(active, 0.95) - MusicMath.percentile(active, 0.1)) : nil
        return StemDynamicsReadout(
            stem: stem,
            rmsDB: rms,
            peakDB: peakDB,
            truePeakDB: max(truePeak.maxL, truePeak.maxR),
            loudness: loudness.readout().integrated,
            crestDB: rms.isFinite && peakDB.isFinite ? peakDB - rms : nil,
            dynamicRangeDB: range,
            overs: overs,
            energyShare: mixEnergy > 0 ? sumSquares / mixEnergy : 0
        )
    }
}
