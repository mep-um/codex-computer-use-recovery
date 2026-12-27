import AppKit
import Darwin

private let folder = home.appendingPathComponent("Library/Application Support/CodexComputerUseRecovery")
private let logURL = folder.appendingPathComponent("recovery.log")

final class Agent {
    let limits: Limits
    let dryRun: Bool
    let feed = ActivityFeed()
    var attempted: Identity?
    var warned: Identity?
    var checkPending = false
    var deferred: DispatchWorkItem?
    var watch: DispatchSourceFileSystemObject?
    lazy var memory = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)

    init(_ limits: Limits, dryRun: Bool) {
        self.limits = limits
        self.dryRun = dryRun
    }

    func record(_ message: String) {
        if dryRun { print(message); return }
        let line = "\(Int(Date().timeIntervalSince1970)) \(message)\n"
        let fd = open(logURL.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0 else { return }
        if info.st_size + Int64(line.utf8.count) > 128 * 1024 { _ = ftruncate(fd, 0) }
        _ = line.withCString { write(fd, $0, line.utf8.count) }
    }

    func warn(_ target: Identity) {
        guard !dryRun, warned != target else { return }
        warned = target
        let script = #"display notification "High capture memory. Recovery is waiting for safe idle or needs attention. Check recovery status." with title "Codex Computer Use""#
        if (try? output("/usr/bin/osascript", ["-e", script], error: .activityUnavailable)) == nil {
            record("notificationFailed")
        }
    }

    func verify(_ target: Identity, before: UInt64) {
        let exited = hasExited(target)
        var after: UInt64?
        if exited == true {
            do {
                if let replacement = try helper() { after = try measure(replacement) }
                else { after = 0 }
            } catch { after = nil }
        }
        let result = Verification.result(exited: exited, before: before, after: after)
        record("verification=\(result.rawValue) before=\(before) after=\(after.map(String.init) ?? "unknown")")
        if result != .exitedAttributionDropped { warn(target) }
    }

    func evaluate(allowDeferral: Bool = true) {
        do {
            guard let target = try helper() else { record("helperAbsent"); return }
            var bytes = try measure(target)
            var pressure = currentPressure()
            let ram = ProcessInfo.processInfo.physicalMemory
            var level = limits.level(bytes, ram: ram, pressure: pressure == true)
            var sample: String { "bytes=\(bytes) ram=\(ram) level=\(level.rawValue) pressure=\(pressure.map(String.init) ?? "unknown")" }
            if level == .small && !dryRun { warned = nil; record(sample); return }
            do {
                try recover(target, dryRun: dryRun, attempted: attempted, safeguards: {
                    guard consoleReady() else { throw Block.lockedOrUnknown }
                    try self.feed.prepare(target, live: !self.dryRun)
                    try assertQuiet(target.pid)
                    if level != .small {
                        bytes = try measure(target)
                        pressure = currentPressure()
                        level = limits.level(bytes, ram: ram, pressure: pressure == true)
                        guard level != .small else { throw Block.belowThreshold }
                    }
                }, finalQuiet: {
                    try assertQuiet(target.pid)
                }, eligible: {
                    pressure = currentPressure()
                    level = self.limits.level(bytes, ram: ram, pressure: pressure == true)
                    return level != .small
                }, withQuietFeed: { action in try self.feed.withQuiet(target, live: !self.dryRun, action) },
                stillSame: { matches(target) }, consoleReady: consoleReady, terminate: { identity in
                    self.attempted = identity
                    guard kill(identity.pid, SIGTERM) == 0 else { throw Block.signalFailed }
                })
                if dryRun { record(sample + " wouldTerminate") }
                else {
                    record(sample + " sentSIGTERM")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.verify(target, before: bytes) }
                }
            } catch let block as Block {
                record(sample + " blocked=\(block.rawValue)")
                if level == .priority { warn(target) }
                if !dryRun && allowDeferral && deferred == nil &&
                   [.recentAction, .assertionActive].contains(block) { rearm() }
            }
        } catch { record("unavailable=\((error as? Block)?.rawValue ?? "unknown")") }
    }

    func rearm() {
        deferred?.cancel()
        let work = DispatchWorkItem {
            self.deferred = nil
            self.evaluate(allowDeferral: false)
        }
        deferred = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 13, execute: work)
    }

    func schedule() {
        guard !checkPending else { return }
        checkPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(750)) {
            self.checkPending = false
            self.evaluate()
        }
    }

    func observeTurns(at path: String = turnPath, parent: String = tempPath, onChange: (() -> Void)? = nil) {
        watch?.cancel()
        let dir = privateDirectory(path)
        let waiting = dir < 0
        let fd = waiting ? privateDirectory(parent) : dir
        guard fd >= 0 else { record("watchUnavailable"); return }
        let lost: DispatchSource.FileSystemEvent = [.rename, .delete, .revoke, .attrib]
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: lost.union(.write), queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self, let watch = self.watch else { return }
            if !watch.data.intersection(lost).isEmpty { self.observeTurns(at: path, parent: parent, onChange: onChange) }
            else if waiting {
                let new = privateDirectory(path)
                guard new >= 0 else { return }
                close(new)
                self.observeTurns(at: path, parent: parent, onChange: onChange)
            }
            if let onChange { onChange() } else { self.schedule() }
        }
        watch = source
        source.resume()
        if waiting {
            let new = privateDirectory(path)
            if new >= 0 { close(new); observeTurns(at: path, parent: parent, onChange: onChange) }
        }
    }

    func start() {
        do {
            try feed.start { [weak self] in self?.rearm() }
        } catch { record("activityFeedUnavailable"); exit(1) }
        if !tempPath.isEmpty { observeTurns() }
        memory.setEventHandler {
            self.schedule()
        }
        memory.resume()
        let workspace = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            _ = workspace.addObserver(forName: event, object: nil, queue: .main) { _ in self.schedule() }
        }
        _ = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { _ in self.schedule() }
        record("started routine=\(limits.routine) priority=\(limits.priority) floor=\(limits.floor)")
        schedule()
        RunLoop.main.run()
    }
}

#if !TEST
@main
struct Main {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let mode = args.first, let limits = Limits(Array(args.dropFirst())),
              ["run", "check", "status", "--dry-run", "validate", "preflight"].contains(mode) else {
            print("Usage: recovery check|status|--dry-run|run|validate|preflight [routine priority pressureFloor]")
            exit(64)
        }
        if let codexHome, !codexHome.hasPrefix("/") {
            print("CODEX_HOME must be an absolute directory path.")
            exit(64)
        }
        if mode == "validate" { return }
        if mode == "preflight" {
            if let missing = unavailableTool(executable: FileManager.default.isExecutableFile(atPath:), runLog: {
                try output("/usr/bin/log", $0, error: .activityUnavailable)
            }) {
                print("Required macOS tool unavailable or incompatible: \(missing)")
                exit(69)
            }
            print("Required macOS tools available.")
            return
        }
        guard getuid() != 0, getuid() == geteuid() else { exit(77) }
        let agent = Agent(limits, dryRun: mode != "run")
        if mode == "run" { agent.start() } else {
            print("consoleReady=\(consoleReady()) pressure=\(currentPressure().map(String.init) ?? "unknown")")
            agent.evaluate()
        }
    }
}
#endif
