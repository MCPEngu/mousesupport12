#!/usr/bin/env python3
"""Zero-dependency privacy, PII, and sensitive device-data scanner for MouseSupport12."""

import argparse
import fnmatch
import os
import posixpath
import re
import subprocess
import sys
from typing import List, Optional, Tuple

MAX_FILE_SIZE_BYTES = 512 * 1024  # 512 KB

ALLOWLISTED_BINARIES = {
    "prefs/Resources/icon.png",
    "prefs/Resources/icon@2x.png",
    "prefs/Resources/icon@3x.png",
}

FORBIDDEN_EXTENSIONS = {
    ".db", ".db-wal", ".db-shm", ".db-journal",
    ".sqlite", ".sqlite3", ".sqlite-wal", ".sqlite-shm", ".sqlite-journal",
    ".ips", ".crash", ".diag", ".panic", ".spin", ".hang", ".tracev3",
    ".pcap", ".pcapng", ".pklg", ".btsnoop", ".cfa", ".har",
    ".deb", ".ipa", ".ipsw", ".dmg", ".img4", ".im4p", ".im4m", ".shsh", ".shsh2",
    ".pem", ".key", ".p12", ".pfx", ".cer", ".crt", ".der",
    ".mobileprovision", ".provisionprofile",
    ".gpr", ".idb", ".i64", ".bndb", ".rzdb", ".a2s",
    ".log", ".bplist", ".env", ".ppk", ".secrets",
}

MEDIA_EXTENSIONS = {
    ".png", ".jpg", ".jpeg", ".heic", ".webp", ".gif", ".bmp", ".tiff", ".mov", ".mp4",
}

FORBIDDEN_DIR_TOKENS = (
    "re_artifacts",
    "bt_state",
    "device_state",
    "device_dumps",
    "ghidra_proj",
    "dyld_shared_cache",
    "sysdiagnose",
)

FORBIDDEN_BASENAME_GLOBS = (
    "com.apple.*.plist",
    "*MobileBluetooth*",
    "DeviceConfig.plist",
    "Devices.plist",
    "*lockdown*",
    "*pair_record*",
    "*pairing_record*",
    "id_rsa*",
    "id_ed25519*",
    "id_ecdsa*",
    "id_dsa*",
    "authorized_keys",
    "known_hosts",
    ".env",
    ".env.*",
    "*.local",
    "*.local.*",
    "AGENTS.local.md",
    "CLAUDE.local.md",
)

MACHO_MAGICS = (
    b"\xcf\xfa\xed\xfe",
    b"\xfe\xed\xfa\xcf",
    b"\xce\xfa\xed\xfe",
    b"\xfe\xed\xfa\xce",
    b"\xca\xfe\xba\xbe",
    b"\xbe\xba\xfe\xca",
)

# Text PII / secret patterns
RE_MAC_ADDR = re.compile(r"\b(?:[0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b")
RE_UUID = re.compile(r"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b")
RE_BT_SIG_BASE_UUID = re.compile(r"^0000[0-9a-f]{4}-0000-1000-8000-00805f9b34fb$")
RE_MODERN_UDID = re.compile(r"\b00008[0-9A-Fa-f]{3}-[0-9A-Fa-f]{16}\b")
RE_KEYED_HWID = re.compile(
    r"(?i)\b(?:udid|ecid|imei|iccid|meid|apnonce|serialnumber|serial_number|hardware_uuid)\b"
    r"\s*[:=]\s*[\"']?[0-9A-Za-z-]{10,}[\"']?"
)
RE_BT_PAIRING_KEY = re.compile(
    r"(?i)\b(?:LinkKey|LTK|IRK|CSRK)\b\s*[:=]\s*(?:<[0-9A-Fa-f\s]{8,}>|0x[0-9A-Fa-f]{16,}|[0-9A-Fa-f]{16,})"
)
RE_PEM_PRIVATE_KEY = re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----")
RE_SSH_KEY_MATERIAL = re.compile(r"\bssh-(?:rsa|ed25519|ecdsa)\s+[A-Za-z0-9+/]{32,}")
RE_GITHUB_TOKEN = re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{20,})\b")
RE_AWS_KEY = re.compile(r"\bAKIA[0-9A-Z]{16}\b")
RE_GOOGLE_KEY = re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")
RE_GENERIC_SK_KEY = re.compile(r"\bsk-[A-Za-z0-9]{20,}\b")
RE_SLACK_TOKEN = re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{10,}\b")
RE_LOCAL_HOME = re.compile(r"(?:/home|/Users)/([A-Za-z0-9._-]+)(?:/|\b)")
RE_EMAIL = re.compile(r"\b[A-Za-z0-9._%+-]+@([A-Za-z0-9.-]+\.[A-Za-z]{2,})\b")
RE_PRIVATE_IP = re.compile(
    r"\b(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})\b"
)

