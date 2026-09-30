// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

private func axisLabel(_ text: String, _ color: Color = Theme.faint) -> Text {
    Text(text).font(Theme.mono(8.5)).foregroundStyle(color)
}

private func niceStep(_ span: Double, targetTicks: Double) -> Double {
    let raw = span / targetTicks
    for step in [1.0, 2, 5, 10, 15, 30, 60, 120, 300, 600] where step >= raw { return step }
    return 900
}

struct TimelineLanes: OptionSet {
    let rawValue: Int
    static let vibrato = TimelineLanes(rawValue: 1)
    static let register = TimelineLanes(rawValue: 2)
    static let events = TimelineLanes(rawValue: 4)
    static let onsets = TimelineLanes(rawValue: 8)
    static let vocal: TimelineLanes = [.vibrato, .register, .events]
}

struct PerformanceTimeline: View {
    let points: [PitchPoint]
    let events: [VocalEvent]
    var onsets: [Double] = []
    var lanes: TimelineLanes = .vocal
    @Binding var cursor: Double?
    var onEvent: ((VocalEvent) -> Void)?

    private var pitchBounds: (Double, Double) {
        let midi = points.filter { $0.f0 > 0 && $0.confidence >= 0.8 }.map { MusicMath.midi(Double($0.f0)) }.sorted()
        guard midi.count >= 10 else { return (MusicMath.midi(80), MusicMath.midi(800)) }
        var lo = MusicMath.percentile(midi, 0.01) - 3
        var hi = MusicMath.percentile(midi, 0.99) + 3
        if hi - lo < 14 {
            let mid = (hi + lo) / 2
            lo = mid - 7
            hi = mid + 7
        }
        return (lo, hi)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let left: CGFloat = 44
            let right: CGFloat = 8
            let duration = max(points.last?.time ?? 1, 1)
            let width = size.width - left - right
            let bounds = pitchBounds
            let laneCount = CGFloat([TimelineLanes.vibrato, .register, .events, .onsets].filter { lanes.contains($0) }.count)
            let axisHeight: CGFloat = 16
            let thin: CGFloat = 12
            let dynamicsHeight = size.height * 0.16
            let pitchHeight = size.height - axisHeight - dynamicsHeight - laneCount * (thin + 6) - 18
            Canvas { context, _ in
                let pitchRect = CGRect(x: left, y: 4, width: width, height: pitchHeight)
                var y0 = pitchRect.maxY + 8
                func x(_ t: Double) -> CGFloat { left + CGFloat(t / duration) * width }
                func py(_ midi: Double) -> CGFloat {
                    let v = (midi - bounds.0) / (bounds.1 - bounds.0)
                    return pitchRect.maxY - CGFloat(min(1, max(0, v))) * pitchRect.height
                }
                context.fill(Path(pitchRect), with: .color(Theme.background))
                var octave = (bounds.0 / 12).rounded(.up) * 12
                while octave < bounds.1 {
                    var line = Path()
                    line.move(to: CGPoint(x: left, y: py(octave)))
                    line.addLine(to: CGPoint(x: left + width, y: py(octave)))
                    context.stroke(line, with: .color(Theme.grid), lineWidth: 0.5)
                    octave += 12
                }
                var tick = (bounds.0 / 6).rounded(.up) * 6
                while tick < bounds.1 {
                    context.draw(axisLabel(MusicMath.noteName(MusicMath.hz(midi: tick))), at: CGPoint(x: left - 5, y: py(tick)), anchor: .trailing)
                    tick += 6
                }
                context.draw(axisLabel("F0"), at: CGPoint(x: 2, y: pitchRect.minY), anchor: .topLeading)

                var strong = Path()
                var weak = Path()
                for p in points where p.f0 > 0 {
                    let rect = CGRect(x: x(p.time) - 0.8, y: py(MusicMath.midi(Double(p.f0))) - 0.8, width: 1.6, height: 1.6)
                    if p.confidence >= 0.9 { strong.addRect(rect) } else { weak.addRect(rect) }
                }
                context.fill(weak, with: .color(Theme.lime.opacity(0.35)))
                context.fill(strong, with: .color(Theme.lime))

                if lanes.contains(.vibrato) {
                    context.draw(axisLabel("VIBRATO"), at: CGPoint(x: 2, y: y0 + thin / 2), anchor: .leading)
                    context.fill(Path(CGRect(x: left, y: y0, width: width, height: thin)), with: .color(Theme.background))
                    var bars = Path()
                    for p in points where p.vibrato {
                        bars.addRect(CGRect(x: x(p.time) - 0.5, y: y0 + 2, width: 1, height: thin - 4))
                    }
                    context.fill(bars, with: .color(Theme.value.opacity(0.75)))
                    y0 += thin + 6
                }

                let dynamicsRect = CGRect(x: left, y: y0, width: width, height: dynamicsHeight)
                context.fill(Path(dynamicsRect), with: .color(Theme.background))
                context.draw(axisLabel("LEVEL"), at: CGPoint(x: 2, y: dynamicsRect.midY), anchor: .leading)
                let top = points.map(\.level).max() ?? 0
                var area = Path()
                area.move(to: CGPoint(x: left, y: dynamicsRect.maxY))
                for p in points {
                    let norm = max(0, min(1, (p.level - (top - 48)) / 48))
                    area.addLine(to: CGPoint(x: x(p.time), y: dynamicsRect.maxY - CGFloat(norm) * dynamicsRect.height))
                }
                area.addLine(to: CGPoint(x: left + width, y: dynamicsRect.maxY))
                area.closeSubpath()
                context.fill(area, with: .color(Theme.faint.opacity(0.8)))
                context.draw(axisLabel(String(format: "%.0f dBFS", top)), at: CGPoint(x: left + 3, y: dynamicsRect.minY + 1), anchor: .topLeading)
                context.draw(axisLabel(String(format: "%.0f", top - 48)), at: CGPoint(x: left + 3, y: dynamicsRect.maxY - 1), anchor: .bottomLeading)
                y0 = dynamicsRect.maxY + 6

                if lanes.contains(.register) {
                    context.draw(axisLabel("REGISTER"), at: CGPoint(x: 2, y: y0 + thin / 2), anchor: .leading)
                    context.fill(Path(CGRect(x: left, y: y0, width: width, height: thin)), with: .color(Theme.background))
                    for p in points {
                        guard let r = p.register else { continue }
                        let shade: Double
                        switch r {
                        case .chest: shade = 0.85
                        case .mixed: shade = 0.6
                        case .head: shade = 0.42
                        case .falsetto: shade = 0.28
                        case .breathy: shade = 0.18
                        case .speech: shade = 0.1
                        }
                        context.fill(Path(CGRect(x: x(p.time) - 0.5, y: y0 + 2, width: 1, height: thin - 4)), with: .color(Theme.value.opacity(shade)))
                    }
                    y0 += thin + 6
                }

                if lanes.contains(.onsets) {
                    context.draw(axisLabel("ONSETS"), at: CGPoint(x: 2, y: y0 + thin / 2), anchor: .leading)
                    context.fill(Path(CGRect(x: left, y: y0, width: width, height: thin)), with: .color(Theme.background))
                    var ticks = Path()
                    for t in onsets where t <= duration {
                        ticks.addRect(CGRect(x: x(t) - 0.4, y: y0 + 2, width: 0.8, height: thin - 4))
                    }
                    context.fill(ticks, with: .color(Theme.value.opacity(0.7)))
                    y0 += thin + 6
                }

                if lanes.contains(.events) {
                    context.draw(axisLabel("EVENTS"), at: CGPoint(x: 2, y: y0 + thin / 2), anchor: .leading)
                    context.fill(Path(CGRect(x: left, y: y0, width: width, height: thin)), with: .color(Theme.background))
                    for event in events {
                        let w = max(1.5, CGFloat(event.duration / duration) * width)
                        context.fill(Path(CGRect(x: x(event.time), y: y0 + 1, width: w, height: thin - 2)), with: .color(Theme.amber.opacity(0.85)))
                    }
                    y0 += thin + 6
                }

                let step = niceStep(duration, targetTicks: 8)
                var t = 0.0
                while t <= duration {
                    var line = Path()
                    line.move(to: CGPoint(x: x(t), y: y0 - 4))
                    line.addLine(to: CGPoint(x: x(t), y: y0))
                    context.stroke(line, with: .color(Theme.faint), lineWidth: 0.5)
                    context.draw(axisLabel(Fmt.trackTime(t) ?? ""), at: CGPoint(x: x(t), y: y0 + 1), anchor: .top)
                    t += step
                }

                if let cursor {
                    var line = Path()
                    line.move(to: CGPoint(x: x(cursor), y: 0))
                    line.addLine(to: CGPoint(x: x(cursor), y: y0))
                    context.stroke(line, with: .color(Theme.value), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { value in
                let t = max(0, min(duration, Double((value.location.x - left) / width) * duration))
                cursor = t
                if let hit = events.first(where: { t >= $0.time - duration * 0.004 && t <= $0.time + max($0.duration, duration * 0.004) }) {
                    onEvent?(hit)
                }
            })
        }
        .background(Theme.panel)
    }
}

struct PitchTrajectory: View {
    let points: [PitchPoint]
    let emptyText: String

