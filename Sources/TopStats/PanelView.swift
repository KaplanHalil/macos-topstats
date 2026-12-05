import SwiftUI

@MainActor
final class PanelState: ObservableObject {
    @Published var tab: Tab = .cpu
    @Published var showingSettings = false
    @Published var isOpen = false
}

struct PanelActions {
    var openActivityMonitor: () -> Void
    var quit: () -> Void
}

struct PanelView: View {
    @ObservedObject var sampler: Sampler
    @ObservedObject var state: PanelState
    var actions: PanelActions

    @AppStorage(Settings.showGPU) private var showGPU = true
    @AppStorage(Settings.showNetwork) private var showNetwork = true

    var tabs: [Tab] {
        Tab.allCases.filter { tab in
            switch tab {
            case .gpu: return showGPU && sampler.gpu != nil
            case .network: return showNetwork
            default: return true
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if state.showingSettings {
                SettingsView(state: state)
            } else {
                header
                Picker("", selection: $state.tab) {
                    ForEach(tabs) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch state.tab {
                case .cpu: CPUPane(sampler: sampler)
                case .gpu: GPUPane(sampler: sampler)
                case .memory: MemoryPane(sampler: sampler)
                case .network: NetworkPane(sampler: sampler)
                }
            }

            Divider().padding(.horizontal, -14)
            footer
        }
        .padding(14)
        .frame(width: 340)
        .onChange(of: tabs) { _, available in
            if !available.contains(state.tab) { state.tab = .cpu }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: state.tab.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(headerTint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(state.tab.heading).font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(headline)
                .font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                .contentTransition(.numericText())
        }
    }

    private var headerTint: Color {
        switch state.tab {
        case .cpu: return Palette.core(.performance)
        case .gpu: return Palette.gpu
        case .memory: return Palette.pressure(sampler.memory.pressureLevel)
        case .network: return Color(nsColor: .systemIndigo)
        }
    }

    private var subtitle: String {
        switch state.tab {
        case .cpu: return "\(sampler.chipName) · \(sampler.logicalCores) cores"
        case .gpu:
            guard let gpu = sampler.gpu else { return "" }
            return gpu.cores > 0 ? "\(gpu.name) · \(gpu.cores)-core GPU" : gpu.name
        case .memory: return "\(Fmt.bytes(sampler.memory.total, digits: 0)) unified memory"
        case .network:
            guard let name = sampler.net.interface else { return "Not connected" }
            return "\(NetProbe.displayName(for: name)) (\(name))"
        }
    }

    private var headline: String {
        switch state.tab {
        case .cpu: return Fmt.percent(sampler.cpu.total)
        case .gpu: return Fmt.percent(sampler.gpu?.device ?? 0)
        case .memory: return Fmt.percent(sampler.memory.percent)
        case .network: return Fmt.rate(sampler.net.receivedRate)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Uptime").font(.system(size: 10)).foregroundStyle(.secondary)
                Text(Fmt.uptime(sampler.uptime)).font(.system(size: 11, weight: .medium))
            }
            Spacer()
            FooterButton(symbol: "gauge.with.dots.needle.67percent", help: "Open Activity Monitor", action: actions.openActivityMonitor)
            FooterButton(symbol: state.showingSettings ? "chevron.backward" : "gearshape",
                         help: state.showingSettings ? "Back" : "Settings (S)") {
                withAnimation(.snappy(duration: 0.2)) { state.showingSettings.toggle() }
            }
            FooterButton(symbol: "power", help: "Quit TopStats", action: actions.quit)
        }
    }
}

// MARK: - Building blocks

struct Card<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if title != nil || trailing != nil {
                HStack {
                    if let title {
                        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let trailing {
                        Text(trailing).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                    }
                }
            }
            content
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }
}

struct LegendStat: View {
    var title: String
    var value: String
    var color: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                if let color {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8)
                }
                Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InfoRow: View {
    var title: String
    var value: String
    var color: Color?

    var body: some View {
        HStack(spacing: 6) {
            if let color {
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8)
            }
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).monospacedDigit()
        }
        .font(.system(size: 11.5))
    }
}

