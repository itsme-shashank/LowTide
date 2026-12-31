import Darwin
import Foundation
import IOKit
import IOKit.ps

/// How the Mac is doing at one moment.
nonisolated struct Readings: Sendable, Equatable {
    enum Pressure: Int, Sendable { case normal = 1, high = 2, critical = 4 }

    var memoryTotal: Int64 = 0
    /// Counted the way Activity Monitor does: apps, wired memory and compressed memory.
    var memoryUsed: Int64 = 0
    var swapUsed: Int64 = 0
    var pressure = Pressure.normal
    /// From 0 to 100, over all cores.
    var processor = 0.0
    var cores = 0
    var graphics: Double?
    /// In degrees Celsius, at the warmest spot of the chip.
    var temperature: Double?
    var battery: Battery?
    /// Bytes a second.
    var download = 0.0
    var upload = 0.0

    struct Battery: Sendable, Equatable {
        var percent: Int
        var isCharging: Bool
        var isPluggedIn: Bool
        /// Minutes until empty or full, when macOS knows.
        var minutes: Int?
        /// How much of its first capacity is left. Read once, because it takes a moment.
        var health: Int?
        var cycles: Int?
    }
}

/// Reads memory, processor, graphics, temperature, battery and network. Needs no special rights.
nonisolated final class SystemMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var lastTicks: (busy: UInt64, all: UInt64)?
    private var lastNetwork: (down: UInt64, up: UInt64, time: ContinuousClock.Instant)?
    private var thermometer: Thermometer?
    private var hasLookedForSensors = false
    private var batteryFacts: (health: Int?, cycles: Int?)?
    private let host = mach_host_self()

    /// The rates cover the time since the last call.
    func read() -> Readings {
        lock.lock()
        defer { lock.unlock() }
        var now = Readings()
        now.memoryTotal = Int64(ProcessInfo.processInfo.physicalMemory)
        now.cores = ProcessInfo.processInfo.processorCount
        readMemory(&now)
        now.processor = readProcessor()
        now.graphics = Self.readGraphics()
        if !hasLookedForSensors {
            hasLookedForSensors = true
            thermometer = Thermometer()
        }
        now.temperature = thermometer?.read()
        now.battery = readBattery()
        (now.download, now.upload) = readNetwork()
        return now
    }

    // MARK: Memory

    private func readMemory(_ now: inout Readings) {
        var pages = vm_statistics64(), size = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let answer = withUnsafeMutablePointer(to: &pages) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics64(host, HOST_VM_INFO64, $0, &size) } }
        if answer == KERN_SUCCESS {
            let apps = Int64(pages.internal_page_count) - Int64(pages.purgeable_count)
            now.memoryUsed = (apps + Int64(pages.wire_count) + Int64(pages.compressor_page_count)) * Int64(getpagesize())
        }
        var swap = xsw_usage(), swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 { now.swapUsed = Int64(swap.xsu_used) }
        var level: Int32 = 1, levelSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0) == 0 { now.pressure = .init(rawValue: Int(level)) ?? .normal }
    }

    // MARK: Processor and graphics

    private func readProcessor() -> Double {
        var load = host_cpu_load_info(), size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let answer = withUnsafeMutablePointer(to: &load) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &size) } }
        guard answer == KERN_SUCCESS else { return 0 }
        let ticks = load.cpu_ticks, idle = UInt64(ticks.2), busy = UInt64(ticks.0) + UInt64(ticks.1) + UInt64(ticks.3)
        defer { lastTicks = (busy, busy + idle) }
        guard let last = lastTicks, busy + idle > last.all, busy >= last.busy else { return 0 }
        return Double(busy - last.busy) / Double(busy + idle - last.all) * 100
    }

    private static func readGraphics() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var highest: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            let facts = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any]
            if let use = facts?["Device Utilization %"] as? NSNumber { highest = max(highest ?? 0, use.doubleValue) }
        }
        return highest
    }

    // MARK: Battery

    private func readBattery() -> Readings.Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let facts = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any], facts[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = facts[kIOPSCurrentCapacityKey] as? Int, let full = facts[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            let isCharging = facts[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = facts[isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
            return .init(
                percent: Int((Double(now) / Double(full) * 100).rounded()), isCharging: isCharging, isPluggedIn: facts[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                minutes: minutes.flatMap { $0 > 0 ? $0 : nil }, health: batteryFacts?.health, cycles: batteryFacts?.cycles
            )
        }
        return nil
    }

    /// Asks macOS for the battery's health. Takes a quarter of a second, so it's done once, in the background.
    func learnBatteryHealth(_ tools: Tools = Tools()) {
        let answer = tools.run(Command(tool: "/usr/sbin/system_profiler", arguments: ["SPPowerDataType", "-json"]), 10)
        let facts = Self.batteryHealth(answer?.output ?? "")
        lock.withLock { batteryFacts = facts }
    }

    static func batteryHealth(_ json: String) -> (health: Int?, cycles: Int?) {
        let parts = (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])?["SPPowerDataType"] as? [[String: Any]]
        let info = parts?.compactMap { $0["sppower_battery_health_info"] as? [String: Any] }.first
        let health = (info?["sppower_battery_health_maximum_capacity"] as? String).flatMap { Int($0.filter(\.isNumber)) }
        return (health, info?["sppower_battery_cycle_count"] as? Int)
    }

    // MARK: Network

    private func readNetwork() -> (Double, Double) {
        var request = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], length = 0
        guard sysctl(&request, 6, nil, &length, nil, 0) == 0, length > 0 else { return (0, 0) }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&request, 6, &buffer, &length, nil, 0) == 0 else { return (0, 0) }
        var down: UInt64 = 0, up: UInt64 = 0
        buffer.withUnsafeBytes { bytes in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= length {
                let header = bytes.loadUnaligned(fromByteOffset: at, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if header.ifm_type == UInt8(RTM_IFINFO2), at + MemoryLayout<if_msghdr2>.size <= length {
                    let info = bytes.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    // Only real connections. VPNs and bridges would count the same bytes twice.
                    if if_indextoname(UInt32(info.ifm_index), &name) != nil, name[0] == 101, name[1] == 110 {
                        down += info.ifm_data.ifi_ibytes
                        up += info.ifm_data.ifi_obytes
                    }
                }
                at += Int(header.ifm_msglen)
            }
        }
        let now = ContinuousClock.now
        defer { lastNetwork = (down, up, now) }
        guard let last = lastNetwork, down >= last.down, up >= last.up else { return (0, 0) }
        let time = last.time.duration(to: now).components, seconds = Double(time.seconds) + Double(time.attoseconds) / 1e18
        return seconds > 0.05 ? (Double(down - last.down) / seconds, Double(up - last.up) / seconds) : (0, 0)
    }
}

