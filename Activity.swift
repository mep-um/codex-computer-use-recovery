import Foundation
import Darwin

private let signposts = #"process == "SkyComputerUseService" AND category == "Computer Use" AND type == signpostEvent"#

// Check tool availability before replacing an installed job. No running
// helper is needed and the probe cannot return another user's activity.
func unavailableTool(executable: (String) -> Bool, runLog: ([String]) throws -> String) -> String? {
    for path in ["/usr/bin/IOSDebug", "/usr/bin/pgrep", "/usr/bin/pmset", "/usr/bin/log", "/usr/bin/osascript"] {
        if !executable(path) { return path }
    }
    let predicate = signposts + " AND processIdentifier == 1"
    guard let history = try? runLog(["show", "--style", "compact", "--info", "--debug", "--signpost",
                                     "--loss", "--last", "1s", "--predicate", predicate]),
          history.contains("Timestamp"), history.contains("Process[PID:TID]") else { return "log show" }
    guard let stream = try? runLog(["stream", "--style", "compact", "--level", "debug", "--signpost",
                                    "--timeout", "1", "--predicate", predicate]),
          stream.hasPrefix("Filtering the log data using ") || stream.hasPrefix("Timestamp ") else { return "log stream" }
    return nil
}

// Retain operation IDs and monotonic timestamps only. Never retain action text.
struct ActivityState {
    var ready = false
    var open = [pid_t: Set<UInt64>]()
    var last = [pid_t: TimeInterval]()
    private var completed = Set<pid_t>()
    private var identities = [pid_t: Identity]()
    private(set) var endedBeforeReplay = [pid_t: Set<UInt64>]()
    private var seeded = Set<pid_t>()
    private let liveIdentity: ((pid_t) -> Identity?)?

    init(liveIdentity: ((pid_t) -> Identity?)? = nil) {
        self.liveIdentity = liveIdentity
    }

    mutating func select(_ target: Identity) {
        let pid = target.pid
        guard identities[pid] != target else { return }
        identities[pid] = target
        open[pid] = nil
        last[pid] = nil
        completed.remove(pid)
        endedBeforeReplay[pid] = nil
        seeded.remove(pid)
    }

    mutating func seed(_ target: Identity, history: ActivityState) {
        select(target)
        let pid = target.pid
        // Even an end received before the replay started outranks an older
        // persisted begin. Live opens remain authoritative as well.
        let unresolved = (history.open[pid] ?? []).subtracting(endedBeforeReplay[pid] ?? [])
        open[pid, default: []].formUnion(unresolved)
        if history.completed.contains(pid) { completed.insert(pid) }
        endedBeforeReplay[pid] = nil
        seeded.insert(pid)
    }

    @discardableResult
    mutating func consume(_ line: String, now: TimeInterval) throws -> Bool {
        if line.hasPrefix("Filtering the log data using ") || line.hasPrefix("Timestamp ") {
            ready = true
            return false
        }
        // --loss includes loss records alongside signposts. Accept only real
        // compact signpost rows, so a loss or unknown format blocks recovery.
        guard let proc = line.range(of: " Sp SkyComputerUseService["),
              let pid = pid_t(line[proc.upperBound...].prefix(while: \.isNumber)), pid > 1,
              let start = line.range(of: "[spid 0x"), let end = line[start.upperBound...].firstIndex(of: "]") else {
            throw Block.activityUnavailable
        }
        let fields = line[start.upperBound..<end].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard fields.count == 3, let id = UInt64(fields[0], radix: 16), fields[1] == "process" else {
            throw Block.activityUnavailable
        }
        if let liveIdentity {
            guard let target = liveIdentity(pid) else { throw Block.activityUnavailable }
            select(target)
        }
        switch fields[2] {
        case "begin": open[pid, default: []].insert(id)
        case "end":
            open[pid]?.remove(id)
            completed.insert(pid)
            if liveIdentity != nil && !seeded.contains(pid) {
                endedBeforeReplay[pid, default: []].insert(id)
            }
        case "event": break
        default: throw Block.activityUnavailable
        }
        last[pid] = now
        return true
    }

    private var pending = Data()