    var body: some View {
        Canvas { context, size in
            let voiced = points.filter { $0.f0 > 0 }
            guard let first = points.first?.time, let last = points.last?.time, !voiced.isEmpty else {
                context.draw(axisLabel(emptyText), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let span = max(last - first, 0.5)
            let cents = voiced.map { 1200 * log2(Double($0.f0) / 440) }
            let center = cents.sorted()[cents.count / 2]
            let deviations = cents.map { abs($0 - center) }.sorted()
            let halfRange = min(600, max(150, MusicMath.percentile(deviations, 0.9) * 1.2))
            func y(_ c: Double) -> CGFloat { size.height / 2 - CGFloat((c - center) / halfRange) * (size.height / 2 - 6) }
            for offset in [-100.0, 0, 100] {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(center + offset)))
                line.addLine(to: CGPoint(x: size.width, y: y(center + offset)))
                context.stroke(line, with: .color(offset == 0 ? Theme.faint : Theme.grid), lineWidth: 0.5)
            }
            context.draw(axisLabel("+100 ¢"), at: CGPoint(x: 3, y: y(center + 100)), anchor: .bottomLeading)
            var path = Path()
            var drawing = false
            var previous = first
            for (i, p) in voiced.enumerated() {
                let point = CGPoint(x: CGFloat((p.time - first) / span) * size.width, y: y(cents[i]))
                if drawing && p.time - previous < 0.05 { path.addLine(to: point) } else { path.move(to: point); drawing = true }
                previous = p.time
            }
            context.stroke(path, with: .color(Theme.lime), lineWidth: 1)
            context.draw(axisLabel("\(MusicMath.noteName(440 * pow(2, center / 1200))) · ±\(Int(halfRange)) ¢"), at: CGPoint(x: size.width - 3, y: size.height - 2), anchor: .bottomTrailing)
        }
        .background(Theme.background)
    }
}

struct HarmonicBars: View {
    let levels: [Double]
    static let top = 12.0
    static let floor = -48.0

