import Foundation
import Darwin

struct Spot: Identifiable, Hashable {
    let id: String
    let city: String
    let detail: String
    let latitude: Double
    let longitude: Double

    static let newYork = Spot(id: "nyc", city: "New York City", detail: "Times Square",
                              latitude: 40.7580, longitude: -73.9855)
    static let london = Spot(id: "uk", city: "London", detail: "United Kingdom",
                             latitude: 51.5074, longitude: -0.1278)
    static let oxford = Spot(id: "oxford", city: "St Antony's College", detail: "Oxford, UK",
                             latitude: 51.76389, longitude: -1.2625)
}

struct Device: Identifiable, Hashable {
    let udid: String
    let name: String
    let isUSB: Bool
    var id: String { udid }
}

struct RunResult {
    let ok: Bool
    let output: String
}

// Each operation owns one token. Cancelling wakes the kernel wait instead of polling.
// Callbacks run under the lock so teardown cannot close and recycle a registered fd.
final class RunCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var wakeups: [UUID: () -> Void] = [:]
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { return }
        cancelled = true
        for wake in wakeups.values { wake() }
    }
    fileprivate var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }; return cancelled
    }
    fileprivate func register(_ wake: @escaping () -> Void) -> UUID? {
        lock.lock(); defer { lock.unlock() }
        guard !cancelled else { return nil }
        let id = UUID(); wakeups[id] = wake; return id
    }
    fileprivate func remove(_ id: UUID) {
        lock.lock(); defer { lock.unlock() }
        wakeups.removeValue(forKey: id)
    }
}

struct DeviceScanError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// macOS 14+: a single blocking kernel wait watches the child's exit, both pipes and
// cancellation. This routine runs on the model's worker, never on a SwiftUI render path.
enum ToolProcess {
    static let outputLimit = 256 * 1024
    private static let diagnosticLimit = 16 * 1024

