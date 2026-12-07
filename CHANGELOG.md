# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.0.2] - 2026-12-07

### Added
- Native macOS 13+ Login Item support (`SMAppService.mainApp`) with a menu bar toggle (**Launch at Login**) and quiet background startup when launched automatically at login.
- POSIX `flock` single-instance guard (`~/Library/Application Support/AntigravityFileMenu/instance.lock`) with automatic fallback to bundle-ID detection.
- Atomic `0600` runtime state descriptor (`~/Library/Application Support/AntigravityFileMenu/runtime.json`) with liveness PID validation and owner-checked cleanup on exit.
- Graceful POSIX signal handling (`SIGTERM` / `SIGINT`) forwarding to `NSApp.terminate` so injected DOM hooks and WebSocket sessions are cleanly torn down on external termination.

### Changed
- Replaced fixed 2-second CDP polling with `NSWorkspace` event-driven monitoring (`didLaunch`, `didTerminate`, `didWake`) and adaptive polling intervals: pauses while Antigravity is not running (zero idle wakeups), probes every 2s then backs off to 10s when CDP is unreachable, and maintains a 5s heartbeat once connected.
- Expanded `--self-test` offline checks to cover adaptive polling intervals, `flock` mutual exclusion, and `runtime.json` permissions/PID ownership validation.

## [0.0.1] - 2026-12-07

### Added
- Native macOS context menu for local file, folder, and macOS bundle (`*.app`, `*.rtfd`, etc.) pills in Antigravity chat messages:
  - Open file / Open application
  - Open in Finder / Reveal in Finder / Show Package Contents
  - Open With submenu (via LaunchServices, with default app pinned)
  - Save As… (`NSSavePanel`) with symlink same-file protection and atomic overwrite (`replaceItemAt`)
  - Copy Path & Copy File Contents (UTF-8 / UTF-16 BOM / ISO-Latin-1 text up to 5 MB and images, with symlink resolution)
- Zero-patch local CDP bridge (`127.0.0.1:9229`) with multi-window support, main-thread LaunchServices resolution, automatic reconnection, and non-intrusive yield (`HOOK_VERSION = 6`) to native Antigravity menus, excluded regions, and `contenteditable` editors.
- Menu bar companion app (`LSUIElement=true`) with connection status icon, `autosaveName` position persistence, VoiceOver accessibility label, one-click launch/focus, graceful restart in debug mode (with exit timeout guard), manual reinject, and optional toggle to suppress disabled `Copy` context menus on empty areas.
- Standalone Swift build & packaging script (`build-app.sh`) targeting macOS 13.0+ (`-target <arch>-apple-macosx13.0`) and offline `--self-test` mode (including UTF-8/UTF-16 decoding, binary rejection, and symlink same-file tests).