struct MeterRow: View {
    var title: String
    var value: Double
    var detail: String?
    var color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                if let detail { Text(detail).foregroundStyle(.secondary) }
                Text(Fmt.percent(value)).fontWeight(.semibold).frame(minWidth: 34, alignment: .trailing)
            }
            .font(.system(size: 11.5).monospacedDigit())
            CapacityBar(segments: [Segment(value: value, color: color)])
        }
    }
}

struct ProcessList: View {
    var title: String
    var entries: [ProcEntry]
    var tint: Color
    var format: (Double) -> String

    var body: some View {
        Card(title: title) {
            if entries.isEmpty {
                Text("Measuring…").font(.system(size: 11.5)).foregroundStyle(.tertiary)
            } else {
                let top = max(entries.map(\.value).max() ?? 1, 0.0001)
                VStack(spacing: 7) {
                    ForEach(entries) { entry in
                        HStack(spacing: 9) {
                            Image(nsImage: entry.icon).resizable().frame(width: 20, height: 20)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(entry.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    Text(format(entry.value)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                .font(.system(size: 12))
                                CapacityBar(segments: [Segment(value: 100 * entry.value / top, color: tint.opacity(0.8))], height: 3)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A tiny observable box. The Command Line Tools ship without the SwiftUI
/// macro plugin, so `@State` is avoided to keep the build Xcode-free.
@MainActor
final class Flag: ObservableObject {
    @Published var value: Bool
    init(_ value: Bool = false) { self.value = value }
}

struct FooterButton: View {
    var symbol: String
    var help: String
    var action: () -> Void
    @StateObject private var hover = Flag()

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.primary.opacity(hover.value ? 0.14 : 0.07)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hover.value = $0 }
    }
}

// MARK: - Panes

struct CPUPane: View {
    @ObservedObject var sampler: Sampler

    var body: some View {
        VStack(spacing: 10) {
            Card(title: "CPU Load", trailing: "by cluster") {
                HStack {
                    ForEach(sampler.coreGroups) { group in
                        LegendStat(title: group.name, value: Fmt.percent(sampler.average(group)), color: Palette.core(group.kind))
                    }
                }
                HistoryChart(columns: sampler.clusterHistory.map { shares in
                    zip(sampler.coreGroups, shares).map { Segment(value: $1, color: Palette.core($0.kind)) }
                })
            }

            Card(title: "Cores", trailing: "\(sampler.logicalCores) logical") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(sampler.coreGroups) { group in
                        let color = Palette.core(group.kind)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 5) {
                                Circle().fill(color).frame(width: 6, height: 6)
                                Text("\(group.name) Cores")
                                Spacer()
                                Text(Fmt.percent(sampler.average(group))).monospacedDigit()
                            }
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            HStack(spacing: coreSpacing) {
                                ForEach(group.cores, id: \.self) { core in
                                    CoreColumn(load: core < sampler.cores.count ? sampler.cores[core].total : 0,
                                               color: color, width: coreWidth)
                                }
                            }
                        }
                    }
                }
            }

            Card {
                VStack(spacing: 5) {
                    InfoRow(title: "System", value: Fmt.percent(sampler.cpu.system), color: Palette.system)
                    InfoRow(title: "User", value: Fmt.percent(sampler.cpu.user), color: Palette.user)
                    if sampler.loadAverage.count == 3 {
                        InfoRow(title: "Load average", value: sampler.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: "  "))
                    }
                    InfoRow(title: "Thermal state", value: Fmt.thermal(sampler.thermal))
                }
            }

            ProcessList(title: "Top Applications", entries: sampler.topCPU, tint: Palette.core(.performance)) {
                String(format: "%.1f%%", $0)
            }
        }
    }

    private let coreSpacing: CGFloat = 6

    /// Same column width in every cluster, sized so the largest cluster
    /// fills the card: 340 panel − 2×14 padding − 2×11 card padding.
    private var coreWidth: CGFloat {
        let widest = CGFloat(sampler.coreGroups.map(\.cores.count).max() ?? 1)
        let available: CGFloat = 340 - 28 - 22
        return max(8, min(40, (available - (widest - 1) * coreSpacing) / widest))
    }
}

struct GPUPane: View {
    @ObservedObject var sampler: Sampler

    var body: some View {
        let gpu = sampler.gpu
        VStack(spacing: 10) {
            Card {
                HStack(spacing: 0) {
                    RingGauge(value: gpu?.device ?? 0, color: Palette.gpu, title: "Utilization")
                    RingGauge(value: gpu?.renderer ?? 0, color: Color(nsColor: .systemOrange), title: "Renderer")
                    RingGauge(value: gpu?.tiler ?? 0, color: Color(nsColor: .systemTeal), title: "Tiler")
                }
                .padding(.vertical, 2)
            }
            Card(title: "GPU History") {
                HistoryChart(columns: sampler.gpuHistory.map { [Segment(value: $0, color: Palette.gpu)] })
            }
            Card {
                VStack(spacing: 5) {
                    InfoRow(title: "Memory in use", value: Fmt.bytes(gpu?.memoryInUse ?? 0))
                    InfoRow(title: "Memory allocated", value: Fmt.bytes(gpu?.memoryAllocated ?? 0))
                    if let cores = gpu?.cores, cores > 0 {
                        InfoRow(title: "GPU cores", value: "\(cores)")
                    }
                }
            }
        }
    }
}

struct MemoryPane: View {
    @ObservedObject var sampler: Sampler

    private static let appColor = Color(nsColor: .systemOrange)
    private static let wiredColor = Color(nsColor: .systemRed)
    private static let compressedColor = Color(nsColor: .systemPurple)
    private static let cachedColor = Color(nsColor: .systemGray)
    private static let swapColor = Color(nsColor: .systemTeal)

    var body: some View {
        let memory = sampler.memory
        let total = max(1, Double(memory.total))
        func share(_ value: UInt64) -> Double { 100 * Double(value) / total }
        return VStack(spacing: 10) {
            Card {
                HStack(spacing: 0) {
                    RingGauge(value: memory.percent, color: Color(nsColor: .systemBlue), title: "Memory Used",
                              caption: Fmt.bytes(memory.used))
                    RingGauge(value: memory.pressure, color: Palette.pressure(memory.pressureLevel), title: "Pressure",
                              caption: pressureText(memory.pressureLevel))
                    RingGauge(value: memory.swapPercent, color: Self.swapColor, title: "Swap",
                              caption: Fmt.bytes(memory.swapUsed))
                }
                .padding(.vertical, 2)
            }

            Card(title: "Memory Pressure") {
                HistoryChart(columns: sampler.memoryHistory.map {
                    [Segment(value: max($0.pressure, 1), color: Palette.pressure($0.level))]
                }, style: .bars, height: 46)
            }

            Card(title: "Memory Used", trailing: "\(Fmt.bytes(memory.used)) of \(Fmt.bytes(memory.total, digits: 0))") {
                CapacityBar(segments: [
                    Segment(value: share(memory.app), color: Self.appColor),
                    Segment(value: share(memory.wired), color: Self.wiredColor),
                    Segment(value: share(memory.compressed), color: Self.compressedColor),
                    Segment(value: share(memory.cached), color: Self.cachedColor),
                ], height: 9)
                VStack(spacing: 4) {
                    InfoRow(title: "App Memory", value: Fmt.bytes(memory.app), color: Self.appColor)
                    InfoRow(title: "Wired Memory", value: Fmt.bytes(memory.wired), color: Self.wiredColor)
                    InfoRow(title: "Compressed", value: Fmt.bytes(memory.compressed), color: Self.compressedColor)
                    InfoRow(title: "Cached Files", value: Fmt.bytes(memory.cached), color: Self.cachedColor)
                }
            }

            Card(title: "Swap", trailing: memory.swapTotal > 0
                 ? "\(Fmt.bytes(memory.swapUsed)) of \(Fmt.bytes(memory.swapTotal))"
                 : "Not in use") {
                CapacityBar(segments: [
                    Segment(value: memory.swapPercent, color: Self.swapColor),
                ], height: 9)
                VStack(spacing: 4) {
                    InfoRow(title: "Swap Used", value: Fmt.bytes(memory.swapUsed), color: Self.swapColor)
                    InfoRow(title: "Swap Free", value: Fmt.bytes(memory.swapTotal &- min(memory.swapUsed, memory.swapTotal)))
                    InfoRow(title: "Swap Size", value: Fmt.bytes(memory.swapTotal))
                }
            }

            ProcessList(title: "Top Applications", entries: sampler.topMemory, tint: Color(nsColor: .systemBlue)) {
                Fmt.bytes(UInt64(max(0, $0)))
            }
        }
    }

    private func pressureText(_ level: PressureLevel) -> String {
        switch level {
        case .normal: return "Normal"
        case .warning: return "Elevated"
        case .critical: return "Critical"
        }
    }
}

struct NetworkPane: View {
    @ObservedObject var sampler: Sampler
    @AppStorage(Settings.networkInterval) private var networkInterval = 3.0
    @AppStorage(Settings.interval) private var interval = 1.0

    private var networkSpan: String {
        let minutes = Int((Double(Sampler.historyLimit) * Settings.networkIntervalValue / 60).rounded())
        return "\(minutes) minutes ago"
    }

    var body: some View {
        let net = sampler.net
        VStack(spacing: 10) {
            Card {
                HStack {
                    LegendStat(title: "Received", value: Fmt.rate(net.receivedRate), color: Palette.received)
                    LegendStat(title: "Sent", value: Fmt.rate(net.sentRate), color: Palette.sent)
                }
                MirrorChart(points: sampler.netHistory, span: networkSpan)
            }
            Card(title: "Since Startup") {
                VStack(spacing: 5) {
                    InfoRow(title: "Data received", value: Fmt.decimalBytes(Double(net.receivedTotal)), color: Palette.received)
                    InfoRow(title: "Data sent", value: Fmt.decimalBytes(Double(net.sentTotal)), color: Palette.sent)
                }
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var state: PanelState

    @AppStorage(Settings.showCPUValue) private var showCPUValue = true
    @AppStorage(Settings.showGPU) private var showGPU = true
    @AppStorage(Settings.showGPUValue) private var showGPUValue = true
    @AppStorage(Settings.showRAMValue) private var showRAMValue = true
    @AppStorage(Settings.showNetwork) private var showNetwork = true
    @AppStorage(Settings.cpuStyle) private var cpuStyle = CPUStyle.cores.rawValue
    @AppStorage(Settings.interval) private var interval = 1.0
    @AppStorage(Settings.networkInterval) private var networkInterval = 3.0
    @StateObject private var launchAtLogin = Flag(LaunchAtLogin.isEnabled)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color(nsColor: .systemGray).gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("TopStats Settings").font(.system(size: 13, weight: .semibold))
                    Text("Version \(appVersion)").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            Card(title: "Menu Bar") {
                VStack(spacing: 6) {
                    toggle("CPU percentage", $showCPUValue)
                    toggle("GPU meter", $showGPU)
                    toggle("GPU percentage", $showGPUValue).disabled(!showGPU)
                    toggle("Memory used / total", $showRAMValue)
                    toggle("Network rates", $showNetwork)
                    HStack {
                        Text("CPU meter")
                        Spacer()
                        Picker("", selection: $cpuStyle) {
                            ForEach(CPUStyle.allCases) { Text($0.title).tag($0.rawValue) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                    }
                    .font(.system(size: 12))
                }
            }

            Card(title: "General") {
                VStack(spacing: 6) {
                    HStack {
                        Text("Update every")
                        Spacer()
                        Picker("", selection: $interval) {
                            Text("0.5 s").tag(0.5)
                            Text("1 s").tag(1.0)
                            Text("2 s").tag(2.0)
                            Text("5 s").tag(5.0)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .font(.system(size: 12))
                    HStack {
                        Text("Network every")
                        Spacer()
                        Picker("", selection: $networkInterval) {
                            Text("1 s").tag(1.0)
                            Text("2 s").tag(2.0)
                            Text("3 s").tag(3.0)
                            Text("5 s").tag(5.0)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .font(.system(size: 12))
                    toggle("Open at login", $launchAtLogin.value)
                        .disabled(!LaunchAtLogin.isAvailable)
                        .onChange(of: launchAtLogin.value) { _, value in LaunchAtLogin.set(value) }
                }
            }

            Link(destination: URL(string: "https://github.com/KaplanHalil/macos-topstats")!) {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color(white: 0.15).gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("TopStats on GitHub").font(.system(size: 12, weight: .medium))
                        Text("Source code, issues and updates").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(9)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .help("Open github.com/KaplanHalil/macos-topstats")

            Text("No root, no daemon, no network connections. Data comes straight from the kernel.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func toggle(_ title: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.system(size: 12))
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}