    static func run(executable: String, arguments: [String], environment: [String: String],
                    timeout: TimeInterval, cancellation: RunCancellation? = nil) -> RunResult {
        func failure(_ text: String) -> RunResult { RunResult(ok: false, output: text) }
        guard timeout.isFinite, timeout > 0, timeout <= 86_400 else { return failure("Invalid tool timeout.") }
        let queue = kqueue()
        guard queue >= 0 else { return failure("Could not monitor the tool.") }
        defer { close(queue) }
        func change(_ ident: UInt, _ filter: Int16, _ flags: UInt16, _ fflags: UInt32 = 0) -> Bool {
            var e = kevent64_s(); e.ident = UInt64(ident); e.filter = filter; e.flags = flags; e.fflags = fflags
            var rc: Int32
            repeat { rc = kevent64(queue, &e, 1, nil, 0, 0, nil) } while rc < 0 && errno == EINTR
            return rc == 0
        }
        let wakeID: UInt = 1
        guard change(wakeID, Int16(EVFILT_USER), UInt16(EV_ADD | EV_CLEAR)) else { return failure("Could not monitor cancellation.") }
        let registration = cancellation?.register { _ = change(wakeID, Int16(EVFILT_USER), 0, UInt32(NOTE_TRIGGER)) }
        if cancellation != nil && registration == nil { return failure("Cancelled.") }
        defer { if let registration { cancellation?.remove(registration) } }

        let out = Pipe(), err = Pipe()
        let streams = [out, err]
        for pipe in streams {
            let fd = pipe.fileHandleForReading.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            guard fd > STDERR_FILENO, pipe.fileHandleForWriting.fileDescriptor > STDERR_FILENO, flags >= 0,
                  fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0, change(UInt(fd), Int16(EVFILT_READ), UInt16(EV_ADD))
            else { return failure("Could not monitor the tool output.") }
        }

        // Spawn directly (no shell), with stdin closed to input and no unrelated
        // inherited descriptors. Only this routine may reap this exact child PID.
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { return failure("Could not configure the tool.") }
        defer { posix_spawn_file_actions_destroy(&actions) }
        var attrs: posix_spawnattr_t?
        guard posix_spawnattr_init(&attrs) == 0 else { return failure("Could not configure the tool.") }
        defer { posix_spawnattr_destroy(&attrs) }
        guard posix_spawnattr_setflags(&attrs, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, out.fileHandleForWriting.fileDescriptor, STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, err.fileHandleForWriting.fileDescriptor, STDERR_FILENO) == 0
        else { return failure("Could not configure the tool pipes.") }

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        guard !argv.dropLast().contains(where: { $0 == nil }), !envp.dropLast().contains(where: { $0 == nil })
        else { return failure("Could not allocate tool arguments.") }
        if cancellation?.isCancelled == true { return failure("Cancelled.") }
        var child: pid_t = 0
        let spawnError = posix_spawn(&child, executable, &actions, &attrs, argv, envp)
        guard spawnError == 0 else { return failure("Could not start the tool: \(String(cString: strerror(spawnError)))") }
        for pipe in streams { try? pipe.fileHandleForWriting.close() }

        var status: Int32 = 0
        var reaped = false
        func reap(_ flags: Int32) -> Bool {
            var rc: pid_t
            repeat { rc = waitpid(child, &status, flags) } while rc < 0 && errno == EINTR
            reaped = rc == child
            return reaped
        }
        defer {
            if !reaped {
                // Refuse to signal an already reaped/unowned PID. An unreaped
                // child cannot have its PID reassigned before our waitpid.
                var rc: pid_t
                repeat { rc = waitpid(child, &status, WNOHANG) } while rc < 0 && errno == EINTR
                if rc == 0 { _ = kill(child, SIGKILL); _ = reap(0) }
            }
        }
        var deadline = ProcessInfo.processInfo.systemUptime + timeout
        func finished() {
            // A descendant can inherit the pipe after the direct child exits.
            // Drain the kernel tail; never block forever waiting on a different process.
            deadline = min(deadline, ProcessInfo.processInfo.systemUptime + 0.5)
        }
        if !change(UInt(child), Int16(EVFILT_PROC), UInt16(EV_ADD | EV_ONESHOT), UInt32(NOTE_EXIT)) {
            guard errno == ESRCH, reap(WNOHANG) else { return failure("Could not monitor the tool process.") }
            finished()
        }

        var stdout = Data(), stderr = Data(), stdoutOverflow = false
        var active = Set(streams.map { $0.fileHandleForReading.fileDescriptor })
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        var events = [kevent64_s](repeating: kevent64_s(), count: 4)
        let stdoutFD = out.fileHandleForReading.fileDescriptor
        while !reaped || !active.isEmpty {
            let left = deadline - ProcessInfo.processInfo.systemUptime
            guard left > 0 else {
                return failure(reaped ? "Incomplete tool output: a pipe remained open after exit." : "Tool timed out.")
            }
            var delay = timespec(tv_sec: Int(left), tv_nsec: Int((left - floor(left)) * 1e9))
            let n = kevent64(queue, nil, 0, &events, 4, 0, &delay)
            if n < 0 { if errno == EINTR { continue }; return failure("Could not wait for the tool.") }
            for e in events.prefix(Int(n)) {
                if e.flags & UInt16(EV_ERROR) != 0 { return failure("Could not read the tool result.") }
                if e.filter == Int16(EVFILT_USER) { return failure("Cancelled.") }
                if e.filter == Int16(EVFILT_PROC) {
                    guard reap(0) else { return failure("Could not collect the tool exit status.") }
                    finished(); continue
                }
                let fd = Int32(e.ident)
                guard active.contains(fd) else { continue }
                // One bounded read per event: a busy writer cannot starve the
                // other stream, the deadline, or cancellation. Level-triggered.
                let got = read(fd, &buffer, buffer.count)
                if got < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    return failure("Could not drain the tool output.")
                }
                if got == 0 {
                    active.remove(fd)
                    guard change(UInt(fd), Int16(EVFILT_READ), UInt16(EV_DELETE)) else { return failure("Could not close the tool stream.") }
                } else if fd == stdoutFD {
                    let keep = min(got, outputLimit - stdout.count)
                    stdout.append(contentsOf: buffer.prefix(keep)); stdoutOverflow = stdoutOverflow || keep != got
                } else {
                    if stderr.count + got > diagnosticLimit { stderr.removeFirst(stderr.count + got - diagnosticLimit) }
                    stderr.append(contentsOf: buffer.prefix(got))
                }
            }
        }

