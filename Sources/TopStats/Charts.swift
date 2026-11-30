import SwiftUI

enum Palette {
    // Activity Monitor's system / user colours, kept for the CPU details.
    static let user = Color(nsColor: .systemBlue)
    static let system = Color(nsColor: .systemRed)
    static let gpu = Color(nsColor: .systemPink)
    static let received = Color(nsColor: .systemBlue)
    static let sent = Color(nsColor: .systemRed)

    /// One colour per core cluster: Super orange, Performance purple,
    /// Efficiency turquoise.
    static func core(_ kind: CoreKind) -> Color {
        switch kind {
        case .superCore: return Color(nsColor: .systemOrange)
        case .performance: return Color(nsColor: .systemPurple)
        case .efficiency: return Color(nsColor: .systemTeal)
        case .other: return Color(nsColor: .systemBlue)
        }
    }

    static func pressure(_ level: PressureLevel) -> Color {
        switch level {
        case .normal: return Color(nsColor: .systemGreen)
        case .warning: return Color(nsColor: .systemYellow)
        case .critical: return Color(nsColor: .systemRed)
        }
    }
}

struct Segment {
    var value: Double // percent
    var color: Color
}

private func clampPercent(_ value: Double) -> CGFloat { CGFloat(max(0, min(100, value))) / 100 }

private struct TimeAxis: View {
    var start = "2 minutes ago"
    var body: some View {
        HStack {
            Text(start)
            Spacer()
            Text("now")
        }
        .font(.system(size: 9.5))
        .foregroundStyle(.tertiary)
    }
}

private func drawGrid(_ context: GraphicsContext, _ size: CGSize, fractions: [CGFloat] = [0.25, 0.5, 0.75]) {
    let grid = Path { path in
        for fraction in fractions {
            let y = (size.height * fraction).rounded() + 0.5
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
        }
    }
    context.stroke(grid, with: .color(.primary.opacity(0.07)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
}

/// History, newest on the right. `.area` draws smooth stacked layers with a
/// soft gradient; `.bars` draws one column per sample so every column can
/// have its own colour (used for memory pressure).
struct HistoryChart: View {
    enum Style { case area, bars }

    var columns: [[Segment]]
    var style: Style = .area
    var capacity = Sampler.historyLimit
    var height: CGFloat = 70

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                drawGrid(context, size)
                switch style {
                case .bars: drawBars(context, size)
                case .area: drawAreas(context, size)
                }
            }
            .frame(height: height)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            TimeAxis()
        }
    }

    private func drawBars(_ context: GraphicsContext, _ size: CGSize) {
        let slot = size.width / CGFloat(capacity)
        let start = capacity - columns.count
        for (index, column) in columns.enumerated() {
            let x = CGFloat(start + index) * slot
            var top = size.height
            for segment in column {
                let h = size.height * clampPercent(segment.value)
                guard h > 0 else { continue }
                let rect = CGRect(x: x + 0.2, y: top - h, width: max(0.6, slot - 0.6), height: h)
                context.fill(Path(roundedRect: rect, cornerRadius: min(1, slot / 3)), with: .color(segment.color))
                top -= h
            }
        }
    }

    private func drawAreas(_ context: GraphicsContext, _ size: CGSize) {
        guard columns.count > 1, let colors = columns.last?.map(\.color) else { return }
        let slot = size.width / CGFloat(capacity - 1)
        let start = capacity - columns.count
        let xs = columns.indices.map { CGFloat(start + $0) * slot }
        var lower = [CGFloat](repeating: size.height, count: columns.count)

        for (layer, color) in colors.enumerated() {
            var upper = lower
            for index in columns.indices {
                let value = layer < columns[index].count ? columns[index][layer].value : 0
                upper[index] = lower[index] - (size.height - 1) * clampPercent(value)
            }
            var area = Path()
            area.move(to: CGPoint(x: xs[0], y: upper[0]))
            for index in 1..<xs.count { area.addLine(to: CGPoint(x: xs[index], y: upper[index])) }
            for index in xs.indices.reversed() { area.addLine(to: CGPoint(x: xs[index], y: lower[index])) }
            area.closeSubpath()
            context.fill(area, with: .linearGradient(
                Gradient(colors: [color.opacity(0.55), color.opacity(0.22)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))

            var line = Path()
            line.move(to: CGPoint(x: xs[0], y: upper[0]))
            for index in 1..<xs.count { line.addLine(to: CGPoint(x: xs[index], y: upper[index])) }
            context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
            lower = upper
        }
    }
}

/// Received above the axis, sent below, auto-scaled to the busiest second.
struct MirrorChart: View {
    var points: [NetPoint]
    var capacity = Sampler.historyLimit
    var height: CGFloat = 80
    var span = "2 minutes ago"

    var body: some View {
        let peak = max(1024, points.map { max($0.received, $0.sent) }.max() ?? 0)
        VStack(spacing: 4) {
            Canvas { context, size in
                let mid = (size.height / 2).rounded()
                context.fill(Path(CGRect(x: 0, y: mid - 0.25, width: size.width, height: 0.5)), with: .color(.primary.opacity(0.2)))
                guard points.count > 1 else { return }
                let slot = size.width / CGFloat(capacity - 1)
                let start = capacity - points.count
                let half = mid - 3
                let xs = points.indices.map { CGFloat(start + $0) * slot }

                func layer(_ values: [Double], _ sign: CGFloat, _ color: Color) {
                    let ys = values.map { mid - sign * half * CGFloat($0 / peak) }
                    var area = Path()
                    area.move(to: CGPoint(x: xs[0], y: mid))
                    for index in xs.indices { area.addLine(to: CGPoint(x: xs[index], y: ys[index])) }
                    area.addLine(to: CGPoint(x: xs[xs.count - 1], y: mid))
                    area.closeSubpath()
                    context.fill(area, with: .linearGradient(
                        Gradient(colors: [color.opacity(0.5), color.opacity(0.12)]),
                        startPoint: CGPoint(x: 0, y: mid - sign * half), endPoint: CGPoint(x: 0, y: mid)))
                    var line = Path()
                    line.move(to: CGPoint(x: xs[0], y: ys[0]))
                    for index in 1..<xs.count { line.addLine(to: CGPoint(x: xs[index], y: ys[index])) }
                    context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                }
                layer(points.map(\.received), 1, Palette.received)
                layer(points.map(\.sent), -1, Palette.sent)
            }
            .frame(height: height)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Text("peak \(Fmt.rate(peak))")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(5)
            }
            TimeAxis(start: span)
        }
    }
}

