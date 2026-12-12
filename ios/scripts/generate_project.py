#!/usr/bin/env python3
"""Generate Qibi.xcodeproj deterministically using only Python's standard library."""
from __future__ import annotations
import argparse
import hashlib
import json
from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / "Qibi.xcodeproj"
OBJECTS: dict[str, dict] = {}


def uid(key: str) -> str:
    return hashlib.sha256(("Qibi/" + key).encode()).hexdigest()[:24].upper()


def obj(key: str, isa: str, **fields) -> str:
    identifier = uid(key)
    if identifier in OBJECTS:
        raise ValueError(f"Duplicate object: {key}")
    OBJECTS[identifier] = {"isa": isa, **fields}
    return identifier


def render(value) -> str:
    if isinstance(value, dict):
        return "{ " + " ".join(f"{render(k)} = {render(v)};" for k, v in value.items()) + " }"
    if isinstance(value, list):
        return "(" + "".join(f"{render(v)}, " for v in value) + ")"
    if isinstance(value, int):
        return str(value)
    return json.dumps(value, ensure_ascii=False)


def discover(directory: str) -> list[str]:
    return sorted(p.relative_to(ROOT).as_posix()
                  for p in (ROOT / directory).rglob("*.swift")
                  if not any(part.startswith(".") for part in p.relative_to(ROOT).parts))


def reference(path: str, kind: str) -> str:
    return obj("file/" + path, "PBXFileReference", lastKnownFileType=kind,
               name=Path(path).name, path=path, sourceTree="<group>")


def phase(key: str, isa: str, files: list[str]) -> str:
    return obj(key, isa, buildActionMask=2147483647, files=files,
               runOnlyForDeploymentPostprocessing=0)


def configurations(owner: str, base: dict, debug=None, release=None) -> str:
    configs = []
    for name, extra in (("Debug", debug), ("Release", release)):
        configs.append(obj(f"config/{owner}/{name}", "XCBuildConfiguration",
                           buildSettings={**base, **(extra or {})}, name=name))
    return obj("configs/" + owner, "XCConfigurationList", buildConfigurations=configs,
               defaultConfigurationIsVisible=0, defaultConfigurationName="Release")


