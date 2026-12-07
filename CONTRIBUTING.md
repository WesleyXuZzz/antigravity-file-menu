# Contributing to Antigravity File Menu

Thank you for your interest in contributing!

## Development Setup

- macOS 13.0+ with Xcode Command Line Tools (`swiftc`)
- Build and verify locally:

```bash
./build-app.sh --release
./build/AntigravityFileMenu.app/Contents/MacOS/AntigravityFileMenu --self-test
```

## Guidelines

1. **Zero modification to `Antigravity.app`**: Never patch or mutate files inside the official Antigravity application bundle.
2. **Non-intrusive behavior**: Preserve native Antigravity context menus, text selections, web links, and non-chat UI areas.
3. **No personal paths or secrets**: Keep all code, scripts, and docs free of local absolute paths, signing identities, or credentials.
4. **Keep changes focused**: Run `./build-app.sh` and `--self-test` before opening a pull request.
