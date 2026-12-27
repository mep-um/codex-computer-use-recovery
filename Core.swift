import Foundation

struct Limits {
    let routine: Int
    let priority: Int
    let floor: Int

    init?(_ values: [String]) {
        let args = values.isEmpty ? ["15", "30", "5"] : values
        guard args.count == 3, let minimum = Int(args[2]), minimum > 0, let low = Int(args[0]), let high = Int(args[1]),
              minimum <= low, low < high, high <= 100 else { return nil }
        floor = minimum
        routine = low
        priority = high
    }

    func level(_ bytes: UInt64, ram: UInt64, pressure: Bool) -> Level {
        func reached(_ percentage: Int) -> Bool {
            // Round the required bytes up, including on nonintegral percentages.
            bytes >= (ram * UInt64(percentage) + 99) / 100
        }
        if reached(priority) || (pressure && reached(floor)) { return .priority }
        return reached(routine) ? .routine : .small
    }
}

enum Level: String { case small, routine, priority }
struct Identity: Equatable {
    let pid: Int32
    let seconds: UInt64
    let micros: UInt64
}

enum Block: String, Error {
    case operationActive, lockedOrUnknown, assertionsUnavailable, assertionActive
    case activityUnavailable, recentAction, helperUnavailable, identityChanged, surfacesUnavailable
    case alreadyAttempted, signalFailed, belowThreshold
}

func captureBytes(_ report: String, server: Int32) throws -> UInt64 {
    guard report.contains("IOSurface Debug Configuration"), report.contains("Memory Regions"),
          report.contains("Total Size:"), report.contains("Total Dirty:") else { throw Block.surfacesUnavailable }
    var sizes = [UInt64: UInt64]()
    let name = "<SL.\(server):CaptureSurface>"
    for line in report.split(separator: "\n") where line.contains(name) {
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard let id = fields.firstIndex(of: "sid:"), id + 1 < fields.count,
              let sid = UInt64(fields[id + 1], radix: 16),
              let index = fields.firstIndex(of: "size:"), index + 1 < fields.count,
              let size = UInt64(fields[index + 1], radix: 16), size > 0,
              sizes[sid] == nil || sizes[sid] == size else { throw Block.surfacesUnavailable }
        sizes[sid] = size
    }
    return try sizes.values.reduce(0) { partial, size in
        let sum = partial.addingReportingOverflow(size)
        guard !sum.overflow else { throw Block.surfacesUnavailable }
        return sum.partialValue
    }
}

func checkAssertions(_ output: String) throws {
    guard output.contains("Assertion status system-wide:"), output.contains("Listed by owning process:") else {
        throw Block.assertionsUnavailable
    }
    let normalized = output.lowercased()
    if ["capturing", "skycomputeruse", "cualockscreen"].contains(where: normalized.contains) {
        throw Block.assertionActive
    }
}

func checkActivity(_ output: String) throws {
    let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    guard let header = lines.firstIndex(where: { $0.hasPrefix("Timestamp") && $0.contains("Process") }) else {
        throw Block.activityUnavailable
    }
    if lines.dropFirst(header + 1).contains(where: { !$0.isEmpty }) { throw Block.recentAction }
}

func unlocked(_ session: [String: Any]?, uid: uid_t) -> Bool {
    guard let session, session["kCGSSessionOnConsoleKey"] as? Bool == true,
          session["kCGSessionLoginDoneKey"] as? Bool == true,
          session["kCGSSessionUserIDKey"] as? UInt32 == uid else { return false }
    return session.allSatisfy { key, value in
        let name = key.lowercased()
        if name.contains("lock") && name.contains("time") { return false }
        return !name.contains("screenislocked") || (value as? Bool == false)
    }
}

// Final stream drain follows the potentially slow identity and console checks.
func recover(_ target: Identity, dryRun: Bool, attempted: Identity?,
             safeguards: () throws -> Void, finalQuiet: () throws -> Void,
             eligible: @escaping () -> Bool, withQuietFeed: (() throws -> Void) throws -> Void,
             stillSame: @escaping () -> Bool, consoleReady: @escaping () -> Bool,
             terminate: @escaping (Identity) throws -> Void) throws {
    guard attempted != target else { throw Block.alreadyAttempted }
    try safeguards()
    try finalQuiet()
    guard consoleReady() else { throw Block.lockedOrUnknown }
    guard stillSame() else { throw Block.identityChanged }
    try withQuietFeed {
        guard eligible() else { throw Block.belowThreshold }
        if !dryRun { try terminate(target) }
    }
}

enum Verification: String {
    case exitedAttributionDropped, exitedDropUnknown, stillRunning, unknown
    static func result(exited: Bool?, before: UInt64, after: UInt64?) -> Self {
        guard let exited else { return .unknown }
        guard exited else { return .stillRunning }
        guard let after, after < before else { return .exitedDropUnknown }
        return .exitedAttributionDropped
    }
}