/// Menu bar core meter: one thin track per core, filled with its cluster's
/// colour, with a small gap between clusters.
struct CoreBars: View {
    var groups: [CoreGroup]
    var cores: [CoreLoad]
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 1
    var groupSpacing: CGFloat = 3
    var height: CGFloat = 14

    static func width(groups: [CoreGroup], barWidth: CGFloat = 3, spacing: CGFloat = 1, groupSpacing: CGFloat = 3) -> CGFloat {
        let count = groups.reduce(0) { $0 + $1.cores.count }
        let gaps = CGFloat(max(0, count - groups.count)) * spacing
        return CGFloat(count) * barWidth + gaps + CGFloat(max(0, groups.count - 1)) * groupSpacing
    }

    var body: some View {
        Canvas { context, size in
            var x: CGFloat = 0
            let radius = min(1, barWidth / 2)
            for (groupIndex, group) in groups.enumerated() {
                if groupIndex > 0 { x += groupSpacing - spacing }
                let color = Palette.core(group.kind)
                for core in group.cores {
                    let load = core < cores.count ? cores[core].total : 0
                    let track = CGRect(x: x, y: 0, width: barWidth, height: size.height)
                    context.fill(Path(roundedRect: track, cornerRadius: radius), with: .color(.primary.opacity(0.16)))
                    let h = size.height * clampPercent(load)
                    if h > 0 {
                        context.drawLayer { layer in
                            layer.clip(to: Path(roundedRect: track, cornerRadius: radius))
                            layer.fill(Path(CGRect(x: x, y: size.height - h, width: barWidth, height: h)), with: .color(color))
                        }
                    }
                    x += barWidth + spacing
                }
            }
        }
        .frame(width: Self.width(groups: groups, barWidth: barWidth, spacing: spacing, groupSpacing: groupSpacing), height: height)
    }
}

/// Panel core bar: a soft, rounded column with a gradient fill.
struct CoreColumn: View {
    var load: Double
    var color: Color
    var width: CGFloat
    var height: CGFloat = 46

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(7, width / 2.6), style: .continuous)
        VStack(spacing: 4) {
            ZStack(alignment: .bottom) {
                shape.fill(color.opacity(0.13))
                Rectangle()
                    .fill(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.65)], startPoint: .top, endPoint: .bottom))
                    .frame(height: height * clampPercent(load))
            }
            .frame(width: width, height: height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(color.opacity(0.25), lineWidth: 0.5))
            .animation(.easeOut(duration: 0.35), value: load)

            Text("\(Int(load.rounded()))")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

/// A single vertical meter made of stacked segments.
struct VerticalMeter: View {
    var segments: [Segment]
    var width: CGFloat = 5
    var height: CGFloat = 14

    var body: some View {
        Canvas { context, size in
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 1.5)
            context.fill(track, with: .color(.primary.opacity(0.16)))
            context.clip(to: track)
            var top = size.height
            for segment in segments {
                let h = size.height * clampPercent(segment.value)
                context.fill(Path(CGRect(x: 0, y: top - h, width: size.width, height: h)), with: .color(segment.color))
                top -= h
            }
        }
        .frame(width: width, height: height)
    }
}

/// Horizontal capacity bar used in the panel.
struct CapacityBar: View {
    var segments: [Segment]
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    Rectangle()
                        .fill(LinearGradient(colors: [segment.color.opacity(0.8), segment.color], startPoint: .leading, endPoint: .trailing))
                        .frame(width: proxy.size.width * clampPercent(segment.value))
                }
                Spacer(minLength: 0)
            }
            .background(Color.primary.opacity(0.09))
            .clipShape(Capsule())
            .animation(.easeOut(duration: 0.3), value: segments.map(\.value))
        }
        .frame(height: height)
    }
}

/// Circular gauge in the style of the Battery / Activity widgets.
struct RingGauge: View {
    var value: Double
    var color: Color
    var title: String
    var caption: String?
    var diameter: CGFloat = 66
    var lineWidth: CGFloat = 7

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(color.opacity(0.15), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: clampPercent(value))
                    .stroke(
                        AngularGradient(colors: [color.opacity(0.65), color], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(max(1, 360 * Double(clampPercent(value))))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(Fmt.percent(value))
                        .font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
                    if let caption {
                        Text(caption).font(.system(size: 8.5)).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: diameter, height: diameter)
            .animation(.easeOut(duration: 0.4), value: value)
            Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
