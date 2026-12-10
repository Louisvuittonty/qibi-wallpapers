#!/bin/bash
# macOS only. Build once; separate public XCTest invocations and result bundles.
set -euo pipefail
export LC_ALL=C
cd "$(dirname "${BASH_SOURCE[0]}")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'Simulator tests require macOS and full Xcode.' >&2
  exit 1
fi
for tool in xcodebuild xcrun python3; do
  command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done
exec python3 - "$@" <<'PY'
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import time
import sys
import uuid

# Whole-process watchdog includes runner cold start; per-case limits bound AX work.
UI = 'QibiUITests/HomeNavigationUITests/'
GROUPS = {
    'unit': (420, 120, ('QibiTests',)),
    # Preserve the focused model entry point, but NEVER route a unit selector to UITests.
    # RankingTests includes all seven masks/transitions; no credentials or image network.
    'purity-model': (240, 120, ('QibiTests/RankingTests', 'QibiTests/AccessStoreTests')),
    'home-scroll': (420, 180, (UI + 'testPinnedGlassMenuRailsStayAvailableWhenWallpaperFeedScrolls',)),
    'home-dark': (480, 240, (UI + 'testDarkPinnedSortButtonsSurviveScrollAndTabReturn',)),
    'home-startup': (540, 300, (UI + 'testHomeSortingSurvivesRepeatedColdLaunchAndForeground',)),
    'feed-random': (480, 240, (UI + 'testPublicRandomKeepsScrollingAcrossSeedDrift',)),
    'random-auth': (650, 265, (UI + 'testAuthorizedSketchyRandomKeepsScrolling', UI + 'testAuthorizedAdultRandomKeepsScrolling')),
    'feed-return': (540, 300, (UI + 'testReturningFromSearchKeepsTheSameHomePageAndViewport',)),
    'home-motion': (440, 235, (UI + 'testHomeGridAndSortCapsuleMoveBeforeRelease',)),
    'search-return': (650, 420, (UI + 'testSearchKeepsResultsAcrossHomeAndFavorites',)),
    'favorites-save': (680, 260, (UI + 'testFavoritesSaveAllUsesCenteredAlertAndWritesThreeRatings',
                               UI + 'testFavoritesSaveKeepsLocalInfoAndExcludesLockedRatings')),
    'home-pager': (650, 400, (UI + 'testHomeWarmSwipesKeepBothFeedsAndViewports',)),
    'search-header': (540, 300, (UI + 'testManualSearchAndSuggestionUseOneMatchingHeader',)),
    'search-detail-actions': (660, 420, (UI + 'testSearchDetailShortcutAndImageOnlyTapPreserveZoom',)),
    'search-edge': (650, 420, (UI + 'testSearchEdgeBackClearsOnlyAfterCompletedReturn',)),
    'search-lifecycle': (900, 400, (UI + 'testRepeatedButtonReturnsRestoreNativeSearchDock', UI + 'testNonanimatedButtonReturnsRestoreNativeSearchDock')),
    'related-scope': (660, 300, (UI + 'testAuthorizedRelatedScopeIncludesOtherPurityTiers',
                                UI + 'testSafeSelectionRestrictsRelatedWithAnAuthorizedKey')),
    'preview-progress': (540, 300, (UI + 'testHDPreviewShowsThumbnailAndDownloadPercent',)),
    'home-touch': (540, 325, (UI + 'testHomeSortDragsStartingOnCardsNeverOpenDetail',)),
    'preview-authorization': (600, 390, (UI + 'testAuthorizedSensitiveDetailsUseTheStandardPreviewLoading',)),
    'preview-transition': (540, 300, (UI + 'testSlowPreviewCanScrollToRelatedWithoutLoadingBarAndKeepsActionsAligned',)),
    'filters': (480, 240, (UI + 'testFilterDirectionsShareAHorizontalGlassRailAndCancelKeepsStoredValue',)),
    'purity-ui': (480, 240, (UI + 'testLockedPurityRequiresAuthorization',)),
    'collection-purity': (480, 240, (UI + 'testCollectionLockedPurityRequiresOriginalKeySettings',)),
    'home-controls': (600, 180, (UI + 'testHomeSortRailAndRankingRange', UI + 'testHomePurityToggleAndPersistence')),
    'search': (450, 210, (UI + 'testNativeSearchResultsAndRemovableHistory',)),
    'detail': (540, 300, (UI + 'testWallpaperPreviewShowsImmersiveControlsAndReturnsToFeed',)),
    'navigation': (520, 270, (UI + 'testNavigationKeepsThreeDestinationsAndSeparateSearch',)),
    'settings': (360, 150, (UI + 'testSettingsTabShowsAppearanceAndReturnsHome',)),
}
# Authorization remains an alias for existing local callers, not a duplicate in all.
GROUPS['authorization'] = GROUPS['purity-ui']
VISUAL = {'search-detail-actions', 'preview-progress', 'favorites-save', 'home-scroll', 'home-dark', 'home-startup', 'feed-random', 'feed-return', 'home-touch', 'preview-authorization', 'preview-transition', 'random-auth', 'home-pager', 'home-motion', 'search-return', 'search-header', 'search-edge', 'search-lifecycle', 'related-scope', 'filters', 'purity-ui', 'collection-purity', 'home-controls', 'search', 'detail', 'navigation', 'authorization'}
args = sys.argv[1:] or ['all']
previews = args == ['all', '--previews']
if not previews and args != ['all'] and (any(x not in GROUPS for x in args) or len(set(args)) != len(args)):
    raise SystemExit('Usage: bash scripts/test_simulator.sh [all [--previews] | distinct groups: ' + ' '.join(GROUPS) + ']')
