"""Xcode builds an app with missing translations without a word, so check them here."""

import json
import plistlib
import re
import unicodedata
from pathlib import Path

SOURCES = Path(__file__).parents[1] / "Sources"
RESOURCES = SOURCES / "Resources"
TEXT = re.compile(r'String\(\s*localized:\s*"((?:[^"\\]|\\.)*)"')
# An interpolated string becomes %@ in the key of the catalog.
INTERPOLATION = re.compile(r"\\\((?:[^()]|\([^()]*\))*\)")


def has_russian(text: str) -> bool:
    return any("CYRILLIC" in unicodedata.name(char, "") for char in text)


def russian(catalog: str) -> dict[str, str]:
    entries = json.loads((RESOURCES / catalog).read_bytes())["strings"]
    return {
        key: entry["localizations"]["ru"]["stringUnit"]["value"]
        for key, entry in entries.items()
    }


def test_every_interface_text_is_translated() -> None:
    code = "".join(path.read_text("utf-8") for path in SOURCES.rglob("*.swift"))
    translations = russian("Localizable.xcstrings")
    assert translations.keys() == {
        INTERPOLATION.sub("%@", text) for text in TEXT.findall(code)
    }
    for key, text in translations.items():
        assert has_russian(text), key
        assert text.count("%@") == key.count("%@"), key


def test_permission_requests_are_translated() -> None:
    info = plistlib.loads((RESOURCES / "Info.plist").read_bytes())
    requests = {key for key in info if key.endswith("UsageDescription")}
    assert russian("InfoPlist.xcstrings").keys() == requests


def test_info_plist_lists_every_language() -> None:
    # English texts are the keys, so the app has no folder for English. macOS 27 counts
    # it as a language of the app anyway. The list makes sure older versions do too.
    catalog = json.loads((RESOURCES / "Localizable.xcstrings").read_bytes())
    translations = {
        language
        for entry in catalog["strings"].values()
        for language in entry["localizations"]
    }
    info = plistlib.loads((RESOURCES / "Info.plist").read_bytes())
    languages = [catalog["sourceLanguage"], *sorted(translations)]
    assert info["CFBundleLocalizations"] == languages


def test_russian_texts_live_only_in_the_catalogs() -> None:
    code = {path.name: path.read_text("utf-8") for path in SOURCES.rglob("*.swift")}
    assert not [name for name, text in code.items() if has_russian(text)]
