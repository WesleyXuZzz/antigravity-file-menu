import AppKit
import Foundation

private func parsePort(from args: [String]) -> Int {
    if let idx = args.firstIndex(of: "--port"), idx + 1 < args.count,
       let value = Int(args[idx + 1]), value > 0 && value < 65536 {
        return value
    }
    if let env = ProcessInfo.processInfo.environment["ANTIGRAVITY_CDP_PORT"],
       let value = Int(env), value > 0 && value < 65536 {
        return value
    }
    return 9229
}

private func runSelfTest() -> Int32 {
    var failures: [String] = []
    func expect(_ condition: Bool, _ message: String) {
        if !condition {
            failures.append("FAIL: \(message)")
        } else {
            print("PASS: \(message)")
        }
    }

    // 1. URI parsing with line fragment & percent-encoded Chinese filename
    let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("agy-file-menu-test-\(UUID().uuidString)", isDirectory: true)
    let sampleFile = tempDir.appendingPathComponent("实施 验证.txt")
    let sampleApp = tempDir.appendingPathComponent("SampleTool.app", isDirectory: true)
    do {
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try "hello antigravity".write(to: sampleFile, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(
            at: sampleApp.appendingPathComponent("Contents/MacOS", isDirectory: true),
            withIntermediateDirectories: true
        )
    } catch {
        print("FAIL: setup temp dir: \(error)")
        return 1
    }
    defer {
        try? FileManager.default.removeItem(at: tempDir)
    }

    let encodedFileURI = sampleFile.absoluteString + "#L10-L20"
    if let resolved = PathResolver.parseLocalURI(encodedFileURI) {
        expect(resolved.exists, "File URI exists on disk")
        expect(!resolved.isDirectory && !resolved.isPackage, "File URI is recognized as regular file")
        expect(resolved.path == sampleFile.standardizedFileURL.path, "Percent-decoded Chinese path matches")
        expect(resolved.lineFragment == "L10-L20", "Line fragment extracted")

        let menu = PathResolver.buildContextMenuPayload(for: resolved)
        let items = menu["items"] as? [[String: Any]] ?? []
        let ids = items.compactMap { $0["id"] as? String }
        expect(ids.contains("open-file"), "File menu has open-file")
        expect(ids.contains("open-in-finder"), "File menu has open-in-finder")
        expect(ids.contains("save-as"), "File menu has save-as")
        expect(ids.contains("copy-path"), "File menu has copy-path")
        expect(ids.contains("copy-contents"), "File menu has copy-contents")
        expect(ids.contains("reveal-in-finder"), "File menu has reveal-in-finder")

        let apps = PathResolver.openWithApps(for: resolved)
        expect(!apps.isEmpty, "LaunchServices found Open-With apps (\(apps.count) apps)")
    } else {
        expect(false, "Failed to parse file URI \(encodedFileURI)")
    }

    // 2. Directory URI parsing & menu structure
    if let resolvedDir = PathResolver.parseLocalURI(tempDir.absoluteString) {
        expect(resolvedDir.exists && resolvedDir.isDirectory && !resolvedDir.isPackage, "Directory URI recognized as plain directory")
        let menu = PathResolver.buildContextMenuPayload(for: resolvedDir)
        let items = menu["items"] as? [[String: Any]] ?? []
        let ids = items.compactMap { $0["id"] as? String }
        expect(ids.contains("open-in-finder"), "Directory menu has open-in-finder")
        expect(ids.contains("reveal-in-finder"), "Directory menu has reveal-in-finder")
        expect(!ids.contains("save-as"), "Directory menu omits save-as")
        expect(!ids.contains("copy-contents"), "Directory menu omits copy-contents")
    } else {
        expect(false, "Failed to parse directory URI")
    }

    // 3. macOS .app package recognition & menu structure
    if let resolvedApp = PathResolver.parseLocalURI(sampleApp.absoluteString) {
        expect(resolvedApp.exists && resolvedApp.isPackage && !resolvedApp.isDirectory, ".app bundle recognized as package (not plain directory)")
        let menu = PathResolver.buildContextMenuPayload(for: resolvedApp)
        let items = menu["items"] as? [[String: Any]] ?? []
        let ids = items.compactMap { $0["id"] as? String }
        expect(ids.contains("open-file"), ".app menu has open-file")
        expect(ids.contains("reveal-in-finder"), ".app menu has reveal-in-finder")
        expect(ids.contains("show-package-contents"), ".app menu has show-package-contents")
        expect(ids.contains("copy-path"), ".app menu has copy-path")
        expect(!ids.contains("open-in-finder"), ".app menu omits folder open-in-finder")
        expect(!ids.contains("save-as") && !ids.contains("copy-contents"), ".app menu omits save-as and copy-contents")
    } else {
        expect(false, "Failed to parse .app package URI")
    }

    // 4. Open-With candidate filtering
    expect(
        !PathResolver.shouldIncludeOpenWithCandidate(URL(fileURLWithPath: "/Users/test/.Trash/Old.app"), targetPath: "/tmp/a.txt"),
        "Filters out apps inside .Trash"
    )
    expect(
        !PathResolver.shouldIncludeOpenWithCandidate(URL(fileURLWithPath: "/Applications/Foo.app/Contents/Library/Helper.app"), targetPath: "/tmp/a.txt"),
        "Filters out embedded helper apps"
    )
    expect(
        !PathResolver.shouldIncludeOpenWithCandidate(URL(fileURLWithPath: "/Applications/Foo.app"), targetPath: "/Applications/Foo.app"),
        "Filters out target app itself"
    )

    // 5. Non-file URI rejection & missing file graceful menu
    expect(PathResolver.parseLocalURI("https://example.com/a.txt") == nil, "Rejects https:// URL")
    if let missing = PathResolver.parseLocalURI("file:///nonexistent/path/\(UUID().uuidString).md") {
        expect(!missing.exists, "Missing file marked exists=false")
        let menu = PathResolver.buildContextMenuPayload(for: missing)
        let items = menu["items"] as? [[String: Any]] ?? []
        let ids = items.compactMap { $0["id"] as? String }
        expect(ids.contains("missing") && ids.contains("copy-path"), "Missing file menu shows warning + copy-path")
    } else {
        expect(false, "Missing file URI should still parse")
    }

    // 6. CDP target filter & BridgeStatus equality checks
    let hubTarget = CDPTarget(
        id: "t1",
        type: "page",
        title: "Antigravity",
        url: "https://127.0.0.1:54321/",
        webSocketDebuggerUrl: "ws://127.0.0.1:9229/devtools/page/t1"
    )
    let webTarget = CDPTarget(
        id: "t2",
        type: "page",
        title: "External",
        url: "https://google.com/",
        webSocketDebuggerUrl: "ws://127.0.0.1:9229/devtools/page/t2"
    )
    let dataTarget = CDPTarget(
        id: "t3",
        type: "page",
        title: "Curtain",
        url: "data:text/html,",
        webSocketDebuggerUrl: "ws://127.0.0.1:9229/devtools/page/t3"
    )
    expect(CDPBridge.isEligibleHubTarget(hubTarget), "Accepts local Hub page target")
    expect(!CDPBridge.isEligibleHubTarget(webTarget), "Ignores external web page target")
    expect(!CDPBridge.isEligibleHubTarget(dataTarget), "Ignores data: curtain target")

    let stStopped = BridgeStatus(cdpReachable: false, attachedTargetCount: 0, antigravityRunning: false, port: 9229)
    let stNoCdp = BridgeStatus(cdpReachable: false, attachedTargetCount: 0, antigravityRunning: true, port: 9229)
    expect(stStopped != stNoCdp, "BridgeStatus distinguishes Antigravity stopped vs running-without-CDP")

    // 7. Text decoding (UTF-8 / UTF-16 BOM / binary rejection) & symlink same-file guard
    let utf8Data = Data("你好 Antigravity".utf8)
    expect(FileActions.decodeTextData(utf8Data) == "你好 Antigravity", "Decodes UTF-8 text data")
    if let utf16Data = "Hello UTF16".data(using: .utf16) {
        expect(FileActions.decodeTextData(utf16Data) == "Hello UTF16", "Decodes UTF-16 BOM text data containing NUL bytes")
    } else {
        expect(false, "Failed to encode UTF-16 test data")
    }
    let binaryData = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02])
    expect(FileActions.decodeTextData(binaryData) == nil, "Rejects binary data containing NUL bytes")

    let symlinkFile = tempDir.appendingPathComponent("alias.txt")
    do {
        try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: sampleFile)
        expect(FileActions.isSameResolvedFile(sampleFile, symlinkFile), "Detects symlink pointing to the same file")
    } catch {
        expect(false, "Failed to create symlink test fixture: \(error)")
    }

    // 8. Adaptive CDP polling policy
    expect(
        CDPBridge.pollIntervalSeconds(antigravityRunning: false, cdpReachable: false, consecutiveFailures: 0) == nil,
        "CDP polling pauses (nil interval) when Antigravity is not running"
    )
    expect(
        CDPBridge.pollIntervalSeconds(antigravityRunning: true, cdpReachable: false, consecutiveFailures: 0) == 2,
        "CDP polling uses 2s fast probe during initial retries"
    )
    expect(
        CDPBridge.pollIntervalSeconds(antigravityRunning: true, cdpReachable: false, consecutiveFailures: 3) == 10,
        "CDP polling backs off to 10s after repeated failures"
    )
    expect(
        CDPBridge.pollIntervalSeconds(antigravityRunning: true, cdpReachable: true, consecutiveFailures: 0) == 5,
        "CDP polling uses 5s heartbeat interval while connected"
    )

    // 9. POSIX flock single-instance lock & atomic 0o600 runtime descriptor
    let stateDir = tempDir.appendingPathComponent("state", isDirectory: true)
    let lock1 = SingleInstanceLock(directory: stateDir)
    let lock2 = SingleInstanceLock(directory: stateDir)
    expect(lock1.tryAcquire() == .acquired, "SingleInstanceLock acquires exclusive flock")
    expect(lock2.tryAcquire() == .alreadyLocked, "Second SingleInstanceLock rejects concurrent acquisition")
    lock1.release()
    expect(lock2.tryAcquire() == .acquired, "Second SingleInstanceLock succeeds after first releases")
    lock2.release()

    let runtimeStore = RuntimeStateStore(directoryURL: stateDir)
    let liveStatus = BridgeStatus(cdpReachable: true, attachedTargetCount: 2, antigravityRunning: true, port: 9229)
    runtimeStore.write(status: liveStatus)
    if let desc = runtimeStore.readLiveDescriptor() {
        expect(desc.pid == getpid() && desc.port == 9229 && desc.attachedTargetCount == 2, "RuntimeStateStore reads live descriptor for current PID")
    } else {
        expect(false, "RuntimeStateStore failed to read live descriptor")
    }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: runtimeStore.runtimeFileURL.path),
       let perms = attrs[.posixPermissions] as? Int {
        expect((perms & 0o777) == 0o600, "Runtime descriptor has 0o600 permissions")
    } else {
        expect(false, "Failed to read runtime descriptor POSIX permissions")
    }
    expect(!runtimeStore.removeIfOwned(by: getpid() + 9999), "RuntimeStateStore refuses removal by non-owner PID")
    expect(FileManager.default.fileExists(atPath: runtimeStore.runtimeFileURL.path), "Runtime descriptor preserved after non-owner removal attempt")
    expect(runtimeStore.removeIfOwned(by: getpid()), "RuntimeStateStore removes descriptor when owned by current PID")
    expect(!FileManager.default.fileExists(atPath: runtimeStore.runtimeFileURL.path), "Runtime descriptor deleted after owner removal")

    // Stale PID descriptor must not be treated as live
    runtimeStore.write(status: liveStatus, pid: Int32.max)
    expect(runtimeStore.readLiveDescriptor() == nil, "RuntimeStateStore ignores descriptor with non-existent PID")
    _ = runtimeStore.removeIfOwned(by: Int32.max)

    if failures.isEmpty {
        print("ALL SELF-TESTS PASSED")
        return 0
    } else {
        for f in failures { print(f) }
        return 1
    }
}

let args = CommandLine.arguments

if args.contains("--self-test") {
    exit(runSelfTest())
}

private func notifyExistingInstanceAndExit() -> Never {
    DistributedNotificationCenter.default().postNotificationName(
        .antigravityFileMenuReopen,
        object: nil,
        userInfo: nil,
        deliverImmediately: true
    )
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    exit(0)
}

// Single-instance guard: POSIX flock prevents races and standalone-binary duplicates;
// bundle-ID check remains as a fallback when lock directory is unavailable or launching bundled instances.
let instanceLock = SingleInstanceLock()
switch instanceLock.tryAcquire() {
case .acquired:
    break
case .alreadyLocked:
    notifyExistingInstanceAndExit()
case .unavailable:
    AppLogger.log("Falling back to bundle-ID single-instance check because flock is unavailable")
}
if let bundleId = Bundle.main.bundleIdentifier {
    let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
    if !existing.isEmpty {
        instanceLock.release()
        notifyExistingInstanceAndExit()
    }
}

let port = parsePort(from: args)
let launchOnStart = !args.contains("--no-launch")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate(
    port: port,
    launchOnStart: launchOnStart,
    instanceLock: instanceLock,
    runtimeStore: RuntimeStateStore()
)
app.delegate = delegate
app.run()
