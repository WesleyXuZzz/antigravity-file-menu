#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="AntigravityFileMenu"
BUILD_MODE="release"
INSTALL_TO_USER_APPS="false"
CODESIGN_ID="${CODESIGN_IDENTITY:--}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug)
      BUILD_MODE="debug"
      shift
      ;;
    --release)
      BUILD_MODE="release"
      shift
      ;;
    --install)
      INSTALL_TO_USER_APPS="true"
      shift
      ;;
    -h|--help)
      echo "Usage: $0 [--release|--debug] [--install]"
      echo "Env: CODESIGN_IDENTITY (default: '-' ad-hoc signing)"
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

BUILD_DIR="${SCRIPT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
MACOS_DIR="${APP_BUNDLE}/Contents/MacOS"
RESOURCES_DIR="${APP_BUNDLE}/Contents/Resources"
BINARY_PATH="${MACOS_DIR}/${APP_NAME}"

mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

TARGET_ARCH="$(uname -m)"
SWIFT_FLAGS=(
  -target "${TARGET_ARCH}-apple-macosx13.0"
  -swift-version 5
  -framework AppKit
  -framework Foundation
  -framework ServiceManagement
  -framework UniformTypeIdentifiers
)

if [[ "${BUILD_MODE}" == "release" ]]; then
  SWIFT_FLAGS+=(-O)
else
  SWIFT_FLAGS+=(-Onone -g)
fi

echo "==> Building ${APP_NAME} (${BUILD_MODE})..."
swiftc "${SWIFT_FLAGS[@]}" \
  "${SCRIPT_DIR}/Sources/"*.swift \
  -o "${BINARY_PATH}"

cp "${SCRIPT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
if [[ -f "${SCRIPT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${SCRIPT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
chmod +x "${BINARY_PATH}"

echo "==> Validating Info.plist..."
plutil -lint "${APP_BUNDLE}/Contents/Info.plist"

echo "==> Signing ${APP_BUNDLE} (identity: ${CODESIGN_ID})..."
codesign --force --deep --sign "${CODESIGN_ID}" "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"
touch "${APP_BUNDLE}"

echo "==> Built: ${APP_BUNDLE}"

if [[ "${INSTALL_TO_USER_APPS}" == "true" ]]; then
  DEST_DIR="${HOME}/Applications"
  DEST_APP="${DEST_DIR}/${APP_NAME}.app"
  mkdir -p "${DEST_DIR}"
  echo "==> Installing to ${DEST_APP}..."
  ditto "${APP_BUNDLE}" "${DEST_APP}"
  touch "${DEST_APP}"
  codesign --verify --deep --strict "${DEST_APP}"
  echo "==> Installed: ${DEST_APP}"
fi
