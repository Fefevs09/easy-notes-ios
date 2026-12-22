#!/usr/bin/env python3
"""
Scan Easy Notes/**/*.swift for user-facing string literals.

Usage:
  python3 scripts/l10n-inventory.py [--json] [--summary] [--keys-only]

Prints one line per occurrence: path:line<TAB>category<TAB>key
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SCAN_ROOT = REPO_ROOT / "Easy Notes"
EXTRA_KEYS_PATH = Path(__file__).resolve().parent / "l10n-extra-keys.json"

EXACT_EXCLUDE: frozenset[str] = frozenset(
    {
        "Date modified (recent first)",
        "Date modified (oldest first)",
        "Date created (recent first)",
        "Date created (oldest first)",
        "Title (A-Z)",
        "Title (Z-A)",
        "Vertical",
        "Horizontal",
        "Date modified",
        "Date created",
        "Title",
    }
)

CORE_DATA_NAMES: frozenset[str] = frozenset(
    {
        "Notebook",
        "Note",
        "Stroke",
        "ShapeObject",
        "EditorImage",
        "TextBlock",
        "EasyNotesModel",
    }
)

LOG_PATTERNS = re.compile(
    r"(print\(|fatalError\(|assert\(|debugPrint\(|NSLog\()",
    re.IGNORECASE,
)

SEARCH_KEYWORDS_BLOCK = re.compile(r"searchKeywords\s*:\s*\[")

# UI / user-facing call sites (line must match at least one)
UI_LINE = re.compile(
    r"""
    \bText\s*\(|
    \bButton\s*\(|
    \bLabel\s*\(|
    \.help\s*\(|
    \.accessibility(?:Label|Hint|Value|Action)\s*\(|
    \bTextField\s*\(|
    \bSecureField\s*\(|
    \bPicker\s*\(|
    \bColorPicker\s*\(|
    \.alert\s*\(|
    \.confirmationDialog\s*\(|
    \.navigationTitle\s*\(|
    \bLocalizedStringKey\s*\(|
    \.title\s*=|
    \.prompt\s*=|
    \.message\s*=|
    \bsubtitle\s*:|
    settingsSection\s*\(|
    \bmessageText\s*=|
    \binformativeText\s*=|
    checkboxWithTitle:|radioButtonWithTitle:|labelWithString:|
    errorDescription|
    displayName|paperName|sectionTitle|
    \bcase\s+[A-Za-z_][A-Za-z0-9_]*\s*=\s*\"|
    dateFormat\s*=|
    sortOption(?:Short|Menu)Label|
    formatPortugueseRelativeDate|formatDate|
    cardAccessibilityLabel|
    pagesCountText|
    TutorialStep|WelcomeStep
    """,
    re.VERBOSE,
)

RETURN_ENUM_UI = re.compile(
    r"case\s+\.[a-zA-Z_]+\s*:\s*return\s+\"",
)

DATE_FORMAT = re.compile(r"dateFormat\s*=\s*\"([^\"]+)\"")

# Non-user-facing technical literals
TECHNICAL = re.compile(
    r"^(#|\.migration-|.*::.*|[%@lldf.\s|]+-|^-wal$|^-shm$|%.1f,%.1f|.*\.uuidString\))",
)


def pick_format_spec(expr: str) -> str:
    e = expr.strip().lower()
    if any(
        tok in e
        for tok in (
            "title",
            "path",
            "name",
            "emoji",
            "folder",
            "notebook",
            "hex",
            "url",
            "string",
            "display",
            "message",
            "paper",
            "style",
            "label",
            "date",
            "reason",
            "typeidentifier",
            "directory",
        )
    ):
        return "%@"
    if any(tok in e for tok in ("double", "float", "opacity", "percent", "width", "contrast")):
        return "%lf"
    return "%lld"


def decode_swift_escapes(ch: str, nxt: str) -> str:
    return {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "0": "\0"}.get(nxt, nxt)


def iter_string_literals(line: str) -> list[tuple[int, str, bool]]:
    """Yield (column, catalog_key, has_interpolation) for each complete quoted literal."""
    results: list[tuple[int, str, bool]] = []
    i = 0
    n = len(line)
    while i < n:
        if line[i] != '"':
            i += 1
            continue
        start = i
        i += 1
        has_interp = False
        parts: list[str] = []
        while i < n:
            ch = line[i]
            if ch == "\\":
                if i + 1 < n and line[i + 1] == "(":
                    has_interp = True
                    depth = 1
                    j = i + 2
                    while j < n and depth:
                        if line[j] == "(":
                            depth += 1
                        elif line[j] == ")":
                            depth -= 1
                        j += 1
                    expr = line[i + 2 : j - 1]
                    parts.append(pick_format_spec(expr))
                    i = j
                    continue
                if i + 1 < n:
                    parts.append(decode_swift_escapes(ch, line[i + 1]))
                    i += 2
                    continue
            if ch == '"':
                key = "".join(parts)
                results.append((start, key, has_interp))
                i += 1
                break
            parts.append(ch)
            i += 1
        else:
            break
    return results


ENUM_CASE_RAW = re.compile(r"\bcase\s+[A-Za-z_][A-Za-z0-9_]*\s*=\s*\"")
USER_MODEL_DIRS = (
    "Easy Notes/Models/",
    "Easy Notes/Services/",
    "Easy Notes/Persistence/",
    "Easy Notes/Views/",
    "Easy Notes/ViewModels/",
    "Easy Notes/ContentView.swift",
)


SF_SYMBOL_NAMES: frozenset[str] = frozenset(
    {
        "angle",
        "checkmark",
        "circle",
        "clock",
        "externaldrive",
        "folder",
        "function",
        "grid",
        "paintpalette",
        "pentagon",
        "rectangle",
        "square",
        "trash",
        "line.diagonal",
        "sidebar.left",
        "sidebar.squares.left",
        "chevron.right",
        "chevron.down",
        "photo",
        "photo.badge.arrow.down",
        "exclamationmark.triangle.fill",
        "checkmark.circle.fill",
    }
)


def looks_like_sf_symbol(text: str) -> bool:
    if text in SF_SYMBOL_NAMES:
        return True
    return "." in text and " " not in text and not any(ord(c) > 127 for c in text)


PRESET_ID = re.compile(r"^preset-\d+$")


def should_exclude(key: str, *, in_search_keywords: bool) -> str | None:
    if in_search_keywords:
        return "settings_search_keywords_l3"
    if key in EXACT_EXCLUDE or key in CORE_DATA_NAMES:
        return "excluded_exact"
    if not key.strip():
        return "empty"
    if key.startswith("easyNotes.") or key.startswith("com.felipevieira."):
        return "userdefaults_key"
    if key.endswith((".swift", ".sqlite", ".pdf", ".png", ".jpg")):
        return "file_name"
    if re.fullmatch(r"[0-9]+([.,][0-9]+)?%?", key):
        return "numeral"
    if TECHNICAL.match(key):
        return "technical"
    if len(key) <= 2 and not any(c.isalpha() for c in key):
        return "symbol"
    if key.startswith("#") and re.match(r"^#[0-9A-Fa-f]{3,8}$", key):
        return "hex_color"
    if PRESET_ID.match(key):
        return "preset_id"
    if key in {"easy notes", "HH:mm", "dd/MM"}:
        return "settings_search_or_format_fragment"
    return None


def active_search_keywords_spans(source: str) -> list[tuple[int, int]]:
    spans: list[tuple[int, int]] = []
    for m in SEARCH_KEYWORDS_BLOCK.finditer(source):
        start = m.end()
        depth = 1
        i = start
        while i < len(source) and depth:
            if source[i] == "[":
                depth += 1
            elif source[i] == "]":
                depth -= 1
            i += 1
        spans.append((m.start(), i))
    return spans


def in_span(offset: int, spans: list[tuple[int, int]]) -> bool:
    return any(a <= offset < b for a, b in spans)


def classify_category(line: str) -> str:
    if "accessibilityLabel" in line:
        return "a11y_label"
    if "accessibilityHint" in line:
        return "a11y_hint"
    if "accessibilityValue" in line:
        return "a11y_value"
    if "accessibilityAction" in line:
        return "a11y_action"
    if ".help(" in line:
        return "help"
    if re.search(r"\bTextField\s*\(", line):
        return "textfield"
    if re.search(r"\bPicker\s*\(", line):
        return "picker"
    if "errorDescription" in line or "LocalizedError" in line:
        return "error"
    if "dateFormat" in line:
        return "date_format"
    if "displayName" in line or RETURN_ENUM_UI.search(line):
        return "display_name"
    if re.search(r"\bText\s*\(", line):
        return "text"
    if re.search(r"\bButton\s*\(", line):
        return "button"
    if re.search(r"\bLabel\s*\(", line):
        return "label"
    return "ui"


def line_is_catalogable(line: str, rel: str) -> bool:
    if RETURN_ENUM_UI.search(line):
        return True
    if ENUM_CASE_RAW.search(line):
        return True
    if any(rel.startswith(prefix) or rel == prefix for prefix in USER_MODEL_DIRS) and 'return "' in line:
        return True
    if "PenPresetColor(" in line and "name:" in line:
        return True
    return bool(UI_LINE.search(line))


def scan_file(path: Path) -> list[dict]:
    rel = path.relative_to(REPO_ROOT).as_posix()
    source = path.read_text(encoding="utf-8")
    lines = source.splitlines()
    kw_spans = active_search_keywords_spans(source)
    hits: list[dict] = []

    # dateFormat literals (may live inside closures)
    for m in DATE_FORMAT.finditer(source):
        fmt = m.group(1)
        line_no = source[: m.start()].count("\n") + 1
        off = m.start(1)
        if should_exclude(fmt, in_search_keywords=in_span(off, kw_spans)):
            continue
        hits.append(
            {
                "file": rel,
                "line": line_no,
                "category": "date_format",
                "key": fmt,
                "interpolated": False,
            }
        )

    line_base = 0
    for line_no, line in enumerate(lines, start=1):
        if line.strip().startswith("//"):
            line_base += len(line) + 1
            continue
        window = "\n".join(lines[max(0, line_no - 3) : line_no])
        if LOG_PATTERNS.search(window):
            line_base += len(line) + 1
            continue
        if not line_is_catalogable(line, rel):
            line_base += len(line) + 1
            continue

        category = classify_category(line)
        for col, key, has_interp in iter_string_literals(line):
            abs_off = line_base + col
            if looks_like_sf_symbol(key):
                continue
            if should_exclude(key, in_search_keywords=in_span(abs_off, kw_spans)):
                continue
            hits.append(
                {
                    "file": rel,
                    "line": line_no,
                    "category": category,
                    "key": key,
                    "interpolated": has_interp,
                }
            )
        line_base += len(line) + 1

    return hits


def load_extra_keys() -> list[dict]:
    if not EXTRA_KEYS_PATH.is_file():
        return []
    data = json.loads(EXTRA_KEYS_PATH.read_text(encoding="utf-8"))
    return data.get("keys", [])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--summary", action="store_true")
    parser.add_argument("--keys-only", action="store_true")
    args = parser.parse_args()

    all_hits: list[dict] = []
    for path in sorted(SCAN_ROOT.rglob("*.swift")):
        all_hits.extend(scan_file(path))

    for extra in load_extra_keys():
        all_hits.append(
            {
                "file": extra.get("file", "scripts/l10n-extra-keys.json"),
                "line": extra.get("line", 0),
                "category": extra.get("category", "synthetic"),
                "key": extra["key"],
                "interpolated": extra.get("interpolated", False),
            }
        )

    # Deduplicate identical file:line:key rows
    seen: set[tuple] = set()
    unique_hits: list[dict] = []
    for h in all_hits:
        t = (h["file"], h["line"], h["key"])
        if t in seen:
            continue
        seen.add(t)
        unique_hits.append(h)

    by_key: dict[str, list[dict]] = defaultdict(list)
    for h in unique_hits:
        by_key[h["key"]].append(h)

    interp_keys = {k for k, hs in by_key.items() if any(h.get("interpolated") for h in hs)}

    if args.json:
        json.dump(unique_hits, sys.stdout, ensure_ascii=False, indent=2)
        print()
        return 0

    if args.summary:
        print(f"occurrences: {len(unique_hits)}")
        print(f"distinct_keys: {len(by_key)}")
        print(f"interpolated_keys: {len(interp_keys)}")
        return 0

    if args.keys_only:
        for key in sorted(by_key):
            print(key)
        return 0

    for h in sorted(unique_hits, key=lambda x: (x["file"], x["line"], x["key"])):
        print(f'{h["file"]}:{h["line"]}\t{h["category"]}\t{h["key"]}')

    print(
        f"\n# distinct keys: {len(by_key)} | interpolated keys: {len(interp_keys)}",
        file=sys.stderr,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())