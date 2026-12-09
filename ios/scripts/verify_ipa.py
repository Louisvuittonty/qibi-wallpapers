#!/usr/bin/env python3
"""Validate the final, unsigned device IPA without third-party packages."""
import argparse
import plistlib
import re
import stat
import struct
from pathlib import Path, PurePosixPath
import zipfile


def require(condition, message):
    if not condition:
        raise ValueError(message)


def macho(data, executable=False):
    require(len(data) >= 32 and data[:4] == b"\xcf\xfa\xed\xfe", "Expected a thin 64-bit Mach-O")
    _, cpu, _, kind, count, size, _, _ = struct.unpack_from("<8I", data)
    require(cpu == 0x0100000C, "Mach-O must be arm64")
    require(not executable or kind == 2, "App binary is not MH_EXECUTE")
    end = 32 + size
    require(end <= len(data) and count > 0, "Invalid Mach-O load commands")
    offset, device, entry, text = 32, False, False, False
    for _ in range(count):
        require(offset + 8 <= end, "Truncated Mach-O load command")
        command, length = struct.unpack_from("<2I", data, offset)
        require(length >= 8 and length % 4 == 0 and offset + length <= end, "Invalid load command size")
        require(command != 0x1D, "LC_CODE_SIGNATURE present: binary is signed")
        if command == 0x32:  # LC_BUILD_VERSION
            require(length >= 24, "Truncated LC_BUILD_VERSION")
            platform, minimum = struct.unpack_from("<2I", data, offset + 8)
            require(platform == 2, "Binary must target iOS devices, not a simulator or macOS")
            if executable:
                require(minimum == 17 << 16, "Expected deployment target iOS 17.0")
            device = True
        elif command == 0x25:  # LC_VERSION_MIN_IPHONEOS
            require(length >= 16, "Truncated LC_VERSION_MIN_IPHONEOS")
            minimum, = struct.unpack_from("<I", data, offset + 8)
            if executable:
                require(minimum == 17 << 16, "Expected deployment target iOS 17.0")
            device = True
        elif command == 0x80000028:  # LC_MAIN
            require(length >= 24, "Truncated LC_MAIN")
            entry_offset, = struct.unpack_from("<Q", data, offset + 8)
            require(0 < entry_offset < len(data), "Invalid executable entry point")
            entry = True
        elif command == 0x19:  # LC_SEGMENT_64
            require(length >= 72, "Truncated LC_SEGMENT_64")
            name = data[offset + 8:offset + 24].split(b"\0")[0]
            file_offset, file_size = struct.unpack_from("<2Q", data, offset + 40)
            require(file_offset + file_size <= len(data), "Mach-O segment outside file")
            if name == b"__TEXT" and file_size > 0:
                text = True
        offset += length
    require(offset == end and device, "Missing/invalid iOS Mach-O build metadata")
    if executable:
        require(entry and text, "Missing executable entry point or text segment")


def verify(path, expected_build):
    require(re.fullmatch(r"[1-9][0-9]{0,17}", expected_build) is not None, "Invalid expected build number")
    require(path.is_file(), f"IPA does not exist: {path}")
    with zipfile.ZipFile(path) as archive:
        entries = archive.infolist()
        require(entries and archive.testzip() is None, "ZIP integrity check failed")
        names = [item.filename for item in entries]
        require(len(names) == len(set(names)), "Duplicate ZIP paths")
        prefix = "Payload/Qibi.app/"
        for item in entries:
            name = item.filename
            parts = PurePosixPath(name).parts
            require(not name.startswith("/") and ".." not in parts and "\\" not in name, "Unsafe ZIP path")
            require(name in ("Payload/", prefix) or name.startswith(prefix), f"Unexpected IPA entry: {name}")
            require(not (item.flag_bits & 1), "Encrypted ZIP entries are not allowed")
            require(not stat.S_ISLNK(item.external_attr >> 16), "Unexpected symbolic link")
            require("_CodeSignature" not in parts and not name.endswith("embedded.mobileprovision"),
                    "IPA contains a signature or provisioning profile")
            require(not any(part.endswith((".xctest", ".xcodeproj", ".xcworkspace")) for part in parts),
                    "IPA contains tests or development projects")
            require(PurePosixPath(name).suffix not in (".swift", ".py", ".sh", ".m", ".mm", ".h"),
                    "IPA must not contain source files")
        info = plistlib.loads(archive.read(prefix + "Info.plist"))
        expected = {"CFBundleIdentifier": "io.github.louisvuittonty.qibi", "CFBundleDisplayName": "栖壁",
                    "CFBundleExecutable": "Qibi", "CFBundlePackageType": "APPL",
                    "CFBundleShortVersionString": "1.3.4", "CFBundleVersion": expected_build, "MinimumOSVersion": "17.0"}
        for key, value in expected.items():
            require(info.get(key) == value, f"Unexpected {key}: {info.get(key)!r}")
        require(info.get("UIDeviceFamily") == [1, 2], "Expected iPhone and iPad support")
        require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"], "Expected device build")
        require("NSAppTransportSecurity" not in info, "Unexpected ATS overrides")
        require(bool(info.get("NSPhotoLibraryAddUsageDescription")), "Missing Photos add-only usage text")
        require("NSPhotoLibraryUsageDescription" not in info, "Unexpected Photos read access request")
        privacy = plistlib.loads(archive.read(prefix + "PrivacyInfo.xcprivacy"))
        require(privacy.get("NSPrivacyTracking") is False, "Tracking must be disabled")
        require(privacy.get("NSPrivacyCollectedDataTypes") == [], "Unexpected collected data declaration")
        require(privacy.get("NSPrivacyTrackingDomains") == [], "Unexpected tracking domains")
        require(prefix + "Assets.car" in names, "Compiled asset catalog is missing")
        binary = archive.getinfo(prefix + "Qibi")
        require(binary.external_attr >> 16 & 0o111, "App binary is not executable")
        macho(archive.read(binary), executable=True)
        for item in entries:
            if item.is_dir() or item.filename == binary.filename:
                continue
            with archive.open(item) as stream:
                magic = stream.read(4)
            if magic == b"\xcf\xfa\xed\xfe":
                macho(archive.read(item))
            else:
                require(magic not in (b"\xfe\xed\xfa\xce", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf",
                                      b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca", b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca"),
                        "Unexpected non-arm64 or universal Mach-O binary")
    print(f"Verified unsigned device IPA: {path.name} ({path.stat().st_size:,} bytes)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--build", help="expected CFBundleVersion (defaults to the checked-out Xcode project)")
    args = parser.parse_args()
    try:
        expected = args.build
        if expected is None:
            project = Path(__file__).resolve().parents[1] / "Qibi.xcodeproj/project.pbxproj"
            builds = set(re.findall(r'\bCURRENT_PROJECT_VERSION"?\s*=\s*"?([0-9]+)"?\s*;', project.read_text()))
            require(len(builds) == 1, "Could not determine the project build number; pass --build")
            expected = builds.pop()
        verify(args.ipa, expected)
    except (ValueError, OSError, KeyError, struct.error, zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        raise SystemExit(f"IPA verification failed: {error}")
