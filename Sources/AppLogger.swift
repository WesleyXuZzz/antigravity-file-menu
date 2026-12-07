import Foundation

enum AppLogger {
    private static let queue = DispatchQueue(label: "io.github.wesleyxuzzz.antigravity-file-menu.logger")
    private static let maxLogBytes: UInt64 = 1_048_576 // 1 MB
    private static let dateFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static var logDirectoryURL: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Logs/AntigravityFileMenu", isDirectory: true)
    }

    static var logFileURL: URL {
        logDirectoryURL.appendingPathComponent("app.log")
    }

    static func log(_ message: String) {
        let now = Date()
        queue.async {
            let line = "[\(dateFormatter.string(from: now))] \(message)\n"
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: logDirectoryURL, withIntermediateDirectories: true)
                if fm.fileExists(atPath: logFileURL.path),
                   let attrs = try? fm.attributesOfItem(atPath: logFileURL.path),
                   let size = attrs[.size] as? UInt64,
                   size > maxLogBytes {
                    let backup = logDirectoryURL.appendingPathComponent("app.log.1")
                    try? fm.removeItem(at: backup)
                    try? fm.moveItem(at: logFileURL, to: backup)
                }
                if !fm.fileExists(atPath: logFileURL.path) {
                    fm.createFile(atPath: logFileURL.path, contents: nil)
                }
                let handle = try FileHandle(forWritingTo: logFileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                if let data = line.data(using: .utf8) {
                    try handle.write(contentsOf: data)
                }
            } catch {
                fputs(line, stderr)
            }
        }
    }
}
