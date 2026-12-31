import Darwin
import Foundation
import Testing

struct MonitorTests {
    @Test func readsThisMac() async throws {
        let monitor = SystemMonitor()
        _ = monitor.read()
        try await Task.sleep(for: .milliseconds(300))
        let now = monitor.read()
        #expect(now.memoryTotal == Int64(ProcessInfo.processInfo.physicalMemory))
        #expect(now.memoryUsed > now.memoryTotal / 20 && now.memoryUsed <= now.memoryTotal)
        #expect((0...100).contains(now.processor) && now.cores > 0)
        #expect(now.download >= 0 && now.upload >= 0)
        if let degrees = now.temperature { #expect((5...125).contains(degrees)) }
        if let battery = now.battery { #expect((0...100).contains(battery.percent)) }
        if let graphics = now.graphics { #expect((0...100).contains(graphics)) }
    }

    @Test func noticesABusyProcessor() async throws {
        /// The processor time this process used so far, as macOS counts it for the process itself.
        func ownSeconds() -> Double {
            var usage = rusage()
            getrusage(RUSAGE_SELF, &usage)
            return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
        }
        let monitor = SystemMonitor(), processes = ProcessMonitor()
        _ = monitor.read()
        _ = processes.read()
        let began = ContinuousClock.now, before = ownSeconds()
        // Keep two cores busy for a moment, on threads that don't have to wait for other tests.
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    await withCheckedContinuation { done in
                        Thread { let end = ContinuousClock.now + .milliseconds(700); var x = 1.0; while ContinuousClock.now < end { x = sin(x) + 1 }; done.resume() }.start()
                    }
                }
            }
        }
        let mine = processes.read().first { $0.pids.contains(getpid()) }, busy = monitor.read().processor
        let time = began.duration(to: .now) / .seconds(1), expected = (ownSeconds() - before) / time * 100
        #expect(expected > 5 && busy > expected / Double(ProcessInfo.processInfo.processorCount) * 0.6)
        // Has to be close to what macOS says about this process. With the wrong time units it would be 40 times off.
        // Other tests run at the same time, so the two can't match exactly.
        #expect(mine == nil || (expected / 2...expected * 2).contains(mine?.processor ?? 0), "\(mine?.processor ?? 0) instead of \(expected)")
    }

    @Test func addsUpMemoryLikeActivityMonitor() throws {
        let processes = ProcessMonitor(), apps = processes.read()
        #expect(!apps.isEmpty && apps == apps.sorted { ($0.memory, $1.name) > ($1.memory, $0.name) })
        #expect(apps.reduce(0) { $0 + $1.memory } < Int64(ProcessInfo.processInfo.physicalMemory) * 4)
        #expect(Set(apps.map(\.id)).count == apps.count)
        #expect(!apps.contains { $0.path?.hasPrefix("/System/Library/") == true })
    }

    @Test(arguments: [
        ("/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/h", "/Applications/Google Chrome.app"),
        ("/Applications/Tool.app/Contents/MacOS/Tool", "/Applications/Tool.app"), ("/usr/local/bin/node", nil), ("", nil),
    ])
    func findsTheOutermostApp(path: String, expected: String?) { #expect(ProcessMonitor.bundlePath(path) == expected) }

    @Test func readsBatteryHealth() {
        let json = #"{"SPPowerDataType":[{"sppower_battery_health_info":{"sppower_battery_cycle_count":212,"sppower_battery_health":"Good","sppower_battery_health_maximum_capacity":"97%"}},{"x":1}]}"#
        let facts = SystemMonitor.batteryHealth(json)
        #expect(facts.health == 97 && facts.cycles == 212)
        #expect(SystemMonitor.batteryHealth("nonsense").health == nil)
    }
}

struct ClimbTests {
    /// One reading every 10 minutes. `memory` gets the hours since the start.
    func points(_ hours: Double, _ memory: (Double) -> Double) -> [MemoryPoint] {
        stride(from: 0, through: hours, by: 1.0 / 6).map { hour in
            MemoryPoint(app: "x", date: .now.addingTimeInterval((hour - hours) * 3600), bytes: Int64(memory(hour) * 1e9))
        }
    }
    func noise(_ hour: Double) -> Double { sin(hour * 7) * 0.06 + sin(hour * 2.3) * 0.05 }

    @Test func findsALeak() throws {
        let climb = Climb.find(points(72) { 1.9 + 2.3 * $0 / 72 + noise($0) })
        #expect(abs(Double(climb?.from ?? 0) / 1e9 - 2.0) < 0.15)
        #expect(abs(Double(climb?.to ?? 0) / 1e9 - 4.2) < 0.15)
        #expect(Climb.find(points(6) { 0.6 + 0.3 * $0 + noise($0) }) != nil)
    }

    @Test func ignoresOrdinaryBehaviour() {
        #expect(Climb.find(points(72) { 2 + noise($0) }) == nil, "steady")
        #expect(Climb.find(points(72) { 2 + 0.9 * sin($0 / 24 * 2 * .pi) + noise($0) }) == nil, "busy by day, quiet at night")
        #expect(Climb.find(points(48) { ($0 < 20 ? 1 : 3) + noise($0) }) == nil, "opened one big document")
        #expect(Climb.find(points(48) { 1 + $0.truncatingRemainder(dividingBy: 6) / 3 }) == nil, "fills up and cleans up")
        #expect(Climb.find(points(48) { 1 + min($0, 20) / 10 + noise($0) }) == nil, "rose, then levelled off")
        #expect(Climb.find(points(2) { 1 + $0 }) == nil, "too short to tell")
        #expect(Climb.find(points(48) { 0.1 + $0 / 200 }) == nil, "too small to matter")
        #expect(Climb.find([]) == nil)
    }

    @Test func startsOverWhenTheAppIsReopened() {
        // A leak on the first two days, then the app was closed and opened again.
        let all = points(60) { $0 < 48 ? 1 + $0 / 12 : 1 + noise($0) }
        #expect(Climb.find(all) == nil)
        let again = points(60) { $0 < 30 ? 1 + $0 / 10 : 1 + ($0 - 30) / 12 }
        #expect(Climb.find(again).map { Double($0.from) / 1e9 < 1.4 } == true)
    }
}
