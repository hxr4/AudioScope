// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

private func axisLabel(_ text: String) -> Text {
    Text(text).font(Theme.mono(9)).foregroundStyle(Theme.faint)
}

private let frequencyTicks: [Double] = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000, 40000, 80000, 160000]

struct SpectrumPlot: View {
    let spectrum: SpectrumReadout
    var showPeaks = true
    var minDB: Float = -140
    var maxDB: Float = 0
    var compact = false
    var linear = false

    var body: some View {
        Canvas { context, size in
            let left: CGFloat = compact ? 0 : 36
            let bottom: CGFloat = compact ? 0 : 16
            let plot = CGRect(x: left, y: 4, width: max(1, size.width - left - 6), height: max(1, size.height - bottom - 6))
            let fMin = 20.0
            let fMax = max(spectrum.nyquist, 2000)
            func x(_ f: Double) -> CGFloat {
                if linear { return plot.minX + CGFloat(max(0, f) / fMax) * plot.width }
                return plot.minX + CGFloat(log(max(f, fMin) / fMin) / log(fMax / fMin)) * plot.width
            }
            let linearStep: Double = fMax > 60_000 ? 10_000 : (fMax > 30_000 ? 5_000 : 2_000)
            let ticks = linear ? Array(stride(from: 0, through: fMax, by: linearStep)) : frequencyTicks
            func y(_ db: Float) -> CGFloat {
                let clamped = max(minDB, min(maxDB, db))
                return plot.minY + CGFloat((maxDB - clamped) / (maxDB - minDB)) * plot.height
            }

            for db in stride(from: Int(maxDB), through: Int(minDB), by: -20) {
                let yy = y(Float(db))
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: yy))
                line.addLine(to: CGPoint(x: plot.maxX, y: yy))
                context.stroke(line, with: .color(Theme.grid), lineWidth: 0.5)
                if !compact {
                    context.draw(axisLabel("\(db)"), at: CGPoint(x: plot.minX - 4, y: yy), anchor: .trailing)
                }
            }
            for f in ticks where f <= fMax {
                let xx = x(f)
                var line = Path()
                line.move(to: CGPoint(x: xx, y: plot.minY))
                line.addLine(to: CGPoint(x: xx, y: plot.maxY))
                context.stroke(line, with: .color(f == 20000 ? Theme.faint.opacity(0.6) : Theme.grid), lineWidth: 0.5)
                if !compact {
                    context.draw(axisLabel(Fmt.axisFrequency(f)), at: CGPoint(x: xx, y: plot.maxY + 3), anchor: .top)
                }
            }

            guard !spectrum.levels.isEmpty, spectrum.levels.count == spectrum.frequencies.count else { return }
            var curve = Path()
            var fill = Path()
            var started = false
            for (i, f) in spectrum.frequencies.enumerated() where linear || Double(f) >= fMin {
                let point = CGPoint(x: x(Double(f)), y: y(spectrum.levels[i]))
                if !started {
                    curve.move(to: point)
                    fill.move(to: CGPoint(x: point.x, y: plot.maxY))
                    fill.addLine(to: point)
                    started = true
                } else {
                    curve.addLine(to: point)
                    fill.addLine(to: point)
                }
            }
            fill.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            fill.closeSubpath()
            context.fill(fill, with: .color(Theme.lime.opacity(0.07)))
            if showPeaks, spectrum.peaks.count == spectrum.frequencies.count {
                var peaks = Path()
                var first = true
                for (i, f) in spectrum.frequencies.enumerated() where linear || Double(f) >= fMin {
                    let point = CGPoint(x: x(Double(f)), y: y(spectrum.peaks[i]))
                    if first { peaks.move(to: point); first = false } else { peaks.addLine(to: point) }
                }
                context.stroke(peaks, with: .color(Theme.faint), lineWidth: 0.75)
            }
            context.stroke(curve, with: .color(Theme.lime), lineWidth: 1)

            if !compact, let pf = spectrum.peakFrequency, let pl = spectrum.peakLevel, pl > minDB + 10 {
                let px = x(pf)
                let py = y(pl)
                var marker = Path()
                marker.move(to: CGPoint(x: px, y: py - 10))
                marker.addLine(to: CGPoint(x: px, y: py - 3))
                context.stroke(marker, with: .color(Theme.value), lineWidth: 1)
                let label = "\(Fmt.frequency(pf) ?? "") \(Fmt.db(pl, unit: "") ?? "")"
                context.draw(Text(label).font(Theme.mono(9.5)).foregroundStyle(Theme.value), at: CGPoint(x: min(px, plot.maxX - 60), y: py - 12), anchor: .bottom)
            }
        }
        .background(Theme.background)
    }
}

