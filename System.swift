import Foundation
import CoreGraphics
import Security
import Darwin

let home = FileManager.default.homeDirectoryForCurrentUser
let commandEnvironment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C", "LANG": "C"]) { _, new in new }
let codexHome = ProcessInfo.processInfo.environment["CODEX_HOME"]

func helperPaths(home: URL, custom: String?) -> Set<String> {
    // proc_pidpath reports physical paths. Resolve only configured roots,
    // never an executable or a symlink inside the required app layout.
    func physicalRoot(_ root: URL) -> URL {
        guard let path = realpath(root.path, nil) else { return root }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }
    let executable = "Codex Computer Use.app/Contents/MacOS/SkyComputerUseService"
    var roots = [home.appendingPathComponent(".codex")]
    if let custom {
        guard custom.hasPrefix("/") else { return [] }
        roots.append(URL(fileURLWithPath: custom, isDirectory: true))
    }
    var paths = Set(roots.map { physicalRoot($0).appendingPathComponent("computer-use/" + executable).path })
    for apps in [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")] {
        for app in ["ChatGPT.app", "Codex.app"] {
            let resources = app + "/Contents/Resources/cua_node/lib/node_modules/@oai/sky/"
            paths.insert(physicalRoot(apps).appendingPathComponent(resources + executable).path)
        }
    }
    return paths
}

private let permittedHelpers = helperPaths(home: home, custom: codexHome)

let tempPath: String = {
    var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
    let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &bytes, bytes.count)
    guard n > 1, n <= bytes.count else { return "" }
    return String(cString: bytes)
}()
let turnPath = tempPath + "agent-awake-turns"

func decodeOutput(_ data: Data, from path: String) -> String? {
    // pmset can include non-UTF8 bytes in unrelated process names.
    if path == "/usr/bin/pmset" { return String(decoding: data, as: UTF8.self) }
    return String(data: data, encoding: .utf8)
}

func output(_ path: String, _ args: [String], error failure: Block, allowNoMatch: Bool = false) throws -> String {
    let task = Process(), pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = args
    task.environment = commandEnvironment
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    task.standardInput = FileHandle.nullDevice
    do { try task.run() } catch { throw failure }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    task.waitUntilExit()
    guard task.terminationReason == .exit,
          task.terminationStatus == 0 || (allowNoMatch && task.terminationStatus == 1 && data.isEmpty),
          let text = decodeOutput(data, from: path) else { throw failure }
    return text
}

func pids(_ name: String) throws -> [pid_t] {
    let text = try output("/usr/bin/pgrep", ["-x", name], error: .helperUnavailable, allowNoMatch: true)
    return try text.split(separator: "\n").map {
        guard let pid = pid_t($0), pid > 1 else { throw Block.helperUnavailable }
        return pid
    }
}

func bsd(_ pid: pid_t) -> proc_bsdinfo? {
    var info = proc_bsdinfo()
    let n = Int32(MemoryLayout<proc_bsdinfo>.size)
    return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, n) == n ? info : nil
}

func signedHelper(_ pid: pid_t) -> Bool {
    var code: SecCode?, requirement: SecRequirement?
    let attributes = [kSecGuestAttributePid: NSNumber(value: pid)] as CFDictionary
    let rule = #"anchor apple generic and identifier "com.openai.sky.CUAService" and certificate leaf[subject.OU] = "2DC432GLL2""#
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
          SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess,
          let requirement else { return false }
    return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
}

func matches(_ target: Identity) -> Bool {
    let pid = target.pid
    var path = [CChar](repeating: 0, count: 4096)
    guard pid > 1, pid != getppid(), getuid() != 0, getuid() == geteuid(),
          proc_pidpath(pid, &path, UInt32(path.count)) > 0, permittedHelpers.contains(String(cString: path)),
          signedHelper(pid), let info = bsd(pid), info.pbi_status != SZOMB,
          info.pbi_uid == getuid(), info.pbi_ruid == getuid(),
          info.pbi_start_tvsec == target.seconds, info.pbi_start_tvusec == target.micros else { return false }
    return true
}

func helper() throws -> Identity? {
    var found: Identity?
    for pid in try pids("SkyComputerUseService") {
        guard let info = bsd(pid) else { throw Block.helperUnavailable }
        if info.pbi_status == SZOMB { continue }
        let identity = Identity(pid: pid, seconds: info.pbi_start_tvsec, micros: info.pbi_start_tvusec)
        guard found == nil, matches(identity) else { throw Block.helperUnavailable }
        found = identity
    }
    return found
}

func measure(_ target: Identity) throws -> UInt64 {
    let servers = try pids("WindowServer")
    guard servers.count == 1, let server = servers.first, matches(target) else { throw Block.identityChanged }
    let report = try output("/usr/bin/IOSDebug", ["-pid", String(target.pid)], error: .surfacesUnavailable)
    let bytes = try captureBytes(report, server: server)
    guard try pids("WindowServer") == servers, try helper() == target else { throw Block.identityChanged }
    return bytes
}

func consoleReady() -> Bool {
    unlocked(CGSessionCopyCurrentDictionary() as? [String: Any], uid: getuid())
}

func assertQuiet(_ pid: pid_t) throws {
    let predicate = #"process == "SkyComputerUseService" AND processIdentifier == \#(pid) AND ((category == "Computer Use" AND type == signpostEvent) OR category == "Screenshot Implementation" OR category == "Accessibility" OR category == "SystemSelection" OR category == "TransformedUIElement" OR category CONTAINS[c] "Locked Use" OR category CONTAINS[c] "Mouse" OR category CONTAINS[c] "Keyboard")"#
    try checkActivity(output("/usr/bin/log", ["show", "--info", "--debug", "--signpost", "--loss", "--last", "12s", "--style", "compact", "--predicate", predicate], error: .activityUnavailable))
    try checkAssertions(output("/usr/bin/pmset", ["-g", "assertions"], error: .assertionsUnavailable))
}

func privateDirectory(_ path: String) -> Int32 {
    let file = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard file >= 0 else { return -1 }
    var info = stat()
    guard fstat(file, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else {
        close(file)
        return -1
    }
    return file
}

func hasExited(_ target: Identity) -> Bool? {
    var exited: Bool?
    if let current = bsd(target.pid) {
        exited = current.pbi_status == SZOMB || current.pbi_start_tvsec != target.seconds ||
                 current.pbi_start_tvusec != target.micros
    } else if kill(target.pid, 0) == -1 && errno == ESRCH {
        exited = true
    }
    return exited
}

func pressureFlag(_ value: Int32) -> Bool? {
    switch value {
    case 1: return false
    case 2, 4: return true
    default: return nil
    }
}

func currentPressure() -> Bool? {
    var level: Int32 = 0
    var size = MemoryLayout.size(ofValue: level)
    guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0,
          size == MemoryLayout.size(ofValue: level) else { return nil }
    return pressureFlag(level)
}
