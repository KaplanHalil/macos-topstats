import AppKit
import Foundation
import UniformTypeIdentifiers

struct MemoryPoint {
    var percent: Double
    var pressure: Double
    var level: PressureLevel
}

struct NetPoint {
    var received: Double
    var sent: Double
}

struct NetState {
    var receivedRate: Double = 0
    var sentRate: Double = 0
    var receivedTotal: UInt64 = 0
    var sentTotal: UInt64 = 0
    var interface: String?
}

struct ProcEntry: Identifiable {
    var id: String { name }
    let name: String
    let icon: NSImage
    let value: Double
}

/// Samples every metric on one timer and publishes it for the menu bar
/// view and the panel. All work happens on the main actor; each probe is a
/// handful of syscalls, so a tick costs well under a millisecond.
@MainActor
final class Sampler: ObservableObject {
    static let historyLimit = 120

    let chipName = CPUProbe.chipName
    let coreGroups: [CoreGroup]
    let logicalCores: Int

    @Published private(set) var cpu = CoreLoad.zero
    @Published private(set) var cores: [CoreLoad] = []
    @Published private(set) var cpuHistory: [CoreLoad] = []
    /// Per sample, each cluster's contribution to total CPU (sums to total).
    @Published private(set) var clusterHistory: [[Double]] = []
    @Published private(set) var loadAverage: [Double] = []
    @Published private(set) var thermal = ProcessInfo.processInfo.thermalState

    @Published private(set) var memory = MemorySample()
    @Published private(set) var memoryHistory: [MemoryPoint] = []

    @Published private(set) var gpu: GPUSample?
    @Published private(set) var gpuHistory: [Double] = []

    @Published private(set) var net = NetState()
    @Published private(set) var netHistory: [NetPoint] = []

    @Published private(set) var topCPU: [ProcEntry] = []
    @Published private(set) var topMemory: [ProcEntry] = []

    @Published private(set) var uptime: TimeInterval = UptimeProbe.seconds()

    var panelVisible = false {
        didSet {
            guard panelVisible, !oldValue else { return }
            sampleProcesses()
            // A second reading shortly after opening gives CPU deltas
            // without waiting a full interval.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.sampleProcesses() }
        }
    }

    private var timer: Timer?
    private var previousTicks: [CoreTicks] = []
    private var previousNet: (counters: NetCounters, time: TimeInterval)?
    private var previousProcs: (cpu: [pid_t: UInt64], time: UInt64)?
    private var tickCount = 0

    private struct AppIdentity { let key: String; let name: String; let iconPath: String? }
    private var identities: [pid_t: AppIdentity] = [:]
    private var iconCache: [String: NSImage] = [:]
    private lazy var executableIcon = NSWorkspace.shared.icon(for: .unixExecutable)

    init() {
        let ticks = CPUProbe.ticks()
        logicalCores = max(1, ticks.count)
        coreGroups = CPUProbe.coreGroups(count: ticks.count)
        previousTicks = ticks
        cores = Array(repeating: .zero, count: ticks.count)
        gpu = GPUProbe.sample()
        sample()
    }

