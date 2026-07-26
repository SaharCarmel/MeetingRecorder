#!/usr/bin/env bash
#
# build-app.sh — Build and assemble the MeetingRecorder.app bundle.
#
# Compiles the SwiftPM package in release mode, assembles a minimal
# macOS .app bundle (menu-bar-only agent app), ad-hoc code signs it,
# and prints the path to the resulting .app.
#
set -euo pipefail

# Resolve the package directory: scripts/ lives inside the package root,
# so the package dir is the parent of this script's directory.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${PKG_DIR}"

APP_NAME="MeetingRecorder"
APP_BUNDLE="${PKG_DIR}/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS}/MacOS"
RESOURCES_DIR="${CONTENTS}/Resources"

echo "==> Building ${APP_NAME} (release)…"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
  echo "error: built executable not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Assembling ${APP_NAME}.app…"
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

# Copy the compiled executable into the bundle.
cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# Copy the Info.plist into the bundle root Contents/.
INFO_PLIST_SRC="${PKG_DIR}/Resources/Info.plist"
if [[ ! -f "${INFO_PLIST_SRC}" ]]; then
  echo "error: Info.plist not found at ${INFO_PLIST_SRC}" >&2
  exit 1
fi
cp "${INFO_PLIST_SRC}" "${CONTENTS}/Info.plist"

echo "==> Code signing (ad-hoc)…"
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "==> Done."
echo "${APP_BUNDLE}"
