#!/bin/bash
# Pick an installed, available iPhone simulator on iOS 26.x, then run hosted XCTest.
set -Eeuo pipefail
export LC_ALL=C
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'Simulator tests require macOS and full Xcode.' >&2
  exit 1
fi
for tool in xcodebuild xcrun python3; do
  command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done
mkdir -p logs build
LOG="$ROOT/logs"
RESULT="$ROOT/build/TestResults.xcresult"
export_test_attachments() {
  local status=$?
  trap - EXIT
  if [[ -d "$RESULT" ]]; then
    # Best effort even on test failure; never replace xcodebuild's exit status.
    set +e
    xcrun xcresulttool export attachments --path "$RESULT" \
      --output-path "$LOG/ui-test-attachments" 2>&1 | tee "$LOG/export-ui-attachments.log"
  fi
  if [[ "$status" -ne 0 ]]; then
    echo 'Simulator test failed. Inspect logs/test.log and build/TestResults.xcresult.' >&2
  fi
  exit "$status"
}
trap export_test_attachments EXIT
python3 scripts/generate_project.py | tee "$LOG/generate-project-test.log"
xcodebuild -version | tee "$LOG/xcode-test-version.log"
xcrun simctl list devices available --json > "$LOG/simulator-devices.json"
xcrun simctl list runtimes --json > "$LOG/simulator-runtimes.json"
UDID="$(python3 - "$LOG" <<'PY'
import json, os, re, sys
from pathlib import Path
log = Path(sys.argv[1])
runtimes = json.loads((log / 'simulator-runtimes.json').read_text())['runtimes']
versions = {}
for runtime in runtimes:
    if runtime.get('isAvailable') and '.iOS-' in runtime['identifier']:
        version = tuple(int(n) for n in runtime['version'].split('.'))
        if version >= (26, 0) and version < (27, 0):
            versions[runtime['identifier']] = version
candidates = []
for runtime, devices in json.loads((log / 'simulator-devices.json').read_text())['devices'].items():
    if runtime not in versions:
        continue
    for device in devices:
        is_iphone = 'iPhone' in device.get('deviceTypeIdentifier', '') or device['name'].startswith('iPhone')
        if device.get('isAvailable') and is_iphone:
            candidates.append({**device, 'runtime': runtime, 'version': versions[runtime]})
requested = os.environ.get('SIMULATOR_UDID')
if requested:
    candidates = [device for device in candidates if device['udid'] == requested]
if not candidates:
    raise SystemExit('No available iPhone simulator on iOS 26.x. Install an iOS runtime in Xcode Settings > Components. '
                     'SIMULATOR_UDID, if set, must identify an available iPhone.')
# Prefer a recent full-screen phone, rather than lexicographically choosing SE.
# Explicit SIMULATOR_UDID still wins and remains useful for legacy-size checks.
def model_preference(device):
    match = re.fullmatch(r'iPhone\s+(\d+)(.*)', device['name'])
    if match is None:
        return (0, 0, 0)
    generation, suffix = int(match.group(1)), match.group(2).strip()
    rank = {'Pro': 5, '': 4, 'Pro Max': 3, 'Plus': 2}.get(suffix, 1)
    return (1, generation, rank)
chosen = max(candidates, key=lambda d: (d['version'], model_preference(d),
                                       d['state'] == 'Booted', d['name'], d['udid']))
(log / 'simulator-selection.json').write_text(json.dumps(chosen, indent=2) + '\n')
print(chosen['udid'])
PY
)"
xcrun simctl bootstatus "$UDID" -b 2>&1 | tee "$LOG/simulator-boot.log"
rm -rf "$RESULT"
xcodebuild -project Qibi.xcodeproj -scheme Qibi -configuration Debug \
  -sdk iphonesimulator -destination "platform=iOS Simulator,id=$UDID" \
  -destination-timeout 120 -derivedDataPath "$ROOT/build/simulator" \
  -resultBundlePath "$RESULT" -parallel-testing-enabled NO \
  -maximum-concurrent-test-simulator-destinations 1 \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM= \
  test 2>&1 | tee "$LOG/test.log"
echo "XCTest succeeded. Results: $RESULT"
