import Foundation
import DeviceActivity
import ManagedSettings
import Darwin

// Only the current protection window is shared with the monitor. No usage or health data.
extension ProtectionSession {
    var activity: DeviceActivityName { DeviceActivityName(ProtectionState.activityPrefix + id.uuidString) }
}

enum ProtectionState {
    static let groupID = "group.com.harshkapilvyas.lockedin.protection"
    static let activityPrefix = "lockedin.protection."
    static let storeName = ManagedSettingsStore.Name("lockedin.protection")
    private struct Record: Codable { var session: ProtectionSession? }

    enum Failure: LocalizedError {
        case unavailable, unreadable, changedWindow
        var errorDescription: String? {
            switch self {
            case .unavailable: return "Screen Time protection is unavailable in this build. It needs a signed iPhone build with its shared container configured."
            case .unreadable: return "The saved protection window could not be read. Stop protection, then try again."
            case .changedWindow: return "The protection window changed before it could be started. Please try again."
            }
        }
    }

    // Serialize the app and extension's check-and-clear operations. A late callback from an
    // earlier window must not remove the shields belonging to a newly started window.
    static func withSession<T>(_ operation: (inout ProtectionSession?) throws -> T) throws -> T {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else { throw Failure.unavailable }
        let directory = container.appendingPathComponent("Protection", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var protectedDirectory = directory
        var excluded = URLResourceValues(); excluded.isExcludedFromBackup = true
        try protectedDirectory.setResourceValues(excluded)
        let lockURL = directory.appendingPathComponent("window.lock")
        let descriptor = lockURL.path.withCString { Darwin.open($0, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR) }
        guard descriptor >= 0 else { throw Failure.unavailable }
        defer { Darwin.close(descriptor) }
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: lockURL.path)
        try acquireLock(descriptor)
        defer { flock(descriptor, LOCK_UN) }

        let url = directory.appendingPathComponent("window.json")
        var session: ProtectionSession?
        if FileManager.default.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            guard data.count < 16_384, let record = try? JSONDecoder().decode(Record.self, from: data) else { throw Failure.unreadable }
            session = record.session
        }
        let before = session
        let result = try operation(&session)
        if session != before || !FileManager.default.fileExists(atPath: url.path) {
            try JSONEncoder().encode(Record(session: session)).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        return result
    }

    static func clearShields() { ManagedSettingsStore(named: storeName).clearAllSettings() }

    static func stopMonitoring() {
        let center = DeviceActivityCenter()
        let ours = center.activities.filter { $0.rawValue.hasPrefix(activityPrefix) }
        if !ours.isEmpty { center.stopMonitoring(ours) }
    }

    // Also usable when a damaged record cannot be decoded; the Stop button is an escape.
    static func discardRecord() throws {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID) else { throw Failure.unavailable }
        let directory = container.appendingPathComponent("Protection", isDirectory: true)
        let lockURL = directory.appendingPathComponent("window.lock")
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let descriptor = lockURL.path.withCString { Darwin.open($0, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR) }
        guard descriptor >= 0 else { throw Failure.unavailable }
        defer { Darwin.close(descriptor) }
        try acquireLock(descriptor)
        defer { flock(descriptor, LOCK_UN) }
        let url = directory.appendingPathComponent("window.json")
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private static func acquireLock(_ descriptor: Int32) throws {
        // A suspended extension must not leave the app's main thread waiting forever.
        // App callers fail open; a monitor callback must never clear a different
        // generation merely because it could not acquire or read this lock.
        for _ in 0..<100 {
            if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return }
            guard errno == EWOULDBLOCK || errno == EAGAIN else { throw Failure.unavailable }
            usleep(10_000)
        }
        throw Failure.unavailable
    }
}
