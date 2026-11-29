import Darwin
import Foundation

/// Free and total space of the startup disk, as Finder reports it.
struct StorageSnapshot: Sendable {
    let totalBytes: Int64
    let availableBytes: Int64

    var usedBytes: Int64 { max(totalBytes - availableBytes, 0) }
    var usedPercent: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes) * 100
    }

    /// Decimal gigabytes, like Finder.
    static func formatBytes(_ bytes: Int64) -> String {
        formatGigabytes(bytes, unit: 1_000_000_000)
    }
}

/// "12,6 Go" — French decimal comma and unit, whatever the system language.
private func formatGigabytes(_ bytes: Int64, unit: Double) -> String {
    let value = Double(bytes) / unit
    let formatter = NumberFormatter()
    formatter.locale = Locale(identifier: "fr_FR")
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 0
    formatter.maximumFractionDigits = value >= 100 ? 0 : 1
    return "\(formatter.string(from: NSNumber(value: value)) ?? String(value)) Go"
}

/// RAM in use, counted like Activity Monitor's "Memory Used" (app + wired + compressed).
struct MemorySnapshot: Sendable {
    let totalBytes: Int64
    let usedBytes: Int64

    var usedPercent: Double {
        guard totalBytes > 0 else { return 0 }
        return min(Double(usedBytes) / Double(totalBytes) * 100, 100)
    }

    /// Binary gigabytes, like Activity Monitor (16 Go of RAM, not 17,2).
    static func formatBytes(_ bytes: Int64) -> String {
        formatGigabytes(bytes, unit: 1_073_741_824)
    }
}

/// Machine health shown on the dashboard: CPU load, RAM and startup disk.
@MainActor
final class StorageMonitor: ObservableObject {
    @Published private(set) var snapshot: StorageSnapshot?
    /// Share of all cores busy over the last sampling interval (0…100).
    @Published private(set) var cpuPercent: Double?
    @Published private(set) var memory: MemorySnapshot?

    private let volumeURL: URL
    private var timer: Timer?
    private var previousCPUTicks: [UInt64]?
    private var tickCount = 0

    /// CPU and RAM move fast; the disk is only re-read every `storageEveryNTicks` ticks.
    private static let tickInterval: TimeInterval = 2
    private static let storageEveryNTicks = 30

    init(volumeURL: URL = URL(fileURLWithPath: "/")) {
        self.volumeURL = volumeURL
        refresh()
        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        refreshStorage()
        refreshCPU()
        refreshMemory()
    }

    private func tick() {
        tickCount += 1
        refreshCPU()
        refreshMemory()
        if tickCount % Self.storageEveryNTicks == 0 {
            refreshStorage()
        }
    }

    private func refreshStorage() {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? volumeURL.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity else { return }
        // "Important usage" counts purgeable space as free, like Finder does.
        let available = values.volumeAvailableCapacityForImportantUsage
            ?? values.volumeAvailableCapacity.map(Int64.init)
            ?? 0
        snapshot = StorageSnapshot(totalBytes: Int64(total), availableBytes: available)
    }

    private func refreshCPU() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }

        // Order: user, system, idle, nice.
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3].map(UInt64.init)
        defer { previousCPUTicks = ticks }
        // Load is a difference between two samples, so the first call only primes it.
        guard let previous = previousCPUTicks else { return }

        let delta = zip(ticks, previous).map { $0 &- $1 }
        let total = delta.reduce(0, +)
        guard total > 0 else { return }
        let busy = delta[0] + delta[1] + delta[3]
        cpuPercent = Double(busy) / Double(total) * 100
    }

    private func refreshMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }

        let pageSize = Int64(vm_kernel_page_size)
        let appPages = Int64(stats.internal_page_count) - Int64(stats.purgeable_count)
        let usedPages = max(appPages, 0) + Int64(stats.wire_count) + Int64(stats.compressor_page_count)
        memory = MemorySnapshot(totalBytes: Int64(ProcessInfo.processInfo.physicalMemory), usedBytes: usedPages * pageSize)
    }
}
