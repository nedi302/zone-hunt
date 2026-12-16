#!/usr/bin/env python3
"""Generate iOS Localizable.strings files from the Android translations.

The Android app stores its strings in app/src/main/res/values*/strings.xml.
This script converts those resources (including Android escape sequences and
printf placeholders) into Apple .strings files so both platforms share the
same wording for English, German, Spanish and French.
"""

from __future__ import annotations

import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ANDROID_RES = ROOT / "app" / "src" / "main" / "res"
IOS_RES = ROOT / "ios" / "ZoneHunt" / "Resources"

LOCALES = {
    "en": "values",
    "de": "values-de",
    "es": "values-es",
    "fr": "values-fr",
}

# iOS-only keys that do not exist in the Android resources.
EXTRA = {
    "en": {
        "error_name_required": "Please enter a player name.",
        "error_code_invalid": "Enter the 4-digit lobby code.",
        "error_connection": "Connection to the game server failed. Check your internet and try again.",
        "error_lobby_not_found": "No lobby found for this code. Check the code and try again.",
        "status_connecting": "Connecting…",
    },
    "de": {
        "error_name_required": "Bitte gib einen Spielernamen ein.",
        "error_code_invalid": "Gib den 4-stelligen Lobby-Code ein.",
        "error_connection": "Verbindung zum Spielserver fehlgeschlagen. Prüfe dein Internet und versuche es erneut.",
        "error_lobby_not_found": "Keine Lobby mit diesem Code gefunden. Prüfe den Code und versuche es erneut.",
        "status_connecting": "Verbinde…",
    },
    "es": {
        "error_name_required": "Introduce un nombre de jugador.",
        "error_code_invalid": "Introduce el código de lobby de 4 dígitos.",
        "error_connection": "No se pudo conectar al servidor. Comprueba tu internet e inténtalo de nuevo.",
        "error_lobby_not_found": "No se encontró ninguna lobby con ese código. Compruébalo e inténtalo de nuevo.",
        "status_connecting": "Conectando…",
    },
    "fr": {
        "error_name_required": "Saisis un nom de joueur.",
        "error_code_invalid": "Saisis le code de lobby à 4 chiffres.",
        "error_connection": "Connexion au serveur impossible. Vérifie ta connexion internet et réessaie.",
        "error_lobby_not_found": "Aucun lobby trouvé pour ce code. Vérifie le code et réessaie.",
        "status_connecting": "Connexion…",
    },
}


def parse_strings(path: Path) -> dict[str, str]:
    if not path.exists():
        return {}
    tree = ET.parse(path)
    result: dict[str, str] = {}
    for node in tree.getroot().findall("string"):
        name = node.get("name")
        if not name:
            continue
        # XML entities are decoded by ElementTree; the text can be empty.
        raw = "".join(node.itertext())
        if len(raw) >= 2 and raw.startswith('"') and raw.endswith('"'):
            raw = raw[1:-1]
        result[name] = convert_android_escapes(raw)
    return result


def convert_android_escapes(value: str) -> str:
    out: list[str] = []
    i = 0
    while i < len(value):
        ch = value[i]
        if ch != "\\" or i + 1 >= len(value):
            out.append(ch)
            i += 1
            continue
        nxt = value[i + 1]
        if nxt in ("'", "@", "?"):
            out.append(nxt)
        elif nxt == '"':
            out.append('\\"')
        elif nxt in ("n", "t", "r"):
            out.append("\\" + nxt)
        elif nxt == "\\":
            out.append("\\\\")
        else:
            out.append(nxt)
        i += 2
    text = "".join(out)
    # Android uses %s for Java strings; Apple needs %@ for Objective-C objects.
    text = re.sub(r"%(\d+\$)?s", lambda m: "%" + (m.group(1) or "") + "@", text)
    # A .strings file cannot contain raw line breaks inside a quoted value.
    text = text.replace("\r\n", "\\n").replace("\n", "\\n").replace("\r", "\\n")
    return text


def quote(value: str) -> str:
    return '"' + value + '"'


def main() -> int:
    english = parse_strings(ANDROID_RES / "values" / "strings.xml")
    if not english:
        print("error: no English Android strings found", file=sys.stderr)
        return 1

    for locale, folder in LOCALES.items():
        translated = parse_strings(ANDROID_RES / folder / "strings.xml")
        merged: dict[str, str] = {}
        for key, value in english.items():
            candidate = translated.get(key, "").strip()
            merged[key] = candidate if candidate else value
        for key, value in EXTRA[locale].items():
            merged[key] = convert_android_escapes(value)

        target = IOS_RES / f"{locale}.lproj" / "Localizable.strings"
        target.parent.mkdir(parents=True, exist_ok=True)
        lines = [
            f"/* Zone Hunt {locale} strings. Generated from the Android resources. */",
            "",
        ]
        for key in sorted(merged):
            lines.append(f"{quote(key)} = {quote(merged[key])};")
        target.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"wrote {target.relative_to(ROOT)} ({len(merged)} keys)")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