def project_text() -> str:
    OBJECTS.clear()
    app_refs, test_refs, app_files, test_files = [], [], [], []
    ui_refs, ui_files = [], []
    for directory, refs, files in (("Qibi", app_refs, app_files),
                                    ("Tests", test_refs, test_files),
                                    ("UITests", ui_refs, ui_files)):
        for path in discover(directory):
            ref = reference(path, "sourcecode.swift")
            refs.append(ref)
            files.append(obj("build/" + path, "PBXBuildFile", fileRef=ref))
    resources = []
    for path, kind in (("Qibi/Resources/Assets.xcassets", "folder.assetcatalog"),
                       ("Qibi/Resources/PrivacyInfo.xcprivacy", "text.xml"),
                       ("Qibi/Resources/Info.plist", "text.plist.xml")):
        ref = reference(path, kind)
        app_refs.append(ref)
        if not path.endswith("/Info.plist"):
            resources.append(obj("build/" + path, "PBXBuildFile", fileRef=ref))
    app_product = obj("product/Qibi", "PBXFileReference", explicitFileType="wrapper.application",
                      includeInIndex=0, path="Qibi.app", sourceTree="BUILT_PRODUCTS_DIR")
    test_product = obj("product/QibiTests", "PBXFileReference", explicitFileType="wrapper.cfbundle",
                       includeInIndex=0, path="QibiTests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
    ui_product = obj("product/QibiUITests", "PBXFileReference", explicitFileType="wrapper.cfbundle",
                     includeInIndex=0, path="QibiUITests.xctest", sourceTree="BUILT_PRODUCTS_DIR")
    app_group = obj("group/Qibi", "PBXGroup", children=app_refs, name="Qibi", sourceTree="<group>")
    test_group = obj("group/Tests", "PBXGroup", children=test_refs, name="Tests", sourceTree="<group>")
    ui_group = obj("group/UITests", "PBXGroup", children=ui_refs, name="UITests", sourceTree="<group>")
    products = obj("group/Products", "PBXGroup", children=[app_product, test_product, ui_product],
                   name="Products", sourceTree="<group>")
    root_group = obj("group/root", "PBXGroup", children=[app_group, test_group, ui_group, products], sourceTree="<group>")
    common = {
        "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
        "GCC_C_LANGUAGE_STANDARD": "gnu17", "SWIFT_VERSION": "5.0",
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "SDKROOT": "iphoneos",
        "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
        "TARGETED_DEVICE_FAMILY": "1,2", "SUPPORTS_MACCATALYST": "NO",
        "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        "MARKETING_VERSION": "1.3.4", "CURRENT_PROJECT_VERSION": "37",
        "CODE_SIGN_STYLE": "Automatic",
    }
    project_config = configurations("project", common, {
        "DEBUG_INFORMATION_FORMAT": "dwarf", "ENABLE_TESTABILITY": "YES",
        "GCC_OPTIMIZATION_LEVEL": "0", "ONLY_ACTIVE_ARCH": "YES",
        "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "$(inherited) DEBUG",
        "SWIFT_OPTIMIZATION_LEVEL": "-Onone",
    }, {
        "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_COMPILATION_MODE": "wholemodule",
        "SWIFT_OPTIMIZATION_LEVEL": "-O", "VALIDATE_PRODUCT": "YES",
    })
    app_config = configurations("Qibi", {
        "PRODUCT_NAME": "$(TARGET_NAME)", "PRODUCT_BUNDLE_IDENTIFIER": "io.github.louisvuittonty.qibi",
        "GENERATE_INFOPLIST_FILE": "NO", "INFOPLIST_FILE": "Qibi/Resources/Info.plist",
        "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
        "ENABLE_PREVIEWS": "YES",
    })
    test_config = configurations("QibiTests", {
        "PRODUCT_NAME": "$(TARGET_NAME)", "PRODUCT_BUNDLE_IDENTIFIER": "io.github.louisvuittonty.qibi.tests",
        "GENERATE_INFOPLIST_FILE": "YES", "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/Qibi.app/Qibi",
        "BUNDLE_LOADER": "$(TEST_HOST)", "SKIP_INSTALL": "YES",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
    })
    ui_config = configurations("QibiUITests", {
        "PRODUCT_NAME": "$(TARGET_NAME)", "PRODUCT_BUNDLE_IDENTIFIER": "io.github.louisvuittonty.qibi.uitests",
        "GENERATE_INFOPLIST_FILE": "YES", "TEST_TARGET_NAME": "Qibi", "SKIP_INSTALL": "YES",
        "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks", "@loader_path/Frameworks"],
    })
    app_target = obj("target/Qibi", "PBXNativeTarget", buildConfigurationList=app_config,
        buildPhases=[phase("sources/Qibi", "PBXSourcesBuildPhase", app_files),
                     phase("frameworks/Qibi", "PBXFrameworksBuildPhase", []),
                     phase("resources/Qibi", "PBXResourcesBuildPhase", resources)],
        buildRules=[], dependencies=[], name="Qibi", productName="Qibi",
        productReference=app_product, productType="com.apple.product-type.application")
    proxy = obj("proxy/Qibi", "PBXContainerItemProxy", containerPortal=uid("project"), proxyType=1,
                remoteGlobalIDString=app_target, remoteInfo="Qibi")
    dependency = obj("dependency/Qibi", "PBXTargetDependency", target=app_target, targetProxy=proxy)
    test_target = obj("target/QibiTests", "PBXNativeTarget", buildConfigurationList=test_config,
        buildPhases=[phase("sources/QibiTests", "PBXSourcesBuildPhase", test_files),
                     phase("frameworks/QibiTests", "PBXFrameworksBuildPhase", []),
                     phase("resources/QibiTests", "PBXResourcesBuildPhase", [])],
        buildRules=[], dependencies=[dependency], name="QibiTests", productName="QibiTests",
        productReference=test_product, productType="com.apple.product-type.bundle.unit-test")
    ui_target = obj("target/QibiUITests", "PBXNativeTarget", buildConfigurationList=ui_config,
        buildPhases=[phase("sources/QibiUITests", "PBXSourcesBuildPhase", ui_files),
                     phase("frameworks/QibiUITests", "PBXFrameworksBuildPhase", []),
                     phase("resources/QibiUITests", "PBXResourcesBuildPhase", [])],
        buildRules=[], dependencies=[dependency], name="QibiUITests", productName="QibiUITests",
        productReference=ui_product, productType="com.apple.product-type.bundle.ui-testing")
    project = obj("project", "PBXProject", attributes={
        "BuildIndependentTargetsInParallel": "YES", "LastUpgradeCheck": "1600",
        "TargetAttributes": {app_target: {"CreatedOnToolsVersion": "16.0"},
                             test_target: {"CreatedOnToolsVersion": "16.0", "TestTargetID": app_target},
                             ui_target: {"CreatedOnToolsVersion": "26.2", "TestTargetID": app_target}},
    }, buildConfigurationList=project_config, compatibilityVersion="Xcode 14.0",
        developmentRegion="zh-Hans", hasScannedForEncodings=0, knownRegions=["zh-Hans", "en", "Base"],
        mainGroup=root_group, productRefGroup=products, projectDirPath="", projectRoot="",
        targets=[app_target, test_target, ui_target])
    body = "\n".join(f"\t\t{k} = {render(v)};" for k, v in sorted(OBJECTS.items()))
    return ("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 56;\n"
            f"\tobjects = {{\n{body}\n\t}};\n\trootObject = {project};\n}}\n")


