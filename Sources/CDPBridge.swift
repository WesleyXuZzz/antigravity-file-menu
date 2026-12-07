import AppKit
import Foundation

struct CDPTarget: Decodable {
    let id: String
    let type: String
    let title: String?
    let url: String
    let webSocketDebuggerUrl: String?
}

struct BridgeStatus: Equatable {
    let cdpReachable: Bool
    let attachedTargetCount: Int
    let antigravityRunning: Bool
    let port: Int
}

final class CDPTargetSession {
    let targetId: String
    let targetURL: String
    private let wsURL: URL
    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private let queue: DispatchQueue
    private var nextCommandId: Int = 1
    private var closed = false
    private let suppressEmptyProvider: () -> Bool
    private let onDisconnect: (String) -> Void

    init(
        targetId: String,
        targetURL: String,
        wsURL: URL,
        session: URLSession,
        queue: DispatchQueue,
        suppressEmptyProvider: @escaping () -> Bool,
        onDisconnect: @escaping (String) -> Void
    ) {
        self.targetId = targetId
        self.targetURL = targetURL
        self.wsURL = wsURL
        self.session = session
        self.queue = queue
        self.suppressEmptyProvider = suppressEmptyProvider
        self.onDisconnect = onDisconnect
    }

    func start() {
        queue.async {
            guard !self.closed else { return }
            let wsTask = self.session.webSocketTask(with: self.wsURL)
            self.task = wsTask
            wsTask.resume()
            AppLogger.log("CDP attached target=\(self.targetId) url=\(self.targetURL)")

            let script = InjectedScript.source(suppressEmptyMenu: self.suppressEmptyProvider())
            self.sendCommand(method: "Page.enable")
            self.sendCommand(method: "Runtime.enable")
            self.sendCommand(method: "Runtime.addBinding", params: ["name": "__agyFileMenuBridge"])
            self.sendCommand(method: "Page.addScriptToEvaluateOnNewDocument", params: [
                "source": script,
            ])
            self.evaluateScript(script)
            self.receiveNext()
        }
    }

    func reinject() {
        queue.async {
            guard !self.closed else { return }
            let script = InjectedScript.source(suppressEmptyMenu: self.suppressEmptyProvider())
            self.sendCommand(method: "Runtime.addBinding", params: ["name": "__agyFileMenuBridge"])
            self.evaluateScript("window.__agyFileMenuInstalledVersion = 0; " + script)
        }
    }

    func sendHeartbeat() {
        queue.async {
            guard !self.closed else { return }
            self.evaluateScript(InjectedScript.heartbeatExpression(suppressEmptyMenu: self.suppressEmptyProvider()))
        }
    }

    func updateSuppressEmpty(_ enabled: Bool) {
        queue.async {
            guard !self.closed else { return }
            self.evaluateScript(InjectedScript.setSuppressEmptyExpression(enabled))
        }
    }

    func close(teardown: Bool = true) {
        queue.async {
            guard !self.closed else { return }
            if teardown {
                self.evaluateScript(InjectedScript.teardownExpression)
            }
            self.closed = true
            let currentTask = self.task
            self.task = nil
            if teardown {
                self.queue.asyncAfter(deadline: .now() + 0.08) {
                    currentTask?.cancel(with: .goingAway, reason: nil)
                }
            } else {
                currentTask?.cancel(with: .goingAway, reason: nil)
            }
        }
    }

    private func sendCommand(method: String, params: [String: Any] = [:]) {
        guard !closed, let task else { return }
        let id = nextCommandId
        nextCommandId += 1

        let payload: [String: Any] = [
            "id": id,
            "method": method,
            "params": params,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8)
        else { return }

        task.send(.string(text)) { [weak self] error in
            if let error {
                self?.queue.async {
                    self?.handleError(error)
                }
            }
        }
    }

    private func evaluateScript(_ expression: String) {
        sendCommand(method: "Runtime.evaluate", params: [
            "expression": expression,
            "includeCommandLineAPI": false,
            "silent": false,
            "returnByValue": false,
        ])
    }

