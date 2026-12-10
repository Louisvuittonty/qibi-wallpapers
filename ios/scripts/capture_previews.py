#!/usr/bin/env python3
"""Export named XCTest screenshots; optionally capture existing DEBUG previews on the owned simulator."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
LOG = ROOT / 'logs'
APP_ID = 'io.github.louisvuittonty.qibi'
import hashlib
import struct

EVIDENCE = {
    'favorites-save': {
        'testFavoritesSaveAllUsesCenteredAlertAndWritesThreeRatings': ('favorites-save-confirmation', 'favorites-save-complete'),
        'testFavoritesSaveKeepsLocalInfoAndExcludesLockedRatings': ('favorites-local-info-preserved', 'favorites-save-guest'),
    },
    'home-motion': {'testHomeGridAndSortCapsuleMoveBeforeRelease': ('home-motion-geometry', 'home-motion-restored')},
    'search-return': {'testSearchKeepsResultsAcrossHomeAndFavorites': (
        'search-return-before', 'search-return-home-grid', 'search-return-home',
        'search-return-favorites', 'search-return-geometry',
    )},
    'home-pager': {'testHomeWarmSwipesKeepBothFeedsAndViewports': (
        'home-pager-latest-before', 'home-pager-hot-before', 'home-pager-latest-return', 'home-pager-hot-return',
    )},
    'search-header': {'testManualSearchAndSuggestionUseOneMatchingHeader': (
        'search-header-home', 'search-header-entry', 'search-header-suggested',
        'search-header-typing', 'search-header-manual', 'search-header-entry-return',
    )},
    'search-lifecycle': {
        'testRepeatedButtonReturnsRestoreNativeSearchDock': ('search-repeated-button-restored', 'search-repeated-button-geometry'),
        'testNonanimatedButtonReturnsRestoreNativeSearchDock': ('search-no-animation-restored', 'search-no-animation-geometry'),
    },
    'related-scope': {
        'testAuthorizedRelatedScopeIncludesOtherPurityTiers': ('related-scope-authorized',),
        'testSafeSelectionRestrictsRelatedWithAnAuthorizedKey': ('related-scope-safe-only',),
    },
    'preview-progress': {'testHDPreviewShowsThumbnailAndDownloadPercent': (
        'preview-progress-loading', 'preview-progress-ready',
    )},
    'search-detail-actions': {'testSearchDetailShortcutAndImageOnlyTapPreserveZoom': (
        'search-detail-actions-visible', 'search-detail-actions-image-only',
        'search-detail-actions-landing', 'search-detail-actions-geometry',
    )},
    'search-edge': {'testSearchEdgeBackClearsOnlyAfterCompletedReturn': (
        'search-edge-before', 'search-edge-cancelled', 'search-edge-return-cleared',
        'search-edge-button-cleared', 'search-edge-manual-cleared', 'search-edge-transition-geometry',
    )},
    'home-touch': {'testHomeSortDragsStartingOnCardsNeverOpenDetail': (
        'home-touch-after-left', 'home-touch-after-right', 'home-touch-detail-from-tap',
    )},
    'preview-authorization': {'testAuthorizedSensitiveDetailsUseTheStandardPreviewLoading': (
        'preview-auth-sfw-reference', 'preview-auth-sketchy-pending', 'preview-auth-nsfw-pending', 'preview-auth-denied',
    )},
    'feed-random': {'testPublicRandomKeepsScrollingAcrossSeedDrift': (
        'random-seed-drift-first', 'random-seed-drift-second', 'random-seed-drift-third',
    )},
    'feed-return': {'testReturningFromSearchKeepsTheSameHomePageAndViewport': (
        'home-feed-before-search', 'search-feed-browsed', 'home-feed-after-search', 'home-feed-return-geometry',
    )},
    'home-startup': {'testHomeSortingSurvivesRepeatedColdLaunchAndForeground': (
        'home-sort-cold-1', 'home-sort-cold-2', 'home-sort-cold-3', 'home-sort-foreground',
    )},
    'preview-transition': {'testSlowPreviewCanScrollToRelatedWithoutLoadingBarAndKeepsActionsAligned': (
        'detail-slow-preview-before', 'detail-slow-preview-related', 'detail-slow-preview-return',
        'detail-slow-preview-aligned-actions',
    )},
    'home-controls': {
        'testHomeSortRailAndRankingRange': ('home-sort-rail-leading', 'home-sort-rail-trailing', 'home-toplist-range-menu'),
    },
    'home-dark': {'testDarkPinnedSortButtonsSurviveScrollAndTabReturn': (
        'home-before-scroll-glass-rails-dark', 'home-scrolled-glass-rails-dark',
        'home-scroll-dark-geometry', 'home-dark-sort-after-tab-return',
    )},
    'filters': {'testFilterDirectionsShareAHorizontalGlassRailAndCancelKeepsStoredValue': (
        'home-filters-minimal', 'home-filters-direction',
    )},
    'home-scroll': {'testPinnedGlassMenuRailsStayAvailableWhenWallpaperFeedScrolls': (
        'home-before-scroll-glass-rails', 'home-scrolled-glass-rails', 'home-scroll-geometry',
    )},
    'purity-ui': {'testLockedPurityRequiresAuthorization': (
        'home-purity-sfw-locked', 'home-purity-sketchyOnly-key-settings', 'home-purity-nsfw-key-settings',
    )},
    'collection-purity': {'testCollectionLockedPurityRequiresOriginalKeySettings': (
        'collection-purity-sfw-locked', 'collection-purity-sketchyOnly-key-settings', 'collection-purity-nsfw-key-settings',
    )},
    'search': {'testNativeSearchResultsAndRemovableHistory': (
        'search-native-entry', 'search-results-nature', 'search-retained-history',
    )},
    'detail': {'testWallpaperPreviewShowsImmersiveControlsAndReturnsToFeed': (
        'detail-immersive-wallpaper', 'detail-related-wallpapers', 'detail-related-second-page', 'detail-information-panel', 'detail-report-block-menu',
    )},
    'navigation': {'testNavigationKeepsThreeDestinationsAndSeparateSearch': (
        'navigation-three-tabs', 'navigation-favorites', 'navigation-search-results',
    )},
    'random-auth': {
        'testAuthorizedSketchyRandomKeepsScrolling': ('random-sketchy-third-page',),
        'testAuthorizedAdultRandomKeepsScrolling': ('random-adult-third-page',),
    },
}
EVIDENCE['authorization'] = EVIDENCE['purity-ui']


def export_evidence(out, groups):
    summary = json.loads((LOG / 'test-summary.json').read_text())
    for group in groups:
        record = summary.get(group, {})
        if record.get('passed') is not True or record.get('xcodebuild') != 0 or record.get('attachmentExport') != 0:
            raise SystemExit(f'{group}: refusing screenshots from a missing, failed, skipped or unexported test batch')
        directory = (LOG / 'ui-test-attachments' / group).resolve()
        manifest = json.loads((directory / 'manifest.json').read_text())
        copies, evidence = [], []
        for method, labels in EVIDENCE[group].items():
            tests = [test for test in manifest if test['testIdentifier'] == f'HomeNavigationUITests/{method}()']
            if len(tests) != 1:
                raise SystemExit(f'{group}/{method}: expected exactly one manifest test')
            entries = tests[0]['attachments']
            for label in labels:
                matches = [a for a in entries if a.get('suggestedHumanReadableName', '').startswith(label + '_')]
                if len(matches) != 1 or matches[0].get('isAssociatedWithFailure'):
                    raise SystemExit(f'{group}/{method}: expected one non-failure attachment {label}, got {len(matches)}')
                entry = matches[0]
                source = (directory / entry['exportedFileName']).resolve()
                extension = '.json' if label.endswith('-geometry') else '.png'
                if source.parent != directory or not source.is_file() or source.suffix.lower() != extension:
                    raise SystemExit(f'{group}/{method}: missing or invalid source for {label}')
                raw = source.read_bytes()
                dimensions = None
                if extension == '.png':
                    if len(raw) < 24 or raw[:8] != b'\x89PNG\r\n\x1a\n' or raw[12:16] != b'IHDR':
                        raise SystemExit(f'{group}/{method}: invalid PNG for {label}')
                    dimensions = struct.unpack('>II', raw[16:24])
                    if min(dimensions) < 300:
                        raise SystemExit(f'{group}/{method}: expected a genuine full-screen Simulator PNG')
                else:
                    geometry = json.loads(raw)
                    if group in ('home-motion', 'home-scroll', 'home-dark'):
                        for key in ('nativeMaterialBefore', 'nativeMaterialAfter'):
                            material = geometry.get(key, '')
                            if not all(part in material for part in ('view=UIVisualEffectView;', 'native=1;',
                                                                      'corners=capsule;', 'surfaces=1;', 'solid=0')):
                                raise SystemExit('Missing the actual native single-surface Liquid Glass provider')
                    if group == 'feed-return':
                        before, after = geometry['before'], geometry['after']
                        if geometry['source'] != 'offline-simulator-fixture' or geometry['id'] != 'qa0213':
                            raise SystemExit('Missing the expected offline Home page-two anchor')
                        if min(before['width'], before['height'], after['width'], after['height']) <= 0:
                            raise SystemExit('Invalid Home return geometry')
                        x_delta = (after['x'] + after['width'] / 2) - (before['x'] + before['width'] / 2)
                        y_delta = (after['y'] + after['height'] / 2) - (before['y'] + before['height'] / 2)
                        if not (abs(x_delta) <= 4 and abs(y_delta) <= 24):
                            raise SystemExit('Home return changed the visible card position beyond tolerance')
                    elif group == 'home-motion':
                        sample = geometry['samples']
                        if min(sample['rail'], sample['track']) < 2 or sample['gx'] <= 17 or sample['rx'] <= 3:
                            raise SystemExit('No verified intermediate track and capsule geometry')
                    elif group == 'search-detail-actions':
                        zoom = geometry['zoomRatios']
                        if (abs(zoom['cover'] - zoom['imageOnlyCover']) > 0.04
                                or zoom['visibleDoubleTap'] <= zoom['cover'] + 0.15
                                or abs(zoom['cover'] - zoom['imageOnlyDoubleTapReset']) > 0.04
                                or zoom['imageOnlyDoubleTap'] <= zoom['cover'] + 0.15
                                or abs(zoom['imageOnlyDoubleTap'] - zoom['restored']) > 0.04):
                            raise SystemExit('Missing real single-/double-tap zoom separation')
                        if geometry['requestsBefore'] != geometry['requestsAfterOrdinaryBack']:
                            raise SystemExit('Ordinary detail return reloaded Search results')
                    elif group == 'search-edge':
                        events = geometry['events']
                        if (geometry['source'] != 'simulator-native-transition-coordinator'
                                or 'cancelled[coordinator,removed=0,valid=1,rows=' not in events
                                or 'completed[coordinator,removed=1,valid=1,rows=' not in events
                                or '];finalized' not in events or 'valid=0' in events):
                            raise SystemExit('Missing a live result at the real native pop-completion barrier')
                        motion = geometry.get('heldDock', [])
                        if (len(motion) != 3 or any(s.get('id') != i or s.get('held', 0) < 3
                                or s.get('field', 0) < 2 or s.get('width', 0) < 175
                                or not 2 <= s.get('first', -1) <= 60 for i, s in enumerate(motion, 1))):
                            raise SystemExit('Missing actual onscreen native field frames before releasing the edge pan')
                    elif group == 'search-lifecycle':
                        if geometry.get('source') != 'simulator-native-pop-lifecycle' or len(geometry.get('rounds', [])) != 4:
                            raise SystemExit('Missing four real repeated native search returns')
                        for sample in geometry['rounds']:
                            if (not sample['before'].startswith('route=1;retained=1;search=1;')
                                    or not sample['after'].startswith('route=0;retained=0;search=1;')
                                    or not sample['events'].endswith('];finalized')
                                    or 'valid=0' in sample['events'] or 'rows=0' in sample['events']):
                                raise SystemExit('Search provider restored without a verified retained-result pop completion')
                    elif group == 'search-return':
                        before = geometry['before']
                        if geometry['id'] != 'qa0713' or not geometry['requests'].startswith('filtered=1,2;'):
                            raise SystemExit('No filtered search page-two request record')
                        for dest in ('home', 'favorites'):
                            if abs(geometry[dest]['y'] - before['y']) > 6:
                                raise SystemExit('Search returned to a different offset')
                    else:
                        if (geometry['afterSort']['y'] - geometry['beforeSort']['y']) ** 2 > 144:
                            raise SystemExit('Pinned rail geometry changed beyond tolerance')
                        if geometry['afterCard'] and geometry['afterCard']['y'] >= geometry['beforeCard']['y'] - 24:
                            raise SystemExit('No verified upward wallpaper movement')
                destination = out / group / f'{label}{extension}'
                copies.append((source, destination))
                evidence.append({'method': method, 'label': label, 'exportedFileName': source.name,
                                 'sha256': hashlib.sha256(raw).hexdigest(), 'bytes': len(raw),
                                 'timestamp': entry.get('timestamp'), 'dimensions': dimensions})
        if group == 'home-scroll':
            before, after = evidence[:2]
            if before['sha256'] == after['sha256'] or not isinstance(before['timestamp'], (int, float)) or not isinstance(after['timestamp'], (int, float)) or before['timestamp'] >= after['timestamp']:
                raise SystemExit('Before/after must be different, chronologically ordered real screenshots')
        destination = out / group
        destination.mkdir(parents=True, exist_ok=True)
        for source, target in copies:
            shutil.copy2(source, target)  # Byte-for-byte copies; no crop, recolor or reconstruction.
        source = ('real XCTest simulator attachments; offline synthetic SFW fixture'
                  if group in ('feed-random', 'feed-return', 'home-touch', 'preview-authorization', 'random-auth', 'navigation', 'home-pager', 'home-motion', 'home-scroll', 'home-dark', 'home-controls', 'search-return', 'search-header', 'search-edge', 'search-lifecycle', 'related-scope', 'search-detail-actions')
                  else 'real XCTest attachments; public SFW; no API key or sensitive image')
        index = {'group': group, 'commit': os.environ.get('GITHUB_SHA'), 'runID': os.environ.get('GITHUB_RUN_ID'),
                 'source': source,
                 'uiAssertions': 'passed', 'visualApproval': 'NOT AUTOMATED: inspect full-screen status/header continuity',
                 'attachments': evidence}
        (destination / 'evidence-index.json').write_text(json.dumps(index, indent=2) + '\n')
        print(f'{group}: exported {len(copies)} genuine attachments; visual material approval is separate.')


def capture_static(out):
    if sys.platform != 'darwin':
        raise SystemExit('Actual iOS Simulator on macOS is required for static previews.')
    selection = json.loads((LOG / 'simulator-selection.json').read_text())
    udid = selection['udid']
    hosted = (selection.get('origin') == 'github-hosted' and
              os.environ.get('GITHUB_ACTIONS') == 'true' and
              os.environ.get('RUNNER_ENVIRONMENT') == 'github-hosted')
    created = (selection.get('origin') == 'created-by-test-script' and
               udid != selection.get('templateUDID'))
    if not (hosted or created):
        raise SystemExit('Static previews require a disposable GitHub simulator or the one created by test_simulator.sh.')

    def sim(*args):
        subprocess.run(['xcrun', 'simctl', *map(str, args)], check=True, timeout=16)

    app = ROOT / 'build/simulator/Build/Products/Debug-iphonesimulator/Qibi.app'
    sim('install', udid, app)
    sim('status_bar', udid, 'override', '--time', '9:41', '--dataNetwork', 'wifi',
        '--wifiMode', 'active', '--wifiBars', '3', '--batteryState', 'charged', '--batteryLevel', '100')
    for name, appearance, scene in [
        ('settings-light', 'light', 'settings'), ('settings-dark', 'dark', 'settings'),
        ('home-light', 'light', 'home'), ('home-dark', 'dark', 'home'),
        ('home-toplist-dark', 'dark', 'toplist'), ('home-favorites-dark', 'dark', 'favorites'),
        ('home-views-dark', 'dark', 'views'), ('home-filters-dark', 'dark', 'filters'),
        ('home-filters-light', 'light', 'filters'), ('search-dark', 'dark', 'search'),
        ('home-purity-collapsed-dark', 'dark', 'purity-collapsed'),
    ]:
        sim('ui', udid, 'appearance', appearance)
        sim('launch', '--terminate-running-process', udid, APP_ID,
            '-AppleLanguages', '(zh-Hans)', '-AppleLocale', 'zh_Hans_CN', '-discover.purity', 'sfw',
            f'--qibi-preview-{scene}')
        # Static visual aids only; XCTest gates on AX and live public SFW content, not sleeps.
        time.sleep(12 if name.startswith('home') else 5)
        sim('io', udid, 'screenshot', out / f'{name}.png')
    print('Captured 11 static DEBUG previews, public SFW only, on a disposable simulator.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--groups', nargs='+', choices=sorted(EVIDENCE),
                        help='validate only these independent batches; defaults to all canonical visual batches')
    parser.add_argument('--with-static', action='store_true', help='optional DEBUG visual aids, never test evidence')
    args = parser.parse_args()
    out = LOG / 'screenshots'
    export_evidence(out, args.groups or [g for g in EVIDENCE if g != 'authorization'])
    if args.with_static:
        static = out / 'static-debug-not-test-evidence'
        static.mkdir(parents=True, exist_ok=True)
        capture_static(static)


if __name__ == '__main__':
    main()
