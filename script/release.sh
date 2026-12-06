#!/usr/bin/env bash
# Produce distributable artifacts. Does not publish, install, or stop a running app.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/version.sh"
: "${WOKINTOSH_SIGNING_IDENTITY:?Set a Developer ID Application certificate fingerprint}"
: "${WOKINTOSH_NOTARY_PROFILE:?Set a saved notarytool keychain profile}"
[[ "$(uname -m)" == arm64 ]] || { printf 'Build this release on Apple silicon.\n' >&2; exit 1; }
RELEASE_STAGE="$(mktemp -d /private/tmp/wokintosh-distribution.XXXXXX)"
trap 'printf "Release staging and notarization logs: %s\n" "$RELEASE_STAGE"' EXIT
APP="$RELEASE_STAGE/Wokintosh.app"
NAME="Wokintosh-${WOKINTOSH_VERSION}-macOS-arm64"
DMG="$RELEASE_STAGE/$NAME.dmg"
COLLECTOR_NAME="wokintosh-agent-${WOKINTOSH_VERSION}"
COLLECTOR_ZIP="$RELEASE_STAGE/$COLLECTOR_NAME.zip"
# Validate the saved profile before starting the build. No credentials are printed.
xcrun notarytool history --keychain-profile "$WOKINTOSH_NOTARY_PROFILE" --output-format json > /dev/null
WOKINTOSH_ENABLE_UPDATES=1 WOKINTOSH_STAGE_DIR="$RELEASE_STAGE" WOKINTOSH_CONFIGURATION=release "$ROOT_DIR/script/build_and_run.sh" --build-only
[[ "$(lipo -archs "$APP/Contents/MacOS/Wokintosh")" == arm64 ]]
"$ROOT_DIR/script/sign_app.sh" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -d --entitlements - --xml "$APP" > "$RELEASE_STAGE/signed-entitlements.plist" 2>/dev/null
codesign -d --entitlements - --xml "$APP/Contents/Helpers/FleetBridge Sources.app" > "$RELEASE_STAGE/signed-source-entitlements.plist" 2>/dev/null
python3 - "$RELEASE_STAGE/signed-entitlements.plist" "$RELEASE_STAGE/signed-source-entitlements.plist" <<'PYENTITLEMENTS'
import plistlib, sys
from pathlib import Path
host, sources = [plistlib.loads(data) if (data := Path(path).read_bytes()) else {} for path in sys.argv[1:]]
assert host == {}, host
assert sources.get('com.apple.security.automation.apple-events') is True, sources
assert sources.get('com.apple.security.personal-information.calendars') is True, sources
PYENTITLEMENTS
notarize() {
    local artifact="$1" log="$2"
    xcrun notarytool submit "$artifact" --keychain-profile "$WOKINTOSH_NOTARY_PROFILE" \
        --wait --output-format json > "$log"
    python3 - "$log" <<'PY'
import json,sys
with open(sys.argv[1]) as f: result=json.load(f)
print('Notarization:',result.get('id'),result.get('status'))
if result.get('status') != 'Accepted':
    raise SystemExit('Notarization was not accepted; inspect the saved submission log.')
PY
}
ditto -c -k --norsrc --keepParent "$APP" "$RELEASE_STAGE/Wokintosh-notarization.zip"
notarize "$RELEASE_STAGE/Wokintosh-notarization.zip" "$RELEASE_STAGE/app-notarization.json"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=2 "$APP"
PAYLOAD="$RELEASE_STAGE/dmg"
mkdir -p "$PAYLOAD" "$RELEASE_STAGE/$COLLECTOR_NAME"
ditto "$APP" "$PAYLOAD/Wokintosh.app"
ln -s /Applications "$PAYLOAD/Applications"
for target in "$PAYLOAD" "$RELEASE_STAGE/$COLLECTOR_NAME"; do
    cp "$APP/Contents/Resources/wokintosh_agent.py" "$target/wokintosh-agent"
    chmod 755 "$target/wokintosh-agent"
    cp "$ROOT_DIR/README.md" "$ROOT_DIR/QUICKSTART.md" "$ROOT_DIR/RELEASE_NOTES.md" \
       "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$ROOT_DIR/LICENSE" "$ROOT_DIR/CONTRIBUTING.md" \
       "$ROOT_DIR/CHANGELOG.md" "$target/"
    mkdir -p "$target/docs/images"
    cp "$ROOT_DIR/docs/images/"*.png "$target/docs/images/"
    cp "$ROOT_DIR/docs/ADVANCED.md" "$ROOT_DIR/docs/IPHONE.md" "$ROOT_DIR/docs/PROVIDERS.md" "$ROOT_DIR/docs/INTEGRATION.md" "$target/docs/"
done
ditto -c -k --norsrc --keepParent "$RELEASE_STAGE/$COLLECTOR_NAME" "$COLLECTOR_ZIP"
hdiutil create -volname "Wokintosh $WOKINTOSH_VERSION" -srcfolder "$PAYLOAD" -format UDZO -ov "$DMG"
codesign --sign "$WOKINTOSH_SIGNING_IDENTITY" --timestamp "$DMG"
codesign --verify --strict --verbose=2 "$DMG"
notarize "$DMG" "$RELEASE_STAGE/dmg-notarization.json"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
hdiutil verify "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
"$ROOT_DIR/script/make_appcast.sh" "$APP" "$DMG" "$RELEASE_STAGE/feed"
mkdir -p "$ROOT_DIR/dist"
cp "$RELEASE_STAGE/feed/appcast.xml" "$ROOT_DIR/dist/appcast.xml"
cp "$RELEASE_STAGE/feed/appcast.xml" "$ROOT_DIR/dist/Wokintosh-${WOKINTOSH_VERSION}-appcast.xml"
cp "$DMG" "$COLLECTOR_ZIP" "$ROOT_DIR/dist/"
cp "$ROOT_DIR/RELEASE_NOTES.md" "$ROOT_DIR/dist/Wokintosh-${WOKINTOSH_VERSION}-release-notes.md"
(cd "$ROOT_DIR/dist" && shasum -a 256 "$NAME.dmg" "$COLLECTOR_NAME.zip" \
    "Wokintosh-${WOKINTOSH_VERSION}-release-notes.md" appcast.xml > "Wokintosh-${WOKINTOSH_VERSION}-SHA256SUMS.txt")
printf 'Validated release artifacts: %s/dist/\n' "$ROOT_DIR"
