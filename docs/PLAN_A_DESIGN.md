# Antigravity 本机文件右键菜单（方案 A）开发文档

## 1. 背景与目标

Antigravity Desktop App（Electron 壳 + 内嵌 `language_server` 前端）在聊天正文中将本机文件/目录渲染为 `IconPillCore` 胶囊组件（DOM 含 `data-uri="file:///..."`），但当前仅对网页链接挂载了右键菜单，未对本机文件提供快捷操作。

本项目通过**零修改官方 `Antigravity.app`** 的外部原生伴侣应用 **`AntigravityFileMenu.app`**，补齐对标 Codex 的本机文件右键菜单，核心目标：

1. **更新后功能保持**：不触碰 `/Applications/Antigravity.app` 任何文件，保留 Google 官方签名、macOS TCC/Keychain 权限与 Squirrel 自动更新；
2. **原生一致体验**：复用 Antigravity 内置原生菜单通道 `window.electronNative.showContextMenu`，弹出真正的 macOS `NSMenu`，不抢焦点、不闪屏；
3. **零外部运行时依赖**：纯 Swift 编译为独立 Mach-O `.app` Bundle，无 Node/Python/第三方包依赖，直接调用 macOS `NSWorkspace`、`NSSavePanel`、`NSPasteboard`；
4. **安全收敛**：CDP 仅连接本地回环 `127.0.0.1:<port>`，且只向本机 Hub 页面（`http(s)://127.0.0.1` / `localhost`）注入，不触碰外部网页 webview。

---

## 2. 总体架构

```text
用户点击 AntigravityFileMenu.app
   │
   ├─► 启动 / 聚焦 /Applications/Antigravity.app --remote-debugging-port=9229
   │
   └─► 菜单栏常驻（LSUIElement=true）并轮询 http://127.0.0.1:9229/json/list
         │
         ▼（发现本地 Hub page target）
       CDP WebSocket 连接
         ├─ Page.enable / Runtime.enable
         ├─ Runtime.addBinding("__agyFileMenuBridge")
         ├─ Page.addScriptToEvaluateOnNewDocument(InjectedScript)
         └─ Runtime.evaluate(InjectedScript)
               │
               ▼（用户右键命中 [data-uri^="file://"] 或 a[href^="file://"]）
             JS 调用 __agyFileMenuBridge({ type: "queryMenu", id, uri })
               │
               ▼
             Swift 解析路径 + 校验存在性/目录 + LaunchServices 枚举“打开方式”
               │
               ▼ Runtime.evaluate("window.__agyFileMenuResolve(id, payload)")
             JS 调用 window.electronNative.showContextMenu(payload.items)
               │
               ▼（用户选择菜单项）
             JS 调用 __agyFileMenuBridge({ type: "action", action, path, appPath })
               │
               ▼
             Swift 执行 macOS 原生文件操作（NSWorkspace / NSSavePanel / NSPasteboard）
```

---

## 3. 目录与模块设计

项目根目录：`antigravity-file-menu/`

| 文件 | 职责 |
| :--- | :--- |
| `docs/PLAN_A_DESIGN.md` | 本开发文档 |
| `Sources/PathResolver.swift` | `file://` URI 解析（剥离 `#Lx-Ly` 与 query、UTF-8 百分号解码）、文件/目录探测、LaunchServices 枚举“打开方式”列表、构建菜单模板 JSON |
| `Sources/FileActions.swift` | 执行原生 macOS 动作：打开文件、在 Finder 中打开/显示、指定应用打开、另存为（`NSSavePanel`）、复制路径、复制文件内容（文本/图片） |
| `Sources/InjectedScript.swift` | 幂等 DOM 注入脚本（版本号防重装、捕获 `contextmenu`、`__agyFileMenuBridge` 双向请求/回调） |
| `Sources/CDPBridge.swift` | 纯 Swift CDP 客户端（`URLSessionWebSocketTask`），`NSWorkspace` 事件驱动与自适应轮询、多窗口发现、自动重连、重载重注、状态回调 |
| `Sources/AntigravityLauncher.swift` | 使用 `--remote-debugging-port=<port>` 启动官方 `Antigravity.app`，检测运行态与无调试端口场景的优雅重启 |
| `Sources/RuntimeState.swift` | POSIX `flock` 单实例锁、`0o600` 原子 `runtime.json` 状态文件读写与 PID 归属清理、macOS 13+ `SMAppService.mainApp` 登录自启封装 |
| `Sources/AppDelegate.swift` | 菜单栏状态图标与菜单（连接状态、启动/聚焦、以调试模式重启、屏蔽空白区菜单、登录自启、重新注入、查看日志、退出）、POSIX 信号优雅退出及重开事件处理 |
| `Sources/MenuBarIcon.swift` | 矢量绘制菜单栏模板图标（已连接、等待中、需重启警示态） |
| `Sources/AppLogger.swift` | 滚动文件日志（`~/Library/Logs/AntigravityFileMenu/app.log`，单文件上限 1 MB） |
| `Sources/main.swift` | 启动参数解析（`--port`、`--no-launch`、`--self-test`）、单实例防重、启动 `NSApplication` |
| `Resources/Info.plist` | App Bundle 元数据（`CFBundleIdentifier=io.github.wesleyxuzzz.antigravity-file-menu`，`LSUIElement=true`） |
| `build-app.sh` | Release 构建与打包脚本（`swiftc -O`、组装 `.app`、可选签名、`plutil`/`codesign` 校验、可选 `--install`） |

