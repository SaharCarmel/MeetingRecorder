#!/usr/bin/env bash
#
# build-dmg.sh — Build a self-contained, Apple-Silicon MeetingRecorder.dmg.
#
# Bundles the Python transcription engine (frozen with PyInstaller) and a
# relocated copy of ffmpeg/ffprobe INSIDE the .app, so the resulting .dmg runs
# on any arm64 Mac with no repo, no uv, no Homebrew, and no system ffmpeg.
#
# Signing:
#   * Default: ad-hoc. The .dmg works, but the FIRST open on another Mac needs
#     right-click -> Open (or: xattr -dr com.apple.quarantine <app>).
#   * Set MR_SIGN_ID="Developer ID Application: You (TEAMID)" to sign for real
#     (hardened runtime). Additionally set MR_NOTARY_PROFILE=<notarytool profile>
#     to notarize + staple the .dmg. (See the notarize hook at the end.)
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"            # macos/MeetingRecorder
REPO_ROOT="$(cd "${PKG_DIR}/../.." && pwd)"          # meeting-transcriber repo root
PACKAGING="${REPO_ROOT}/macos/packaging"
STAGE="${PACKAGING}/staged"

APP_NAME="MeetingRecorder"
APP_BUNDLE="${PKG_DIR}/${APP_NAME}.app"
RES_DIR="${APP_BUNDLE}/Contents/Resources"
DMG_OUT="${PKG_DIR}/${APP_NAME}-arm64.dmg"

SIGN_ID="${MR_SIGN_ID:--}"   # "-" == ad-hoc

echo "==> Preflight"
for tool in uv swift codesign hdiutil dylibbundler ffmpeg ffprobe; do
  command -v "$tool" >/dev/null 2>&1 || { echo "!! missing required tool: $tool"; exit 1; }
done

rm -rf "${STAGE}"
mkdir -p "${STAGE}/engine" "${STAGE}/bin"

# --- 1. Freeze the Python engine --------------------------------------------
# Transcription and the summary both go through `requests`, so `certifi` (its
# CA bundle, which PyInstaller does not pick up on its own) is the only
# collection needed.
echo "==> Freezing engine with PyInstaller"
uv run --project "${REPO_ROOT}" --with pyinstaller pyinstaller \
  --noconfirm --onedir --name mt-engine \
  --distpath "${PACKAGING}/dist" \
  --workpath "${PACKAGING}/build" \
  --specpath "${PACKAGING}" \
  --collect-all certifi \
  "${PACKAGING}/engine_entry.py" >/dev/null
cp -R "${PACKAGING}/dist/mt-engine/." "${STAGE}/engine/"
[[ -x "${STAGE}/engine/mt-engine" ]] || { echo "!! frozen engine missing"; exit 1; }

# --- 2. Bundle ffmpeg + ffprobe (relocate dylibs, flat, @loader_path) --------
echo "==> Bundling ffmpeg + ffprobe"
FF="$(readlink -f "$(command -v ffmpeg)")"
FP="$(readlink -f "$(command -v ffprobe)")"
cp "${FF}" "${STAGE}/bin/ffmpeg"
cp "${FP}" "${STAGE}/bin/ffprobe"
chmod u+w "${STAGE}/bin/ffmpeg" "${STAGE}/bin/ffprobe"
dylibbundler -cd -of -b \
  -x "${STAGE}/bin/ffmpeg" -x "${STAGE}/bin/ffprobe" \
  -d "${STAGE}/bin" -p "@loader_path/" >/dev/null
# install_name_tool invalidated signatures; arm64 requires valid ones.
find "${STAGE}/bin" -type f \( -name '*.dylib' -o -name ffmpeg -o -name ffprobe \) \
  -exec codesign --force -s "${SIGN_ID}" {} \;

# --- 3. Build the app bundle (SwiftPM release) -------------------------------
echo "==> Building app bundle"
"${SCRIPT_DIR}/build-app.sh" >/dev/null

# --- 4. Inject the engine + ffmpeg into the app's Resources ------------------
echo "==> Injecting engine + ffmpeg into the app"
rm -rf "${RES_DIR}/engine" "${RES_DIR}/bin"
cp -R "${STAGE}/engine" "${RES_DIR}/engine"
cp -R "${STAGE}/bin" "${RES_DIR}/bin"

# --- 5. Re-seal the app (Resources changed after build-app.sh signed it) -----
echo "==> Signing app (${SIGN_ID})"
if [[ "${SIGN_ID}" != "-" ]]; then
  codesign --force --deep --options runtime --timestamp --sign "${SIGN_ID}" "${APP_BUNDLE}"
else
  codesign --force --deep --sign "${SIGN_ID}" "${APP_BUNDLE}"
fi
codesign --verify --deep --verbose=2 "${APP_BUNDLE}" 2>&1 | tail -1 || true

# --- 6. Package the .dmg -----------------------------------------------------
echo "==> Creating .dmg"
DMG_STAGE="$(mktemp -d)"
cp -R "${APP_BUNDLE}" "${DMG_STAGE}/"
ln -s /Applications "${DMG_STAGE}/Applications"
rm -f "${DMG_OUT}"
hdiutil create -volname "${APP_NAME}" -srcfolder "${DMG_STAGE}" \
  -ov -format UDZO "${DMG_OUT}" >/dev/null
rm -rf "${DMG_STAGE}"

# --- 7. Notarize hook (only when a real Developer ID + profile are provided) --
if [[ "${SIGN_ID}" != "-" && -n "${MR_NOTARY_PROFILE:-}" ]]; then
  echo "==> Notarizing (${MR_NOTARY_PROFILE})"
  xcrun notarytool submit "${DMG_OUT}" --keychain-profile "${MR_NOTARY_PROFILE}" --wait
  xcrun stapler staple "${DMG_OUT}"
fi

echo
echo "✅ Done: ${DMG_OUT}"
du -h "${DMG_OUT}" | awk '{print "   size:", $1}'
if [[ "${SIGN_ID}" == "-" ]]; then
  echo "   (ad-hoc signed — first open on another Mac: right-click → Open)"
fi
