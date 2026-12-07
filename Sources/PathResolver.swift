import AppKit
import Foundation

struct ResolvedLocalTarget {
    let rawURI: String
    let path: String
    let url: URL
    let exists: Bool
    let isDirectory: Bool
    let isPackage: Bool
    let lineFragment: String?
}

struct OpenWithApp: Codable, Equatable {
    let name: String
    let bundlePath: String
    let isDefault: Bool
}

enum PathResolver {
    static func parseLocalURI(_ raw: String) -> ResolvedLocalTarget? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let (withoutFragment, fragment) = splitFragment(trimmed)
        let withoutQuery = withoutFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? withoutFragment

        let fileURL: URL
        if withoutQuery.lowercased().hasPrefix("file://") {
            guard let parsed = parseFileURL(withoutQuery) else { return nil }
            fileURL = parsed
        } else if withoutQuery.hasPrefix("/") && !withoutQuery.hasPrefix("//") {
            let decoded = withoutQuery.removingPercentEncoding ?? withoutQuery
            fileURL = URL(fileURLWithPath: decoded)
        } else {
            return nil
        }

        let standardized = fileURL.standardizedFileURL
        let path = standardized.path
        guard !path.isEmpty else { return nil }

        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        let isPackage = exists && isDir.boolValue && NSWorkspace.shared.isFilePackage(atPath: path)
        let isPlainDirectory = exists && isDir.boolValue && !isPackage