struct SpectrogramPlot: View {
    let image: CGImage?
    let nyquist: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Theme.background
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: max(1, geo.size.width - 36), height: geo.size.height)
                        .offset(x: 36)
                }
                Canvas { context, size in
                    let fMin = 20.0
                    let fMax = max(nyquist, 2000)
                    for f in frequencyTicks where f <= fMax {
                        let t = log(f / fMin) / log(fMax / fMin)
                        let yy = size.height * CGFloat(1 - t)
                        context.draw(axisLabel(Fmt.axisFrequency(f)), at: CGPoint(x: 32, y: yy), anchor: .trailing)
                        var tick = Path()
                        tick.move(to: CGPoint(x: 34, y: yy))
                        tick.addLine(to: CGPoint(x: 40, y: yy))
                        context.stroke(tick, with: .color(Theme.faint), lineWidth: 0.5)
                    }
                }
            }
        }
    }
}

struct WaveformPlot: View {
    let waveform: WaveformReadout

    var body: some View {
        Canvas { context, size in
            let lanes: [(String, [Float], [Float])] = [("L", waveform.minL, waveform.maxL), ("R", waveform.minR, waveform.maxR)]
            let laneHeight = size.height / 2
            for (index, lane) in lanes.enumerated() {
                let top = CGFloat(index) * laneHeight
                let mid = top + laneHeight / 2
                let amp = laneHeight / 2 - 6
                for level in [-1.0, -0.5, 0.0, 0.5, 1.0] {
                    var line = Path()
                    let yy = mid - CGFloat(level) * amp
                    line.move(to: CGPoint(x: 18, y: yy))
                    line.addLine(to: CGPoint(x: size.width, y: yy))
                    context.stroke(line, with: .color(level == 0 ? Theme.faint.opacity(0.6) : Theme.grid), lineWidth: 0.5)
                }
                context.draw(axisLabel(lane.0), at: CGPoint(x: 4, y: mid), anchor: .leading)
                let count = min(lane.1.count, lane.2.count)
                guard count > 0 else { continue }
                let step = (size.width - 20) / CGFloat(count)
                var path = Path()
                for i in 0..<count {
                    let xx = 20 + CGFloat(i) * step
                    let lo = CGFloat(max(-1.2, min(1.2, lane.1[i])))
                    let hi = CGFloat(max(-1.2, min(1.2, lane.2[i])))
                    path.move(to: CGPoint(x: xx, y: mid - hi * amp))
                    path.addLine(to: CGPoint(x: xx, y: mid - lo * amp + 0.5))
                }
                context.stroke(path, with: .color(Theme.lime.opacity(0.9)), lineWidth: max(1, step * 0.8))
                if index == 0 {
                    var divider = Path()
                    divider.move(to: CGPoint(x: 0, y: laneHeight))
                    divider.addLine(to: CGPoint(x: size.width, y: laneHeight))
                    context.stroke(divider, with: .color(Theme.separator), lineWidth: 0.5)
                }
            }
        }
        .background(Theme.background)
    }
}

