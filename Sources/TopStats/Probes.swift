import Darwin
import Foundation
import IOKit
import SystemConfiguration

// Low-level, side-effect-free readers. Everything here talks directly to the
// kernel (Mach host statistics, sysctl, IOKit, libproc) so TopStats needs no
// helper tools, no root, and opens no network connections.

enum Sysctl {
    static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    static func int(_ name: String) -> Int? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        if size == MemoryLayout<Int32>.size { return Int(Int32(truncatingIfNeeded: value)) }
        return Int(value)
    }
}

// MARK: - CPU

struct CoreTicks {
    var user: UInt32
    var system: UInt32
    var idle: UInt32
    var nice: UInt32
}

/// User / system share of one CPU (or of the whole package), in percent.
struct CoreLoad: Equatable {
    var user: Double
    var system: Double
    var total: Double { min(100, user + system) }
    var idle: Double { max(0, 100 - total) }
    static let zero = CoreLoad(user: 0, system: 0)
}

enum CoreKind {
    case superCore, performance, efficiency, other
}

struct CoreGroup: Identifiable {
    let id: Int
    let name: String
    let kind: CoreKind
    let cores: [Int]
}

enum CPUProbe {
    /// Per-logical-CPU tick counters. The kernel keeps them as 32-bit values
    /// that wrap, so deltas are taken with wrapping subtraction.
    static func ticks() -> [CoreTicks] {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return [] }
        defer {
            let size = vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }
        var out: [CoreTicks] = []
        out.reserveCapacity(Int(cpuCount))
        let stride = Int(CPU_STATE_MAX)
        for cpu in 0..<Int(cpuCount) {
            let base = cpu * stride
            out.append(CoreTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            ))
        }
        return out
    }

    static func load(_ now: CoreTicks, _ before: CoreTicks) -> (user: UInt64, system: UInt64, total: UInt64) {
        let user = UInt64(now.user &- before.user) + UInt64(now.nice &- before.nice)
        let system = UInt64(now.system &- before.system)
        let idle = UInt64(now.idle &- before.idle)
        return (user, system, user + system + idle)
    }

    static var chipName: String {
        Sysctl.string("machdep.cpu.brand_string") ?? "Apple Silicon"
    }

    /// Groups logical CPUs the way Activity Monitor does on Apple silicon
    /// (Performance / Efficiency, plus any newer tiers). The device tree is
    /// the ground truth for which logical CPU sits in which cluster; the
    /// `hw.perflevelN` sysctls provide the human-readable tier names.
    static func coreGroups(count: Int) -> [CoreGroup] {
        let levelCount = Sysctl.int("hw.nperflevels") ?? 0
        var levels: [(name: String, count: Int)] = []
        for i in 0..<levelCount {
            levels.append((
                Sysctl.string("hw.perflevel\(i).name") ?? "Level \(i)",
                Sysctl.int("hw.perflevel\(i).logicalcpu") ?? 0
            ))
        }

        // cluster-type letter -> logical CPU ids, in first-seen order
        var clusters: [(type: String, cpus: [Int])] = []
        if let tree = deviceTreeClusters(), tree.reduce(0, { $0 + $1.cpus.count }) == count {
            clusters = tree
        }

        var groups: [(order: Int, group: CoreGroup)] = []
        if !clusters.isEmpty {
            var usedLevels = Set<Int>()
            for (index, cluster) in clusters.enumerated() {
                let matches = levels.indices.filter { levels[$0].count == cluster.cpus.count && !usedLevels.contains($0) }
                let name: String
                let order: Int
                if matches.count == 1, let level = matches.first {
                    usedLevels.insert(level)
                    name = levels[level].name
                    order = level
                } else {
                    switch cluster.type {
                    case "E": name = "Efficiency"; order = 100
                    case "P": name = "Performance"; order = 10
                    default: name = "Cluster \(cluster.type)"; order = 50 + index
                    }
                }
                groups.append((order, CoreGroup(id: index, name: name, kind: kind(for: name), cores: cluster.cpus.sorted())))
            }
        } else if !levels.isEmpty, levels.reduce(0, { $0 + $1.count }) == count {
            // Without the device tree, assume the lowest tier owns the lowest ids.
            var next = 0
            for (level, info) in levels.enumerated().reversed() {
                let ids = Array(next..<(next + info.count))
                next += info.count
                groups.append((level, CoreGroup(id: level, name: info.name, kind: kind(for: info.name), cores: ids)))
            }
        } else {
            groups.append((0, CoreGroup(id: 0, name: "CPU", kind: .other, cores: Array(0..<count))))
        }
        return groups.sorted { $0.order < $1.order }.map(\.group)
    }

    private static func kind(for name: String) -> CoreKind {
        let lower = name.lowercased()
        if lower.contains("efficien") { return .efficiency }
        if lower.contains("super") { return .superCore }
        if lower.contains("perform") { return .performance }
        return .other
    }

    private static func deviceTreeClusters() -> [(type: String, cpus: [Int])]? {
        let root = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(root, kIODeviceTreePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var clusters: [(type: String, cpus: [Int])] = []
        while true {
            let child = IOIteratorNext(iterator)
            if child == 0 { break }
            defer { IOObjectRelease(child) }
            guard let type = IOProps.string(child, "cluster-type"),
                  let id = IOProps.int(child, "logical-cpu-id") else { continue }
            if let index = clusters.firstIndex(where: { $0.type == type }) {
                clusters[index].cpus.append(id)
            } else {
                clusters.append((type, [id]))
            }
        }
        return clusters.isEmpty ? nil : clusters
    }

    static func loadAverage() -> [Double] {
        var values = [Double](repeating: 0, count: 3)
        return getloadavg(&values, 3) == 3 ? values : []
    }
}

