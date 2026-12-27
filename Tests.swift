import Foundation
import Darwin

func expect(_ block: Block, _ body: () throws -> Void) {
    do { try body(); fatalError("missing block: \(block)") }
    catch { precondition(error as? Block == block, "unexpected \(error)") }
}

@main
struct Tests {
    static func main() throws {
        let syntheticHome = URL(fileURLWithPath: "/Volumes/Test Users/Example User")
        let customRoot = "/Volumes/External Drive/Custom Codex"
        let suffix = "Codex Computer Use.app/Contents/MacOS/SkyComputerUseService"
        let appSuffix = "/Contents/Resources/cua_node/lib/node_modules/@oai/sky/" + suffix
        let defaults = helperPaths(home: syntheticHome, custom: nil)
        let paths = helperPaths(home: syntheticHome, custom: customRoot)
        precondition(defaults.count == 5 && paths.count == 6 && defaults.isSubset(of: paths))
        precondition(defaults.contains(syntheticHome.path + "/.codex/computer-use/" + suffix))
        precondition(paths.contains(customRoot + "/computer-use/" + suffix))
        precondition(!defaults.contains(customRoot + "/computer-use/" + suffix))
        for app in ["ChatGPT.app", "Codex.app"] {
            precondition(paths.contains("/Applications/" + app + appSuffix))
            precondition(paths.contains(syntheticHome.path + "/Applications/" + app + appSuffix))
        }
        for unsupported in ["", ".codex", "~/Custom", "../other"] {
            precondition(helperPaths(home: syntheticHome, custom: unsupported).isEmpty)
        }
        for wrong in ["/Applications/Codex Beta.app" + appSuffix, "/tmp/Codex.app" + appSuffix,
                      customRoot + "/" + suffix, customRoot + "/computer-use/" + suffix + ".copy"] {
            precondition(!paths.contains(wrong))
        }
        precondition(commandEnvironment["LC_ALL"] == "C" && commandEnvironment["LANG"] == "C")
        print("PASS exact bundled, default and custom helper locations, rejected lookalikes and fixed locale")

        let logHeader = "Timestamp               Ty Process[PID:TID]\n"
        func probe(_ args: [String]) throws -> String {
            precondition(args.contains("--signpost") && args.contains("--predicate"))
            if args.first == "show" { precondition(args.contains("--loss")); return logHeader }
            precondition(args.first == "stream" && args.contains("--timeout"))
            return "Filtering the log data using synthetic predicate"
        }
        precondition(unavailableTool(executable: { _ in true }, runLog: probe) == nil)
        precondition(unavailableTool(executable: { $0 != "/usr/bin/IOSDebug" }, runLog: probe) == "/usr/bin/IOSDebug")
        precondition(unavailableTool(executable: { _ in true }, runLog: { _ in "unsupported" }) == "log show")
        precondition(unavailableTool(executable: { _ in true }, runLog: { args in
            if args.first == "stream" { throw Block.activityUnavailable }
            return logHeader
        }) == "log stream")
        print("PASS missing tools, unsupported log options and valid preflight without a helper")

        let limits = Limits([])!
        precondition(pressureFlag(1) == false && pressureFlag(2) == true && pressureFlag(4) == true)
        precondition(pressureFlag(0) == nil && pressureFlag(3) == nil)
        precondition(Limits(["0", "30", "5"]) == nil && Limits(["30", "30", "5"]) == nil)
        precondition(Limits(["15", "101", "5"]) == nil && Limits(["15", "30", "16"]) == nil)
        for (value, pressure, level) in [(149, false, Level.small), (150, false, .routine),
                                         (299, false, .routine), (300, false, .priority),
                                         (49, true, .small), (50, true, .priority)] {
            precondition(limits.level(UInt64(value), ram: 1000, pressure: pressure) == level)
        }
        print("PASS threshold boundaries and pressure floor")

        // Synthetic examples preserve the field layout of the macOS reports.
        let row = "sid: 0000000f rc:   2 dims: 2048 x 1024 fmt: 42475241 (BGRA) size: 000000800000 8.0 MB res:    0 KB dirty: 8.0 MB wired: n cache: Copyback purge: NonVolatile use: 1 global: n name: <SL.462:CaptureSurface>"
        let fixture = "IOSurface Debug Configuration\nMemory Regions\n\(row)\n\(row)\n" +
            row.replacingOccurrences(of: "462:", with: "461:") + "\nTotal Size: 16.0 MB Total Dirty: 16.0 MB"
        let bytes = try captureBytes(fixture, server: 462)
        precondition(bytes == 0x800000)
        let foreign = try captureBytes(fixture, server: 46)
        precondition(foreign == 0)
        expect(.surfacesUnavailable) { _ = try captureBytes(row, server: 462) }
        expect(.surfacesUnavailable) { _ = try captureBytes(fixture + "\n" + row.replacingOccurrences(of: "800000", with: "900000"), server: 462) }
        print("PASS exact hex, duplicate, foreign, missing and inconsistent capture rows")

        let header = "Timestamp               Ty Process[PID:TID]\n"
        try checkActivity(header)
        expect(.activityUnavailable) { try checkActivity("") }
        expect(.recentAction) { try checkActivity(header + "activity") }
        let pm = "Assertion status system-wide:\nListed by owning process:\n"
        try checkAssertions(pm)
        let mixed = Data(pm.utf8) + Data([0xff])
        try checkAssertions(decodeOutput(mixed, from: "/usr/bin/pmset")!)
        precondition(decodeOutput(mixed, from: "/usr/bin/log") == nil)
        expect(.assertionActive) {
            try checkAssertions(decodeOutput(mixed + Data("Capturing".utf8), from: "/usr/bin/pmset")!)
        }
        expect(.assertionsUnavailable) { try checkAssertions("") }
        try checkAssertions(pm + "pid 1234(Agent Awake): PreventUserIdleSystemSleep named: Agent Awake")
        for name in ["Capturing", "SkyComputerUseService", "CUALockScreen"] {
            expect(.assertionActive) { try checkAssertions(pm + name) }
        }
        var session: [String: Any] = ["kCGSSessionOnConsoleKey": true, "kCGSessionLoginDoneKey": true,
                                     "kCGSSessionUserIDKey": UInt32(501)]
        precondition(unlocked(session, uid: 501) && !unlocked(nil, uid: 501) && !unlocked(session, uid: 502))
        session["CGSSessionScreenLockedTime"] = 1
        precondition(!unlocked(session, uid: 501))
        session["CGSSessionScreenLockedTime"] = nil
        session["CGSSessionScreenIsLocked"] = true
        precondition(!unlocked(session, uid: 501))
        print("PASS assertion, activity, console and missing-input guards")

        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        for name in [".codex", "Other Codex", "Applications"] {
            let base = dir.appendingPathComponent("physical " + name)
            try fm.createDirectory(at: base, withIntermediateDirectories: false)
            try fm.createSymbolicLink(at: dir.appendingPathComponent(name), withDestinationURL: base)
        }
        let redirected = dir.appendingPathComponent("stray")
        try fm.createDirectory(at: redirected, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: dir.appendingPathComponent("physical .codex/computer-use"),
                                  withDestinationURL: redirected)
        let linked = helperPaths(home: dir, custom: dir.appendingPathComponent("Other Codex").path)
        let physical = dir.resolvingSymlinksInPath().path
        precondition(linked.contains(physical + "/physical .codex/computer-use/" + suffix))
        precondition(linked.contains(physical + "/physical Other Codex/computer-use/" + suffix))
        precondition(linked.contains(physical + "/physical Applications/Codex.app" + appSuffix))
        precondition(!linked.contains(physical + "/stray/" + suffix))
        precondition(!linked.contains(physical + "/physical Applications/Unrelated.app" + appSuffix))
        print("PASS symlinked installation roots and rejected redirected helper suffix")

        let marker = dir.appendingPathComponent("codex-fixture.active")
        try Data().write(to: dir.appendingPathComponent("claude-stale.active"))
        try Data().write(to: marker)
        let target = Identity(pid: 12345, seconds: 1, micros: 2)
        var sent = [Identity]()
        var activity = ActivityState()
        let begin = "2025-01-01 12:00:00.000 Sp SkyComputerUseService[12345:abcd] [inc.software.app:Computer Use] [spid 0xabc, process, begin] Capture Screenshot"
        let end = begin.replacingOccurrences(of: "begin]", with: "  end]")
        var incarnation = target
        var live = ActivityState { _ in incarnation }
        try live.consume(header, now: 0)
        var history = ActivityState()
        try history.consume(header, now: 0)
        live.seed(target, history: history)
        expect(.activityUnavailable) { try live.check(target.pid, now: 30) }
        expect(.activityUnavailable) { try history.consume("2025-01-01 12:00:00.000 Ls 3 messages lost", now: 0) }
        try history.consume(begin, now: 0)
        live = ActivityState { _ in incarnation }
        try live.consume(header, now: 0)
        try live.consume(end, now: 1)
        precondition(live.endedBeforeReplay[target.pid] == [0xabc])
        live.seed(target, history: history)
        try live.check(target.pid, now: 20)
        precondition(live.endedBeforeReplay.isEmpty)
        try live.consume(end, now: 21)
        precondition(live.endedBeforeReplay.isEmpty)
        try history.consume(end, now: 0)
        var late = ActivityState { _ in target }
        try late.consume(header, now: 0)
        late.seed(target, history: history)
        try late.check(target.pid, now: 20)
        var busy = ActivityState { _ in target }
        try busy.consume(header, now: 0)
        try busy.consume(begin, now: 1)
        busy.seed(target, history: history)
        expect(.operationActive) { try busy.check(target.pid, now: 30) }
        try live.consume(begin, now: 22)
        incarnation = Identity(pid: target.pid, seconds: target.seconds + 1, micros: 1)
        live.seed(incarnation, history: ActivityState())
        expect(.activityUnavailable) { try live.check(target.pid, now: 50) }
        try live.consume(end, now: 51)
        try live.check(target.pid, now: 65)
        print("PASS pre-replay end, live open, history completion, missing evidence, loss and reused PID")

        let streamPipe = Pipe()
        let fd = streamPipe.fileHandleForReading.fileDescriptor
        precondition(fcntl(fd, F_SETFL, O_NONBLOCK) == 0)
        var stream = ActivityState()
        streamPipe.fileHandleForWriting.write(Data((header + begin.prefix(20)).utf8))
        let partial = try stream.drain(fd, now: 0)
        precondition(!partial)
        expect(.activityUnavailable) { try stream.check(target.pid, now: 100) }
        streamPipe.fileHandleForWriting.write(Data((String(begin.dropFirst(20)) + "\n").utf8))
        let began = try stream.drain(fd, now: 1)
        precondition(began)
        expect(.operationActive) { try stream.check(target.pid, now: 100) }
        streamPipe.fileHandleForWriting.write(Data((end + "\n").utf8))
        let ended = try stream.drain(fd, now: 101)
        precondition(ended)
        try stream.check(target.pid, now: 114)
        try streamPipe.fileHandleForWriting.close()
        expect(.activityUnavailable) { _ = try stream.drain(fd, now: 115) }
        print("PASS partial pipe record, final drain, operation end and broken feed")
        var now: TimeInterval = 0
        func attempt(same: Bool = true, ready: Bool = true, dry: Bool = false,
                     prior: Identity? = nil, finalLog: String = header, finalPressure: Bool? = true,
                     finalBytes: UInt64 = 50) throws {
            try recover(target, dryRun: dry, attempted: prior, safeguards: {
                try checkAssertions(pm + "pid 1234(Agent Awake): PreventUserIdleSystemSleep named: Agent Awake")
                try checkActivity(header)
            }, finalQuiet: { try checkActivity(finalLog) }, eligible: {
                limits.level(finalBytes, ram: 1000, pressure: finalPressure == true) != .small
            }, withQuietFeed: { action in
                try activity.check(target.pid, now: now)
                try action()
            },
            stillSame: { same }, consoleReady: { ready }, terminate: { sent.append($0) })
        }
        expect(.activityUnavailable) { try attempt() }
        try activity.consume("Filtering the log data using ...", now: now)
        expect(.activityUnavailable) { try activity.consume("malformed signpost", now: now) }
        try activity.consume(begin, now: now)
        try activity.consume(begin.replacingOccurrences(of: "12345:", with: "23456:"), now: now)
        now = 90
        expect(.operationActive) { try attempt() }
        try activity.consume(end.replacingOccurrences(of: "0xabc", with: "0xdef"), now: now)
        expect(.operationActive) { try attempt() }
        let observer = Agent(limits, dryRun: true)
        observer.rearm()
        let previous = observer.deferred!
        if try activity.consume(end, now: now) { observer.rearm() }
        precondition(previous.isCancelled && observer.deferred?.isCancelled == false)
        observer.deferred?.cancel()
        expect(.recentAction) { try attempt() }
        now += 12
        try attempt(dry: true)
        expect(.operationActive) { try activity.check(23456, now: now) }
        print("PASS unready feed, long operation, mismatched end, PID isolation and quiet rearm")
        var idle = false
        observer.observeTurns(at: dir.path, parent: dir.deletingLastPathComponent().path) { idle = true }
        try Data().write(to: dir.appendingPathComponent("fixture-done-1"))
        let deadline = Date().addingTimeInterval(3)
        while !idle && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        precondition(idle)
        observer.watch?.cancel()
        let writer = privateDirectory(dir.path)
        precondition(writer >= 0 && flock(writer, LOCK_EX | LOCK_NB) == 0)
        defer { close(writer) }
        expect(.identityChanged) { try attempt(same: false) }
        expect(.lockedOrUnknown) { try attempt(ready: false) }
        expect(.alreadyAttempted) { try attempt(prior: target) }
        expect(.recentAction) { try attempt(finalLog: header + "new action") }
        expect(.belowThreshold) { try attempt(finalPressure: false) }
        expect(.belowThreshold) { try attempt(finalPressure: nil) }
        expect(.belowThreshold) { try attempt(finalBytes: 49) }
        print("PASS new activity, cleared or unknown pressure and shrinking attribution")
        try attempt(dry: true)
        precondition(sent.isEmpty)
        try attempt()
        precondition(sent == [target])
        print("PASS optional directory event, ordinary and stale turns, busy lock, identity, dry run and exact single target")
        func child() throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["10"]
            try process.run()
            return process
        }
        let victim = try child()
        defer { if victim.isRunning { victim.terminate() }; victim.waitUntilExit() }
        let sentinel = try child()
        defer { if sentinel.isRunning { sentinel.terminate() }; sentinel.waitUntilExit() }
        let info = bsd(victim.processIdentifier)!
        let owned = Identity(pid: victim.processIdentifier, seconds: info.pbi_start_tvsec, micros: info.pbi_start_tvusec)
        precondition(!matches(owned) && hasExited(owned) == false)
        try recover(owned, dryRun: false, attempted: nil, safeguards: {}, finalQuiet: {}, eligible: { true },
                    withQuietFeed: { action in try action() },
                    stillSame: { victim.isRunning && hasExited(owned) == false }, consoleReady: { true },
                    terminate: { exact in
                        precondition(exact == owned && exact.pid == victim.processIdentifier)
                        precondition(kill(exact.pid, SIGTERM) == 0)
                    })
        victim.waitUntilExit()
        precondition(victim.terminationReason == .uncaughtSignal && victim.terminationStatus == SIGTERM)
        precondition(sentinel.isRunning)
        precondition(Verification.result(exited: hasExited(owned), before: 10, after: 0) == .exitedAttributionDropped)
        print("PASS test-owned SIGTERM, protected sentinel and observed exit")
        precondition(Verification.result(exited: true, before: 10, after: 10) == .exitedDropUnknown)
        precondition(Verification.result(exited: false, before: 10, after: 0) == .stillRunning)
        precondition(Verification.result(exited: nil, before: 10, after: nil) == .unknown)
        print("PASS exit and attributed memory verification")
    }
}
