import Foundation

/// Runs other command line tools, such as Docker's. Tests replace it with a pretend one.
nonisolated struct Tools: Sendable {
    struct Answer: Sendable, Equatable {
        var status: Int32
        var output: String
        var isFine: Bool { status == 0 }
    }

    /// Runs a tool and waits for it. Returns nil when it couldn't start, or when it took longer than `seconds` and was stopped.
    var run: @Sendable (_ command: Command, _ seconds: Double) -> Answer? = Tools.launch
    /// Finds a tool by name. Returns nil when it isn't installed.
    var find: @Sendable (_ name: String) -> String? = { name in
        ["/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", FileManager.default.homeDirectoryForCurrentUser.path + "/.docker/bin", "/Applications/Docker.app/Contents/Resources/bin"]
            .map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func launch(_ command: Command, _ seconds: Double) -> Answer? {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: command.tool)
        process.arguments = command.arguments
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path, "LANG": "en_US.UTF-8"]
        let ended = DispatchSemaphore(value: 0), limit = DispatchTime.now() + seconds
        process.terminationHandler = { _ in ended.signal() }
        do { try process.run() } catch { return nil }

        // Read while it runs, so a long answer can't fill the pipe and stall it. A helper that it leaves running
        // can keep the pipe open, so this also stops when the tool itself is done.
        let end = pipe.fileHandleForReading.fileDescriptor
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while DispatchTime.now() < limit {
            let isDone = !process.isRunning
            var wait = pollfd(fd: end, events: Int16(POLLIN), revents: 0)
            let ready = poll(&wait, 1, isDone ? 0 : 100)
            if ready > 0 {
                let count = read(end, &buffer, buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer[..<count])
            } else if ready == 0 && isDone { break }
        }
        guard ended.wait(timeout: limit) == .success else {
            // It took too long. Ask it to stop, and insist when it doesn't.
            process.terminate()
            if ended.wait(timeout: .now() + 3) != .success { kill(process.processIdentifier, SIGKILL) }
            return nil
        }
        return Answer(status: process.terminationReason == .exit ? process.terminationStatus : -1, output: String(decoding: data, as: UTF8.self))
    }
}
