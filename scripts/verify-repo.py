#!/usr/bin/env python3
"""Zero-dependency metadata, tag, and Debian package verifier for MouseSupport12."""

import argparse
import os
import plistlib
import re
import struct
import subprocess
import sys
import tempfile
from typing import Dict, List

EXPECTED_PACKAGE = "com.mcpengu.mousesupport12"
EXPECTED_ARCH = "iphoneos-arm"
EXPECTED_HOMEPAGE = "https://github.com/MCPEngu/mousesupport12"

REQUIRED_CONTROL_FIELDS = (
    "Package",
    "Name",
    "Version",
    "Architecture",
    "Depends",
    "Maintainer",
    "Author",
    "Section",
    "Homepage",
)

PLIST_FILES = (
    "MouseSupport12.plist",
    "MouseSupport12BT.plist",
    "MouseSupport12BTLE.plist",
    "MouseSupport12PrefsBT.plist",
    "layout/Library/LaunchDaemons/com.mcpengu.mousedaemon.plist",
    "mousedaemon/entitlements.plist",
    "ms12ctl/entitlements.plist",
    "prefs/entry.plist",
    "prefs/Resources/Info.plist",
    "prefs/Resources/Root.plist",
)

SHELL_SCRIPTS = (
    "layout/DEBIAN/postinst",
    "layout/DEBIAN/prerm",
    ".githooks/pre-commit",
)

BASH_SCRIPTS = (
    "scripts/install-theos-ci.sh",
)

REQUIRED_DEB_PATHS = (
    "Library/LaunchDaemons/com.mcpengu.mousedaemon.plist",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12.dylib",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12.plist",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12BT.dylib",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12BT.plist",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12BTLE.dylib",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12BTLE.plist",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12PrefsBT.dylib",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12PrefsBT.plist",
    "Library/PreferenceBundles/MouseSupport12Prefs.bundle/MouseSupport12Prefs",
    "Library/PreferenceBundles/MouseSupport12Prefs.bundle/Info.plist",
    "Library/PreferenceBundles/MouseSupport12Prefs.bundle/Root.plist",
    "Library/PreferenceLoader/Preferences/MouseSupport12.plist",
    "usr/local/bin/mousedaemon",
    "usr/local/bin/ms12ctl",
)

MACH_O_BINARIES = (
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12.dylib",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12BT.dylib",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12BTLE.dylib",
    "Library/MobileSubstrate/DynamicLibraries/MouseSupport12PrefsBT.dylib",
    "Library/PreferenceBundles/MouseSupport12Prefs.bundle/MouseSupport12Prefs",
    "usr/local/bin/mousedaemon",
    "usr/local/bin/ms12ctl",
)

MH_MAGIC_64 = 0xFEEDFACF
CPU_TYPE_ARM64 = 0x0100000C
SEMVER_RE = re.compile(r"^\d+\.\d+\.\d+")
PREF_KEY_MACRO_RE = re.compile(r'#define\s+MS12_PREF_KEY_[A-Z0-9_]+\s+@"([^"]+)"')


def parse_control(path: str = "control") -> Dict[str, str]:
    fields: Dict[str, str] = {}
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            if not line.strip() or line.startswith((" ", "\t")):
                continue
            if ":" in line:
                key, value = line.split(":", 1)
                fields[key.strip()] = value.strip()
    return fields


