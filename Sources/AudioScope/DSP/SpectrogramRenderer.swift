// Copyright © 2026 Harinarayanan R. All rights reserved.

import CoreGraphics
import Foundation

final class SpectrogramRenderer {
    let width: Int
    let height: Int
    let minHz: Double
    let maxHz: Double
    private let grid: LogGrid
    private var pixels: [UInt8]
    private var ordered: [UInt8]
    private var column = 0
    private let palette: [(UInt8, UInt8, UInt8)]
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    init(width: Int = 480, height: Int = 256, binWidth: Double, bins: Int, sampleRate: Double) {
        self.width = width
        self.height = height
        minHz = 20
        maxHz = sampleRate / 2
        grid = LogGrid(points: height, minHz: 20, maxHz: sampleRate / 2, binWidth: binWidth, bins: bins)
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        ordered = [UInt8](repeating: 0, count: width * height * 4)
        palette = SpectrogramRenderer.makePalette()
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i] = palette[0].0
            pixels[i + 1] = palette[0].1
            pixels[i + 2] = palette[0].2
            pixels[i + 3] = 255
        }
    }

    static func makePalette() -> [(UInt8, UInt8, UInt8)] {
        let stops: [(Double, (Double, Double, Double))] = [
            (0.00, (11, 13, 12)),
            (0.30, (24, 38, 26)),
            (0.55, (60, 104, 40)),
            (0.78, (150, 205, 62)),
            (0.92, (205, 240, 120)),
            (1.00, (246, 255, 228))
        ]
        var table: [(UInt8, UInt8, UInt8)] = []
        for i in 0..<256 {
            let t = Double(i) / 255
            var lower = stops[0]
            var upper = stops[stops.count - 1]
            for j in 0..<(stops.count - 1) where t >= stops[j].0 && t <= stops[j + 1].0 {
                lower = stops[j]
                upper = stops[j + 1]
                break
            }
            let span = max(upper.0 - lower.0, 1e-9)
            let u = (t - lower.0) / span
            let r = lower.1.0 + (upper.1.0 - lower.1.0) * u
            let g = lower.1.1 + (upper.1.1 - lower.1.1) * u
            let b = lower.1.2 + (upper.1.2 - lower.1.2) * u
            table.append((UInt8(r), UInt8(g), UInt8(b)))
        }
        return table
    }

    func push(_ power: [Float], floor: Float) {
        let range = max(-floor, 20)
        power.withUnsafeBufferPointer { spectrum in
            for y in 0..<height {
                let p = grid.power(spectrum, at: height - 1 - y)
                let db = p > 1e-20 ? 10 * log10(p) : -200
                let t = max(0, min(1, (db - floor) / range))
                let color = palette[Int(t * 255)]
                let index = (y * width + column) * 4
                pixels[index] = color.0
                pixels[index + 1] = color.1
                pixels[index + 2] = color.2
            }
        }
        column = (column + 1) % width
    }

    func image() -> CGImage? {
        let rowBytes = width * 4
        let split = column * 4
        pixels.withUnsafeBufferPointer { source in
            ordered.withUnsafeMutableBufferPointer { destination in
                for y in 0..<height {
                    let row = y * rowBytes
                    let tail = rowBytes - split
                    memcpy(destination.baseAddress! + row, source.baseAddress! + row + split, tail)
                    if split > 0 {
                        memcpy(destination.baseAddress! + row + tail, source.baseAddress! + row, split)
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(ordered) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: rowBytes,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