---

## 4. 右键菜单行为规范

### 4.1 触发条件与非侵入式让位机制（路线 1 增强规范）

为确保**绝不破坏 Antigravity 现有或未来新增的原生右键交互**，注入脚本必须同时满足以下 5 项约束：

1. **捕获阶段拦截 + 胶囊级原生菜单让位**
   - Antigravity 的聊天消息气泡外层容器自带通用 BaseUI `onContextMenu`（会在冒泡阶段先调用 `preventDefault()`），因此若在 `document` 冒泡阶段监听会被外层消息气泡提前拦断；
   - 监听必须在 `document` 的**捕获阶段（`capture: true`）**执行，以优先于外层通用消息气泡菜单；
   - 同时通过检测目标文件胶囊自身及其内联包裹元素（`span`/`bdi`）上的 React 属性（`__reactProps$*` 中是否存在 `onContextMenu` / `onContextMenuCapture`）实现精准让位：**一旦 Antigravity 未来版本为本地文件胶囊自身挂载了原生右键菜单，本脚本自动放行、不覆盖官方菜单**。
2. **连接活性门控与退出清理（防止桥接异常时吞掉右键）**
   - 注入脚本维护活性标志 `window.__agyFileMenuBridgeAlive` 与心跳时间戳 `window.__agyFileMenuBridgeHeartbeat`；
   - `CDPBridge` 在已连接状态下每 5 秒向已附加会话刷新心跳；当 `AntigravityFileMenu` 退出（含 `SIGTERM`/`SIGINT` 信号终止）或断开连接时，主动发送失活脚本将 `window.__agyFileMenuBridgeAlive = false` 并移除监听器；
   - `onContextMenu` 仅在 `BridgeAlive === true` 且距上次心跳 `< 15 秒` 时才允许拦截；若 `queryMenu` 请求超时（800ms）或失败，则立即将活性标记置为 `false`，避免后续右键继续被无效拦截。
3. **作用域收窄（限定会话区，避开非会话交互区域）**
   - 从 `event.target`（兼容文本节点取 `parentElement`）向上查找 `closest('[data-uri^="file://" i], a[href^="file://" i]')`；
   - 命中以下排除区域时直接放行，不拦截右键：
     - 侧边栏与导航：`aside`、`nav`、`[data-testid="conversation-list-sidebar"]`
     - 底部终端：`[data-testid="bottom-terminal-panel"]`
     - 菜单与弹窗：`[role="menu"]`、`[role="menubar"]`、`[role="dialog"]`、`[role="alertdialog"]`、`[data-testid="context-menu-popup"]`、`[data-testid="context-menu-submenu-popup"]`
     - 可编辑输入区：`input`、`textarea`、`[contenteditable="true"]`、`[contenteditable=""]`、`[contenteditable="plaintext-only"]` 及 `el.isContentEditable`
   - 仅当目标属性为本地 `file://` URI（非远端主机名）且不在排除区域内时才响应；网页链接（`http(s)://`）、对话链接（`conversation://`）与普通文本完全放行。
4. **跨元素文本选区保护**
   - 若当前页面存在非空文本选区（`window.getSelection()`），且选区锚点/焦点不完全落在目标文件胶囊内部（即用户正在拖选一段包含文件胶囊的正文以复制文本），直接放行给浏览器/应用原生复制菜单。
