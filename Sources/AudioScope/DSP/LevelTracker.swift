// Copyright © 2026 Harinarayanan R. All rights reserved.

import Accelerate
import Foundation

final class LevelTracker {
    private struct Block {
        var frames: Int
        var sumSquaresL: Double
        var sumSquaresR: Double
        var sumL: Double
        var sumR: Double
        var sumLR: Double
        var peakL: Float
        var peakR: Float
    }

    let sampleRate: Double
    private var blocks: [Block] = []
    private var blockFrames = 0
    private let historySeconds = 3.0
    private let meterSeconds = 0.3
    private let clipThreshold: Float = 0.98855

    private(set) var overs = 0
    private(set) var clippedRuns = 0
    private var runL = 0
    private var runR = 0
    private var previousL: Float = 0
    private var previousR: Float = 0
    private var maxPeakL: Float = 0
    private var maxPeakR: Float = 0
    private var holdL: Float = -.infinity
    private var holdR: Float = -.infinity
    private var holdTimeL = 0.0
    private var holdTimeR = 0.0
    private var silentFrames = 0
    private var clock = 0.0

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
    }

    func process(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ count: Int) {
        guard count > 0 else { return }
        let n = vDSP_Length(count)
        var peakL: Float = 0, peakR: Float = 0
        var squaresL: Float = 0, squaresR: Float = 0
        var sumL: Float = 0, sumR: Float = 0
        var dot: Float = 0
        vDSP_maxmgv(l, 1, &peakL, n)
        vDSP_maxmgv(r, 1, &peakR, n)
        vDSP_svesq(l, 1, &squaresL, n)
        vDSP_svesq(r, 1, &squaresR, n)
        vDSP_sve(l, 1, &sumL, n)
        vDSP_sve(r, 1, &sumR, n)
        vDSP_dotpr(l, 1, r, 1, &dot, n)

        if peakL > 1 || peakR > 1 {
            for i in 0..<count {
                if abs(l[i]) > 1 { overs += 1 }
                if abs(r[i]) > 1 { overs += 1 }
            }
        }
        if peakL >= clipThreshold || peakR >= clipThreshold || runL > 0 || runR > 0 {
            for i in 0..<count {
                let a = l[i]
                if abs(a) >= clipThreshold {
                    runL = a == previousL ? runL + 1 : 1
                    if runL == 3 { clippedRuns += 1 }
                } else {
                    runL = 0
                }
                previousL = a
                let b = r[i]
                if abs(b) >= clipThreshold {
                    runR = b == previousR ? runR + 1 : 1
                    if runR == 3 { clippedRuns += 1 }
                } else {
                    runR = 0
                }
                previousR = b
            }
        } else {
            previousL = l[count - 1]
            previousR = r[count - 1]
        }

        silentFrames = (peakL == 0 && peakR == 0) ? silentFrames + count : 0
        maxPeakL = max(maxPeakL, peakL)
        maxPeakR = max(maxPeakR, peakR)

        blocks.append(Block(
            frames: count,
            sumSquaresL: Double(squaresL),
            sumSquaresR: Double(squaresR),
            sumL: Double(sumL),
            sumR: Double(sumR),
            sumLR: Double(dot),
            peakL: peakL,
            peakR: peakR
        ))
        blockFrames += count
        let limit = Int(historySeconds * sampleRate)
        while blockFrames - (blocks.first?.frames ?? 0) >= limit, blocks.count > 1 {
            blockFrames -= blocks.removeFirst().frames
        }
        clock += Double(count) / sampleRate
    }

    func readout(truePeak: TruePeakMeter) -> LevelReadout {
        var out = LevelReadout()
        guard !blocks.isEmpty else { return out }
        let meterFrames = Int(meterSeconds * sampleRate)

        var frames = 0
        var sqL = 0.0, sqR = 0.0, lr = 0.0
        var pL: Float = 0, pR: Float = 0
        for block in blocks.reversed() {
            frames += block.frames
            sqL += block.sumSquaresL
            sqR += block.sumSquaresR
            lr += block.sumLR
            pL = max(pL, block.peakL)
            pR = max(pR, block.peakR)
            if frames >= meterFrames { break }
        }
        let meanL = sqL / Double(max(frames, 1))
        let meanR = sqR / Double(max(frames, 1))
        out.rmsL = powerDB(meanL)
        out.rmsR = powerDB(meanR)
        let last = blocks[blocks.count - 1]
        out.peakL = amplitudeDB(last.peakL)
        out.peakR = amplitudeDB(last.peakR)

        let dbL = amplitudeDB(pL)
        let dbR = amplitudeDB(pR)
        if dbL >= holdL || clock - holdTimeL > 1.5 {
            if dbL >= holdL {
                holdL = dbL
                holdTimeL = clock
            } else {
                holdL = max(dbL, holdL - 20 * Float(Double(last.frames) / sampleRate))
            }
        }
        if dbR >= holdR || clock - holdTimeR > 1.5 {
            if dbR >= holdR {
                holdR = dbR
                holdTimeR = clock
            } else {
                holdR = max(dbR, holdR - 20 * Float(Double(last.frames) / sampleRate))
            }
        }
        out.holdL = holdL
        out.holdR = holdR
        out.maxPeakL = amplitudeDB(maxPeakL)
        out.maxPeakR = amplitudeDB(maxPeakR)

        if sqL > 0 && sqR > 0 {
            out.correlation = Float(max(-1, min(1, lr / sqrt(sqL * sqR))))
            out.balance = Float(10 * log10(sqL / sqR))
            let mid = (sqL + sqR + 2 * lr) / 2
            let side = (sqL + sqR - 2 * lr) / 2
            if mid > 0 && side > 0 {
                out.sideToMid = Float(10 * log10(side / mid))
            } else if mid > 0 {
                out.sideToMid = -.infinity
            }
        }

        var totalFrames = 0
        var totalSqL = 0.0, totalSqR = 0.0, totalL = 0.0, totalR = 0.0
        var windowPeakL: Float = 0, windowPeakR: Float = 0
        for block in blocks {
            totalFrames += block.frames
            totalSqL += block.sumSquaresL
            totalSqR += block.sumSquaresR
            totalL += block.sumL
            totalR += block.sumR
            windowPeakL = max(windowPeakL, block.peakL)
            windowPeakR = max(windowPeakR, block.peakR)
        }
        let count = Double(max(totalFrames, 1))
        if totalSqL > 0 {
            out.crestL = amplitudeDB(windowPeakL) - powerDB(totalSqL / count)
        }
        if totalSqR > 0 {
            out.crestR = amplitudeDB(windowPeakR) - powerDB(totalSqR / count)
        }
        if totalFrames > 0 {
            out.dcL = Float(totalL / count)
            out.dcR = Float(totalR / count)
        }

        out.truePeakL = truePeak.windowPeakL
        out.truePeakR = truePeak.windowPeakR
        out.maxTruePeak = max(truePeak.maxL, truePeak.maxR)
        out.overs = overs
        out.clippedRuns = clippedRuns
        out.silentSeconds = Double(silentFrames) / sampleRate
        return out
    }

    func resetStatistics() {
        overs = 0
        clippedRuns = 0
        maxPeakL = 0
        maxPeakR = 0
        holdL = -.infinity
        holdR = -.infinity
    }
}