    func start(interval: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: max(0.5, interval), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refreshProcesses() { sampleProcesses() }

    private func sample() {
        tickCount += 1
        sampleCPU()
        memory = MemoryProbe.sample()
        append(&memoryHistory, MemoryPoint(percent: memory.percent, pressure: memory.pressure, level: memory.pressureLevel))
        if Settings.gpuEnabled, let sample = GPUProbe.sample() {
            gpu = sample
            append(&gpuHistory, sample.device)
        }
        if let previous = previousNet {
            // Small slack so a 1 s timer still lands on a 3 s cadence.
            if ProcessInfo.processInfo.systemUptime - previous.time >= Settings.networkIntervalValue - 0.25 { sampleNetwork() }
        } else {
            sampleNetwork()
        }
        uptime = UptimeProbe.seconds()
        thermal = ProcessInfo.processInfo.thermalState
        loadAverage = CPUProbe.loadAverage()
        if panelVisible, tickCount % 2 == 0 { sampleProcesses() }
    }

    private func sampleCPU() {
        let ticks = CPUProbe.ticks()
        defer { previousTicks = ticks }
        guard ticks.count == previousTicks.count, !ticks.isEmpty else { return }
        var loads: [CoreLoad] = []
        loads.reserveCapacity(ticks.count)
        var sumUser: UInt64 = 0, sumSystem: UInt64 = 0, sumTotal: UInt64 = 0
        for index in ticks.indices {
            let delta = CPUProbe.load(ticks[index], previousTicks[index])
            sumUser += delta.user
            sumSystem += delta.system
            sumTotal += delta.total
            if delta.total > 0 {
                loads.append(CoreLoad(user: 100 * Double(delta.user) / Double(delta.total),
                                      system: 100 * Double(delta.system) / Double(delta.total)))
            } else {
                loads.append(index < cores.count ? cores[index] : .zero)
            }
        }
        cores = loads
        if sumTotal > 0 {
            cpu = CoreLoad(user: 100 * Double(sumUser) / Double(sumTotal),
                           system: 100 * Double(sumSystem) / Double(sumTotal))
        }
        append(&cpuHistory, cpu)
        append(&clusterHistory, clusterShares())
    }

    /// Average load of one cluster, 0-100.
    func average(_ group: CoreGroup) -> Double {
        let loads = group.cores.compactMap { $0 < cores.count ? cores[$0].total : nil }
        return loads.isEmpty ? 0 : loads.reduce(0, +) / Double(loads.count)
    }

    /// Each cluster's share of the whole machine, so the layers stack to the total.
    func clusterShares() -> [Double] {
        coreGroups.map { average($0) * Double($0.cores.count) / Double(logicalCores) }
    }

    private func sampleNetwork() {
        let counters = NetProbe.counters()
        let now = ProcessInfo.processInfo.systemUptime
        var state = NetState(receivedTotal: counters.received, sentTotal: counters.sent, interface: counters.interface)
        if let previous = previousNet, now > previous.time {
            let elapsed = now - previous.time
            let received = counters.received >= previous.counters.received ? counters.received - previous.counters.received : 0
            let sent = counters.sent >= previous.counters.sent ? counters.sent - previous.counters.sent : 0
            state.receivedRate = Double(received) / elapsed
            state.sentRate = Double(sent) / elapsed
        }
        previousNet = (counters, now)
        net = state
        append(&netHistory, NetPoint(received: state.receivedRate, sent: state.sentRate))
    }

    private func sampleProcesses() {
        let samples = ProcProbe.sample()
        let now = DispatchTime.now().uptimeNanoseconds
        var cpuByPid: [pid_t: UInt64] = [:]
        cpuByPid.reserveCapacity(samples.count)

        var cpuByApp: [String: Double] = [:]
        var memoryByApp: [String: UInt64] = [:]
        var info: [String: AppIdentity] = [:]
        let previous = previousProcs
        let wall = previous.map { now > $0.time ? Double(now - $0.time) : 0 } ?? 0

        for sample in samples {
            cpuByPid[sample.pid] = sample.cpuTime
            let identity = identify(sample.pid)
            info[identity.key] = identity
            memoryByApp[identity.key, default: 0] += sample.footprint
            if wall > 0, let before = previous?.cpu[sample.pid], sample.cpuTime >= before {
                // Share of the whole machine, like the bar's CPU figure.
                cpuByApp[identity.key, default: 0] += 100 * Double(sample.cpuTime - before) / (wall * Double(logicalCores))
            }
        }
        previousProcs = (cpuByPid, now)
        identities = identities.filter { cpuByPid[$0.key] != nil }

        func entries<T: BinaryInteger>(_ values: [String: T]) -> [ProcEntry] { entries(values.mapValues { Double($0) }) }
        func entries(_ values: [String: Double]) -> [ProcEntry] {
            values.sorted { $0.value > $1.value }.prefix(3).compactMap { key, value in
                guard let identity = info[key] else { return nil }
                return ProcEntry(name: identity.name, icon: icon(for: identity), value: value)
            }
        }
        if wall > 0 { topCPU = entries(cpuByApp) }
        topMemory = entries(memoryByApp)
    }

    /// Helper processes are folded into the app bundle that contains them, so
    /// "Safari" includes its web content processes, as in Activity Monitor's
    /// application view.
    private func identify(_ pid: pid_t) -> AppIdentity {
        if let cached = identities[pid] { return cached }
        let identity: AppIdentity
        if let path = ProcProbe.path(pid), let range = path.range(of: ".app/") {
            let bundlePath = String(path[..<path.index(before: range.upperBound)])
            let bundle = Bundle(path: bundlePath)
            let fallback = ((bundlePath as NSString).lastPathComponent as NSString).deletingPathExtension
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? fallback
            identity = AppIdentity(key: bundlePath, name: name, iconPath: bundlePath)
        } else {
            let name = ProcProbe.name(pid) ?? "pid \(pid)"
            identity = AppIdentity(key: "proc:" + name, name: name, iconPath: nil)
        }
        identities[pid] = identity
        return identity
    }

    private func icon(for identity: AppIdentity) -> NSImage {
        guard let path = identity.iconPath else { return executableIcon }
        if let cached = iconCache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        iconCache[path] = image
        return image
    }

    private func append<T>(_ history: inout [T], _ value: T) {
        history.append(value)
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
    }
}