struct OctavePlot: View {
    let bands: [BandLevel]
    var minDB: Float = -90
    var maxDB: Float = 0

    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 34
            let bottom: CGFloat = 16
            let plot = CGRect(x: left, y: 4, width: size.width - left - 4, height: size.height - bottom - 6)
            func y(_ db: Float) -> CGFloat {
                let clamped = max(minDB, min(maxDB, db))
                return plot.minY + CGFloat((maxDB - clamped) / (maxDB - minDB)) * plot.height
            }
            for db in stride(from: Int(maxDB), through: Int(minDB), by: -10) {
                let yy = y(Float(db))
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: yy))
                line.addLine(to: CGPoint(x: plot.maxX, y: yy))
                context.stroke(line, with: .color(Theme.grid), lineWidth: 0.5)
                if db % 20 == 0 {
                    context.draw(axisLabel("\(db)"), at: CGPoint(x: plot.minX - 4, y: yy), anchor: .trailing)
                }
            }
            guard !bands.isEmpty else { return }
            let slot = plot.width / CGFloat(bands.count)
            let barWidth = max(2, slot * 0.72)
            for (i, band) in bands.enumerated() {
                let cx = plot.minX + slot * (CGFloat(i) + 0.5)
                if bands.count <= 12 || i % 2 == 0 {
                    context.draw(axisLabel(band.label), at: CGPoint(x: cx, y: plot.maxY + 3), anchor: .top)
                }
                guard let level = band.level else {
                    let rect = CGRect(x: cx - barWidth / 2, y: plot.maxY - 2, width: barWidth, height: 2)
                    context.fill(Path(rect), with: .color(Theme.unknown.opacity(0.5)))
                    continue
                }
                let top = y(level)
                let rect = CGRect(x: cx - barWidth / 2, y: top, width: barWidth, height: max(0, plot.maxY - top))
                context.fill(Path(rect), with: .color(Theme.lime.opacity(0.75)))
                if let peak = band.peak {
                    let py = y(peak)
                    context.fill(Path(CGRect(x: cx - barWidth / 2, y: py - 1, width: barWidth, height: 1.5)), with: .color(Theme.value))
                }
            }
        }
        .background(Theme.background)
    }
}

struct GoniometerPlot: View {
    let points: [SIMD2<Float>]

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height) - 16
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2
            var frame = Path()
            frame.move(to: CGPoint(x: center.x, y: center.y - radius))
            frame.addLine(to: CGPoint(x: center.x + radius, y: center.y))
            frame.addLine(to: CGPoint(x: center.x, y: center.y + radius))
            frame.addLine(to: CGPoint(x: center.x - radius, y: center.y))
            frame.closeSubpath()
            context.stroke(frame, with: .color(Theme.grid), lineWidth: 0.75)
            var axes = Path()
            axes.move(to: CGPoint(x: center.x, y: center.y - radius))
            axes.addLine(to: CGPoint(x: center.x, y: center.y + radius))
            axes.move(to: CGPoint(x: center.x - radius, y: center.y))
            axes.addLine(to: CGPoint(x: center.x + radius, y: center.y))
            axes.move(to: CGPoint(x: center.x - radius / 2, y: center.y - radius / 2))
            axes.addLine(to: CGPoint(x: center.x + radius / 2, y: center.y + radius / 2))
            axes.move(to: CGPoint(x: center.x + radius / 2, y: center.y - radius / 2))
            axes.addLine(to: CGPoint(x: center.x - radius / 2, y: center.y + radius / 2))
            context.stroke(axes, with: .color(Theme.grid), lineWidth: 0.5)
            context.draw(axisLabel("M"), at: CGPoint(x: center.x + 4, y: center.y - radius), anchor: .topLeading)
            context.draw(axisLabel("+S"), at: CGPoint(x: center.x + radius, y: center.y + 4), anchor: .topTrailing)
            context.draw(axisLabel("L"), at: CGPoint(x: center.x - radius / 2 - 4, y: center.y - radius / 2 - 4), anchor: .bottomTrailing)
            context.draw(axisLabel("R"), at: CGPoint(x: center.x + radius / 2 + 4, y: center.y - radius / 2 - 4), anchor: .bottomLeading)
            var dots = Path()
            for p in points {
                let px = center.x + CGFloat(max(-1, min(1, p.x))) * radius
                let py = center.y - CGFloat(max(-1, min(1, p.y))) * radius
                dots.addRect(CGRect(x: px, y: py, width: 1.2, height: 1.2))
            }
            context.fill(dots, with: .color(Theme.lime.opacity(0.55)))
        }
        .background(Theme.background)
    }
}

struct CorrelationBar: View {
    let value: Float?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.raised)
                    Rectangle().fill(Theme.faint).frame(width: 1).offset(x: width / 2)
                    if let value {
                        let x = width * CGFloat((value + 1) / 2)
                        Rectangle()
                            .fill(value < 0 ? Theme.red : (value < 0.3 ? Theme.amber : Theme.green))
                            .frame(width: 3)
                            .offset(x: max(0, min(width - 3, x - 1.5)))
                    }
                }
            }
            .frame(height: 8)
            HStack {
                Text("−1").font(Theme.mono(9)).foregroundStyle(Theme.faint)
                Spacer()
                Text("0").font(Theme.mono(9)).foregroundStyle(Theme.faint)
                Spacer()
                Text("+1").font(Theme.mono(9)).foregroundStyle(Theme.faint)
            }
        }
    }
}