        return ResolvedLocalTarget(
            rawURI: trimmed,
            path: path,
            url: standardized,
            exists: exists,
            isDirectory: isPlainDirectory,
            isPackage: isPackage,
            lineFragment: fragment
        )
    }

    private static func splitFragment(_ value: String) -> (String, String?) {
        guard let hashIdx = value.firstIndex(of: "#") else {
            return (value, nil)
        }
        let base = String(value[..<hashIdx])
        let fragStart = value.index(after: hashIdx)
        let frag = fragStart < value.endIndex ? String(value[fragStart...]) : nil
        return (base, frag)
    }

    private static func parseFileURL(_ rawFileURI: String) -> URL? {
        if let url = URL(string: rawFileURI), url.isFileURL {
            if let host = url.host, !host.isEmpty, host.lowercased() != "localhost" {
                return nil
            }
            return url
        }

        // Fallback when raw URI contains unescaped spaces or non-ASCII characters.
        var remainder = String(rawFileURI.dropFirst("file://".count))
        if remainder.lowercased().hasPrefix("localhost/") {
            remainder = String(remainder.dropFirst("localhost".count))
        }
        guard remainder.hasPrefix("/") else { return nil }
        let decoded = remainder.removingPercentEncoding ?? remainder
        return URL(fileURLWithPath: decoded)
    }

    static func shouldIncludeOpenWithCandidate(_ appURL: URL, targetPath: String) -> Bool {
        let appPath = appURL.standardizedFileURL.path
        if appPath == targetPath { return false }
        if appPath.contains("/.Trash/") { return false }
        if appPath.contains("/Contents/Library/") || appPath.contains("/Contents/PlugIns/") { return false }
        return true
    }

    static func openWithApps(for target: ResolvedLocalTarget, limit: Int = 12) -> [OpenWithApp] {
        guard target.exists else { return [] }
        // Opening an .app with another app is rarely useful; keep other packages (e.g. .rtfd/.pages).
        if target.isPackage && target.url.pathExtension.lowercased() == "app" {
            return []
        }

        let workspace = NSWorkspace.shared
        let defaultAppURL = workspace.urlForApplication(toOpen: target.url)?.standardizedFileURL
        let candidateURLs = workspace.urlsForApplications(toOpen: target.url)

        var seenPaths = Set<String>()
        var apps: [OpenWithApp] = []

        func appendApp(_ appURL: URL, isDefault: Bool) {
            let std = appURL.standardizedFileURL
            guard shouldIncludeOpenWithCandidate(std, targetPath: target.path) else { return }
            let path = std.path
            guard !seenPaths.contains(path) else { return }
            seenPaths.insert(path)
            let displayName = appDisplayName(for: std)
            apps.append(OpenWithApp(name: displayName, bundlePath: path, isDefault: isDefault))
        }

        if let defaultAppURL {
            appendApp(defaultAppURL, isDefault: true)
        }

        let sortedCandidates = candidateURLs.sorted {
            appDisplayName(for: $0).localizedCaseInsensitiveCompare(appDisplayName(for: $1)) == .orderedAscending
        }

        for appURL in sortedCandidates {
            if apps.count >= limit { break }
            appendApp(appURL, isDefault: false)
        }

        return apps
    }

    private static func appDisplayName(for appURL: URL) -> String {
        if let bundle = Bundle(url: appURL) {
            if let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !display.isEmpty {
                return display
            }
            if let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
                return name
            }
        }
        return appURL.deletingPathExtension().lastPathComponent
    }

    static func buildContextMenuPayload(for target: ResolvedLocalTarget) -> [String: Any] {
        var items: [[String: Any]] = []
        var openWithMap: [String: String] = [:]

        if !target.exists {
            items.append([
                "id": "missing",
                "label": "本机未找到该文件",
                "disabled": true,
            ])
            items.append(["type": "separator"])
            items.append([
                "id": "copy-path",
                "label": "复制路径",
            ])
            return [
                "path": target.path,
                "exists": false,
                "isDirectory": false,
                "isPackage": false,
                "items": items,
                "openWithMap": openWithMap,
            ]
        }

        let apps = openWithApps(for: target)
        var openWithSubmenu: [[String: Any]] = []
        for (idx, app) in apps.enumerated() {
            let itemId = "open-with:\(idx)"
            openWithMap[itemId] = app.bundlePath
            let label = app.isDefault ? "\(app.name)（默认）" : app.name
            openWithSubmenu.append([
                "id": itemId,
                "label": label,
            ])
        }

        if target.isPackage {
            let isAppBundle = target.url.pathExtension.lowercased() == "app"
            items.append([
                "id": "open-file",
                "label": isAppBundle ? "打开应用" : "打开文件",
            ])
            items.append([
                "id": "reveal-in-finder",
                "label": "在 Finder 中显示",
            ])
            items.append([
                "id": "show-package-contents",
                "label": "显示包内容",
            ])
            if !openWithSubmenu.isEmpty {
                items.append([
                    "id": "open-with-menu",
                    "label": "打开方式",
                    "type": "submenu",
                    "submenu": openWithSubmenu,
                ])
            }
            items.append(["type": "separator"])
            items.append([
                "id": "copy-path",
                "label": "复制路径",
            ])
        } else if target.isDirectory {
            items.append([
                "id": "open-in-finder",
                "label": "在 Finder 中打开",
            ])
            if !openWithSubmenu.isEmpty {
                items.append([
                    "id": "open-with-menu",
                    "label": "打开方式",
                    "type": "submenu",
                    "submenu": openWithSubmenu,
                ])
            }
            items.append(["type": "separator"])
            items.append([
                "id": "copy-path",
                "label": "复制路径",
            ])
            items.append([
                "id": "reveal-in-finder",
                "label": "在 Finder 中显示",
            ])
        } else {
            items.append([
                "id": "open-file",
                "label": "打开文件",
            ])
            items.append([
                "id": "open-in-finder",
                "label": "在 Finder 中打开",
            ])
            if !openWithSubmenu.isEmpty {
                items.append([
                    "id": "open-with-menu",
                    "label": "打开方式",
                    "type": "submenu",
                    "submenu": openWithSubmenu,
                ])
            }
            items.append(["type": "separator"])
            items.append([
                "id": "save-as",
                "label": "另存为…",
            ])
            items.append([
                "id": "copy-path",
                "label": "复制路径",
            ])
            items.append([
                "id": "copy-contents",
                "label": "复制文件内容",
            ])
            items.append([
                "id": "reveal-in-finder",
                "label": "在 Finder 中显示",
            ])
        }

        return [
            "path": target.path,
            "exists": true,
            "isDirectory": target.isDirectory,
            "isPackage": target.isPackage,
            "items": items,
            "openWithMap": openWithMap,
        ]
    }
}
