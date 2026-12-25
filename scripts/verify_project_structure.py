import json
import os
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def strip_swift_strings_and_comments(code: str) -> str:
    # Single-pass regex supporting Swift raw strings #"..."#, multiline strings, normal strings, and comments
    token_re = re.compile(
        r'#"""[\s\S]*?"""#'
        r'|"""[\s\S]*?"""'
        r'|#"[^\n]*?"#'
        r'|"(?:\\.|[^"\\\n])*"'
        r'|/\*[\s\S]*?\*/'
        r'|//[^\n]*'
    )
    return token_re.sub('""', code)


def check_balanced_delimiters(path: Path, text: str) -> list[str]:
    errors = []
    cleaned = strip_swift_strings_and_comments(text)
    pairs = {')': '(', ']': '[', '}': '{'}
    stack = []
    for idx, ch in enumerate(cleaned):
        if ch in '([{':
            stack.append((ch, idx))
        elif ch in ')]}':
            if not stack or stack[-1][0] != pairs[ch]:
                errors.append(f"{path}: Unmatched '{ch}' near offset {idx}")
                return errors
            stack.pop()
    if stack:
        errors.append(f"{path}: Unclosed '{stack[-1][0]}' opened near offset {stack[-1][1]}")
    return errors


def main() -> int:
    errors = []

    required_files = [
        "project.yml",
        "Config/Info.plist",
        "TwiClip.xcodeproj/project.pbxproj",
        ".github/workflows/ios-build.yml",
        "TwiClip/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
        "TwiClipTests/TwiClipCoreTests.swift",
    ]
    for rel in required_files:
        if not (ROOT / rel).exists():
            errors.append(f"Missing required file: {rel}")

    # Validate Info.plist
    info_plist_path = ROOT / "Config/Info.plist"
    if info_plist_path.exists():
        with open(info_plist_path, "rb") as f:
            plist_data = plistlib.load(f)
        if "NSPhotoLibraryAddUsageDescription" not in plist_data:
            errors.append("Info.plist missing NSPhotoLibraryAddUsageDescription")
        if "audio" not in plist_data.get("UIBackgroundModes", []):
            errors.append("Info.plist missing audio UIBackgroundModes")

    # Validate Asset Catalog JSON files
    for json_path in (ROOT / "TwiClip/Resources/Assets.xcassets").rglob("*.json"):
        try:
            json.loads(json_path.read_text(encoding="utf-8"))
        except Exception as exc:
            errors.append(f"Invalid JSON in {json_path}: {exc}")

    # Validate Swift files & scan for accidental credentials
    swift_files = list((ROOT / "TwiClip").rglob("*.swift")) + list((ROOT / "TwiClipTests").rglob("*.swift"))
    if len(swift_files) < 14:
        errors.append(f"Expected at least 14 Swift files, found {len(swift_files)}")

    secret_pattern = re.compile(r"ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}")

    for path in ROOT.rglob("*"):
        if path.is_file() and ".git" not in path.parts and path.suffix in {".swift", ".yml", ".yaml", ".md", ".plist", ".pbxproj", ".py", ".json"}:
            content = path.read_text(encoding="utf-8")
            if secret_pattern.search(content):
                errors.append(f"SECURITY ALERT: Token pattern detected in {path}!")

    for swift_file in swift_files:
        text = swift_file.read_text(encoding="utf-8")
        errors.extend(check_balanced_delimiters(swift_file, text))

    if errors:
        print("VERIFICATION FAILED:")
        for e in errors:
            print(" -", e)
        return 1

    print(f"VERIFICATION PASSED: {len(swift_files)} Swift files, Info.plist, Assets, project.yml, and security scan all clean.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