queue = [g for g in GROUPS if g not in ('authorization', 'purity-model')] if args[0] == 'all' else args
root = Path.cwd()
logs, build = root / 'logs', root / 'build'
for directory in (logs, build):
    directory.mkdir(exist_ok=True)
derived = build / 'simulator'


def interrupt(signum, _frame):
    raise SystemExit(128 + signum)


signal.signal(signal.SIGTERM, interrupt)


def stop(process):
    # Only this invocation's process group, never other Xcode/simulator jobs.
    def send(sig):
        try:
            os.killpg(process.pid, sig)
        except ProcessLookupError:
            pass
    send(signal.SIGTERM)
    try:
        process.wait(timeout=8)
    except subprocess.TimeoutExpired:
        pass
    send(signal.SIGKILL)
    try:
        process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        pass


def run(seconds, log, *command, check=True):
    # Direct file output avoids blocking forever on inherited stdout/stderr pipes.
    started = time.monotonic()
    print(f'--> {log} start {time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}; budget={seconds}s', flush=True)
    path = logs / log
    with path.open('w') as output:
        with_error = logs / f'{log}.stderr' if path.suffix == '.json' else None
        error = with_error.open('w') if with_error else output
        try:
            process = subprocess.Popen(command, stdout=output, stderr=error, start_new_session=True)
            try:
                code = process.wait(timeout=seconds)
            except subprocess.TimeoutExpired:
                print(f'{log}: watchdog expired after {seconds}s', file=sys.stderr, flush=True)
                stop(process)
                print(f'Qibi watchdog expired after {seconds}s', file=error, flush=True)
                code = 124
            except BaseException:
                stop(process)
                raise
        finally:
            if with_error:
                error.close()
    print(f'<-- {log}: exit={code}; elapsed={time.monotonic() - started:.1f}s', flush=True)
    if code:
        print(f'{log}: exit {code} (see ios/logs/{log})', file=sys.stderr, flush=True)
        if check:
            raise SystemExit(code)
    return code


def sim(seconds, log, *command, **kwargs):
    return run(seconds, log, 'xcrun', 'simctl', *command, **kwargs)