PLACEHOLDER_MACS = {  # privacy-allow
    "00:00:00:00:00:00",  # privacy-allow
    "ff:ff:ff:ff:ff:ff",  # privacy-allow
    "aa:bb:cc:dd:ee:ff",  # privacy-allow
    "11:22:33:44:55:66",  # privacy-allow
    "12:34:56:78:9a:bc",  # privacy-allow
}
PLACEHOLDER_UUIDS = {  # privacy-allow
    "00000000-0000-0000-0000-000000000000",  # privacy-allow
    "ffffffff-ffff-ffff-ffff-ffffffffffff",  # privacy-allow
}
PLACEHOLDER_HOME_USERS = {
    "user", "username", "youruser", "your-username", "you", "runner", "dev", "example",
}
PLACEHOLDER_EMAIL_DOMAINS = {
    "example.com", "example.org", "example.net",
}


def norm_rel_path(path: str) -> str:
    p = path.replace("\\", "/")
    if p.startswith("./"):
        p = p[2:]
    return posixpath.normpath(p)


def run_git_z(args: List[str]) -> List[str]:
    proc = subprocess.run(["git"] + args, capture_output=True, check=True)
    raw = proc.stdout
    if not raw:
        return []
    return [item.decode("utf-8", errors="replace") for item in raw.split(b"\0") if item]


def read_staged_bytes(rel_path: str) -> bytes:
    proc = subprocess.run(["git", "show", f":{rel_path}"], capture_output=True, check=True)
    return proc.stdout


def check_path_rules(rel_path: str) -> List[Tuple[str, str]]:
    findings: List[Tuple[str, str]] = []
    lower_path = rel_path.lower()
    basename = posixpath.basename(rel_path)
    lower_base = basename.lower()
    parts = [p.lower() for p in rel_path.split("/") if p]

    for seg in parts[:-1]:
        for token in FORBIDDEN_DIR_TOKENS:
            if seg == token or seg.startswith(token):
                findings.append(("FORBIDDEN_PATH", f"Forbidden sensitive directory segment '{seg}'"))
                break

    for glob_pat in FORBIDDEN_BASENAME_GLOBS:
        if fnmatch.fnmatch(basename, glob_pat) or fnmatch.fnmatch(lower_base, glob_pat.lower()):
            if lower_base == ".env.example":
                continue
            findings.append(("FORBIDDEN_FILENAME", f"Forbidden sensitive filename matching '{glob_pat}'"))

    # Check extension (including compound extensions like .db-wal or .tar.gz)
    _, ext = posixpath.splitext(lower_base)
    if ext in FORBIDDEN_EXTENSIONS:
        findings.append(("FORBIDDEN_EXTENSION", f"Forbidden file extension '{ext}'"))
    elif ext in MEDIA_EXTENSIONS and rel_path not in ALLOWLISTED_BINARIES:
        findings.append(("FORBIDDEN_MEDIA", f"Media/screenshot file '{ext}' is not allowlisted"))

    return findings


def check_magic_bytes(rel_path: str, data: bytes) -> List[Tuple[str, str]]:
    findings: List[Tuple[str, str]] = []
    if len(data) > MAX_FILE_SIZE_BYTES:
        findings.append(("FILE_TOO_LARGE", f"File size {len(data)} bytes exceeds {MAX_FILE_SIZE_BYTES} byte limit"))

    head = data[:16]
    if any(head.startswith(m) for m in MACHO_MAGICS):
        findings.append(("BINARY_MACHO", "Mach-O / Fat Mach-O binary detected"))
    elif head.startswith(b"\x7fELF"):
        findings.append(("BINARY_ELF", "ELF binary detected"))
    elif head.startswith(b"SQLite format 3\x00"):
        findings.append(("BINARY_SQLITE", "SQLite database file detected"))
    elif head.startswith(b"bplist00"):
        findings.append(("BINARY_PLIST", "Binary plist (bplist00) detected"))
    elif head.startswith((b"\xd4\xc3\xb2\xa1", b"\xa1\xb2\xc3\xd4", b"\x0a\x0d\x0d\x0a")):
        findings.append(("BINARY_PCAP", "Packet capture (PCAP/PCAPNG) detected"))
    elif head.startswith((b"PK\x03\x04", b"\x1f\x8b\x08")):
        findings.append(("BINARY_ARCHIVE", "Compressed archive detected"))
    elif rel_path not in ALLOWLISTED_BINARIES and (
        head.startswith(b"\x89PNG\r\n\x1a\n") or head.startswith(b"\xff\xd8\xff")
    ):
        findings.append(("BINARY_IMAGE", "Unallowlisted PNG/JPEG image detected"))

    return findings


def is_likely_binary(data: bytes) -> bool:
    if not data:
        return False
    if b"\x00" in data[:8192]:
        return True
    return False


