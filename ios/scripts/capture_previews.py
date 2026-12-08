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
EVIDENCE = {
    'home': {
        'testHomeSortRailAndRankingRange': ('home-sort-rail-leading', 'home-sort-rail-trailing', 'home-toplist-range-menu'),
        'testFilterDirectionsShareAHorizontalGlassRailAndCancelKeepsStoredValue': ('home-filters-direction',),
        'testPinnedGlassMenuRailsStayAvailableWhenWallpaperFeedScrolls': (
            ('home-before-scroll-glass-rails', 'home-before-scroll-ui'), ('home-scrolled-glass-rails', 'home-scrolled-ui'),
        ),
    },
    'search': {'testNativeSearchResultsAndRemovableHistory': (
        'search-native-entry', 'search-results-nature', 'search-retained-history',
    )},
    'detail': {'testWallpaperPreviewShowsImmersiveControlsAndReturnsToFeed': (
        'detail-immersive-wallpaper', 'detail-related-wallpapers', 'detail-information-panel', 'detail-report-block-menu',
    )},
    'navigation': {'testNativeTabLensAndDiscoveryCollection': (
        'navigation-drag-before', 'navigation-drag-after', 'discover-space-collection', 'favorites-root',
    )},
}


def export_evidence(out):
    copies = []
    for group, tests in EVIDENCE.items():
        directory = (LOG / 'ui-test-attachments' / group).resolve()
        manifest = json.loads((directory / 'manifest.json').read_text())
        for method, shots in tests.items():
            entries = [a for test in manifest
                       if test['testIdentifier'].split('/')[-1].removesuffix('()') == method
                       for a in test['attachments']]
            for shot in shots:
                label, destination = (shot, shot) if isinstance(shot, str) else shot
                matches = [a for a in entries if a.get('suggestedHumanReadableName', '').startswith(label + '_')]
                if len(matches) != 1:
                    raise SystemExit(f'{group}/{method}: expected one XCTest attachment {label}, found {len(matches)}')
                source = (directory / matches[0]['exportedFileName']).resolve()
                if source.parent != directory or not source.is_file() or source.suffix.lower() != '.png':
                    raise SystemExit(f'{group}/{method}: missing or invalid PNG for {label}')
                with source.open('rb') as file:
                    if file.read(8) != b'\x89PNG\r\n\x1a\n':
                        raise SystemExit(f'{group}/{method}: invalid PNG header for {label}')
                copies.append((source, out / f'{destination}.png'))
    out.mkdir(parents=True, exist_ok=True)
    for source, destination in copies:
        shutil.copy2(source, destination)
    print(f'Exported {len(copies)} genuine XCTest PNGs; all attachment names matched.')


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
        ('home-views-dark', 'dark', 'views'), ('discover-dark', 'dark', 'discover'),
        ('discover-light', 'light', 'discover'), ('home-filters-dark', 'dark', 'filters'),
        ('home-filters-light', 'light', 'filters'), ('search-dark', 'dark', 'search'),
        ('home-purity-collapsed-dark', 'dark', 'purity-collapsed'),
    ]:
        sim('ui', udid, 'appearance', appearance)
        sim('launch', '--terminate-running-process', udid, APP_ID,
            '-AppleLanguages', '(zh-Hans)', '-AppleLocale', 'zh_Hans_CN', '-discover.purity', 'sfw',
            f'--qibi-preview-{scene}')
        # Static visual aids only; XCTest gates on AX and live public SFW content, not sleeps.
        time.sleep(16 if name.startswith('discover') else 12 if name.startswith('home') else 5)
        sim('io', udid, 'screenshot', out / f'{name}.png')
    print('Captured the 13 static DEBUG previews, public SFW only, on a disposable iPhone.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--with-static', action='store_true', help='internal: test_simulator.sh all --previews')
    args = parser.parse_args()
    out = LOG / 'screenshots'
    export_evidence(out)
    if args.with_static:
        capture_static(out)


if __name__ == '__main__':
    main()