        // A nonzero raw wait status includes both a nonzero exit and signal death.
        if status != 0 {
            let diagnostic = String(decoding: stderr.isEmpty ? stdout : stderr, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return failure(diagnostic.isEmpty ? "The tool stopped without reporting a result." : diagnostic)
        }
        guard !stdoutOverflow else { return failure("Tool output exceeded the \(outputLimit / 1024) KiB limit.") }
        guard let text = String(data: stdout, encoding: .utf8) else { return failure("Tool returned invalid UTF-8.") }
        return RunResult(ok: true, output: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

enum Phone {
    private static let directories = [
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
        "/opt/homebrew/bin", "/usr/local/bin"
    ]
    static var executable: String? {
        directories.map { $0 + "/pymobiledevice3" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    private static func run(_ args: [String], timeout: TimeInterval = 120, cancellation: RunCancellation? = nil) -> RunResult {
        guard let exe = executable else {
            return RunResult(ok: false, output: "pymobiledevice3 not found. Install it with: pipx install pymobiledevice3")
        }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (directories + ["/usr/bin", "/bin"]).joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        return ToolProcess.run(executable: exe, arguments: args, environment: env, timeout: timeout, cancellation: cancellation)
    }

    static func scanDevices(cancellation: RunCancellation? = nil) -> Result<[Device], DeviceScanError> {
        parseDevices(run(["usbmux", "list"], timeout: 30, cancellation: cancellation))
    }
    static func devices() -> [Device] { (try? scanDevices().get()) ?? [] }

    static func parseDevices(_ result: RunResult) -> Result<[Device], DeviceScanError> {
        func failed(_ text: String) -> Result<[Device], DeviceScanError> { .failure(DeviceScanError(message: text)) }
        guard result.ok else { return failed(readable(result, fallback: "Device scan failed.")) }
        struct Row: Decodable { let Identifier, UniqueDeviceID, DeviceName, ConnectionType: String? }
        guard let rows = try? JSONDecoder().decode([Row].self, from: Data(result.output.utf8)) else {
            return failed("The device list was not valid JSON.")
        }
        var found: [Device] = [], indexes: [String: Int] = [:]
        for row in rows {
            guard let id = row.Identifier ?? row.UniqueDeviceID,
                  !id.isEmpty, id.utf8.count <= 256, id.first != "-",
                  id.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }),
                  row.Identifier == nil || row.UniqueDeviceID == nil || row.Identifier == row.UniqueDeviceID else {
                return failed("The device list contained an invalid or conflicting identifier.")
            }
            let name = row.DeviceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let device = Device(udid: id, name: name.isEmpty ? "iPhone" : name,
                                isUSB: row.ConnectionType?.caseInsensitiveCompare("USB") == .orderedSame)
            if let i = indexes[id] {
                if device.isUSB && !found[i].isUSB { found[i] = device }
            } else { indexes[id] = found.count; found.append(device) }
        }
        return .success(found)
    }

    static func set(_ spot: Spot, device: Device?, cancellation: RunCancellation? = nil) -> RunResult {
        var args = ["developer", "dvt", "simulate-location", "set"]
        if let device { args += ["--udid", device.udid] }
        args += ["--userspace", "--", String(format: "%.4f", spot.latitude), String(format: "%.4f", spot.longitude)]
        return run(args, cancellation: cancellation)
    }

    static func clear(device: Device?, cancellation: RunCancellation? = nil) -> RunResult {
        var args = ["developer", "dvt", "simulate-location", "clear"]
        if let device { args += ["--udid", device.udid] }
        args += ["--userspace"]
        return run(args, cancellation: cancellation)
    }

    static func readable(_ result: RunResult, fallback: String) -> String {
        let trimmed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let start = trimmed.lastIndex(where: { $0.isNewline }).map { trimmed.index(after: $0) } ?? trimmed.startIndex
        let last = trimmed[start...].drop(while: { $0.isWhitespace })
        let prefix = last.prefix(160)
        return String(prefix) + (prefix.endIndex == last.endIndex ? "" : "…")
    }
}
