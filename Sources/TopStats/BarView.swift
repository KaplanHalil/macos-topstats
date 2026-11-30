import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case cpu, gpu, memory, network
    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "Memory"
        case .network: return "Network"
        }
    }

    var heading: String {
        switch self {
        case .cpu: return "Processor"
        case .gpu: return "Graphics"
        case .memory: return "Memory"
        case .network: return "Network"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "rectangle.3.group"
        case .memory: return "memorychip"
        case .network: return "network"
        }
    }
}

struct SegmentFramesKey: PreferenceKey {
    static var defaultValue: [Tab: CGRect] = [:]
    static func reduce(value: inout [Tab: CGRect], nextValue: () -> [Tab: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct BarWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The menu bar strip: label + meter + value for each metric, in the
/// system menu bar font and colours.
struct BarView: View {
    @ObservedObject var sampler: Sampler
    @ObservedObject var state: PanelState
    var onWidth: (CGFloat) -> Void = { _ in }
    var onFrames: ([Tab: CGRect]) -> Void = { _ in }

    @AppStorage(Settings.showCPUValue) private var showCPUValue = true
    @AppStorage(Settings.showGPU) private var showGPU = true
    @AppStorage(Settings.showGPUValue) private var showGPUValue = true
    @AppStorage(Settings.showRAMValue) private var showRAMValue = true
    @AppStorage(Settings.showNetwork) private var showNetwork = true
    @AppStorage(Settings.cpuStyle) private var cpuStyle = CPUStyle.cores.rawValue

    var body: some View {
        HStack(spacing: 2) {
            segment(.cpu) {
                label("CPU")
                if cpuStyle == CPUStyle.meter.rawValue {
                    VerticalMeter(segments: zip(sampler.coreGroups, sampler.clusterShares()).map {
                        Segment(value: $1, color: Palette.core($0.kind))
                    })
                } else {
                    CoreBars(groups: sampler.coreGroups, cores: sampler.cores)
                }
                if showCPUValue { value(Fmt.percent(sampler.cpu.total), width: 30) }
            }

            if showGPU, let gpu = sampler.gpu {
                segment(.gpu) {
                    label("GPU")
                    VerticalMeter(segments: [Segment(value: gpu.device, color: Palette.gpu)])
                    if showGPUValue { value(Fmt.percent(gpu.device), width: 30) }
                }
            }

            segment(.memory) {
                label("RAM")
                VerticalMeter(segments: [Segment(value: sampler.memory.percent, color: Palette.pressure(sampler.memory.pressureLevel))])
                if showRAMValue { value(Fmt.gibPair(sampler.memory.used, sampler.memory.total), width: 46) }
            }

            if showNetwork {
                segment(.network) {
                    label("NET")
                    VStack(alignment: .leading, spacing: -2) {
                        rateLine("arrow.down", Fmt.compactRate(sampler.net.receivedRate), Palette.received)
                        rateLine("arrow.up", Fmt.compactRate(sampler.net.sentRate), Palette.sent)
                    }
                    .frame(width: 40, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 2)
        .fixedSize()
        .frame(height: 22)
        .coordinateSpace(name: "bar")
        .background(GeometryReader { Color.clear.preference(key: BarWidthKey.self, value: $0.size.width) })
        .onPreferenceChange(SegmentFramesKey.self) { onFrames($0) }
        .onPreferenceChange(BarWidthKey.self) { onWidth($0) }
    }

    private func segment<Content: View>(_ tab: Tab, @ViewBuilder content: () -> Content) -> some View {
        let active = state.isOpen && state.tab == tab
        return HStack(spacing: 4) { content() }
            .padding(.horizontal, 5)
            .frame(height: 22)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(active ? 0.16 : 0))
            )
            .background(GeometryReader { proxy in
                Color.clear.preference(key: SegmentFramesKey.self, value: [tab: proxy.frame(in: .named("bar"))])
            })
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .tracking(0.3)
            .foregroundStyle(.secondary)
    }

    private func value(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .lineLimit(1)
            .frame(width: width, alignment: .trailing)
    }

    private func rateLine(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: 7, weight: .heavy))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
        }
    }
}