def verify_metadata() -> List[str]:
    errors: List[str] = []

    # 1. Validate XML plists
    for rel_path in PLIST_FILES:
        if not os.path.isfile(rel_path):
            errors.append(f"[MISSING_PLIST] {rel_path}")
            continue
        try:
            with open(rel_path, "rb") as fh:
                plistlib.load(fh)
        except Exception as exc:
            errors.append(f"[INVALID_PLIST] {rel_path}: {exc}")

    # 2. Validate Debian control metadata
    if not os.path.isfile("control"):
        errors.append("[MISSING_CONTROL] control file not found")
        return errors

    ctrl = parse_control("control")
    for field in REQUIRED_CONTROL_FIELDS:
        if not ctrl.get(field):
            errors.append(f"[CONTROL_FIELD] Missing or empty required field '{field}'")

    if ctrl.get("Package") != EXPECTED_PACKAGE:
        errors.append(f"[CONTROL_PACKAGE] Expected '{EXPECTED_PACKAGE}', got '{ctrl.get('Package')}'")
    if ctrl.get("Architecture") != EXPECTED_ARCH:
        errors.append(f"[CONTROL_ARCH] Expected '{EXPECTED_ARCH}', got '{ctrl.get('Architecture')}'")
    if ctrl.get("Homepage") != EXPECTED_HOMEPAGE:
        errors.append(f"[CONTROL_HOMEPAGE] Expected '{EXPECTED_HOMEPAGE}', got '{ctrl.get('Homepage')}'")

    version = ctrl.get("Version", "")
    if not SEMVER_RE.match(version):
        errors.append(f"[CONTROL_VERSION] Version '{version}' does not start with semver X.Y.Z")

    # 3. Verify MS12_PREF_KEY_* alignment and defaults domain in Root.plist
    try:
        with open("include/MS12Prefs.h", "r", encoding="utf-8") as fh:
            prefs_header = fh.read()
        defined_keys = PREF_KEY_MACRO_RE.findall(prefs_header)
        with open("prefs/Resources/Root.plist", "rb") as fh:
            root_plist = plistlib.load(fh)
        items = root_plist.get("items", [])
        plist_keys = set()
        for idx, item in enumerate(items):
            if not isinstance(item, dict):
                continue
            if "key" in item:
                plist_keys.add(item["key"])
            if "defaults" in item and item["defaults"] != EXPECTED_PACKAGE:
                errors.append(
                    f"[ROOT_PLIST_DEFAULTS] items[{idx}] defaults='{item['defaults']}' != '{EXPECTED_PACKAGE}'"
                )
        for key in defined_keys:
            if key not in plist_keys:
                errors.append(f"[PREF_KEY_MISSING] '{key}' defined in include/MS12Prefs.h missing from Root.plist")
    except Exception as exc:
        errors.append(f"[PREF_CHECK] Failed to validate preference keys: {exc}")

    # 4. Enforce MS12VerifyInsn guardrail in BluetoothDaemonFix.x
    bt_fix_path = "src/BluetoothDaemonFix.x"
    if not os.path.isfile(bt_fix_path):
        errors.append(f"[MISSING_SOURCE] {bt_fix_path}")
    else:
        with open(bt_fix_path, "r", encoding="utf-8") as fh:
            if "MS12VerifyInsn" not in fh.read():
                errors.append(f"[GUARDRAIL] MS12VerifyInsn prologue check missing from {bt_fix_path}")

    # 5. Shell syntax checks
    for script in SHELL_SCRIPTS:
        if not os.path.isfile(script):
            errors.append(f"[MISSING_SCRIPT] {script}")
            continue
        proc = subprocess.run(["sh", "-n", script], capture_output=True, text=True)
        if proc.returncode != 0:
            errors.append(f"[SHELL_SYNTAX] {script}: {proc.stderr.strip()}")

    for script in BASH_SCRIPTS:
        if not os.path.isfile(script):
            errors.append(f"[MISSING_SCRIPT] {script}")
            continue
        proc = subprocess.run(["bash", "-n", script], capture_output=True, text=True)
        if proc.returncode != 0:
            errors.append(f"[BASH_SYNTAX] {script}: {proc.stderr.strip()}")

    return errors


def verify_tag(tag: str) -> List[str]:
    errors: List[str] = []
    if not os.path.isfile("control"):
        return ["[MISSING_CONTROL] control file not found"]
    ctrl = parse_control("control")
    version = ctrl.get("Version", "")
    tag_version = tag[1:] if tag.startswith("v") else tag
    if tag_version != version:
        errors.append(f"[TAG_MISMATCH] Tag '{tag}' (version '{tag_version}') != control Version '{version}'")
    return errors