    private func receiveNext() {
        guard !closed, let task else { return }
        task.receive { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard !self.closed else { return }
                switch result {
                case .failure(let error):
                    self.handleError(error)
                case .success(let message):
                    switch message {
                    case .string(let text):
                        self.handleIncomingText(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleIncomingText(text)
                        }
                    @unknown default:
                        break
                    }
                    self.receiveNext()
                }
            }
        }
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = json["method"] as? String
        else { return }

        if method == "Runtime.bindingCalled",
           let params = json["params"] as? [String: Any],
           let name = params["name"] as? String,
           name == "__agyFileMenuBridge",
           let rawPayload = params["payload"] as? String {
            handleBridgePayload(rawPayload)
        }
    }

    private func handleBridgePayload(_ rawPayload: String) {
        guard let data = rawPayload.data(using: .utf8),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = payload["type"] as? String
        else { return }

        switch type {
        case "queryMenu":
            guard let requestId = payload["id"] as? Int,
                  let uri = payload["uri"] as? String
            else { return }

            // Resolve NSWorkspace package / LaunchServices queries safely on main thread.
            DispatchQueue.main.async { [weak self] in
                let responseObj: [String: Any]
                if let resolved = PathResolver.parseLocalURI(uri) {
                    responseObj = PathResolver.buildContextMenuPayload(for: resolved)
                } else {
                    responseObj = ["items": []]
                }

                guard let responseData = try? JSONSerialization.data(withJSONObject: responseObj),
                      let responseJSON = String(data: responseData, encoding: .utf8)
                else { return }

                let expr = "window.__agyFileMenuResolve && window.__agyFileMenuResolve(\(requestId), \(responseJSON));"
                self?.queue.async {
                    self?.evaluateScript(expr)
                }
            }

        case "action":
            guard let action = payload["action"] as? String,
                  let path = payload["path"] as? String
            else { return }
            let appPath = payload["appPath"] as? String
            AppLogger.log("Executing action=\(action) path=\(path)")
            FileActions.perform(action: action, path: path, appPath: appPath)

        default:
            break
        }
    }

    private func handleError(_ error: Error) {
        guard !closed else { return }
        closed = true
        task?.cancel(with: .abnormalClosure, reason: nil)
        task = nil
        AppLogger.log("CDP disconnected target=\(targetId): \(error.localizedDescription)")
        onDisconnect(targetId)
    }
}

final class CDPBridge {
    let port: Int
    var onStatusChange: ((BridgeStatus) -> Void)?

    private let queue = DispatchQueue(label: "io.github.wesleyxuzzz.antigravity-file-menu.cdp")
    private let session: URLSession
    private var timer: DispatchSourceTimer?
    private var currentTimerInterval: Int?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var started = false
    private var pollInFlight = false
    private var pendingImmediatePoll = false
    private var consecutiveFailures = 0
    private var sessions: [String: CDPTargetSession] = [:]
    private var lastReachable = false
    private var lastStatus: BridgeStatus?
    private var suppressEmptyMenu: Bool

    static func pollIntervalSeconds(antigravityRunning: Bool, cdpReachable: Bool, consecutiveFailures: Int) -> Int? {
        if cdpReachable {
            return 5
        }
        if !antigravityRunning {
            return nil
        }
        return consecutiveFailures >= 3 ? 10 : 2
    }

    init(port: Int, suppressEmptyMenu: Bool = true) {
        self.port = port
        self.suppressEmptyMenu = suppressEmptyMenu
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.0
        config.timeoutIntervalForResource = 0
        self.session = URLSession(configuration: config)
    }

