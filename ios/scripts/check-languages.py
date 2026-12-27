#!/usr/bin/env python3
"""Checks that every text of the app has Tamil and Sinhala.

    xcodebuild build -project LensDM.xcodeproj -scheme LensDM \\
        -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build
    scripts/check-languages.py build

The compiler lists the texts it finds. Each one needs both languages in
Localizable.xcstrings, or "shouldTranslate": false if only the sample data
shows it.
"""
import json, pathlib, re, sys

resources = pathlib.Path(__file__).parent.parent / "LensDM/Resources"
problems = []


def placeholders(text):
    return sorted(re.sub(r"\d\$", "", p) for p in re.findall(r"%(?:\d\$)?(?:lld|@|%)", text))


def catalog(name):
    strings = json.loads((resources / name).read_text())["strings"]
    for key, entry in strings.items():
        if entry.get("shouldTranslate") is False:
            continue
        for language in ("ta", "si"):
            text = entry.get("localizations", {}).get(language, {}).get("stringUnit", {}).get("value", "")
            if not text.strip():
                problems.append(f"{name}: no {language} for {key!r}")
            elif name != "InfoPlist.xcstrings" and placeholders(text) != placeholders(key):
                problems.append(f"{name}: other placeholders in {language} for {key!r}")
    return strings


texts = catalog("Localizable.xcstrings")
catalog("Words.xcstrings")
catalog("InfoPlist.xcstrings")
# English with the horoscope words in Tamil and Sinhala. A key that was changed
# elsewhere would silently show plain English.
multilingual = json.loads((resources / "Multilingual.xcstrings").read_text())["strings"]
words = json.loads((resources / "Words.xcstrings").read_text())["strings"]
for key, entry in multilingual.items():
    text = entry["localizations"]["en"]["stringUnit"]["value"]
    if key not in texts and key not in words:
        problems.append(f"Multilingual.xcstrings: {key!r} is not a text of the app")
    elif placeholders(text) != placeholders(key):
        problems.append(f"Multilingual.xcstrings: other placeholders for {key!r}")

found = {}
if len(sys.argv) != 2:
    sys.exit(__doc__)
for file in pathlib.Path(sys.argv[1]).glob("Build/Intermediates.noindex/LensDM.build/*/LensDM.build/**/*.stringsdata"):
    data = json.loads(file.read_text())
    for entry in data.get("tables", {}).get("Localizable", []):
        found[entry["key"]] = f"{pathlib.Path(data['source']).name}:{entry['location']['startingLine']}"
if not found:
    sys.exit("no build found there")
problems += [f"{place}: {key!r} is not in Localizable.xcstrings" for key, place in found.items() if key not in texts]

print("\n".join(sorted(problems)) or f"{len(texts)} texts are fine")
sys.exit(bool(problems))
