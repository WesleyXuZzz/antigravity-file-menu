# Antigravity File Menu

[![CI](https://github.com/WesleyXuZzz/antigravity-file-menu/actions/workflows/ci.yml/badge.svg)](https://github.com/WesleyXuZzz/antigravity-file-menu/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-13.0%2B%20(Apple%20Silicon)-black.svg)](https://github.com/WesleyXuZzz/antigravity-file-menu/releases)

[English](README.md) | [简体中文](README.zh-CN.md)

为 macOS 版 **Antigravity App** 补齐原生本机文件/目录右键菜单的轻量伴侣工具（支持打开文件、在 Finder 中打开/显示、打开方式、另存为、复制路径、复制文件内容等）。采用**零修改 `Antigravity.app` + 本地 CDP 桥接**架构，纯 Swift 编写、零外部运行时依赖，官方 App 自动更新后无需重新打补丁。

> **免责声明**：本项目为独立的第三方开源伴侣工具，与 Google 及 Antigravity 官方无任何隶属、授权或维护关系。

## 核心特性

- **原生 macOS 右键菜单**：在 Antigravity 聊天正文中右键点击本机文件、目录或 macOS 包（`.app`、`.rtfd` 等）胶囊即可弹出原生菜单：
  - 打开文件 / 打开应用
  - 在 Finder 中打开 / 在 Finder 中显示 / 显示包内容
  - **打开方式**子菜单（通过 LaunchServices 动态枚举，默认应用置顶）
  - 另存为…（`NSSavePanel`，支持符号链接同文件保护与原子覆盖）
  - 复制路径、复制文件内容（支持 5 MB 以内 UTF-8 / UTF-16 BOM 文本文件与图片）
- **零侵入官方应用**：不修改 `/Applications/Antigravity.app` 任何文件，完整保留官方签名、macOS TCC/Keychain 权限与自动更新机制。
- **非侵入式优雅让位**：自动避开网页链接、跨元素文本选区、侧边栏、终端、弹窗菜单及输入框；若官方未来为本地文件胶囊新增原生右键菜单，脚本会自动放行。
- **空白区无效菜单屏蔽（可开关）**：可在菜单栏一键开关，静默屏蔽空白区仅含灰态 `Copy` 的无效右键菜单。
- **轻量常驻与登录自启**：基于 `NSWorkspace` 事件驱动与自适应轮询（Antigravity 未运行时暂停轮询），支持 macOS 原生「登录时自动启动」（静默驻留菜单栏）及 `SIGTERM`/`SIGINT` 优雅退出清理。
- **纯 Swift 零依赖**：直接编译为独立 Mach-O `.app` Bundle，无需 Node.js、Python 或第三方包。

详细架构与设计说明见 [docs/PLAN_A_DESIGN.md](docs/PLAN_A_DESIGN.md)。

## 效果预览

| 本机文件右键菜单 | 菜单栏状态与控制 |
| :---: | :---: |
| <img src="docs/assets/context-menu.png" width="300" alt="本机文件右键菜单" /> | <img src="docs/assets/menu-bar.png" width="260" alt="菜单栏状态与控制" /> |

## 环境要求

- macOS 13.0（Ventura）及以上（Apple Silicon `arm64`）
- 已安装 macOS 版 Antigravity（默认路径 `/Applications/Antigravity.app`）
- 如需从源码构建，需安装 Xcode Command Line Tools（提供 `swiftc`）

## 安装与构建

### 方式一：下载预编译 Release

前往 [GitHub Releases](https://github.com/WesleyXuZzz/antigravity-file-menu/releases) 下载最新的 `AntigravityFileMenu-*-macos.zip`，解压后将 `AntigravityFileMenu.app` 移至 `~/Applications/`（或 `/Applications/`）。

### 方式二：从源码构建

```bash
# 仅构建 Release 包（产出 build/AntigravityFileMenu.app）
./build-app.sh

# 构建并安装到 ~/Applications/AntigravityFileMenu.app
./build-app.sh --install
```

如需使用已有本地证书签名，可通过环境变量传入：

```bash
CODESIGN_IDENTITY="Your Signing Identity" ./build-app.sh --install
```

未设置时默认使用 ad-hoc 签名（`-`）。

> **Gatekeeper 提示**：若下载或本地 ad-hoc 签名的应用首次启动被 macOS 拦截，可在 Finder 中右键点击 `AntigravityFileMenu.app` 选择**打开**，或执行：
> ```bash
> xattr -cr ~/Applications/AntigravityFileMenu.app
> ```

## 使用方式

1. 直接从 `~/Applications/AntigravityFileMenu.app`（可拖入 Dock 或通过 Spotlight）启动；
2. 若 Antigravity 未运行，它会自动以 `--remote-debugging-port=9229` 启动 `/Applications/Antigravity.app`；
3. 若 Antigravity 已在运行但未开启调试端口（例如直接点原图标打开，或自动更新重启后），会弹窗提示或在右上角菜单栏点击 **「以调试模式重启 Antigravity」**；
4. 连接成功后，在聊天消息中右键点击本机文件或目录胶囊即可弹出原生 macOS 菜单。

## 可选参数与环境变量

- `ANTIGRAVITY_CDP_PORT` 或 `--port <port>`：自定义本地调试端口（默认 `9229`）
- `ANTIGRAVITY_APP_PATH`：自定义 `Antigravity.app` 路径（默认 `/Applications/Antigravity.app`）
- `--no-launch`：仅启动后台菜单栏桥接，不自动拉起 Antigravity
- `--self-test`：运行离线自检（校验 URI 解析、菜单生成、LaunchServices 枚举、CDP 目标过滤、UTF-8/UTF-16 文本解码、二进制拒收及符号链接同文件保护）

## 安全与隐私说明

- 本工具仅连接本地回环地址 `127.0.0.1:<port>`，且只向本机 Antigravity Hub 页面（`127.0.0.1` / `localhost`）注入脚本，不触碰外部网页 webview。
- 请注意：`--remote-debugging-port` 会在本机回环地址开放 Chromium 调试端口，本机同用户下的其他进程理论上可访问该端口；建议仅在受信任的个人开发环境使用，如有端口冲突可通过 `ANTIGRAVITY_CDP_PORT` 自定义端口。

## 日志与停用

- **运行日志**：`~/Library/Logs/AntigravityFileMenu/app.log`
- **运行时状态**：`~/Library/Application Support/AntigravityFileMenu/runtime.json`（权限 `0600`，退出自动清理）
- **停用**：点击菜单栏图标 → **退出 AntigravityFileMenu**
- **卸载**：直接删除 `~/Applications/AntigravityFileMenu.app` 即可，对官方 `Antigravity.app` 无任何残留修改。

## 开源协议

[MIT](LICENSE)
