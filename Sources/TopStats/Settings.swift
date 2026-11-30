import Foundation
import ServiceManagement
import SwiftUI

enum Settings {
    static let showCPUValue = "showCpuValue"
    static let showGPU = "showGpu"
    static let showGPUValue = "showGpuValue"
    static let showRAMValue = "showRamValue"
    static let showNetwork = "showNetwork"
    static let cpuStyle = "cpuStyle"
    static let interval = "interval"
    static let networkInterval = "networkInterval"

    static func register() {
        UserDefaults.standard.register(defaults: [
            showCPUValue: true,
            showGPU: true,
            showGPUValue: true,
            showRAMValue: true,
            showNetwork: true,
            cpuStyle: CPUStyle.cores.rawValue,
            interval: 1.0,
            networkInterval: 3.0,
        ])
    }

    static var gpuEnabled: Bool { UserDefaults.standard.bool(forKey: showGPU) }
    static var intervalValue: TimeInterval { max(0.5, UserDefaults.standard.double(forKey: interval)) }
    /// Network rates refresh on their own, slower clock so the menu bar
    /// figures stay readable; never faster than the main interval.
    static var networkIntervalValue: TimeInterval {
        max(intervalValue, max(1, UserDefaults.standard.double(forKey: networkInterval)))
    }
}

enum CPUStyle: String, CaseIterable, Identifiable {
    case cores, meter
    var id: String { rawValue }
    var title: String { self == .cores ? "Per core" : "Single meter" }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Registration only works from an app bundle; it is a no-op from `swift run`.
    static var isAvailable: Bool { Bundle.main.bundlePath.hasSuffix(".app") }

    static func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("TopStats: launch at login change failed: \(error.localizedDescription)")
        }
    }
}