/// Reads the chip's own temperature sensors. macOS has no public way to do this, so every step may fail,
/// and then LowTide simply doesn't show a temperature.
nonisolated private final class Thermometer {
    private typealias Object = AnyObject
    private let copyEvent: @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private let value: @convention(c) (AnyObject, Int32) -> Double
    private let client: AnyObject
    private var sensors: [AnyObject] = []
    /// Reading all of them each time would cost more than it's worth, so most readings use the warmest few.
    private var warmest: [AnyObject] = []
    private var round = 0

    init?() {
        guard let library = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return nil }
        func find<T>(_ name: String, as type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let create = find("IOHIDEventSystemClientCreate", as: (@convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?).self),
              let match = find("IOHIDEventSystemClientSetMatching", as: (@convention(c) (AnyObject, CFDictionary) -> Int32).self),
              let services = find("IOHIDEventSystemClientCopyServices", as: (@convention(c) (AnyObject) -> Unmanaged<CFArray>?).self),
              let property = find("IOHIDServiceClientCopyProperty", as: (@convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?).self),
              let copyEvent = find("IOHIDServiceClientCopyEvent", as: (@convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?).self),
              let value = find("IOHIDEventGetFloatValue", as: (@convention(c) (AnyObject, Int32) -> Double).self),
              let client = create(nil)?.takeRetainedValue() else { return nil }
        self.copyEvent = copyEvent
        self.value = value
        self.client = client
        _ = match(client, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        let all = services(client)?.takeRetainedValue() as? [AnyObject] ?? []
        sensors = all.filter { sensor in
            let name = (property(sensor, "Product" as CFString)?.takeRetainedValue() as? String ?? "").lowercased()
            return name.contains("tdie") || name.contains("cpu") || name.contains("soc mtr")
        }
        if sensors.isEmpty { return nil }
    }

    func read() -> Double? {
        defer { round += 1 }
        if round % 30 == 0 {
            let all = sensors.compactMap { sensor in degrees(sensor).map { (sensor, $0) } }.sorted { $0.1 > $1.1 }
            warmest = all.prefix(3).map(\.0)
            return all.first?.1
        }
        return warmest.compactMap(degrees).max()
    }

    private func degrees(_ sensor: AnyObject) -> Double? {
        guard let event = copyEvent(sensor, 15, 0, 0)?.takeRetainedValue() else { return nil }
        let degrees = value(event, 15 << 16)
        return degrees > 0 && degrees < 130 ? degrees : nil
    }
}