def scan_text_lines(data: bytes) -> List[Tuple[int, str, str]]:
    findings: List[Tuple[int, str, str]] = []
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError:
        text = data.decode("utf-8", errors="replace")

    for lineno, line in enumerate(text.splitlines(), 1):
        if "privacy-allow" in line:
            continue

        for m in RE_MAC_ADDR.finditer(line):
            normalized = m.group(0).lower().replace("-", ":")
            if normalized in PLACEHOLDER_MACS or normalized.startswith("de:ad:be:ef:"):  # privacy-allow
                continue
            findings.append((lineno, "BLUETOOTH_OR_MAC_ADDR", f"Potential MAC/Bluetooth address '{m.group(0)}'"))

        for m in RE_UUID.finditer(line):
            u = m.group(0).lower()
            if u in PLACEHOLDER_UUIDS or RE_BT_SIG_BASE_UUID.match(u):
                continue
            findings.append((lineno, "DEVICE_UUID", f"Potential device/peripheral UUID '{m.group(0)}'"))

        if RE_MODERN_UDID.search(line):
            findings.append((lineno, "IOS_UDID", "Potential modern iOS UDID detected"))
        elif RE_KEYED_HWID.search(line):
            findings.append((lineno, "IOS_UDID", "Potential keyed hardware identifier (UDID/ECID/IMEI/Serial) detected"))

        if RE_BT_PAIRING_KEY.search(line):
            findings.append((lineno, "BT_PAIRING_KEY", "Potential Bluetooth pairing key (LinkKey/LTK/IRK/CSRK) detected"))

        if (
            RE_PEM_PRIVATE_KEY.search(line)
            or RE_SSH_KEY_MATERIAL.search(line)
            or RE_GITHUB_TOKEN.search(line)
            or RE_AWS_KEY.search(line)
            or RE_GOOGLE_KEY.search(line)
            or RE_GENERIC_SK_KEY.search(line)
            or RE_SLACK_TOKEN.search(line)
        ):
            findings.append((lineno, "PRIVATE_KEY_OR_TOKEN", "Potential private key or API/auth token detected"))

        for m in RE_LOCAL_HOME.finditer(line):
            user = m.group(1)
            if user.lower() in PLACEHOLDER_HOME_USERS:
                continue
            findings.append((lineno, "LOCAL_HOME_PATH", f"Hardcoded local home path for user '{user}'"))

        for m in RE_EMAIL.finditer(line):
            full_match = m.group(0).lower()
            domain = m.group(1).lower()
            if (
                domain in PLACEHOLDER_EMAIL_DOMAINS
                or domain.endswith(".noreply.github.com")
                or full_match.endswith(("@2x.png", "@3x.png", "@2x.jpg", "@3x.jpg", "@2x.jpeg", "@3x.jpeg"))
            ):
                continue
            findings.append((lineno, "EMAIL_ADDRESS", f"Potential personal email address '{m.group(0)}'"))

        for m in RE_PRIVATE_IP.finditer(line):
            findings.append((lineno, "PRIVATE_LAN_IP", f"Private LAN IP address '{m.group(0)}'"))

    return findings


def scan_file(display_path: str, data: bytes) -> List[str]:
    rel_path = norm_rel_path(display_path)
    errors: List[str] = []

    for rule, reason in check_path_rules(rel_path):
        errors.append(f"[{rule}] {display_path}: {reason}")

    for rule, reason in check_magic_bytes(rel_path, data):
        errors.append(f"[{rule}] {display_path}: {reason}")

    if rel_path not in ALLOWLISTED_BINARIES and not is_likely_binary(data):
        for lineno, rule, reason in scan_text_lines(data):
            errors.append(f"[{rule}] {display_path}:{lineno}: {reason}")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Scan repository files for PII, secrets, and sensitive device data.")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--staged", action="store_true", help="Scan currently staged git files")
    group.add_argument("--all", action="store_true", help="Scan all tracked and non-ignored untracked files")
    group.add_argument("--paths", nargs="+", metavar="FILE", help="Scan explicit file paths")
    args = parser.parse_args()

    all_errors: List[str] = []
    scanned = 0

    if args.staged:
        paths = run_git_z(["diff", "--cached", "-z", "--name-only", "--diff-filter=ACMR"])
        for p in paths:
            scanned += 1
            data = read_staged_bytes(p)
            all_errors.extend(scan_file(p, data))
    elif args.all:
        tracked = run_git_z(["ls-files", "-z"])
        untracked = run_git_z(["ls-files", "-z", "--others", "--exclude-standard"])
        seen = set()
        for p in tracked + untracked:
            if p in seen or not os.path.isfile(p):
                continue
            seen.add(p)
            scanned += 1
            with open(p, "rb") as fh:
                data = fh.read()
            all_errors.extend(scan_file(p, data))
    else:
        for p in args.paths:
            if not os.path.isfile(p):
                all_errors.append(f"[MISSING_FILE] {p}: File does not exist")
                continue
            scanned += 1
            with open(p, "rb") as fh:
                data = fh.read()
            all_errors.extend(scan_file(p, data))

    if all_errors:
        for err in all_errors:
            print(err, file=sys.stderr)
        print(f"Privacy check FAILED: {len(all_errors)} issue(s) across {scanned} file(s).", file=sys.stderr)
        return 1

    print(f"Privacy check PASSED ({scanned} file(s) scanned).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