5. **空白/无效区灰态 `Copy` 菜单屏蔽（可开关）**
   - Antigravity 桌面端根容器（`h-full w-full`）在无选区右击空白区时会兜底弹出仅含单条禁用 `Copy` 的菜单；
   - 仅当 **同时满足** 以下全部条件且用户开启菜单栏开关「屏蔽空白区无效右键菜单」（默认开启、持久化到 `UserDefaults`）时，静默拦截该右键：
     - 未命中本机文件/目录胶囊；
     - 当前无非空文本选区；
     - 不在排除区域（侧边栏、底部终端、菜单/弹窗、可编辑输入区含 `isContentEditable`）或多媒体/原生链接元素（`a[href]`、`img`、`video`、`audio`）内；
     - 沿目标向上至 `document.body` 收集 React `onContextMenu` / `onContextMenuCapture` 处理器：数量为 `0`，或数量为 `1` 且该唯一节点为全视口根兜底容器（含 `h-full` 与 `w-full` 且覆盖 ≥ 80% 视口宽高）；只要存在任何内层组件专属 `onContextMenu`（如侧边栏对话行、网页链接、文件预览器、产物卡片、终端、弹窗菜单等），一律放行。
6. **优雅让位验证**
   - 通过离线 JS DOM 模拟测试（Node 运行注入脚本逻辑）验证：胶囊级官方菜单让位、心跳超时/失活不拦截、侧栏/输入框/弹窗内不拦截、跨胶囊文本选区不拦截、会话区内 `file://` 胶囊正常拦截并弹窗、以及空白区无选区屏蔽与有选区/内层组件菜单/开关关闭时的正确放行。

### 4.2 菜单项矩阵

| 场景 | 菜单项（顺序） | 底层实现 |
| :--- | :--- | :--- |
| **本地文件（存在）** | 1. 打开文件<br>2. 在 Finder 中打开<br>3. 打开方式 >（子菜单，默认应用置顶并标注 `（默认）`，过滤 `.Trash`/内嵌辅助 App，最多 12 项）<br>— 分隔线 —<br>4. 另存为…<br>5. 复制路径<br>6. 复制文件内容<br>7. 在 Finder 中显示 | 1. 主线程 `NSWorkspace.shared.open(url, configuration:)`<br>2. 主线程 `activateFileViewerSelecting([url])` 并显式置前 Finder<br>3. 主线程 `NSWorkspace.shared.urlsForApplications(toOpen:)` + `open([url], withApplicationAt:)`<br>4. `NSSavePanel` 选路径；支持符号链接同文件保护，目标已存在时通过临时文件 + `replaceItemAt` 原子覆盖<br>5. `NSPasteboard.general.setString(path, forType: .string)`<br>6. 解析符号链接后：图片复制 `NSImage`；文本（≤ 5 MB，支持 UTF-16 BOM / UTF-8 / ISO-Latin-1，非 UTF-16 含 `\0` 判定为二进制）复制字符串；超限或二进制弹窗提示<br>7. 主线程 `activateFileViewerSelecting([url])` 并显式置前 Finder |
| **本地目录（普通目录）** | 1. 在 Finder 中打开<br>2. 打开方式 >（如支持）<br>— 分隔线 —<br>3. 复制路径<br>4. 在 Finder 中显示 | 1. 使用 Finder 直接打开进入目录并显式置前 Finder<br>2. `urlsForApplications(toOpen:)` + `open([url], withApplicationAt:)`<br>3. 写入 POSIX 目录路径<br>4. 在父目录中选中该目录并置前 Finder |
| **macOS 包（`.app`/`.rtfd`/`.pages` 等，`isFilePackage=true`）** | 1. 打开应用（`.app`）/ 打开文件（其他包）<br>2. 在 Finder 中显示<br>3. 显示包内容<br>4. 打开方式 >（非 `.app` 包如支持）<br>— 分隔线 —<br>5. 复制路径 | 1. 主线程 `NSWorkspace.shared.open(url, configuration:)`<br>2. 主线程 `activateFileViewerSelecting([url])` 选中包本身（不误启动 `.app`）<br>3. 打开 `<pkg>/Contents`（存在时）到 Finder<br>4. 排除自身与废纸篓/内部辅助 App<br>5. 写入 POSIX 路径 |
| **路径不存在（如已删除或远端 SSH 路径）** | 1. 本机未找到该文件（置灰）<br>— 分隔线 —<br>2. 复制路径 | 避免报错或误打开，仍允许复制路径 |

---

## 5. 关键边界条件与更新后恢复策略