    func setSuppressEmptyMenu(_ enabled: Bool) {
        queue.async {
            self.suppressEmptyMenu = enabled
            for (_, targetSession) in self.sessions {
                targetSession.updateSuppressEmpty(enabled)
            }
            AppLogger.log("Updated suppressEmptyMenu=\(enabled)")
        }
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.started else { return }
            self.started = true
            self.consecutiveFailures = 0
            self.registerWorkspaceObservers()
            AppLogger.log("CDPBridge started monitoring 127.0.0.1:\(self.port) (event-driven polling)")
            // Run one initial probe (covers custom paths/port-forwarding); if unreachable and
            // Antigravity is not running, updateTimerLocked() immediately pauses polling.
            self.pollTargetsLocked()
        }
    }

    func stop() {
        let group = DispatchGroup()
        group.enter()
        queue.async {
            self.started = false
            self.pendingImmediatePoll = false
            self.unregisterWorkspaceObservers()
            self.cancelTimerLocked()
            let active = Array(self.sessions.values)
            self.sessions.removeAll()
            self.lastReachable = false
            self.consecutiveFailures = 0
            for targetSession in active {
                targetSession.close(teardown: true)
            }
            self.emitStatus()
            if active.isEmpty {
                group.leave()
            } else {
                self.queue.asyncAfter(deadline: .now() + 0.12) {
                    group.leave()
                }
            }
        }
        _ = group.wait(timeout: .now() + 0.3)
    }

    func triggerImmediatePoll() {
        queue.async { [weak self] in
            guard let self, self.started else { return }
            self.consecutiveFailures = 0
            self.pollTargetsLocked()
        }
    }

    func reinjectAll() {
        queue.async { [weak self] in
            guard let self else { return }
            for (_, targetSession) in self.sessions {
                targetSession.reinject()
            }
            self.consecutiveFailures = 0
            if self.started {
                self.pollTargetsLocked()
            }
        }
    }

    func checkReachable(completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: "http://127.0.0.1:\(port)/json/version") else {
            completion(false)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.0
        session.dataTask(with: request) { _, response, error in
            let ok = error == nil && (response as? HTTPURLResponse)?.statusCode == 200
            completion(ok)
        }.resume()
    }

    private func registerWorkspaceObservers() {
        guard workspaceObservers.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter

        let launchObs = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == AntigravityLauncher.bundleIdentifier
            else { return }
            self?.queue.async { [weak self] in
                guard let self, self.started else { return }
                AppLogger.log("Observed Antigravity launch (pid=\(app.processIdentifier)), starting CDP probe")
                self.consecutiveFailures = 0
                self.pollTargetsLocked()
            }
        }

        let terminateObs = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == AntigravityLauncher.bundleIdentifier
            else { return }
            self?.queue.async { [weak self] in
                guard let self, self.started else { return }
                if !AntigravityLauncher.isRunning() {
                    AppLogger.log("Observed Antigravity termination (pid=\(app.processIdentifier)), entering idle state")
                    self.lastReachable = false
                    self.consecutiveFailures = 0
                    if !self.sessions.isEmpty {
                        for (_, targetSession) in self.sessions {
                            targetSession.close(teardown: false)
                        }
                        self.sessions.removeAll()
                    }
                    self.updateTimerLocked()
                    self.emitStatus()
                } else {
                    self.consecutiveFailures = 0
                    self.pollTargetsLocked()
                }
            }
        }

        let wakeObs = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self, self.started else { return }
                if AntigravityLauncher.isRunning() {
                    AppLogger.log("System woke with Antigravity running, refreshing CDP probe")
                    self.consecutiveFailures = 0
                    self.pollTargetsLocked()
                } else {
                    self.updateTimerLocked()
                    self.emitStatus()
                }
            }
        }

        workspaceObservers = [launchObs, terminateObs, wakeObs]
    }

    private func unregisterWorkspaceObservers() {
        guard !workspaceObservers.isEmpty else { return }
        let nc = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            nc.removeObserver(observer)
        }
        workspaceObservers.removeAll()
    }

    private func cancelTimerLocked() {
        timer?.cancel()
        timer = nil
        currentTimerInterval = nil
    }

    private func updateTimerLocked() {
        guard started else {
            cancelTimerLocked()
            return
        }
        let running = AntigravityLauncher.isRunning()
        let desired = Self.pollIntervalSeconds(
            antigravityRunning: running,
            cdpReachable: lastReachable,
            consecutiveFailures: consecutiveFailures
        )
        guard desired != currentTimerInterval else { return }

        cancelTimerLocked()
        guard let interval = desired else {
            AppLogger.log("CDP polling paused (idle: Antigravity not running)")
            return
        }

        let newTimer = DispatchSource.makeTimerSource(queue: queue)
        newTimer.schedule(
            deadline: .now() + .seconds(interval),
            repeating: .seconds(interval),
            leeway: .milliseconds(250)
        )
        newTimer.setEventHandler { [weak self] in
            self?.pollTargetsLocked()
        }
        timer = newTimer
        currentTimerInterval = interval
        newTimer.resume()
        AppLogger.log("CDP polling interval set to \(interval)s (reachable=\(lastReachable), running=\(running))")
    }

    private func pollTargetsLocked() {
        guard started else { return }
        if pollInFlight {
            pendingImmediatePoll = true
            return
        }
        guard let url = URL(string: "http://127.0.0.1:\(port)/json/list") else { return }
        pollInFlight = true
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5

        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            self.queue.async { [weak self] in
                guard let self else { return }
                self.pollInFlight = false
                guard self.started else { return }

                defer {
                    self.updateTimerLocked()
                    self.emitStatus()
                    if self.pendingImmediatePoll {
                        self.pendingImmediatePoll = false
                        self.pollTargetsLocked()
                    }
                }

                guard error == nil,
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let data,
                      let targets = try? JSONDecoder().decode([CDPTarget].self, from: data)
                else {
                    if self.lastReachable {
                        AppLogger.log("CDP endpoint 127.0.0.1:\(self.port) became unreachable")
                    }
                    self.lastReachable = false
                    self.consecutiveFailures = min(self.consecutiveFailures + 1, 100)
                    if !self.sessions.isEmpty {
                        for (_, targetSession) in self.sessions {
                            targetSession.close(teardown: false)
                        }
                        self.sessions.removeAll()
                    }
                    return
                }

                self.lastReachable = true
                self.consecutiveFailures = 0
                let eligible = targets.filter { Self.isEligibleHubTarget($0) }
                let eligibleIds = Set(eligible.map(\.id))

                for (id, existing) in self.sessions where !eligibleIds.contains(id) {
                    existing.close(teardown: false)
                    self.sessions.removeValue(forKey: id)
                }

                var newlyStartedIds = Set<String>()
                for target in eligible {
                    guard self.sessions[target.id] == nil,
                          let wsStr = target.webSocketDebuggerUrl,
                          let wsURL = URL(string: wsStr)
                    else { continue }

                    let targetSession = CDPTargetSession(
                        targetId: target.id,
                        targetURL: target.url,
                        wsURL: wsURL,
                        session: self.session,
                        queue: self.queue,
                        suppressEmptyProvider: { [weak self] in
                            self?.suppressEmptyMenu ?? true
                        },
                        onDisconnect: { [weak self] disconnectedId in
                            guard let self else { return }
                            self.sessions.removeValue(forKey: disconnectedId)
                            self.emitStatus()
                            if self.started && self.sessions.isEmpty {
                                self.pollTargetsLocked()
                            }
                        }
                    )
                    self.sessions[target.id] = targetSession
                    newlyStartedIds.insert(target.id)
                    targetSession.start()
                }

                for (id, existing) in self.sessions where !newlyStartedIds.contains(id) {
                    existing.sendHeartbeat()
                }
            }
        }.resume()
    }

    static func isEligibleHubTarget(_ target: CDPTarget) -> Bool {
        guard target.webSocketDebuggerUrl != nil else { return false }
        guard target.type == "page" else { return false }
        guard let url = URL(string: target.url),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(),
              host == "127.0.0.1" || host == "localhost"
        else {
            return false
        }
        return true
    }

    private func emitStatus() {
        let status = BridgeStatus(
            cdpReachable: lastReachable,
            attachedTargetCount: sessions.count,
            antigravityRunning: AntigravityLauncher.isRunning(),
            port: port
        )
        guard status != lastStatus else { return }
        lastStatus = status
        let callback = onStatusChange
        DispatchQueue.main.async {
            callback?(status)
        }
    }
}
