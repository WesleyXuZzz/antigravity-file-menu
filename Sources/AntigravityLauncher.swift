import AppKit
import Foundation

enum AntigravityLauncher {
    static let bundleIdentifier = "com.google.antigravity"
    static let defaultAppPath = "/Applications/Antigravity.app"

    static var appURL: URL? {
        if let configured = ProcessInfo.processInfo.environment["ANTIGRAVITY_APP_PATH"],
           !configured.isEmpty,
           FileManager.default.fileExists(atPath: configured) {
            return URL(fileURLWithPath: configured)
        }
        if FileManager.default.fileExists(atPath: defaultAppPath) {
            return URL(fileURLWithPath: defaultAppPath)
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    static func runningApplications() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
    }

    static func isRunning() -> Bool {
        !runningApplications().isEmpty
    }

    static func activateRunningApp() {
        for app in runningApplications() {
            app.activate(options: [.activateAllWindows])
        }
    }

    static func launchWithDebugPort(_ port: Int, completion: ((Error?) -> Void)? = nil) {
        guard let appURL else {
            let configured = ProcessInfo.processInfo.environment["ANTIGRAVITY_APP_PATH"]
            let targetDesc = (configured != nil && !(configured!.isEmpty)) ? configured! : defaultAppPath
            let err = NSError(
                domain: "AntigravityLauncher",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "未找到 Antigravity 应用（已检查：\(targetDesc)）"]
            )
            AppLogger.log("Launch failed: Antigravity.app not found (target=\(targetDesc))")
            DispatchQueue.main.async {
                completion?(err)
            }
            return
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        config.arguments = ["--remote-debugging-port=\(port)"]

        AppLogger.log("Launching \(appURL.path) with --remote-debugging-port=\(port)")
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, error in
            if let error {
                AppLogger.log("Failed to launch Antigravity: \(error.localizedDescription)")
            }
            DispatchQueue.main.async {
                completion?(error)
            }
        }
    }

    static func restartWithDebugPort(_ port: Int, completion: ((Error?) -> Void)? = nil) {
        let running = runningApplications()
        if running.isEmpty {
            launchWithDebugPort(port, completion: completion)
            return
        }

        AppLogger.log("Terminating running Antigravity instance(s) before relaunch")
        for app in running {
            app.terminate()
        }

        let deadline = Date().addingTimeInterval(6.0)
        waitUntilExited(deadline: deadline) { exited in
            guard exited else {
                let err = NSError(
                    domain: "AntigravityLauncher",
                    code: 408,
                    userInfo: [NSLocalizedDescriptionKey: "等待 Antigravity 退出超时，请先手动退出 Antigravity 后重试。"]
                )
                AppLogger.log("Restart aborted: existing Antigravity instance did not exit before timeout")
                completion?(err)
                return
            }
            launchWithDebugPort(port, completion: completion)
        }
    }

    private static func waitUntilExited(deadline: Date, completion: @escaping (Bool) -> Void) {
        if runningApplications().isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                completion(true)
            }
            return
        }
        if Date() >= deadline {
            DispatchQueue.main.async {
                completion(false)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            waitUntilExited(deadline: deadline, completion: completion)
        }
    }
}
