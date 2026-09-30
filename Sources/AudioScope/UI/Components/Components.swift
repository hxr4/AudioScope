// Copyright © 2026 Harinarayanan R. All rights reserved.

import SwiftUI

struct SectionHeader: View {
    let title: String
    var detail: String?

    init(_ title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(Theme.header)
                .tracking(1.1)
                .foregroundStyle(Theme.label)
            Spacer(minLength: 4)
            if let detail {
                Text(detail)
                    .font(Theme.mono(9.5))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
            }
        }
        .padding(.bottom, 7)
    }
}

struct Hairline: View {
    var vertical = false

    var body: some View {
        Rectangle()
            .fill(Theme.separator)
            .frame(width: vertical ? 0.5 : nil, height: vertical ? nil : 0.5)
    }
}

struct Panel<Content: View>: View {
    let title: String
    var detail: String?
    let content: Content

    init(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title, detail: detail)
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.panel)
    }
}

struct Cell<Content: View>: View {
    let title: String
    var detail: String?
    let content: Content

    init(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title, detail: detail)
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.panel)
    }
}

struct SeamRow<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 1) {
            content
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SeamStack<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 1) {
            content
        }
        .background(Theme.separator)
    }
}

struct QuietLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 8.5, weight: .semibold))
            .tracking(0.9)
            .foregroundStyle(Theme.faint)
    }
}

struct ConfidenceTag: View {
    let confidence: Confidence
    var long = false

    var body: some View {
        Text(long ? confidence.label : confidence.short)
            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(Theme.color(confidence))
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.color(confidence).opacity(0.45), lineWidth: 0.5))
            .help(confidence.meaning)
    }
}

struct FieldRow: View {
    let field: Field
    var labelWidth: CGFloat = 112

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(field.label)
                .font(Theme.ui(11))
                .foregroundStyle(Theme.label)
                .frame(width: labelWidth, alignment: .leading)
            Text(field.value)
                .font(Theme.mono(11.5))
                .foregroundStyle(Theme.color(field.emphasis))
                .lineLimit(3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            ConfidenceTag(confidence: field.confidence)
        }
        .padding(.vertical, 2.5)
        .help(field.provenance.tooltip)
    }
}

struct FieldList: View {
    let fields: [Field]
    var labelWidth: CGFloat = 112

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(fields) { field in
                FieldRow(field: field, labelWidth: labelWidth)
            }
        }
    }
}

struct Metric: View {
    let label: String
    let value: String
    var color: Color = Theme.value
    var confidence: Confidence?
    var help: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(Theme.ui(10.5))
                .foregroundStyle(Theme.label)
            Spacer(minLength: 4)
            Text(value)
                .font(Theme.mono(12))
                .foregroundStyle(color)
                .monospacedDigit()
            if let confidence {
                ConfidenceTag(confidence: confidence)
            }
        }
        .padding(.vertical, 2)
        .help(help ?? "")
    }
}

struct StatusDot: View {
    let color: Color

    var body: some View {
        Circle().fill(color).frame(width: 6, height: 6)
    }
}

struct LevelBar: View {
    let value: Float
    var hold: Float = -.infinity
    var floor: Float = -60
    var height: CGFloat = 7

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let fraction = CGFloat(normalized(value))
            let holdFraction = CGFloat(normalized(hold))
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.raised)
                ForEach([-6, -12, -18, -24, -36, -48], id: \.self) { mark in
                    Rectangle()
                        .fill(Theme.background)
                        .frame(width: 1)
                        .offset(x: width * CGFloat(normalized(Float(mark))))
                }
                Rectangle()
                    .fill(Theme.levelColor(value))
                    .frame(width: max(0, width * fraction))
                if hold.isFinite {
                    Rectangle()
                        .fill(Theme.levelColor(hold))
                        .frame(width: 1.5)
                        .offset(x: max(0, width * holdFraction - 1.5))
                }
            }
        }
        .frame(height: height)
    }

    private func normalized(_ db: Float) -> Float {
        guard db.isFinite else { return 0 }
        return max(0, min(1, (db - floor) / -floor))
    }
}

struct ToolbarButton: View {
    let title: String
    var active = false
    var tint: Color = Theme.lime
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(active ? Theme.background : Theme.value)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(active ? tint : Theme.raised)
                .overlay(Rectangle().stroke(active ? tint : Theme.separator, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

struct SegmentPicker<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    Text(label(option))
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(selection == option ? Theme.background : Theme.label)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(selection == option ? Theme.lime : Theme.raised)
                }
                .buttonStyle(.plain)
            }
        }
        .overlay(Rectangle().stroke(Theme.separator, lineWidth: 0.5))
    }
}

struct EmptyNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.ui(11))
            .foregroundStyle(Theme.unknown)
            .padding(.vertical, 4)
    }
}