def load(name):
    return json.loads((logs / name).read_text())


def choose_model():
    # The first simctl contact can cold-start CoreSimulatorService on a runner.
    # Keep it bounded without confusing a slow launch with absence of devices.
    sim(120, 'simulator-devices.json', 'list', 'devices', 'available', '--json')
    sim(90, 'simulator-runtimes.json', 'list', 'runtimes', '--json')
    runtimes = {item['identifier']: tuple(map(int, item['version'].split('.')))
                for item in load('simulator-runtimes.json')['runtimes']
                if item.get('isAvailable') and '.iOS-' in item['identifier']}
    requested = os.environ.get('SIMULATOR_UDID')
    family = os.environ.get('QIBI_SIMULATOR_FAMILY', 'iPhone')
    if family not in ('iPhone', 'iPad'):
        raise SystemExit('QIBI_SIMULATOR_FAMILY must be iPhone or iPad')
    candidates = []
    for runtime, devices in load('simulator-devices.json')['devices'].items():
        if runtimes.get(runtime, (0,))[0] != 26:
            continue
        for device in devices:
            kind = device.get('deviceTypeIdentifier', '')
            if (family in kind and device.get('isAvailable')
                    and (not requested or requested == device['udid'])):
                candidates.append({**device, 'runtime': runtime, 'version': runtimes[runtime]})
    if not candidates:
        raise SystemExit(f'No available iOS 26 {family} type. SIMULATOR_UDID optionally selects an existing device as a model, without modifying it.')

    def preference(device):
        if family == 'iPad':
            match = re.fullmatch(r'iPad Pro 11-inch \(M(\d+)\)', device['name'])
            return device['version'], int(match[1]) if match else 0, 0, device['name'], device['udid']
        match = re.fullmatch(r'iPhone\s+(\d+)(.*)', device['name'])
        generation = int(match[1]) if match else 0
        rank = {'Pro': 4, '': 3, 'Pro Max': 2, 'Plus': 1}.get(match[2].strip(), 0) if match else 0
        return device['version'], generation, rank, device['name'], device['udid']
    return max(candidates, key=preference)


def verify_tests(group, methods, result):
    name = f'test-{group}-cases.json'
    if run(55, name, 'xcrun', 'xcresulttool', 'get', 'test-results', 'tests', '--path', result, check=False):
        return False

    def cases(nodes, target=''):
        for node in nodes:
            if node.get('nodeType') in ('UI test bundle', 'Unit test bundle', 'Test Bundle'):
                target = node.get('name', target)
            if node.get('nodeType') == 'Test Case':
                identifier = node.get('nodeIdentifier', '').removesuffix('()')
                # Node URLs carry target/class/method; short names alone can hide wrong-target runs.
                url = node.get('nodeIdentifierURL', '')
                for candidate in ('QibiTests', 'QibiUITests'):
                    if '/' + candidate + '/' in url:
                        target = candidate
                yield (target + '/' + identifier, node.get('result'))
            yield from cases(node.get('children', []), target)

    tests = list(cases(load(name)['testNodes']))
    actual = [identifier for identifier, outcome in tests if outcome == 'Passed']
    def covers(selector, identifier):
        return identifier == selector or identifier.startswith(selector + '/')
    ok = (bool(tests) and len(actual) == len(tests) and len(actual) == len(set(actual))
          and all(any(covers(sel, ident) for sel in methods) for ident in actual)
          and all(any(covers(sel, ident) for ident in actual) for sel in methods))
    if group in ('unit', 'purity-model'):
        required = {'QibiTests/RankingTests/testPurityFiltersRepresentAllSevenNonemptyMasks',
                    'QibiTests/RankingTests/testPurityTogglingExhaustivelyPreservesNonemptySelectionAndRoundTrips',
                    'QibiTests/RankingTests/testPurityPreferencesKeepEveryLegacyRawValueAndRestoreNewPairsWithoutCollapsing'}
        ok = ok and required.issubset(set(actual))
    if not ok:
        print(f'{group}: requested tests (including required seven-mask model regressions) did not all execute exactly once and pass; inspect {name}', file=sys.stderr)
    return ok


