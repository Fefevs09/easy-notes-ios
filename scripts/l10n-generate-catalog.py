#!/usr/bin/env python3
"""Generate AppStrings.xcstrings from l10n-inventory.py and scripts/l10n-en.json."""
from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
EXTRA_PATH = REPO_ROOT / "scripts" / "l10n-extra-keys.json"
EN_PATH = REPO_ROOT / "scripts" / "l10n-en.json"
CATALOG_PATH = REPO_ROOT / "Easy Notes" / "AppStrings.xcstrings"
TABLE_NAME = "AppStrings"

PLURAL_UNITS = {
    "%lld nota": {
        "en": {"one": "%lld note", "other": "%lld notes"},
        "pt-BR": {"one": "%lld nota", "other": "%lld notas"},
    },
    "%lld traço": {
        "en": {"one": "%lld stroke", "other": "%lld strokes"},
        "pt-BR": {"one": "%lld traço", "other": "%lld traços"},
    },
    "%lld página": {
        "en": {"one": "%lld page", "other": "%lld pages"},
        "pt-BR": {"one": "%lld página", "other": "%lld páginas"},
    },
    "%lld de %lld nota": {
        "en": {"one": "%lld of %lld note", "other": "%lld of %lld notes"},
        "pt-BR": {"one": "%lld de %lld nota", "other": "%lld de %lld notas"},
    },
}


def load_inventory_keys() -> dict[str, dict]:
    raw = subprocess.check_output(
        [sys.executable, str(REPO_ROOT / "scripts" / "l10n-inventory.py"), "--json"],
        cwd=REPO_ROOT,
        text=True,
    )
    hits = json.loads(raw)
    meta: dict[str, dict] = {}
    for h in hits:
        key = h["key"]
        meta.setdefault(
            key,
            {
                "interpolated": bool(h.get("interpolated")),
                "plural": False,
            },
        )
        if h.get("interpolated"):
            meta[key]["interpolated"] = True
    extra = json.loads(EXTRA_PATH.read_text(encoding="utf-8"))
    for item in extra.get("keys", []):
        key = item["key"]
        meta.setdefault(key, {})
        meta[key]["interpolated"] = item.get("interpolated", meta[key].get("interpolated", False))
        if item.get("plural"):
            meta[key]["plural"] = True
    return meta


def format_specifiers(s: str) -> list[str]:
    return re.findall(r"%[@lldf]+", s)


def plural_entry(key: str, lang: str, forms: dict[str, str]) -> dict:
    variations: dict = {"plural": {}}
    for category, value in forms.items():
        variations["plural"][category] = {
            "stringUnit": {"state": "translated", "value": value}
        }
    return {"variations": variations}


def build_catalog(keys_meta: dict[str, dict], en_map: dict[str, str]) -> dict:
    strings: dict = {}
    for key in sorted(keys_meta):
        meta = keys_meta[key]
        if meta.get("plural") and key not in PLURAL_UNITS:
            raise SystemExit(f"Plural key missing PLURAL_UNITS definition: {key!r}")
        if key in PLURAL_UNITS:
            locs = {}
            for lang in ("en", "pt-BR"):
                forms = PLURAL_UNITS[key][lang]
                locs[lang] = plural_entry(key, lang, forms)
            strings[key] = {"localizations": locs}
            continue

        if meta.get("plural"):
            continue

        en_value = en_map.get(key)
        if en_value is None:
            raise SystemExit(f"Missing English translation for key: {key!r}")

        entry: dict = {"localizations": {}}
        entry["localizations"]["en"] = {
            "stringUnit": {"state": "translated", "value": en_value}
        }
        if format_specifiers(key) != format_specifiers(en_value):
            raise SystemExit(
                f"Format specifier mismatch for {key!r}: en={en_value!r}"
            )
        strings[key] = entry

    return {
        "sourceLanguage": "pt-BR",
        "strings": strings,
        "version": "1.0",
    }


def main() -> int:
    keys_meta = load_inventory_keys()
    en_map = json.loads(EN_PATH.read_text(encoding="utf-8"))
    non_plural = {k for k, m in keys_meta.items() if not m.get("plural")}
    missing = non_plural - set(en_map)
    extra = set(en_map) - set(keys_meta)
    if missing:
        raise SystemExit(f"Missing {len(missing)} en translations (first: {sorted(missing)[:5]})")
    if extra:
        print(f"warning: {len(extra)} unused en entries", file=sys.stderr)

    catalog = build_catalog(keys_meta, en_map)
    CATALOG_PATH.parent.mkdir(parents=True, exist_ok=True)
    CATALOG_PATH.write_text(
        json.dumps(catalog, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    plural_count = sum(1 for k in keys_meta if keys_meta[k].get("plural") or k in PLURAL_UNITS)
    interp_count = sum(1 for k in keys_meta if keys_meta[k].get("interpolated"))
    print(
        f"Wrote {CATALOG_PATH} | keys={len(keys_meta)} "
        f"interpolated={interp_count} plural={plural_count} table={TABLE_NAME}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())