    var body: some View {
        Canvas { context, size in
            let left: CGFloat = 30
            let bottom: CGFloat = 14
            let height = size.height - bottom
            let slot = (size.width - left) / CGFloat(max(levels.count, 1))
            func y(_ db: Double) -> CGFloat {
                let v = (min(HarmonicBars.top, max(HarmonicBars.floor, db)) - HarmonicBars.floor) / (HarmonicBars.top - HarmonicBars.floor)
                return height - CGFloat(v) * height
            }
            for db in stride(from: HarmonicBars.top, through: HarmonicBars.floor, by: -12) {
                var line = Path()
                line.move(to: CGPoint(x: left, y: y(db)))
                line.addLine(to: CGPoint(x: size.width, y: y(db)))
                context.stroke(line, with: .color(db == 0 ? Theme.faint : Theme.grid), lineWidth: 0.5)
                context.draw(axisLabel(String(format: "%+.0f", db)), at: CGPoint(x: left - 4, y: y(db)), anchor: .trailing)
            }
            for (h, level) in levels.enumerated() {
                let cx = left + slot * (CGFloat(h) + 0.5)
                let top = y(level)
                let base = y(HarmonicBars.floor)
                context.fill(Path(CGRect(x: cx - slot * 0.22, y: top, width: slot * 0.44, height: max(1, base - top))), with: .color(h == 0 ? Theme.lime : Theme.value.opacity(0.7)))
                context.draw(axisLabel(h == 0 ? "F0" : "H\(h + 1)"), at: CGPoint(x: cx, y: size.height), anchor: .bottom)
            }
        }
        .background(Theme.background)
        .help(HarmonicProfile.reference)
    }
}

struct BandSpectrum: View {
    let bands: [Double]
    let levels: [Float]

