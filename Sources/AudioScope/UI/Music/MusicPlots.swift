// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

private func label(_ text: String, _ color: Color = Theme.faint) -> Text {
    Text(text).font(Theme.mono(9)).foregroundStyle(color)
}

struct PerformanceTimeline: View {
    let points: [PitchPoint]
    let events: [VocalEvent]
    let range: ClosedRange<Double>
    @Binding var cursor: Double?

    private let pitchTicks: [Double] = [65.41, 130.81, 261.63, 523.25, 1046.5]

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let left: CGFloat = 40
            let duration = max(points.last?.time ?? 1, 1)
            let width = size.width - left - 6
            Canvas { context, _ in
                let pitchRect = CGRect(x: left, y: 4, width: width, height: size.height * 0.52)
                let vibratoY = pitchRect.maxY + 10
                let dynamicsRect = CGRect(x: left, y: vibratoY + 10, width: width, height: size.height * 0.14)
                let registerY = dynamicsRect.maxY + 10
                let eventY = registerY + 16
                func x(_ t: Double) -> CGFloat { left + CGFloat(t / duration) * width }
                func y(_ hz: Double) -> CGFloat {
                    let lo = log2(range.lowerBound), hi = log2(range.upperBound)
                    let v = (log2(max(hz, range.lowerBound)) - lo) / (hi - lo)
                    return pitchRect.maxY - CGFloat(min(1, max(0, v))) * pitchRect.height
                }
                for tick in pitchTicks where range.contains(tick) {
                    var line = Path()
                    line.move(to: CGPoint(x: left, y: y(tick)))
                    line.addLine(to: CGPoint(x: left + width, y: y(tick)))
                    context.stroke(line, with: .color(Theme.grid), lineWidth: 0.5)
                    context.draw(label(MusicMath.noteName(tick)), at: CGPoint(x: left - 4, y: y(tick)), anchor: .trailing)
                }
                context.draw(label("F0"), at: CGPoint(x: 2, y: pitchRect.minY), anchor: .topLeading)
                context.draw(label("VIB"), at: CGPoint(x: 2, y: vibratoY), anchor: .leading)
                context.draw(label("DYN"), at: CGPoint(x: 2, y: dynamicsRect.midY), anchor: .leading)
                context.draw(label("REG"), at: CGPoint(x: 2, y: registerY), anchor: .leading)
                context.draw(label("EVT"), at: CGPoint(x: 2, y: eventY), anchor: .leading)

                var dots = Path()
                var vibrato = Path()
                var dynamics = Path()
                let levels = points.map(\.level)
                let top = levels.max() ?? 0
                for p in points {
                    let px = x(p.time)
                    if p.f0 > 0 {
                        dots.addRect(CGRect(x: px - 0.75, y: y(Double(p.f0)) - 0.75, width: 1.5, height: 1.5))
                    }
                    if p.vibrato {
                        vibrato.addRect(CGRect(x: px - 0.5, y: vibratoY - 3, width: 1, height: 6))
                    }
                    let norm = max(0, min(1, (p.level - (top - 40)) / 40))
                    dynamics.addRect(CGRect(x: px - 0.5, y: dynamicsRect.maxY - CGFloat(norm) * dynamicsRect.height, width: 1, height: CGFloat(norm) * dynamicsRect.height))
                }
                context.fill(dynamics, with: .color(Theme.faint))
                context.fill(dots, with: .color(Theme.lime))
                context.fill(vibrato, with: .color(Theme.value.opacity(0.8)))

                for p in points {
                    guard let r = p.register else { continue }
                    let shade: Double
                    switch r {
                    case .chest: shade = 0.9
                    case .mixed: shade = 0.65
                    case .head: shade = 0.45
                    case .falsetto: shade = 0.3
                    case .breathy: shade = 0.2
                    case .speech: shade = 0.12
                    }
                    context.fill(Path(CGRect(x: x(p.time) - 0.5, y: registerY - 3, width: 1, height: 6)), with: .color(Theme.value.opacity(shade)))
                }

                for event in events {
                    let px = x(event.time)
                    var marker = Path()
                    marker.move(to: CGPoint(x: px, y: eventY - 4))
                    marker.addLine(to: CGPoint(x: px + 4, y: eventY + 4))
                    marker.addLine(to: CGPoint(x: px - 4, y: eventY + 4))
                    marker.closeSubpath()
                    context.fill(marker, with: .color(Theme.amber))
                }

                if let cursor {
                    var line = Path()
                    line.move(to: CGPoint(x: x(cursor), y: 0))
                    line.addLine(to: CGPoint(x: x(cursor), y: size.height))
                    context.stroke(line, with: .color(Theme.value), lineWidth: 1)
                }
                context.draw(label("0:00"), at: CGPoint(x: left, y: size.height - 2), anchor: .bottomLeading)
                context.draw(label(Fmt.trackTime(duration) ?? ""), at: CGPoint(x: left + width, y: size.height - 2), anchor: .bottomTrailing)
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in
                let t = Double((value.location.x - left) / width) * duration
                cursor = max(0, min(duration, t))
            })
        }
        .background(Theme.background)
    }
}

struct PitchTrajectory: View {
    let points: [PitchPoint]