    mutating func drain(_ fd: Int32, now: TimeInterval) throws -> Bool {
        var buffer = [UInt8](repeating: 0, count: 16384)
        var activity = false
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 && errno == EINTR { continue }
            if n < 0 && errno == EAGAIN { break }
            guard n > 0 else { throw Block.activityUnavailable }
            pending.append(contentsOf: buffer.prefix(n))
            while let end = pending.firstIndex(of: 10) {
                guard let line = String(data: pending[..<end], encoding: .utf8) else {
                    throw Block.activityUnavailable
                }
                pending.removeSubrange(...end)
                if try consume(line, now: now) { activity = true }
            }
            if pending.count > 16384 { throw Block.activityUnavailable }
        }
        return activity
    }

    func check(_ pid: pid_t, now: TimeInterval) throws {
        guard ready, pending.isEmpty else { throw Block.activityUnavailable }
        guard open[pid]?.isEmpty != false else { throw Block.operationActive }
        guard completed.contains(pid) else { throw Block.activityUnavailable }
        if let time = last[pid], now - time < 12 { throw Block.recentAction }
    }
}

// Replay just this helper's existing intervals once. Read incrementally, outside
// the live reader queue, so a long-lived helper cannot fill memory or stall it.
private func priorOperations(_ target: Identity) throws -> ActivityState {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let start = format.string(from: Date(timeIntervalSince1970: Double(target.seconds)))
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    process.arguments = ["show", "--style", "compact", "--info", "--debug", "--signpost", "--loss",
                         "--predicate", signposts + " AND processIdentifier == \(target.pid)", "--start", start]
    process.environment = commandEnvironment
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    let copy = dup(pipe.fileHandleForReading.fileDescriptor)
    guard copy >= 0 else { throw Block.activityUnavailable }
    guard let file = fdopen(copy, "r") else { close(copy); throw Block.activityUnavailable }
    defer { fclose(file) }
    do { try process.run() } catch { throw Block.activityUnavailable }
    defer {
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }
    var state = ActivityState()
    var buffer = [CChar](repeating: 0, count: 16384)
    while fgets(&buffer, Int32(buffer.count), file) != nil {
        guard let line = String(validatingUTF8: buffer), line.hasSuffix("\n") else { throw Block.activityUnavailable }
        try state.consume(line, now: 0)
    }
    process.waitUntilExit()
    guard feof(file) != 0, state.ready, process.terminationReason == .exit,
          process.terminationStatus == 0 else { throw Block.activityUnavailable }
    return state
}

final class ActivityFeed {
    private let reader = DispatchQueue(label: "recovery.activity")
    private var state = ActivityState { pid in
        guard let info = bsd(pid) else { return nil }
        return Identity(pid: pid, seconds: info.pbi_start_tvsec, micros: info.pbi_start_tvusec)
    }
    private var prepared: Identity?
    private let stream = Process()
    private lazy var pipe = Pipe()
    private var source: DispatchSourceRead?
    private var shutdown: DispatchSourceSignal?
    private var changed: (() -> Void)?
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func start(changed: @escaping () -> Void) throws {
        self.changed = changed
        stream.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        stream.arguments = ["stream", "--style", "compact", "--level", "debug", "--signpost", "--predicate", signposts]
        stream.environment = commandEnvironment
        stream.standardOutput = pipe
        stream.standardError = FileHandle.nullDevice
        let fd = pipe.fileHandleForReading.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Block.activityUnavailable }
        try stream.run()
        signal(SIGTERM, SIG_IGN)
        let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: reader)
        stop.setEventHandler { self.finish(0) }
        shutdown = stop
        stop.resume()
        let input = DispatchSource.makeReadSource(fileDescriptor: fd, queue: reader)
        input.setEventHandler { self.drain() }
        source = input
        input.resume()
    }

    private func finish(_ status: Int32) -> Never {
        if stream.isRunning { stream.terminate() }
        stream.waitUntilExit()
        exit(status)
    }

    // The same serial queue drains notifications during a main-thread scan
    // and checks for any newly arrived data immediately before SIGTERM.
    private func drain() {
        let activity: Bool
        do { activity = try state.drain(pipe.fileHandleForReading.fileDescriptor, now: now) }
        catch { finish(1) }
        if activity { DispatchQueue.main.async { self.changed?() } }
    }

    func prepare(_ target: Identity, live: Bool) throws {
        if prepared != target {
            let prior = reader.sync {
                state.select(target)
                return state.last[target.pid]
            }
            let history = try priorOperations(target)
            try reader.sync {
                if live { drain() } else { state.ready = true }
                // An intervening end might invalidate the replay. Let the
                // quiet callback retry instead of overwriting newer evidence.
                guard state.last[target.pid] == prior else { throw Block.recentAction }
                state.seed(target, history: history)
                prepared = target
            }
        }
        try withQuiet(target, live: live) {}
    }

    func withQuiet(_ target: Identity, live: Bool, _ action: () throws -> Void) throws {
        try reader.sync {
            if live {
                drain()
                guard stream.isRunning else { throw Block.activityUnavailable }
            }
            guard prepared == target else { throw Block.activityUnavailable }
            try state.check(target.pid, now: now)
            try action()
        }
    }
}
