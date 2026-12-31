import Darwin
import Foundation

/// An app that's running, with everything it started counted in.
nonisolated struct RunningApp: Identifiable, Sendable, Equatable {
    /// The bundle ID, or the tool's name when it isn't part of an app.
    let id: String
    let name: String
    /// The app bundle, for its icon.
    let path: String?
    var memory: Int64
    /// Percent of one core, like Activity Monitor shows it.
    var processor: Double
    var pids: [Int32]

    var memoryGB: Double { Double(memory) / 1e9 }
}

/// Adds up the memory and processor use of every app, including its helpers.
nonisolated final class ProcessMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var lastTimes: [Int32: UInt64] = [:]
    private var lastRead: UInt64 = 0
    private var bundles: [String: (id: String, name: String)] = [:]
    private var paths: [Int32: (start: UInt64, path: String)] = [:]
    private let responsible: (@convention(c) (pid_t) -> pid_t)?

    init() {
        // Says which app started a process. Activity Monitor uses it too. Without it, only the path is used.
        responsible = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }
    }

    /// Everything this person is running, biggest first. Processes that belong to macOS can't be read and aren't listed.
    func read() -> [RunningApp] {
        lock.lock()
        defer { lock.unlock() }
        var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let now = mach_absolute_time(), elapsed = lastRead > 0 ? now - lastRead : 0
        var times: [Int32: UInt64] = [:], known: [Int32: (start: UInt64, path: String)] = [:]
        var apps: [String: RunningApp] = [:]

        for pid in pids.prefix(max(0, count)) where pid > 0 {
            var info = rusage_info_v4()
            let answer = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
            guard answer == 0 else { continue }
            let time = info.ri_user_time + info.ri_system_time
            times[pid] = time
            // A process number can be used again, so the start time has to match too.
            let path = paths[pid].flatMap { $0.start == info.ri_proc_start_abstime ? $0.path : nil } ?? Self.path(of: pid)
            known[pid] = (info.ri_proc_start_abstime, path)

            let owner = responsible?(pid) ?? pid
            let ownerPath = owner == pid || owner <= 0 ? path : known[owner]?.path ?? Self.path(of: owner)
            guard let app = app(path: path, ownerPath: ownerPath) else { continue }
            let used = elapsed > 0 && lastTimes[pid].map({ time >= $0 }) == true ? Double(time - (lastTimes[pid] ?? 0)) / Double(elapsed) * 100 : 0
            var one = apps[app.id] ?? RunningApp(id: app.id, name: app.name, path: app.path, memory: 0, processor: 0, pids: [])
            one.memory += Int64(info.ri_phys_footprint)
            one.processor += used
            one.pids.append(pid)
            apps[app.id] = one
        }
        lastTimes = times
        lastRead = now
        paths = known
        return apps.values.sorted { ($0.memory, $1.name) > ($1.memory, $0.name) }
    }

    /// The app a process counts towards. Nil for the parts of macOS itself.
    private func app(path: String, ownerPath: String) -> (id: String, name: String, path: String?)? {
        for candidate in [ownerPath, path] {
            if let bundle = Self.bundlePath(candidate) {
                if bundle.hasPrefix("/System/Library/") || bundle.hasPrefix("/usr/libexec/") { continue }
                let facts = facts(of: bundle)
                return (facts.id, facts.name, bundle)
            }
        }
        // Tools like node or python, when no app started them.
        let system = ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"]
        guard !path.isEmpty, !system.contains(where: path.hasPrefix) else { return nil }
        return ("tool:" + path.lastPathName, path.lastPathName, nil)
    }

    private func facts(of bundle: String) -> (id: String, name: String) {
        if let known = bundles[bundle] { return known }
        let info = FileManager.default.contents(atPath: bundle + "/Contents/Info.plist").flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
        let facts = (info?["CFBundleIdentifier"] as? String ?? "path:" + bundle, AppCatalog.finderName(bundle))
        bundles[bundle] = facts
        return facts
    }

    /// The outermost app a program sits in: helpers inside Chrome count as Chrome.
    static func bundlePath(_ path: String) -> String? {
        path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }

    /// The memory of one process, or 0 when it can't be read.
    static func memory(_ pid: Int32) -> Int64 {
        var info = rusage_info_v4()
        let answer = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
        return answer == 0 ? Int64(info.ri_phys_footprint) : 0
    }

    private static func path(of pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : ""
    }
}
