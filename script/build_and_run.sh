#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/version.sh"
BUILD_DIR="${WOKINTOSH_BUILD_DIR:-/private/tmp/wokintosh-build}"
STAGE_DIR="${WOKINTOSH_STAGE_DIR:-/private/tmp/wokintosh-stage-${UID}}"
APP_BUNDLE="$STAGE_DIR/Wokintosh.app"
CONFIGURATION="${WOKINTOSH_CONFIGURATION:-debug}"
MODE="${1:-run}"
if [[ $# -gt 0 ]]; then shift; fi
cd "$ROOT_DIR"
if [[ "$MODE" != --build-only ]]; then pkill -x Wokintosh >/dev/null 2>&1 || true; fi
swift build -c "$CONFIGURATION" --scratch-path "$BUILD_DIR"
BUILD_BINARY="$(swift build -c "$CONFIGURATION" --scratch-path "$BUILD_DIR" --show-bin-path)/Wokintosh"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BUILD_BINARY" "$APP_BUNDLE/Contents/MacOS/Wokintosh"
chmod +x "$APP_BUNDLE/Contents/MacOS/Wokintosh"
if [[ "$CONFIGURATION" == release ]]; then
    # SwiftPM release binaries retain debug metadata containing source paths.
    # Keep debugger information in development builds, not distribution binaries.
    /usr/bin/strip -S "$APP_BUNDLE/Contents/MacOS/Wokintosh"
    python3 - "$APP_BUNDLE/Contents/MacOS/Wokintosh" <<'PYPRIVACY'
from pathlib import Path
import sys
if str(Path.home()).encode() in Path(sys.argv[1]).read_bytes():
    raise SystemExit("Distribution binary still contains a developer-home path. Use WOKINTOSH_BUILD_DIR outside your home directory.")
PYPRIVACY
fi
python3 "$ROOT_DIR/script/stage_collector.py" "$(dirname "$BUILD_BINARY")" "$APP_BUNDLE/Contents/Resources/wokintosh_agent.py"
python3 "$ROOT_DIR/script/stage_fleetbridge.py" --root "$ROOT_DIR" --scratch "$BUILD_DIR" --configuration "$CONFIGURATION" \
    --destination "$APP_BUNDLE/Contents/Resources/FleetBridge" --runtime "$APP_BUNDLE/Contents/Helpers/fleetbridge" \
    --collector-resource "$APP_BUNDLE/Contents/Resources/wokintosh_agent.py" \
    --sources-app "$APP_BUNDLE/Contents/Helpers/FleetBridge Sources.app"
cp "$ROOT_DIR/Sources/Wokintosh/Resources/Wokintosh.icns" "$APP_BUNDLE/Contents/Resources/Wokintosh.icns"
RESOURCE_BUNDLE="$(dirname "$BUILD_BINARY")/Wokintosh_Wokintosh.bundle"
source "$ROOT_DIR/script/sparkle.sh"
mkdir -p "$APP_BUNDLE/Contents/Frameworks"
rm -rf "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
ditto "$SPARKLE_FRAMEWORK" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
if [[ -d "$RESOURCE_BUNDLE" ]]; then
    rm -rf "$APP_BUNDLE/Contents/Resources/Wokintosh_Wokintosh.bundle"
    cp -R "$RESOURCE_BUNDLE" "$APP_BUNDLE/Contents/Resources/"
fi
cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Wokintosh</string>
<key>CFBundleIdentifier</key><string>dev.wokintosh.dashboard</string>
<key>CFBundleName</key><string>Wokintosh</string>
<key>CFBundleDisplayName</key><string>Wokintosh</string>
<key>CFBundleVersion</key><string>${WOKINTOSH_BUILD_NUMBER}</string>
<key>CFBundleShortVersionString</key><string>${WOKINTOSH_VERSION}</string>
<key>CFBundleIconFile</key><string>Wokintosh.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Wokintosh reads Apple Music playback and album artwork when you connect it.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Wokintosh reads upcoming events when you connect Calendar, for widgets and calendars you choose to share.</string>
</dict></plist>
PLIST
# Only explicit release packaging enables the updater; normal development stays offline.
if [[ "${WOKINTOSH_ENABLE_UPDATES:-0}" == 1 ]]; then
    source "$ROOT_DIR/script/update_config.sh"
    python3 - "$APP_BUNDLE/Contents/Info.plist" "$WOKINTOSH_UPDATE_FEED_URL" "$WOKINTOSH_UPDATE_PUBLIC_KEY" <<'PYUPDATES'
import base64, plistlib, sys
path, feed, key = sys.argv[1:]
assert len(base64.b64decode(key, validate=True)) == 32
with open(path, 'rb') as f: info = plistlib.load(f)
info.update(SUFeedURL=feed, SUPublicEDKey=key, SUEnableAutomaticChecks=True,
            SUAutomaticallyUpdate=True, SURequireSignedFeed=True,
            SUVerifyUpdateBeforeExtraction=True, SUEnableSystemProfiling=False)
with open(path, 'wb') as f: plistlib.dump(info, f)
PYUPDATES
fi
# Cloud-synced source resources can carry Finder metadata. Clean only the staged app.
xattr -cr "$APP_BUNDLE"
codesign --force --sign - --identifier dev.fleetbridge.service "$APP_BUNDLE/Contents/Helpers/fleetbridge"
python3 "$ROOT_DIR/script/stage_fleetbridge.py" --refresh-manifest "$APP_BUNDLE/Contents/Resources/FleetBridge" --runtime "$APP_BUNDLE/Contents/Helpers/fleetbridge"
codesign --force --sign - "$APP_BUNDLE"
case "$MODE" in
    --build-only) printf '%s\n' "$APP_BUNDLE" ;;
    --debug) lldb -- "$APP_BUNDLE/Contents/MacOS/Wokintosh" "$@" ;;
    --verify|run|--logs|--telemetry)
        /usr/bin/open -n "$APP_BUNDLE" --args "$@"
        if [[ "$MODE" == --verify ]]; then
            for attempt in {1..30}; do if pgrep -x Wokintosh >/dev/null; then printf 'Wokintosh launched: %s\n' "$APP_BUNDLE"; exit 0; fi; sleep 0.1; done
            printf 'Wokintosh did not remain running\n' >&2; exit 1
        elif [[ "$MODE" == --logs || "$MODE" == --telemetry ]]; then
            /usr/bin/log stream --info --style compact --predicate 'process == "Wokintosh"'
        fi ;;
    *) printf 'Usage: %s [run|--build-only|--verify|--debug|--logs|--telemetry] [app arguments]\n' "$0" >&2; exit 2 ;;
esac