# Unrelated failures (test, missing evidence, watchdog) keep the batch red but
# don't gate later test group invocations. No retries or expected failure masks.
status = 0
results = {}
udid = None
owned_simulator = False
signing = ('CODE_SIGNING_ALLOWED=NO', 'CODE_SIGNING_REQUIRED=NO', 'CODE_SIGN_IDENTITY=', 'DEVELOPMENT_TEAM=')
common = ('-destination-timeout', '30', '-parallel-testing-enabled', 'NO',
          '-maximum-concurrent-test-simulator-destinations', '1')


def bundle(group):
    return build / f'TestResults-{group}.xcresult'


def attachments(group):
    return logs / 'ui-test-attachments' / group


try:
    for group in queue:
        for path in (bundle(group), attachments(group), logs / 'screenshots' / group):
            if path.exists():
                shutil.rmtree(path)
    if args[0] == 'all' and (logs / 'screenshots').exists():
        shutil.rmtree(logs / 'screenshots')
    (logs / 'test-summary.json').write_text('{}\n')
    run(20, 'generate-project-test.log', sys.executable, 'scripts/generate_project.py')
    run(15, 'xcode-test-version.log', 'xcodebuild', '-version')
    model = choose_model()
    # GitHub's fresh, disposable worker already has migrated simulator devices.
    # Never reuse or erase somebody's device on a local or self-hosted Mac.
    hosted = (os.environ.get('GITHUB_ACTIONS') == 'true' and
              os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted')
    if hosted:
        udid = model['udid']
    else:
        name = f'Qibi XCTest {uuid.uuid4().hex[:8]}'
        sim(25, 'simulator-create.log', 'create', name, model['deviceTypeIdentifier'], model['runtime'])
        created = [line for line in (logs / 'simulator-create.log').read_text().splitlines()
                   if re.fullmatch(r'[\da-fA-F]{8}(?:-[\da-fA-F]{4}){3}-[\da-fA-F]{12}', line)]
        if len(created) != 1:
            raise SystemExit('simctl create did not return one simulator UDID; inspect simulator-create.log')
        udid = str(uuid.UUID(created[0])).upper()
        owned_simulator = True
    (logs / 'simulator-selection.json').write_text(json.dumps({
        **model, 'udid': udid, 'templateUDID': model['udid'],
        'origin': 'github-hosted' if hosted else 'created-by-test-script',
    }, indent=2) + '\n')
    where = ('-destination', f'platform=iOS Simulator,id={udid}', *common)
    for path in (derived / 'Build' / 'Products').glob('Qibi*.xctestrun'):
        path.unlink()
    print('==> Build for testing (Xcode 26, unsigned simulator)', flush=True)
    run(720, 'build-for-testing.log', 'xcodebuild', '-project', 'Qibi.xcodeproj', '-scheme', 'Qibi',
        '-configuration', 'Debug', '-sdk', 'iphonesimulator', '-derivedDataPath', derived,
        *where, *signing, 'build-for-testing')
    runs = list((derived / 'Build' / 'Products').glob('Qibi*.xctestrun'))
    if len(runs) != 1:
        raise SystemExit(f'Expected exactly one Qibi .xctestrun, found {len(runs)}')
    sim(360, 'simulator-boot.log', 'bootstatus', udid, '-b')

    for index, group in enumerate(queue):
        if group == 'favorites-save':
            # Only this job's disposable simulator; allow add-only PhotoKit writes.
            sim(45, 'favorites-install.log', 'install', udid, derived / 'Build/Products/Debug-iphonesimulator/Qibi.app')
            sim(30, 'favorites-photos-permission.log', 'privacy', udid, 'grant', 'photos-add', 'io.github.louisvuittonty.qibi')
        seconds, allowance, methods = GROUPS[group]
        identifiers = methods
        result, out = bundle(group), attachments(group)
        print(f'==> {group}: {allowance}s/case, {seconds}s/watchdog', flush=True)
        code = run(seconds, f'test-{group}.log', 'xcodebuild', '-project', 'Qibi.xcodeproj', '-scheme', 'Qibi',
                   '-configuration', 'Debug', '-sdk', 'iphonesimulator', '-derivedDataPath', derived,
                   *where, *signing, '-resultBundlePath', result, '-test-timeouts-enabled', 'YES',
                   '-default-test-execution-time-allowance', str(allowance),
                   '-maximum-test-execution-time-allowance', str(allowance),
                   *(f'-only-testing:{identifier}' for identifier in identifiers), 'test-without-building', check=False)
        passed = False
        allowance_exceeded = 'exceeded execution time allowance' in (logs / f'test-{group}.log').read_text(errors='replace')
        if not code and not allowance_exceeded:
            try:
                passed = verify_tests(group, methods, result)
            except (ValueError, TypeError, KeyError) as exc:
                print(f'{group}: invalid test result: {exc}', file=sys.stderr)
        # Best effort on failure (there may be no finalized result bundle).
        # A successful visual batch needs attachment export for --previews.
        export = None
        if result.is_dir() and (code or group in VISUAL):
            out.mkdir(parents=True)
            export = run(65, f'export-{group}-attachments.log', 'xcrun', 'xcresulttool',
                         'export', 'attachments', '--path', result, '--output-path', out, check=False)
        results[group] = {'xcodebuild': code, 'passed': passed, 'attachmentExport': export,
                          'selectors': list(methods), 'watchdogSeconds': seconds, 'caseAllowanceSeconds': allowance,
                          'timeAllowanceExceeded': allowance_exceeded}
        (logs / 'test-summary.json').write_text(json.dumps(results, indent=2) + '\n')
        evidence = None
        if passed and group in VISUAL and export == 0:
            evidence = run(35, f'evidence-{group}.log', sys.executable, 'scripts/capture_previews.py',
                           '--groups', group, check=False)
        results[group]['evidenceValidation'] = evidence
        (logs / 'test-summary.json').write_text(json.dumps(results, indent=2) + '\n')
        healthy = passed and (group not in VISUAL or (export == 0 and evidence == 0))
        status = status or code or (0 if healthy else 1)
        print(f'    {group}: {"passed" if healthy else "failed"}; visual pixels still require review', flush=True)
        if not healthy:
            # A watchdog may leave an unfinalized xcresult. Capture the ACTUAL current
            # screen without AX, explicitly failure-only, never used as passing evidence.
            sim(12, f'failure-{group}-screenshot.log', 'io', udid, 'screenshot',
                logs / f'failure-{group}-screen.png', check=False)
            sim(12, f'failure-{group}-processes.log', 'spawn', udid, 'launchctl', 'list', check=False)
        if (code or allowance_exceeded) and index + 1 < len(queue):
            # If testmanagerd survives a case/host timeout, don't reuse its old AX session.
            sim(16, f'reset-{group}.log', 'shutdown', udid, check=False)
            sim(90, f'reboot-{group}.log', 'bootstatus', udid, '-b', check=False)

    if not status and previews:
        print('==> Validate genuine UI-test attachments and collect the existing static previews', flush=True)
        status = run(250, 'capture-previews.log', sys.executable, 'scripts/capture_previews.py',
                     '--with-static', check=False)
finally:
    if udid and owned_simulator:
        sim(16, 'simulator-shutdown.log', 'shutdown', udid, check=False)
        deleted = sim(20, 'simulator-delete.log', 'delete', udid, check=False)
        status = status or deleted
raise SystemExit(status)
PY