    var body: some View {
        Canvas { context, size in
            let voiced = points.filter { $0.f0 > 0 }
            guard let first = points.first?.time, let last = points.last?.time, !voiced.isEmpty else {
                context.draw(label("No voiced frames in the last 4 s"), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let span = max(last - first, 0.5)
            let cents = voiced.map { 1200 * log2(Double($0.f0) / 440) }
            let center = cents.sorted()[cents.count / 2]
            let halfRange = max(150, (cents.map { abs($0 - center) }.max() ?? 150) * 1.1)
            func y(_ c: Double) -> CGFloat { size.height / 2 - CGFloat((c - center) / halfRange) * (size.height / 2 - 6) }
            for offset in [-100.0, 0, 100] {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(center + offset)))
                line.addLine(to: CGPoint(x: size.width, y: y(center + offset)))
                context.stroke(line, with: .color(offset == 0 ? Theme.faint : Theme.grid), lineWidth: 0.5)
            }
            context.draw(label(offset100Label), at: CGPoint(x: 4, y: y(center + 100)), anchor: .bottomLeading)
            var path = Path()
            var drawing = false
            var previous = first
            for (i, p) in voiced.enumerated() {
                let point = CGPoint(x: CGFloat((p.time - first) / span) * size.width, y: y(cents[i]))
                if drawing && p.time - previous < 0.05 { path.addLine(to: point) } else { path.move(to: point); drawing = true }
                previous = p.time
            }
            context.stroke(path, with: .color(Theme.lime), lineWidth: 1.2)
            context.draw(label("\(MusicMath.noteName(440 * pow(2, center / 1200))) centre · ±\(Int(halfRange)) cents · last 4 s"), at: CGPoint(x: size.width - 4, y: size.height - 2), anchor: .bottomTrailing)
        }
        .background(Theme.background)
    }

    private var offset100Label: String { "+100 ¢" }
}

struct HarmonicBars: View {
    let selected: HarmonicProfile?
    let comparison: HarmonicProfile?
    let selectedName: String

    var body: some View {
        Canvas { context, size in
            let count = 8
            let left: CGFloat = 30
            let slot = (size.width - left) / CGFloat(count)
            let height = size.height - 16
            for level in [0.25, 0.5, 0.75, 1.0] {
                var line = Path()
                let yy = height - CGFloat(level) * height
                line.move(to: CGPoint(x: left, y: yy))
                line.addLine(to: CGPoint(x: size.width, y: yy))
                context.stroke(line, with: .color(Theme.grid), lineWidth: 0.5)
                context.draw(label("\(Int(level * 100))%"), at: CGPoint(x: left - 3, y: yy), anchor: .trailing)
            }
            for h in 0..<count {
                let cx = left + slot * (CGFloat(h) + 0.5)
                context.draw(label(h == 0 ? "F" : "\(h + 1)"), at: CGPoint(x: cx, y: size.height - 1), anchor: .bottom)
                if let ratios = selected?.ratios, h < ratios.count {
                    let v = CGFloat(min(1, ratios[h]))
                    context.fill(Path(CGRect(x: cx - slot * 0.32, y: height - v * height, width: slot * 0.3, height: v * height)), with: .color(Theme.lime.opacity(0.8)))
                }
                if let ratios = comparison?.ratios, h < ratios.count {
                    let v = CGFloat(min(1, ratios[h]))
                    context.stroke(Path(CGRect(x: cx + slot * 0.02, y: height - v * height, width: slot * 0.3, height: v * height)), with: .color(Theme.label), lineWidth: 1)
                }
            }
        }
        .background(Theme.background)
    }
}

struct OccupancyChart: View {
    let bands: [Double]
    let rows: [OccupancyRow]

    var body: some View {
        Canvas { context, size in
            guard !bands.isEmpty, !rows.isEmpty else {
                context.draw(label("Gathering spectrum"), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let left: CGFloat = 70
            let rowHeight = (size.height - 18) / CGFloat(rows.count)
            let cell = (size.width - left) / CGFloat(bands.count)
            for (r, row) in rows.enumerated() {
                let y0 = CGFloat(r) * rowHeight
                context.draw(Text(row.stem.label).font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.label), at: CGPoint(x: 0, y: y0 + rowHeight / 2), anchor: .leading)
                for (i, level) in row.levels.enumerated() where i < bands.count {
                    let t = Double(max(0, min(1, (level + 40) / 40)))
                    guard t > 0.02 else { continue }
                    context.fill(Path(CGRect(x: left + CGFloat(i) * cell + 0.5, y: y0 + 2, width: cell - 1, height: rowHeight - 4)), with: .color(Theme.lime.opacity(0.08 + 0.8 * t)))
                }
            }
            for region in FrequencyOccupancy.regions {
                guard let index = bands.firstIndex(where: { $0 >= region.low }) else { continue }
                let xx = left + CGFloat(index) * cell
                var line = Path()
                line.move(to: CGPoint(x: xx, y: 0))
                line.addLine(to: CGPoint(x: xx, y: size.height - 14))
                context.stroke(line, with: .color(Theme.separator), lineWidth: 0.5)
                context.draw(label(region.name), at: CGPoint(x: xx + 2, y: size.height - 1), anchor: .bottomLeading)
            }
        }
        .background(Theme.background)
    }
}
