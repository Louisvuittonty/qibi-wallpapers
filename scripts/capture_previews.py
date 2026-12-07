#!/usr/bin/env python3
"""Capture actual, credential-free simulator UI after XCTest on the macOS runner."""
import json
from pathlib import Path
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
def sim(*args):
    subprocess.run(['xcrun', 'simctl', *map(str, args)], check=True)
sim('install', udid, app)
sim('status_bar', udid, 'override', '--time', '9:41', '--dataNetwork', 'wifi',
    '--wifiMode', 'active', '--wifiBars', '3', '--batteryState', 'charged', '--batteryLevel', '100')
for name, appearance, args in [
    ('settings-light', 'light', ['--qibi-preview-settings']),
    ('settings-dark', 'dark', ['--qibi-preview-settings']),
    ('discover-light', 'light', []),
]:
    sim('ui', udid, 'appearance', appearance)
    sim('launch', '--terminate-running-process', udid, 'io.github.louisvuittonty.qibi',
        '-AppleLanguages', '(zh-Hans)', '-AppleLocale', 'zh_Hans_CN', *args)
    # Remote CI only: allow SwiftUI layout/appearance and public SFW loads to settle.
    time.sleep(5 if args else 10)
    sim('io', udid, 'screenshot', out / (name + '.png'))
sim('terminate', udid, 'io.github.louisvuittonty.qibi')
print('Captured actual settings light/dark and public SFW discovery UI. No credentials supplied.')