enum IOProps {
    static func value(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    static func string(_ entry: io_registry_entry_t, _ key: String) -> String? {
        decodeString(value(entry, key))
    }

    static func int(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        let raw = value(entry, key)
        if let number = raw as? NSNumber { return number.intValue }
        if let data = raw as? Data, data.count >= 4 {
            return Int(data.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) })
        }
        return nil
    }

    static func decodeString(_ raw: Any?) -> String? {
        if let string = raw as? String { return string }
        if let data = raw as? Data {
            let text = String(decoding: data.filter { $0 != 0 }, as: UTF8.self)
            return text.isEmpty ? nil : text
        }
        return nil
    }
}

// MARK: - Memory

/// Memory figures with Activity Monitor's definitions:
/// used = app memory + wired + compressed; cached files are not pressure.
struct MemorySample: Equatable {
    var total: UInt64 = 0
    var app: UInt64 = 0
    var wired: UInt64 = 0
    var compressed: UInt64 = 0
    var cached: UInt64 = 0
    var swapTotal: UInt64 = 0
    var swapUsed: UInt64 = 0
    /// 0-100, derived from the kernel's memorystatus level.
    var pressure: Double = 0
    var pressureLevel: PressureLevel = .normal

    var used: UInt64 { app + wired + compressed }
    var percent: Double { total > 0 ? min(100, 100 * Double(used) / Double(total)) : 0 }
    var swapPercent: Double { swapTotal > 0 ? min(100, 100 * Double(swapUsed) / Double(swapTotal)) : 0 }
}

enum PressureLevel: Int {
    case normal = 1, warning = 2, critical = 4
}

enum MemoryProbe {
    static func sample() -> MemorySample {
        var out = MemorySample()
        out.total = ProcessInfo.processInfo.physicalMemory

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let page = UInt64(getpagesize())
            let internalPages = UInt64(stats.internal_page_count)
            let purgeable = UInt64(stats.purgeable_count)
            out.app = (internalPages > purgeable ? internalPages - purgeable : 0) * page
            out.wired = UInt64(stats.wire_count) * page
            out.compressed = UInt64(stats.compressor_page_count) * page
            out.cached = (UInt64(stats.external_page_count) + purgeable) * page
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            out.swapTotal = swap.xsu_total
            out.swapUsed = swap.xsu_used
        }

        if let level = Sysctl.int("kern.memorystatus_level") {
            out.pressure = Double(max(0, min(100, 100 - level)))
        }
        if let level = Sysctl.int("kern.memorystatus_vm_pressure_level") {
            out.pressureLevel = PressureLevel(rawValue: level) ?? .normal
        }
        return out
    }
}

// MARK: - GPU

struct GPUSample: Equatable {
    var name: String
    var cores: Int
    var device: Double
    var renderer: Double
    var tiler: Double
    var memoryInUse: UInt64
    var memoryAllocated: UInt64
}

