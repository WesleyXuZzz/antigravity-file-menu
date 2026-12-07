import AppKit
import Foundation
import UniformTypeIdentifiers

enum FileActions {
    private static let maxTextCopyBytes = 5 * 1024 * 1024 // 5 MB

    static func perform(action: String, path: String, appPath: String?) {
        DispatchQueue.main.async {
            performOnMain(action: action, path: path, appPath: appPath)
        }
    }

    private static func performOnMain(action: String, path: String, appPath: String?) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let isPackage = exists && isDir.boolValue && NSWorkspace.shared.isFilePackage(atPath: url.path)
        let isPlainDirectory = exists && isDir.boolValue && !isPackage

        switch action {
        case "open-file":
            guard exists else {
                notifyFailure(title: "无法打开文件", detail: "本机不存在路径：\(url.path)")
                return
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open(url, configuration: config) { _, error in
                if let error {
                    notifyFailure(title: "无法打开文件", detail: error.localizedDescription)
                }
            }

        case "open-in-finder":
            guard exists else {
                notifyFailure(title: "无法在 Finder 中打开", detail: "本机不存在路径：\(url.path)")
                return
            }
            if isPlainDirectory {
                openFolderInFinder(url)
            } else {
                revealInFinder(url)
            }

        case "reveal-in-finder":
            guard exists else {
                notifyFailure(title: "无法在 Finder 中显示", detail: "本机不存在路径：\(url.path)")
                return
            }
            revealInFinder(url)

        case "show-package-contents":
            guard exists, isPackage else { return }
            let contentsURL = url.appendingPathComponent("Contents", isDirectory: true)
            let target = FileManager.default.fileExists(atPath: contentsURL.path) ? contentsURL : url
            openFolderInFinder(target)

        case "open-with":
            guard exists, let appPath, !appPath.isEmpty else { return }
            let appURL = URL(fileURLWithPath: appPath)
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config) { _, error in
                if let error {
                    notifyFailure(title: "打开方式失败", detail: error.localizedDescription)
                }
            }

        case "save-as":
            guard exists, !isDir.boolValue else { return }
            saveFileAs(sourceURL: url)

        case "copy-path":
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(url.path, forType: .string)

        case "copy-contents":
            guard exists, !isDir.boolValue else { return }
            copyFileContents(url: url)

        default:
            AppLogger.log("Unknown action requested: \(action)")
        }
    }

    private static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
        activateFinder()
    }

    private static func openFolderInFinder(_ folderURL: URL) {
        let finderURL = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open([folderURL], withApplicationAt: finderURL, configuration: config) { _, error in
            if let error {
                AppLogger.log("Finder open folder fallback: \(error.localizedDescription)")
                DispatchQueue.main.async {
                    NSWorkspace.shared.open(folderURL)
                    activateFinder()
                }
            } else {
                DispatchQueue.main.async {
                    activateFinder()
                }
            }
        }
    }

    private static func activateFinder() {
        for finder in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder") {
            finder.activate(options: [.activateAllWindows])
        }
    }

    private static func saveFileAs(sourceURL: URL) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = sourceURL.lastPathComponent
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.title = "另存为"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? sourceURL.deletingLastPathComponent()

        let response = panel.runModal()
        guard response == .OK, let destURL = panel.url else { return }

        do {
            let fm = FileManager.default
            if isSameResolvedFile(sourceURL, destURL) {
                return
            }
            if fm.fileExists(atPath: destURL.path) {
                let tempURL = destURL.deletingLastPathComponent()
                    .appendingPathComponent(".\(destURL.lastPathComponent).agy-tmp-\(UUID().uuidString)")
                do {
                    try fm.copyItem(at: sourceURL, to: tempURL)
                    _ = try fm.replaceItemAt(destURL, withItemAt: tempURL)
                } catch {
                    try? fm.removeItem(at: tempURL)
                    throw error
                }
            } else {
                try fm.copyItem(at: sourceURL, to: destURL)
            }
        } catch {
            notifyFailure(title: "另存为失败", detail: error.localizedDescription)
        }
    }

    static func isSameResolvedFile(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.resolvingSymlinksInPath().standardizedFileURL == rhs.resolvingSymlinksInPath().standardizedFileURL
    }

    static func decodeTextData(_ data: Data) -> String? {
        // Recognize UTF-16 BOM before checking for NUL bytes, since UTF-16 text normally contains 0x00.
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.index(after: data.startIndex)]
            if (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF) {
                return String(data: data, encoding: .utf16)
            }
        }
        if data.contains(0) {
            return nil
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
    }

    private static func copyFileContents(url: URL) {
        do {
            let resolvedURL = url.resolvingSymlinksInPath()
            let attrs = try FileManager.default.attributesOfItem(atPath: resolvedURL.path)
            let fileSize = (attrs[.size] as? NSNumber)?.intValue ?? 0

            if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) {
                guard let image = NSImage(contentsOf: resolvedURL) else {
                    notifyFailure(title: "复制图片失败", detail: "无法解码图片文件：\(url.lastPathComponent)")
                    return
                }
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([image])
                return
            }

            if fileSize > maxTextCopyBytes {
                notifyFailure(
                    title: "文件过大，未复制内容",
                    detail: "\(url.lastPathComponent) 大小超过 5 MB，建议使用“另存为”或“打开文件”。"
                )
                return
            }

            let data = try Data(contentsOf: resolvedURL)
            guard let text = decodeTextData(data) else {
                notifyFailure(
                    title: "不支持复制二进制内容",
                    detail: "\(url.lastPathComponent) 不是纯文本或常见图片格式。"
                )
                return
            }

            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
        } catch {
            notifyFailure(title: "复制文件内容失败", detail: error.localizedDescription)
        }
    }

    private static func notifyFailure(title: String, detail: String) {
        AppLogger.log("Action error [\(title)]: \(detail)")
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = title
            alert.informativeText = detail
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }
}