1. **Squirrel 自动更新后重启**：
   - 自动更新替换 `/Applications/Antigravity.app` 后，新拉起的进程不会自动带 `--remote-debugging-port=9229`。
   - `AntigravityFileMenu` 检测到“Antigravity 在运行但端口 9229 不可达”时，菜单栏图标切换为警示态，并在用户点击启动器或菜单时提供一键 **“以调试模式重启 Antigravity”**；重启流程最多等待 6 秒确认旧进程退出，超时则中止并弹窗提示，避免并发拉起异常。
2. **事件驱动轮询、多窗口、线程安全与页面热重载**：
   - 通过 `NSWorkspace` 监听 Antigravity 启动/退出及系统休眠唤醒：Antigravity 未运行时暂停轮询（零空转唤醒）；运行但未开调试端口时前 3 次每 2 秒探测，随后退避至 10 秒；已连通时以 5 秒周期维护心跳并自动附加新开窗口、清理已关闭窗口会话；
   - `queryMenu` 中的 `NSWorkspace` / LaunchServices 查询统一调度到主线程执行，确保 AppKit / LaunchServices 调用线程安全；
   - 同时注册 `Page.addScriptToEvaluateOnNewDocument` 与即时 `Runtime.evaluate`，页面刷新或重启后自动重新挂载。
3. **单实例、登录自启、信号退出与辅助功能**：
   - 使用 POSIX `flock` 文件锁 + Bundle ID 双重防重，二次点击 `AntigravityFileMenu.app` 时不会拉起重复后台进程，直接聚焦 Antigravity（若未运行则以调试端口启动）；
   - 通过 `SMAppService.mainApp` 支持菜单栏一键开关「登录时自动启动」，登录自启时静默驻留菜单栏，不主动拉起 Antigravity 或弹窗打扰；
   - 捕获 `SIGTERM`/`SIGINT` 转发至 `NSApp.terminate(nil)`，确保外部终止也能干净 teardown 注入脚本并按 PID 归属清理 `~/Library/Application Support/AntigravityFileMenu/runtime.json`；
   - 状态栏图标配置 `autosaveName` 记住用户拖动后的菜单栏位置，并提供 `accessibilityDescription` 支持 VoiceOver。
4. **编码与行号处理**：
   - 支持带中文/空格的百分号编码 URI、未转义空格回退解析，以及 `#L10-L20` / `?query` 剥离。
5. **配置参数（环境变量 / 启动参数）**：
   - `ANTIGRAVITY_CDP_PORT` 或 `--port <N>`：自定义调试端口（默认 `9229`）；
   - `ANTIGRAVITY_APP_PATH`：自定义 `Antigravity.app` 路径（默认 `/Applications/Antigravity.app`）；
   - `--no-launch`：仅启动后台桥接，不主动拉起 Antigravity；
   - `--self-test`：离线自检模式，校验 URI 解析、菜单生成、LaunchServices 枚举、CDP 目标过滤、UTF-8/UTF-16 BOM 文本解码与二进制拒收、以及符号链接同文件保护。

---

## 6. 构建、签名与验证清单

1. **构建与打包**：执行 `./build-app.sh`（默认 Release `-O` 优化，显式指定 `-target <arch>-apple-macosx13.0` 部署目标，产出 `build/AntigravityFileMenu.app`）；传入 `--install` 可同步安装到 `~/Applications/AntigravityFileMenu.app`。
2. **签名**：支持通过环境变量 `CODESIGN_IDENTITY` 传入签名身份；未提供时使用 ad-hoc 签名（`-`），不硬编码任何个人证书或 Team 信息。
3. **离线自动化验证**：
   - `swiftc -O` 零错误零警告编译；
   - `plutil -lint` 校验 `Info.plist`；
   - `codesign --verify --deep --strict` 校验打包签名；
   - 抽取 `InjectedScript.swift` 内嵌 JS 用 Node 校验语法并运行 DOM 行为模拟测试（胶囊级原生菜单让位、心跳失活放行、侧栏/终端/输入框排除、跨元素选区放行、正常会话文件胶囊拦截）；
   - 运行 `AntigravityFileMenu --self-test` 验证 URI 解析、中文路径解码、菜单矩阵、LaunchServices 应用枚举、CDP 目标过滤、UTF-8/UTF-16 BOM 文本解码与二进制拒收、以及符号链接同文件保护。
4. **真机端到端验收**：
   - 启动 `~/Applications/AntigravityFileMenu.app` 并通过它启动/重启 Antigravity；
   - 确认菜单栏状态显示 `已连接（N 个窗口，端口 9229）`；
   - 在聊天记录中分别右键点击本机文件胶囊、目录胶囊、网页链接与普通文本，验证菜单项与行为均符合预期。