def scheme_text() -> str:
    scheme = ET.Element("Scheme", LastUpgradeVersion="1600", version="1.7")
    def buildable(parent, target):
        return ET.SubElement(parent, "BuildableReference", BuildableIdentifier="primary",
            BlueprintIdentifier=uid("target/" + target),
            BuildableName="Qibi.app" if target == "Qibi" else target + ".xctest",
            BlueprintName=target, ReferencedContainer="container:Qibi.xcodeproj")
    build = ET.SubElement(scheme, "BuildAction", parallelizeBuildables="YES", buildImplicitDependencies="YES")
    entries = ET.SubElement(build, "BuildActionEntries")
    for target in ("Qibi", "QibiTests", "QibiUITests"):
        value = "YES" if target == "Qibi" else "NO"
        entry = ET.SubElement(entries, "BuildActionEntry", buildForTesting="YES", buildForRunning=value,
                             buildForProfiling=value, buildForArchiving=value, buildForAnalyzing="YES")
        buildable(entry, target)
    test = ET.SubElement(scheme, "TestAction", buildConfiguration="Debug",
        selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",
        selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB", shouldUseLaunchSchemeArgsEnv="YES")
    buildable(ET.SubElement(test, "MacroExpansion"), "Qibi")
    testables = ET.SubElement(test, "Testables")
    for target in ("QibiTests", "QibiUITests"):
        testable = ET.SubElement(testables, "TestableReference", skipped="NO", parallelizable="NO")
        buildable(testable, target)
    launch = ET.SubElement(scheme, "LaunchAction", buildConfiguration="Debug",
        selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",
        selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB", launchStyle="0",
        useCustomWorkingDirectory="NO", ignoresPersistentStateOnLaunch="NO", debugServiceExtension="internal",
        debugDocumentVersioning="YES", allowLocationSimulation="YES")
    buildable(ET.SubElement(launch, "BuildableProductRunnable", runnableDebuggingMode="0"), "Qibi")
    profile = ET.SubElement(scheme, "ProfileAction", buildConfiguration="Release",
        shouldUseLaunchSchemeArgsEnv="YES", savedToolIdentifier="", useCustomWorkingDirectory="NO",
        debugDocumentVersioning="YES")
    buildable(ET.SubElement(profile, "BuildableProductRunnable", runnableDebuggingMode="0"), "Qibi")
    ET.SubElement(scheme, "AnalyzeAction", buildConfiguration="Debug")
    ET.SubElement(scheme, "ArchiveAction", buildConfiguration="Release", revealArchiveInOrganizer="YES")
    ET.indent(scheme, space="  ")
    return '<?xml version="1.0" encoding="UTF-8"?>\n' + ET.tostring(scheme, encoding="unicode") + "\n"


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Fail if generated files are missing or stale")
    args = parser.parse_args()
    generated = {PROJECT / "project.pbxproj": project_text(),
                 PROJECT / "xcshareddata/xcschemes/Qibi.xcscheme": scheme_text()}
    stale = []
    for path, content in generated.items():
        if path.exists() and path.read_text(encoding="utf-8") == content:
            continue
        if args.check:
            stale.append(str(path.relative_to(ROOT)))
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            temporary = path.with_suffix(path.suffix + ".tmp")
            temporary.write_text(content, encoding="utf-8")
            temporary.replace(path)
    if stale:
        raise SystemExit("Regenerate with python3 scripts/generate_project.py:\n" + "\n".join(stale))
    print(f"Qibi project: {len(discover('Qibi'))} app sources, {len(discover('Tests'))} unit-test sources, "
          f"{len(discover('UITests'))} UI-test sources; "
          + ("up to date" if args.check else "generated"))


if __name__ == "__main__":
    main()