def verify_deb(deb_path: str) -> List[str]:
    errors: List[str] = []
    if not os.path.isfile(deb_path):
        return [f"[MISSING_DEB] {deb_path} does not exist"]

    ctrl = parse_control("control")
    version = ctrl.get("Version", "")
    expected_name = f"{EXPECTED_PACKAGE}_{version}_{EXPECTED_ARCH}.deb"
    actual_name = os.path.basename(deb_path)
    if actual_name != expected_name:
        errors.append(f"[DEB_NAME] Expected '{expected_name}', got '{actual_name}'")

    proc = subprocess.run(["dpkg-deb", "--contents", deb_path], capture_output=True, text=True)
    if proc.returncode != 0:
        return errors + [f"[DEB_CONTENTS] dpkg-deb failed: {proc.stderr.strip()}"]

    present_paths = set()
    for line in proc.stdout.splitlines():
        parts = line.split()
        if len(parts) < 6:
            continue
        raw_path = parts[5]
        norm = raw_path[2:] if raw_path.startswith("./") else raw_path.lstrip("/")
        norm = norm.rstrip("/")
        if norm:
            present_paths.add(norm)

    for req in REQUIRED_DEB_PATHS:
        if req not in present_paths:
            errors.append(f"[DEB_MISSING_PAYLOAD] '{req}' not found in {actual_name}")

    with tempfile.TemporaryDirectory() as tmpdir:
        ext = subprocess.run(["dpkg-deb", "-x", deb_path, tmpdir], capture_output=True, text=True)
        if ext.returncode != 0:
            errors.append(f"[DEB_EXTRACT] dpkg-deb -x failed: {ext.stderr.strip()}")
            return errors

        for bin_rel in MACH_O_BINARIES:
            bin_path = os.path.join(tmpdir, bin_rel)
            if not os.path.isfile(bin_path):
                continue
            with open(bin_path, "rb") as fh:
                header = fh.read(8)
            if len(header) < 8:
                errors.append(f"[MACHO_INVALID] {bin_rel}: file too short ({len(header)} bytes)")
                continue
            magic, cputype = struct.unpack("<II", header)
            if magic != MH_MAGIC_64:
                errors.append(f"[MACHO_MAGIC] {bin_rel}: expected 0x{MH_MAGIC_64:08x}, got 0x{magic:08x}")
            elif cputype != CPU_TYPE_ARM64:
                errors.append(f"[MACHO_ARCH] {bin_rel}: expected arm64 (0x{CPU_TYPE_ARM64:08x}), got 0x{cputype:08x}")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify MouseSupport12 metadata, release tags, and .deb artifacts.")
    parser.add_argument("--metadata", action="store_true", help="Validate plists, control file, pref keys, guardrails, and shell scripts")
    parser.add_argument("--tag", metavar="TAG", help="Verify git tag matches control Version")
    parser.add_argument("--deb", metavar="PATH", help="Verify .deb filename, required payload, and arm64 Mach-O headers")
    args = parser.parse_args()

    if not (args.metadata or args.tag or args.deb):
        parser.error("Specify at least one of --metadata, --tag, or --deb")

    all_errors: List[str] = []
    checks: List[str] = []

    if args.metadata:
        checks.append("metadata")
        all_errors.extend(verify_metadata())
    if args.tag:
        checks.append(f"tag={args.tag}")
        all_errors.extend(verify_tag(args.tag))
    if args.deb:
        checks.append(f"deb={args.deb}")
        all_errors.extend(verify_deb(args.deb))

    if all_errors:
        for err in all_errors:
            print(err, file=sys.stderr)
        print(f"Verification FAILED ({len(all_errors)} issue(s)) [{', '.join(checks)}].", file=sys.stderr)
        return 1

    print(f"Verification PASSED [{', '.join(checks)}].")
    return 0


if __name__ == "__main__":
    sys.exit(main())