    var body: some View {
        Canvas { context, size in
            guard !bands.isEmpty, !levels.isEmpty else {
                context.draw(axisLabel("Gathering spectrum"), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let left: CGFloat = 26
            let bottom: CGFloat = 14
            let height = size.height - bottom
            let slot = (size.width - left) / CGFloat(bands.count)
            for db in [0, -20, -40, -60] {
                let yy = height * CGFloat(-db) / 60
                var line = Path()
                line.move(to: CGPoint(x: left, y: yy))
                line.addLine(to: CGPoint(x: size.width, y: yy))
                context.stroke(line, with: .color(Theme.grid), lineWidth: 0.5)
                context.draw(axisLabel("\(db)"), at: CGPoint(x: left - 4, y: yy), anchor: .trailing)
            }
            for (i, level) in levels.enumerated() where i < bands.count {
                let v = CGFloat(max(0, min(1, (level + 60) / 60)))
                context.fill(Path(CGRect(x: left + CGFloat(i) * slot + 0.5, y: height - v * height, width: max(1, slot - 1), height: v * height)), with: .color(Theme.value.opacity(0.65)))
            }
            for hz in [50.0, 100, 250, 500, 1000, 2500, 5000, 10000] {
                guard let index = bands.firstIndex(where: { $0 >= hz * 0.95 }) else { continue }
                context.draw(axisLabel(Fmt.axisFrequency(hz)), at: CGPoint(x: left + (CGFloat(index) + 0.5) * slot, y: size.height), anchor: .bottom)
            }
        }
        .background(Theme.background)
    }
}

struct EnvelopePlot: View {
    let envelope: [Float]
    let step: Double
    var onsets: [Double] = []

    var body: some View {
        Canvas { context, size in
            guard envelope.count > 1 else {
                context.draw(axisLabel("Gathering level envelope"), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let left: CGFloat = 26
            let bottom: CGFloat = 12
            let height = size.height - bottom
            let duration = Double(envelope.count) * step
            let width = size.width - left
            for db in [0, -20, -40, -60] {
                let yy = height * CGFloat(-db) / 60
                var line = Path()
                line.move(to: CGPoint(x: left, y: yy))
                line.addLine(to: CGPoint(x: size.width, y: yy))
                context.stroke(line, with: .color(Theme.grid), lineWidth: 0.5)
                context.draw(axisLabel("\(db)"), at: CGPoint(x: left - 4, y: yy), anchor: .trailing)
            }
            var area = Path()
            area.move(to: CGPoint(x: left, y: height))
            for (i, v) in envelope.enumerated() {
                let norm = CGFloat(max(0, min(1, (v + 60) / 60)))
                area.addLine(to: CGPoint(x: left + CGFloat(Double(i) * step / duration) * width, y: height - norm * height))
            }
            area.addLine(to: CGPoint(x: size.width, y: height))
            area.closeSubpath()
            context.fill(area, with: .color(Theme.value.opacity(0.35)))
            var ticks = Path()
            for t in onsets where t <= duration {
                ticks.addRect(CGRect(x: left + CGFloat(t / duration) * width - 0.4, y: height + 2, width: 0.8, height: bottom - 3))
            }
            context.fill(ticks, with: .color(Theme.lime))
        }
        .background(Theme.background)
    }
}

struct PitchClassBars: View {
    let histogram: [Double]
    private let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    var body: some View {
        Canvas { context, size in
            guard histogram.count == 12, histogram.contains(where: { $0 > 0 }) else {
                context.draw(axisLabel("No confident bass notes yet"), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let peak = histogram.max() ?? 1
            let bottom: CGFloat = 14
            let height = size.height - bottom
            let slot = size.width / 12
            for (i, v) in histogram.enumerated() {
                let h = CGFloat(v / peak) * height
                context.fill(Path(CGRect(x: CGFloat(i) * slot + slot * 0.2, y: height - h, width: slot * 0.6, height: h)), with: .color(Theme.value.opacity(0.7)))
                context.draw(axisLabel(names[i]), at: CGPoint(x: (CGFloat(i) + 0.5) * slot, y: size.height), anchor: .bottom)
                if v > 0 {
                    context.draw(axisLabel(String(format: "%.0f", v * 100)), at: CGPoint(x: (CGFloat(i) + 0.5) * slot, y: height - h - 1), anchor: .bottom)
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
                context.draw(axisLabel("Gathering spectrum"), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let left: CGFloat = 64
            let rowHeight = (size.height - 16) / CGFloat(rows.count)
            let cell = (size.width - left) / CGFloat(bands.count)
            for (r, row) in rows.enumerated() {
                let y0 = CGFloat(r) * rowHeight
                context.draw(Text(row.stem.label).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Theme.label), at: CGPoint(x: 0, y: y0 + rowHeight / 2), anchor: .leading)
                for (i, level) in row.levels.enumerated() where i < bands.count {
                    let t = Double(max(0, min(1, (level + 40) / 40)))
                    guard t > 0.02 else { continue }
                    context.fill(Path(CGRect(x: left + CGFloat(i) * cell + 0.5, y: y0 + 1.5, width: cell - 1, height: rowHeight - 3)), with: .color(Theme.value.opacity(0.06 + 0.74 * t)))
                }
            }
            for region in FrequencyOccupancy.regions {
                guard let index = bands.firstIndex(where: { $0 >= region.low }) else { continue }
                let xx = left + CGFloat(index) * cell
                var line = Path()
                line.move(to: CGPoint(x: xx, y: 0))
                line.addLine(to: CGPoint(x: xx, y: size.height - 13))
                context.stroke(line, with: .color(Theme.separator), lineWidth: 0.5)
                context.draw(axisLabel(region.name), at: CGPoint(x: xx + 2, y: size.height - 1), anchor: .bottomLeading)
            }
        }
        .background(Theme.background)
    }
}
