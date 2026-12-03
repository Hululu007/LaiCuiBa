#!/usr/bin/env python3
"""Small helpers for the tag-driven GitHub release workflow.

The workflow only needs two things that are easy to get wrong in shell one
liners: the pushed tag must describe the version in pubspec.yaml, and the
release body must come from the matching CHANGELOG.md section. That section is
shown to users in the app, so it is also checked for Chinese, user-facing
wording before it is published.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PUBSPEC = ROOT / "pubspec.yaml"
CHANGELOG = ROOT / "CHANGELOG.md"

VERSION_LINE = re.compile(
    r"^version:\s*(?P<version>\d+\.\d+\.\d+(?:\+\d+)?)\s*$", re.MULTILINE
)
TAG = re.compile(r"^v(?P<version>\d+\.\d+\.\d+)$")

# The release body is rendered verbatim in the app's 版本更新 dialog, so it
# has to read like user-facing Chinese, not a commit message. Keep a Changelog
# categories stay machine-friendly in CHANGELOG.md and are translated when the
# body is generated.
CJK = re.compile(r"[\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff]")
CATEGORY_HEADINGS = {
    "added": "新增",
    "changed": "调整",
    "deprecated": "弃用",
    "removed": "移除",
    "fixed": "修复",
    "security": "安全",
}
HEADING = re.compile(r"^#{2,6}\s+(.+?)\s*$")
RAW_URL = re.compile(r"https?://", re.IGNORECASE)
SOURCE_PATH = re.compile(
    r"(?:^|[^\w])(?:lib|tool|test|src|assets|build|android|ios|windows|node_modules)/",
    re.IGNORECASE,
)
CODE_IDENTIFIER = re.compile(
    r"`"
    r"|\b[a-z]+[A-Z][A-Za-z]*\b"
    r"|\b[a-z]+_[a-z_]+\b"
    r"|\b\w+\.(?:dart|py|yaml|yml|kts|js|json|txt|so|apk|zip)\b",
)
# Names users see in their source list. They look like camelCase identifiers to
# the check above, but are proper nouns in release notes and stay verbatim.
ALLOWED_PROPER_NOUNS = re.compile(r"\buzVideo\b", re.IGNORECASE)
INTERNAL_TERM = re.compile(
    r"\b(?:flutter|dart|chaquopy|jni|pigeon|url_launcher|gh[- ]?proxy|ghfast"
    r"|sha256|keystore|pubspec|node_modules|api|sdk|apk|x86_64|arm64|armv7|ci)\b",
    re.IGNORECASE,
)


def fail(message: str) -> None:
    print(f"ci_release: {message}", file=sys.stderr)
    raise SystemExit(1)


def pubspec_version() -> str:
    text = PUBSPEC.read_text(encoding="utf-8")
    match = VERSION_LINE.search(text)
    if match is None:
        fail("pubspec.yaml has no semantic version line")
    return match.group("version")


def base_version(version: str) -> str:
    return version.split("+", 1)[0]


def check_tag(tag: str) -> None:
    match = TAG.fullmatch(tag)
    if match is None:
        fail(f"tag {tag!r} must look like vX.Y.Z")
    expected = base_version(pubspec_version())
    if match.group("version") != expected:
        fail(f"tag {tag!r} does not match pubspec version {expected}")
    print(f"tag {tag} matches pubspec version {expected}")


def changelog_body(version: str) -> str:
    text = CHANGELOG.read_text(encoding="utf-8")
    pattern = re.compile(
        r"^## \[" + re.escape(version) + r"\][^\n]*\n(?P<body>.*?)"
        r"(?=^## \[|\Z)",
        re.MULTILINE | re.DOTALL,
    )
    match = pattern.search(text)
    if match is None:
        fail(f"CHANGELOG.md has no section for {version}")
    body = match.group("body").strip()
    if not body:
        fail(f"CHANGELOG.md section for {version} is empty")
    return body


def validate_release_notes(body: str) -> None:
    """Reject notes that are not readable Chinese for end users.

    Only objective markers are checked: a line without Chinese, inline code,
    raw URLs/paths, camelCase/snake_case identifiers and known internal
    component names. Whether a Chinese sentence still reads like marketing
    copy is a review decision, not something a regex can settle.
    """
    problems: list[str] = []
    for number, line in enumerate(body.splitlines(), 1):
        text = line.strip()
        if not text:
            continue
        heading = HEADING.match(text)
        if heading is not None:
            label = heading.group(1)
            if label.lower() not in CATEGORY_HEADINGS and not CJK.search(label):
                problems.append(f"line {number}: heading must be Chinese")
            continue
        if not CJK.search(text):
            reason = "no Chinese characters"
        elif RAW_URL.search(text):
            reason = "raw URL"
        elif SOURCE_PATH.search(text):
            reason = "source path"
        elif CODE_IDENTIFIER.search(ALLOWED_PROPER_NOUNS.sub("", text)):
            reason = "code identifier or backticks"
        elif INTERNAL_TERM.search(text):
            reason = "internal implementation name"
        else:
            continue
        problems.append(f"line {number}: {reason} ({text[:60]})")
    if problems:
        fail(
            "release notes must be Chinese and user-facing:\n  "
            + "\n  ".join(problems)
        )


def user_facing_body(body: str) -> str:
    """Translate Keep a Changelog category labels for the in-app dialog."""
    return re.sub(
        r"^(#{2,6})\s+(Added|Changed|Deprecated|Removed|Fixed|Security)\s*$",
        lambda match: f"{match.group(1)} {CATEGORY_HEADINGS[match.group(2).lower()]}",
        body,
        flags=re.MULTILINE | re.IGNORECASE,
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("version")

    check = sub.add_parser("check-tag")
    check.add_argument("tag")

    body = sub.add_parser("release-body")
    body.add_argument("version")
    body.add_argument("--output", type=Path)

    args = parser.parse_args()
    if args.command == "version":
        print(base_version(pubspec_version()))
        return
    if args.command == "check-tag":
        check_tag(args.tag)
        return

    text = changelog_body(args.version)
    validate_release_notes(text)
    text = user_facing_body(text)
    if args.output is None:
        sys.stdout.write(text + "\n")
    else:
        args.output.write_text(text + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
