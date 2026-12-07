# Antigravity File Menu

[![CI](https://github.com/WesleyXuZzz/antigravity-file-menu/actions/workflows/ci.yml/badge.svg)](https://github.com/WesleyXuZzz/antigravity-file-menu/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![macOS](https://img.shields.io/badge/macOS-13.0%2B%20(Apple%20Silicon)-black.svg)](https://github.com/WesleyXuZzz/antigravity-file-menu/releases)

[English](README.md) | [简体中文](README.zh-CN.md)

A lightweight, zero-patch macOS companion app that adds a native context menu for local files, folders, and macOS bundles in **Antigravity App** chat messages.

> **中文简介**：为 macOS 版 **Antigravity App** 补齐原生本机文件/目录右键菜单的轻量伴侣工具（零修改官方 `Antigravity.app`，纯 Swift 编写，官方自动更新后无需重新打补丁）。

> **Disclaimer**: This is an independent, unofficial third-party companion tool and is not affiliated with, endorsed by, or maintained by Google or the Antigravity team.

## Features

- **Native macOS Context Menu**: Right-click any local file, directory, or macOS bundle (`.app`, `.rtfd`, etc.) pill in Antigravity chat messages:
  - Open File / Open Application
  - Open in Finder / Reveal in Finder / Show Package Contents
  - **Open With** submenu (populated via LaunchServices with the default app pinned)
  - Save As… (`NSSavePanel`, with atomic overwrite and symlink same-file protection)
  - Copy Path & Copy File Contents (UTF-8 / UTF-16 BOM / Latin-1 text files up to 5 MB and images)
- **Zero Modification to `Antigravity.app`**: Preserves official code signing, macOS TCC/Keychain permissions, and automatic updates.
- **Non-Intrusive Yielding**: Automatically yields to native Antigravity menus, web links, text selections, sidebars, terminals, dialogs, and future built-in file menus.
- **Empty-Area Noise Suppression (Optional)**: Toggleable menu bar option to suppress disabled `Copy`-only context menus when right-clicking blank areas.
- **Low-Overhead Companion & Login Item**: Event-driven `NSWorkspace` monitoring with adaptive polling (pauses when Antigravity is not running), native macOS Login Item toggle (`SMAppService.mainApp`, quiet menu bar startup), and graceful `SIGTERM`/`SIGINT` teardown.
- **Pure Swift, Zero Runtime Dependencies**: Compiles into a standalone `.app` bundle with no Node.js or Python runtime required.

For detailed architecture and design notes, see [docs/PLAN_A_DESIGN.md](docs/PLAN_A_DESIGN.md).

## Screenshots

| Local File Context Menu | Menu Bar Companion |
| :---: | :---: |
| <img src="docs/assets/context-menu.png" width="300" alt="Local File Context Menu" /> | <img src="docs/assets/menu-bar.png" width="260" alt="Menu Bar Companion" /> |

## Requirements

- macOS 13.0 (Ventura) or later on Apple Silicon (`arm64`)
- [Antigravity](https://antigravity.google/) Desktop App installed (default: `/Applications/Antigravity.app`)
- Xcode Command Line Tools (`swiftc`) if building from source

## Install & Build

### Option 1: Download Prebuilt Release

Download the latest `AntigravityFileMenu-*-macos.zip` from [GitHub Releases](https://github.com/WesleyXuZzz/antigravity-file-menu/releases), unzip it, and move `AntigravityFileMenu.app` to `~/Applications/` (or `/Applications/`).

### Option 2: Build from Source

```bash
# Build Release app bundle (outputs build/AntigravityFileMenu.app)
./build-app.sh

# Build and install to ~/Applications/AntigravityFileMenu.app
./build-app.sh --install
```

To sign with your own local signing identity:

```bash
CODESIGN_IDENTITY="Your Signing Identity" ./build-app.sh --install
```

When `CODESIGN_IDENTITY` is not set, ad-hoc signing (`-`) is used by default.

> **Gatekeeper Note**: If macOS blocks launching a downloaded or ad-hoc signed build, right-click `AntigravityFileMenu.app` → **Open**, or run:
> ```bash
> xattr -cr ~/Applications/AntigravityFileMenu.app
> ```

## Usage

1. Launch `~/Applications/AntigravityFileMenu.app` (you can pin it to the Dock or open it via Spotlight).
2. If Antigravity is not running, it automatically launches `/Applications/Antigravity.app` with `--remote-debugging-port=9229`.
3. If Antigravity is already running without the debugging port (for example, after launching the original icon or after an auto-update), click **Restart Antigravity in Debug Mode** from the prompt or the menu bar icon.
4. Once connected, right-click any local file or folder pill in chat messages to open the native macOS context menu.

## Options & Environment Variables

- `ANTIGRAVITY_CDP_PORT` or `--port <port>`: Custom local CDP port (default: `9229`)
- `ANTIGRAVITY_APP_PATH`: Custom path to `Antigravity.app` (default: `/Applications/Antigravity.app`)
- `--no-launch`: Start only the menu bar bridge without auto-launching Antigravity
- `--self-test`: Run offline self-tests (URI parsing, menu generation, LaunchServices filtering, CDP target filtering, UTF-8/UTF-16 text decoding, binary rejection, and symlink same-file guard)

## Security & Privacy

- CDP communication is strictly restricted to loopback (`127.0.0.1:<port>`) and only injects into local Antigravity Hub pages (`127.0.0.1` / `localhost`), never external webviews.
- Note that enabling `--remote-debugging-port` exposes a local Chromium DevTools endpoint on `127.0.0.1:<port>`. Any process running under your local user session could potentially connect to that port; use a custom port if needed and only run this in trusted local environments.

## Logs & Uninstall

- **Logs**: `~/Library/Logs/AntigravityFileMenu/app.log`
- **Runtime State**: `~/Library/Application Support/AntigravityFileMenu/runtime.json` (`0600`, cleaned up on exit)
- **Quit**: Click the menu bar icon → **Quit AntigravityFileMenu**
- **Uninstall**: Delete `~/Applications/AntigravityFileMenu.app`. No files inside official `Antigravity.app` are modified.

## License

[MIT](LICENSE)