enum GPUProbe {
    /// Reads the IOAccelerator performance statistics that Activity Monitor's
    /// GPU History uses. Works on Apple silicon and on Intel/AMD Macs.
    static func sample() -> GPUSample? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        var best: GPUSample?
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            var unmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &unmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = unmanaged?.takeRetainedValue() as? [String: Any],
                  let perf = props["PerformanceStatistics"] as? [String: Any] else { continue }

            func number(_ key: String) -> Double { (perf[key] as? NSNumber)?.doubleValue ?? 0 }
            let sample = GPUSample(
                name: IOProps.decodeString(props["model"]) ?? "GPU",
                cores: (props["gpu-core-count"] as? NSNumber)?.intValue ?? 0,
                device: min(100, number("Device Utilization %")),
                renderer: min(100, number("Renderer Utilization %")),
                tiler: min(100, number("Tiler Utilization %")),
                memoryInUse: UInt64(max(0, number("In use system memory"))),
                memoryAllocated: UInt64(max(0, number("Alloc system memory")))
            )
            if best == nil || sample.device > best!.device { best = sample }
        }
        return best
    }
}

// MARK: - Network

struct NetCounters {
    var received: UInt64 = 0
    var sent: UInt64 = 0
    var interface: String?
}

enum NetProbe {
    private static let store = SCDynamicStoreCreate(nil, "TopStats" as CFString, nil, nil)
    private static var displayNames: [String: String] = [:]

    /// Byte counters summed over the physical interfaces (en*) plus the
    /// primary interface; loopback and tunnels are left out so VPN traffic
    /// is not counted twice. 64-bit counters come from NET_RT_IFLIST2.
    static func counters() -> NetCounters {
        var out = NetCounters()
        let primary = primaryInterface()
        out.interface = primary

        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return out }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return out }

        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let messageLength = Int(header.ifm_msglen)
                if messageLength == 0 { break }
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let flags = message.ifm_flags
                    if flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 {
                        var nameBuffer = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
                        if if_indextoname(UInt32(message.ifm_index), &nameBuffer) != nil {
                            let name = String(cString: nameBuffer)
                            if name.hasPrefix("en") || name == primary {
                                out.received &+= message.ifm_data.ifi_ibytes
                                out.sent &+= message.ifm_data.ifi_obytes
                            }
                        }
                    }
                }
                offset += messageLength
            }
        }
        return out
    }

    static func primaryInterface() -> String? {
        guard let store else { return nil }
        for key in ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6"] {
            if let dict = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
               let name = dict["PrimaryInterface"] as? String {
                return name
            }
        }
        return nil
    }

    /// "Wi-Fi", "Ethernet", "Thunderbolt Bridge", ... for a BSD name.
    static func displayName(for bsdName: String) -> String {
        if let cached = displayNames[bsdName] { return cached }
        var name = bsdName
        if let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] {
            for interface in all where SCNetworkInterfaceGetBSDName(interface) as String? == bsdName {
                if let localized = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String? {
                    name = localized
                }
                break
            }
        }
        displayNames[bsdName] = name
        return name
    }
}

// MARK: - Processes

struct ProcSample {
    let pid: pid_t
    let cpuTime: UInt64 // nanoseconds
    let footprint: UInt64
}

enum ProcProbe {
    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(max(1, info.numer)), UInt64(max(1, info.denom)))
    }()

    /// Every process this user may inspect. Processes owned by other users
    /// (root daemons, WindowServer) are skipped without privileges.
    static func sample() -> [ProcSample] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let found = pids.withUnsafeMutableBufferPointer {
            proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<pid_t>.size))
        }
        guard found > 0 else { return [] }

        var out: [ProcSample] = []
        out.reserveCapacity(Int(found))
        for pid in pids.prefix(Int(found)) where pid > 0 {
            var info = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard result == 0 else { continue }
            let ticks = info.ri_user_time + info.ri_system_time
            out.append(ProcSample(
                pid: pid,
                cpuTime: ticks * timebase.numer / timebase.denom,
                footprint: info.ri_phys_footprint
            ))
        }
        return out
    }

    static func path(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : nil
    }

    static func name(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        return length > 0 ? String(cString: buffer) : nil
    }
}

// MARK: - Uptime

enum UptimeProbe {
    static func seconds() -> TimeInterval {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else {
            return ProcessInfo.processInfo.systemUptime
        }
        return Date().timeIntervalSince1970 - (Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000)
    }
}
