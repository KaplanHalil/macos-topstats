import Foundation

enum Fmt {
    static func percent(_ value: Double) -> String {
        "\(Int(max(0, min(100, value)).rounded()))%"
    }

    /// Memory sizes use binary units with "GB" labels, like Activity Monitor.
    static func bytes(_ value: UInt64, digits: Int = 1) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var size = Double(value)
        var unit = 0
        while size >= 1024, unit < units.count - 1 {
            size /= 1024
            unit += 1
        }
        if unit <= 1 { return "\(Int(size.rounded())) \(units[unit])" }
        return String(format: "%.\(digits)f %@", size, units[unit])
    }

    /// Network figures use decimal units, like Activity Monitor's Network tab.
    static func decimalBytes(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var size = max(0, value)
        var unit = 0
        while size >= 1000, unit < units.count - 1 {
            size /= 1000
            unit += 1
        }
        if unit == 0 || size >= 100 { return "\(Int(size.rounded())) \(units[unit])" }
        return String(format: "%.1f %@", size, units[unit])
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        decimalBytes(bytesPerSecond) + "/s"
    }

    /// Short form for the menu bar: "709K", "1.2M".
    static func compactRate(_ bytesPerSecond: Double) -> String {
        let units = ["B", "K", "M", "G"]
        var size = max(0, bytesPerSecond)
        var unit = 0
        while size >= 1000, unit < units.count - 1 {
            size /= 1000
            unit += 1
        }
        if unit == 0 || size >= 10 { return "\(Int(size.rounded()))\(units[unit])" }
        return String(format: "%.1f%@", size, units[unit])
    }

    static func gibPair(_ used: UInt64, _ total: UInt64) -> String {
        let gib = 1024.0 * 1024 * 1024
        return String(format: "%.1f/%.0f", Double(used) / gib, Double(total) / gib)
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        if days > 0 { return "\(plural(days, "day")) \(plural(hours, "hour"))" }
        if hours > 0 { return "\(plural(hours, "hour")) \(plural(minutes, "minute"))" }
        return plural(max(1, minutes), "minute")
    }

    static func thermal(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
