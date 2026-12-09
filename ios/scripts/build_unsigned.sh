#!/bin/bash
# Requires macOS + full Xcode + Python 3; no signing credentials or third-party tools.
set -Eeuo pipefail
export LC_ALL=C
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
if [[ "$(uname -s)" != Darwin ]]; then
  echo "A real macOS/Xcode host is required; no IPA will be fabricated." >&2
  exit 1
fi
for tool in xcodebuild xcrun python3 codesign ditto shasum; do
  command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done
mkdir -p logs dist build
LOG="$ROOT/logs"
DERIVED="$ROOT/build/unsigned"
IPA="$ROOT/dist/Qibi_1.3.4_unsigned.ipa"
rm -f "$IPA" "$IPA.sha256"
STAGING=""
cleanup() { if [[ -n "$STAGING" ]]; then rm -rf "$STAGING"; fi; }
trap cleanup EXIT
trap 'echo "Unsigned build failed. Inspect logs/build-unsigned.log and logs/." >&2' ERR
python3 scripts/generate_project.py | tee "$LOG/generate-project-build.log"
/usr/bin/plutil -lint Qibi/Resources/Info.plist Qibi/Resources/PrivacyInfo.xcprivacy Qibi.xcodeproj/project.pbxproj
xcodebuild -version | tee "$LOG/xcode-build-version.log"
xcrun --sdk iphoneos --show-sdk-version | tee "$LOG/iphoneos-sdk.log"
OPTIONS=(-project Qibi.xcodeproj -scheme Qibi -configuration Release
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED"
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
  CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM=)
xcodebuild "${OPTIONS[@]}" -showBuildSettings -json > "$LOG/build-settings.json" 2> "$LOG/build-settings.stderr.log"
python3 - "$LOG/build-settings.json" <<'PY'
import json, sys
settings = [t['buildSettings'] for t in json.load(open(sys.argv[1])) if t['target'] == 'Qibi']
if len(settings) != 1:
    raise SystemExit('Expected exactly one Qibi build settings entry')
s = settings[0]
for key, value in {'CODE_SIGNING_ALLOWED': 'NO', 'CODE_SIGNING_REQUIRED': 'NO',
                   'CONFIGURATION': 'Release', 'PLATFORM_NAME': 'iphoneos',
                   'SWIFT_VERSION': '5.0', 'IPHONEOS_DEPLOYMENT_TARGET': '17.0'}.items():
    if s.get(key) != value:
        raise SystemExit(f'Unexpected {key}: {s.get(key)!r}')
if s.get('CODE_SIGN_IDENTITY') or s.get('DEVELOPMENT_TEAM'):
    raise SystemExit('Unexpected signing identity or development team')
print('Confirmed: device Release build with signing disabled')
PY
xcodebuild "${OPTIONS[@]}" clean build 2>&1 | tee "$LOG/build-unsigned.log"
APP="$DERIVED/Build/Products/Release-iphoneos/Qibi.app"
[[ -d "$APP" && -s "$APP/Qibi" && -x "$APP/Qibi" ]] || { echo 'Missing real executable app' >&2; exit 1; }
/usr/bin/plutil -lint "$APP/Info.plist" "$APP/PrivacyInfo.xcprivacy"
if codesign -d --verbose=4 "$APP" > "$LOG/codesign.log" 2>&1; then
  echo 'Refusing to package a signed application' >&2
  exit 1
fi
python3 - "$LOG/codesign.log" <<'PY'
from pathlib import Path
import sys
if 'code object is not signed at all' not in Path(sys.argv[1]).read_text():
    raise SystemExit('Could not conclusively verify absence of a code signature; inspect codesign.log')
PY
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/qibi-unsigned.XXXXXX")"
mkdir -p "$STAGING/Payload"
ditto --norsrc --noextattr --noqtn "$APP" "$STAGING/Payload/Qibi.app"
PACKAGE="$STAGING/Qibi_1.3.4_unsigned.ipa"
(cd "$STAGING" && ditto -c -k --norsrc --noextattr --noqtn --keepParent Payload "$PACKAGE")
EXPECTED_BUILD="$(python3 -c 'import json, sys; print(next(item["buildSettings"]["CURRENT_PROJECT_VERSION"] for item in json.load(open(sys.argv[1])) if item["target"] == "Qibi"))' "$LOG/build-settings.json")"
python3 scripts/verify_ipa.py "$PACKAGE" --build "$EXPECTED_BUILD" | tee "$LOG/verify-ipa.log"
mv "$PACKAGE" "$IPA"
(cd "$ROOT/dist" && shasum -a 256 Qibi_1.3.4_unsigned.ipa > Qibi_1.3.4_unsigned.ipa.sha256
 shasum -a 256 -c Qibi_1.3.4_unsigned.ipa.sha256) | tee "$LOG/sha256.log"
echo "Created $IPA (unsigned; must be legitimately signed before device installation)"
