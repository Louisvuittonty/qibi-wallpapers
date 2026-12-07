#!/usr/bin/env python3
"""Audit real SDK-built APKs, never fabricate a binary or add release signing."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import zipfile
import xml.etree.ElementTree as ET


def run(*args, success=True):
    value = subprocess.run(list(map(str, args)), text=True, capture_output=True)
    if success and value.returncode:
        raise SystemExit(f'Command failed: {args[0]}: {value.stderr}')
    return value


def audit(root):
    sdk = Path(os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT', ''))
    builds = sorted((sdk / 'build-tools').glob('*'))
    assert builds, 'Real Android SDK build-tools are required'
    tools = builds[-1]
    apksigner = tools / 'apksigner'
    aapt = tools / 'aapt2'
    out = root / 'dist'
    out.mkdir(parents=True, exist_ok=True)
    rows = []
    for variant, signed, package, name in [
        ('debug', True, 'io.github.louisvuittonty.qibi.debug', 'Qibi_Android_1.0.0_debug.apk'),
        ('release', False, 'io.github.louisvuittonty.qibi', 'Qibi_Android_1.0.0_release_unsigned.apk')
    ]:
        original = root / f'app/build/outputs/apk/{variant}/app-{variant}{"-unsigned" if not signed else ""}.apk'
        assert original.is_file() and original.stat().st_size > 100_000, original
        with zipfile.ZipFile(original) as z:
            assert z.testzip() is None
            names = z.namelist()
            assert len(names) == len(set(names))
            assert 'AndroidManifest.xml' in names and 'classes.dex' in names
            assert not any(n.startswith('/') or '..' in Path(n).parts for n in names)
            assert not any(Path(n).suffix.lower() in {'.jks', '.keystore', '.pem', '.key'} for n in names)
            assert not any('billingclient' in n.lower() or 'firebase' in n.lower() for n in names)
        info = run(aapt, 'dump', 'badging', original).stdout
        assert f"package: name='{package}'" in info
        assert "versionCode='1'" in info
        sdk_metadata = [line for line in info.splitlines() if 'targetSdkVersion' in line]
        assert "targetSdkVersion:'35'" in info, f"Unexpected target SDK badging: {sdk_metadata!r}"
        assert "application-label:'栖壁'" in info
        permissions = set(re.findall(r"uses-permission: name='([^']+)'", info))
        forbidden = {'android.permission.READ_EXTERNAL_STORAGE', 'android.permission.WRITE_EXTERNAL_STORAGE',
                     'android.permission.MANAGE_EXTERNAL_STORAGE', 'android.permission.READ_MEDIA_IMAGES',
                     'android.permission.READ_MEDIA_VIDEO', 'android.permission.READ_MEDIA_AUDIO',
                     'com.android.vending.BILLING', 'com.google.android.gms.permission.AD_ID'}
        assert not (permissions & forbidden), permissions & forbidden
        manifest = run(aapt, 'dump', 'xmltree', '--file', 'AndroidManifest.xml', original).stdout
        def sdk_number(name):
            line = next((line for line in manifest.splitlines() if f'android:{name}(' in line), '')
            assert line, f'Missing android:{name} in APK manifest'
            value = re.search(r'=(?:\(type 0x10\))?(0x[0-9a-fA-F]+|[0-9]+)\s*$', line)
            assert value, f'Cannot parse android:{name}: {line}'
            raw = value.group(1)
            return int(raw, 16) if raw.startswith('0x') else int(raw)
        assert sdk_number('minSdkVersion') == 26
        assert sdk_number('targetSdkVersion') == 35
        for field in ['allowBackup', 'usesCleartextTraffic']:
            matching = next(line for line in manifest.splitlines() if 'android:' + field + '(' in line)
            value = matching.strip()
            assert value.endswith('0x0') or value.endswith('=false'), matching
        result = run(apksigner, 'verify', '--verbose', '--print-certs', original, success=False)
        if signed:
            verification_output = result.stdout + result.stderr
            assert result.returncode == 0, verification_output
            assert 'Verified using v2 scheme (APK Signature Scheme v2): true' in verification_output, verification_output
            fingerprint = re.search(r'V2 Signer: public key SHA-256 digest: ([0-9a-f]+)', verification_output)
            assert fingerprint, verification_output
        else:
            assert result.returncode != 0
            assert 'DOES NOT VERIFY' in result.stderr + result.stdout
        target = out / name
        shutil.copy2(original, target)
        digest = hashlib.sha256(target.read_bytes()).hexdigest()
        (out / (name + '.sha256')).write_text(digest + '  ' + name + '\n')
        rows.append({'file': name, 'bytes': target.stat().st_size, 'sha256': digest,
                     'package': package, 'min_sdk': 26, 'target_sdk': 35, 'signed': signed,
                     'signing': 'debug-only, not production' if signed else 'none',
                     'debug_signer_public_key_sha256': fingerprint.group(1) if signed else None,
                     'permissions': sorted(permissions)})
    tests = []
    for f in sorted((root / 'app/build/test-results/testDebugUnitTest').glob('TEST-*.xml')):
        d = ET.parse(f).getroot().attrib
        assert int(d.get('failures', 0)) == 0 and int(d.get('errors', 0)) == 0
        tests.append({'suite': d['name'], 'tests': int(d['tests']), 'skipped': int(d.get('skipped', 0))})
    assert sum(t['tests'] for t in tests) >= 30, 'Expected meaningful JVM regression coverage'
    report = {'format': 1, 'apks': rows, 'jvm_test_suites': tests,
              'jvm_test_count': sum(t['tests'] for t in tests), 'release_signing_credentials_used': False,
              'adult_images_tested': False, 'physical_device_tested': False}
    (out / 'Qibi_Android_1.0.0_audit.json').write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, required=True)
    audit(parser.parse_args().root.resolve())
