import AppKit
import Darwin
import Foundation
import ServiceManagement

/// Advisory POSIX `flock` guard that prevents concurrent instances even when launched
/// outside a bundle or racing during rapid double-launches.
final class SingleInstanceLock {
    enum AcquireResult: Equatable {
        case acquired
        case alreadyLocked
        case unavailable
    }

    let lockFileURL: URL
    private var fileDescriptor: Int32 = -1

    init(directory: URL = RuntimeStateStore.defaultDirectoryURL, filename: String = "instance.lock") {
        self.lockFileURL = directory.appendingPathComponent(filename)
    }

    deinit {
        release()
    }

    func tryAcquire() -> AcquireResult {
        guard fileDescriptor < 0 else { return .acquired }
        let dir = lockFileURL.deletingLastPathComponent()
        do {
            try RuntimeStateStore.ensurePrivateDirectory(dir)
        } catch {
            AppLogger.log("Failed to prepare lock directory \(dir.path): \(error.localizedDescription)")
            return .unavailable
        }

        let fd = open(lockFileURL.path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            AppLogger.log("Failed to open lock file \(lockFileURL.path): errno=\(errno)")
            return .unavailable
        }

        _ = fchmod(fd, S_IRUSR | S_IWUSR)
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let err = errno
            close(fd)
            if err == EWOULDBLOCK {
                return .alreadyLocked
            }
            AppLogger.log("flock failed on \(lockFileURL.path): errno=\(err)")
            return .unavailable
        }

        fileDescriptor = fd
        writeCurrentPID(to: fd)
        return .acquired
    }

    func release() {
        guard fileDescriptor >= 0 else { return }
        _ = flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
        fileDescriptor = -1
    }

    private func writeCurrentPID(to fd: Int32) {
        let text = "\(getpid())\n"
        _ = ftruncate(fd, 0)
        _ = lseek(fd, 0, SEEK_SET)
        text.withCString { ptr in
            _ = write(fd, ptr, strlen(ptr))
        }
    }
}

/// Atomic local runtime descriptor (`0o600`) for diagnostics and external tooling.
struct RuntimeDescriptor: Codable, Equatable {
    let pid: Int32
    let port: Int
    let cdpReachable: Bool
    let attachedTargetCount: Int
    let antigravityRunning: Bool
    let startedAt: String
    let updatedAt: String
}

final class RuntimeStateStore {
    let directoryURL: URL
    let runtimeFileURL: URL
    private let startedAt: String
    private let queue = DispatchQueue(label: "io.github.wesleyxuzzz.antigravity-file-menu.runtime-state")

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static var defaultDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("AntigravityFileMenu", isDirectory: true)
    }

    init(directoryURL: URL = RuntimeStateStore.defaultDirectoryURL) {
        self.directoryURL = directoryURL
        self.runtimeFileURL = directoryURL.appendingPathComponent("runtime.json")
        self.startedAt = Self.isoFormatter.string(from: Date())
    }

    static func ensurePrivateDirectory(_ dir: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        _ = chmod(dir.path, S_IRWXU)
    }

    static func isPIDAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    func write(status: BridgeStatus, pid: Int32 = getpid()) {
        queue.sync {
            writeSync(status: status, pid: pid)
        }
    }

    func writeAsync(status: BridgeStatus, pid: Int32 = getpid()) {
        queue.async {
            self.writeSync(status: status, pid: pid)
        }
    }

    func readLiveDescriptor() -> RuntimeDescriptor? {
        guard let descriptor = readRawDescriptor() else { return nil }
        guard descriptor.port > 0 && descriptor.port < 65536 else { return nil }
        guard Self.isPIDAlive(descriptor.pid) else { return nil }
        return descriptor
    }

    /// Removes `runtime.json` only if it belongs to `pid`, preventing an exiting older process
    /// from deleting a freshly restarted instance's descriptor.
    @discardableResult
    func removeIfOwned(by pid: Int32 = getpid()) -> Bool {
        queue.sync {
            guard let existing = readRawDescriptor(), existing.pid == pid else {
                return false
            }
            do {
                try FileManager.default.removeItem(at: runtimeFileURL)
                return true
            } catch {
                return false
            }
        }
    }

    private func readRawDescriptor() -> RuntimeDescriptor? {
        guard let data = try? Data(contentsOf: runtimeFileURL) else { return nil }
        return try? JSONDecoder().decode(RuntimeDescriptor.self, from: data)
    }

    private func writeSync(status: BridgeStatus, pid: Int32) {
        let now = Self.isoFormatter.string(from: Date())
        let descriptor = RuntimeDescriptor(
            pid: pid,
            port: status.port,
            cdpReachable: status.cdpReachable,
            attachedTargetCount: status.attachedTargetCount,
            antigravityRunning: status.antigravityRunning,
            startedAt: startedAt,
            updatedAt: now
        )

        do {
            try Self.ensurePrivateDirectory(directoryURL)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(descriptor)

            let tmpURL = directoryURL.appendingPathComponent("runtime.json.tmp.\(pid).\(UUID().uuidString)")
            try data.write(to: tmpURL, options: [])
            _ = chmod(tmpURL.path, S_IRUSR | S_IWUSR)

            if Darwin.rename(tmpURL.path, runtimeFileURL.path) != 0 {
                let err = errno
                try? FileManager.default.removeItem(at: tmpURL)
                AppLogger.log("Failed to atomically rename runtime descriptor: errno=\(err)")
            } else {
                _ = chmod(runtimeFileURL.path, S_IRUSR | S_IWUSR)
            }
        } catch {
            AppLogger.log("Failed to write runtime descriptor: \(error.localizedDescription)")
        }
    }
}

/// Native macOS 13+ Login Item manager backed by `SMAppService.mainApp`.
enum LoginItemManager {
    enum State: Equatable {
        case enabled
        case requiresApproval
        case disabled
        case unavailable
    }

    static var isBundledApp: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    static var currentState: State {
        guard isBundledApp else { return .unavailable }
        switch SMAppService.mainApp.status {
        case .enabled:
            return .enabled
        case .requiresApproval:
            return .requiresApproval
        case .notRegistered:
            return .disabled
        case .notFound:
            return .unavailable
        @unknown default:
            return .unavailable
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        guard isBundledApp else {
            throw NSError(
                domain: "LoginItemManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "请先从 AntigravityFileMenu.app 包启动，再开启登录自启。"]
            )
        }
        if enabled {
            try SMAppService.mainApp.register()
            AppLogger.log("Registered SMAppService.mainApp login item (status=\(SMAppService.mainApp.status.rawValue))")
        } else {
            try SMAppService.mainApp.unregister()
            AppLogger.log("Unregistered SMAppService.mainApp login item")
        }
    }

    static func openSystemSettingsLoginItems() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// Detects whether macOS launched this app automatically as a Login Item so we can
    /// stay quietly in the menu bar without popping up Antigravity or modal alerts.
    static func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication),
              let prop = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))
        else {
            return false
        }
        return prop.enumCodeValue == DescType(keyAELaunchedAsLogInItem)
    }
}
