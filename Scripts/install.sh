#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="${SNAPCLIP_APP_DIR:-${HOME}/Applications}"
APP_DEST="${APP_DIR}/SnapClip.app"
BUILD_DIR="$(mktemp -d "${TMPDIR%/}/snapclip-build.XXXXXX")"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

cleanup() {
  rm -rf "${BUILD_DIR}"
}
trap cleanup EXIT

echo "==> 1. Building Release SnapClip.app..."
xcodebuild build \
  -project "${ROOT}/SnapClip.xcodeproj" \
  -scheme SnapClip \
  -configuration Release \
  -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "${BUILD_DIR}" \
  -quiet

echo "==> 2. Installing to ${APP_DEST}..."
pkill -x SnapClip 2>/dev/null || true
if [ -d "${APP_DEST}/Contents/PlugIns" ]; then
  for old_appex in "${APP_DEST}/Contents/PlugIns/"*.appex; do
    [ -e "${old_appex}" ] || continue
    pluginkit -r "${old_appex}" 2>/dev/null || true
  done
  "${LSREGISTER}" -u "${APP_DEST}" 2>/dev/null || true
fi
mkdir -p "${APP_DIR}"
rm -rf "${APP_DEST}"
ditto "${BUILD_DIR}/Build/Products/Release/SnapClip.app" "${APP_DEST}"

echo "==> 3. Registering Quick Action extension..."
"${LSREGISTER}" -f "${APP_DEST}"
for appex in "${APP_DEST}/Contents/PlugIns/"*.appex; do
  pluginkit -a "${appex}"
  pluginkit -e use -i "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "${appex}/Contents/Info.plist")"
done
killall Finder 2>/dev/null || true

echo "Done! Finder -> Quick Actions -> \"Copy as Image\"."
