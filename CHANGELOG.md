# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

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
