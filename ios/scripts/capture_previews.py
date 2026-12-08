#!/usr/bin/env python3
"""Capture actual, credential-free simulator UI after XCTest on the macOS runner."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
if sys.platform != 'darwin':
    raise SystemExit('Actual iOS Simulator on macOS is required.')
selection = json.loads((ROOT / 'logs/simulator-selection.json').read_text())
udid = selection['udid']
app = ROOT / 'build/simulator/Build/Products/Debug-iphonesimulator/Qibi.app'
out = ROOT / 'logs/screenshots'
out.mkdir(parents=True, exist_ok=True)
# Match the actual xcresulttool manifest, not file ordering or a preview flag.
attachments = ROOT / 'logs/ui-test-attachments'
manifest = json.loads((attachments / 'manifest.json').read_text())
evidence = {
    'testWallpaperPreviewShowsImmersiveControlsAndReturnsToFeed': [
        ('detail-immersive-wallpaper', 'detail-immersive-wallpaper'),
        ('detail-information-panel', 'detail-information-panel'),
    ],
    'testPinnedGlassMenuRailsStayAvailableWhenWallpaperFeedScrolls': [
        ('home-before-scroll-glass-rails', 'home-before-scroll-ui'),
        ('home-scrolled-glass-rails', 'home-scrolled-ui'),
    ],
    'testNativeSortLensDragsToAdjacentSegment': [
        ('home-sort-drag-before', 'home-sort-drag-before'),
        ('home-sort-drag-after', 'home-sort-drag-after'),
    ],
    'testNativeTabLensDragsToAdjacentDestination': [
        ('navigation-drag-before', 'navigation-drag-before'),
        ('navigation-drag-after', 'navigation-drag-after'),
    ],
}
for method, shots in evidence.items():
    entries = [a for test in manifest
               if method in test['testIdentifier']
               for a in test['attachments']]
    for label, destination in shots:
        matches = [a for a in entries
                   if a.get('suggestedHumanReadableName', '').startswith(label + '_')]
        if len(matches) != 1:
            raise SystemExit(f'Expected one genuine {label} attachment, found {len(matches)}')
        source = (attachments / matches[0]['exportedFileName']).resolve()
        if source.parent != attachments.resolve() or not source.is_file() or source.suffix != '.png':
            raise SystemExit(f'Missing or invalid PNG attachment for {label}')
        shutil.copy2(source, out / (destination + '.png'))
def sim(*args):
    subprocess.run(['xcrun', 'simctl', *map(str, args)], check=True)
sim('install', udid, app)
sim('status_bar', udid, 'override', '--time', '9:41', '--dataNetwork', 'wifi',
    '--wifiMode', 'active', '--wifiBars', '3', '--batteryState', 'charged', '--batteryLevel', '100')
for name, appearance, args in [
    ('settings-light', 'light', ['--qibi-preview-settings']),
    ('settings-dark', 'dark', ['--qibi-preview-settings']),
    ('home-light', 'light', ['--qibi-preview-home']),
    ('home-dark', 'dark', ['--qibi-preview-home']),
    ('home-toplist-dark', 'dark', ['--qibi-preview-toplist']),
    ('home-favorites-dark', 'dark', ['--qibi-preview-favorites']),
    ('home-views-dark', 'dark', ['--qibi-preview-views']),
    ('discover-dark', 'dark', ['--qibi-preview-discover']),
    ('discover-light', 'light', ['--qibi-preview-discover']),
    ('home-filters-dark', 'dark', ['--qibi-preview-filters']),
    ('home-filters-light', 'light', ['--qibi-preview-filters']),
    ('search-dark', 'dark', ['--qibi-preview-search']),
    # Last: this preview intentionally changes the persisted second-row visibility.
    ('home-purity-collapsed-dark', 'dark', ['--qibi-preview-home', '--qibi-preview-purity-collapsed']),
]:
    sim('ui', udid, 'appearance', appearance)
    sim('launch', '--terminate-running-process', udid, 'io.github.louisvuittonty.qibi',
        '-AppleLanguages', '(zh-Hans)', '-AppleLocale', 'zh_Hans_CN',
        '-discover.purity', 'sfw', *args)
    # Remote CI only: allow SwiftUI layout/appearance and public SFW loads to settle.
    time.sleep(16 if name.startswith('discover') else 12 if name.startswith('home') else 5)
    sim('io', udid, 'screenshot', out / (name + '.png'))
sim('terminate', udid, 'io.github.louisvuittonty.qibi')
print('Captured 21 genuine simulator screenshots: 13 previews plus real wallpaper preview, feed scroll, sort drag and tab drag evidence. Public SFW only; no credentials.')
