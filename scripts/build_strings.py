#!/usr/bin/env python3
"""Builds Localizable.xcstrings and InfoPlist.xcstrings from the keys Xcode extracted
during the last build (*.stringsdata) and the German translations in de.py."""
import glob, json, os, sys, plistlib
here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
from de import DE, INFOPLIST_DE
root = os.path.dirname(here)
keys = set()
for f in glob.glob(os.path.join(root, 'build/dd/**/*.stringsdata'), recursive=True):
    for t, entries in json.load(open(f)).get('tables', {}).items():
        if t == 'Localizable':
            keys.update(e['key'] for e in entries)
missing = sorted(k for k in keys if k not in DE and any(c.isalpha() for c in k))
if missing:
    print("MISSING TRANSLATIONS:"); [print("  ", repr(k)) for k in missing]
strings = {}
for k in sorted(keys):
    if not any(c.isalpha() for c in k):
        strings[k] = {"shouldTranslate": False}
        continue
    entry = {}
    if k in DE:
        entry["localizations"] = {"de": {"stringUnit": {"state": "translated", "value": DE[k]}}}
    strings[k] = entry
json.dump({"sourceLanguage": "en", "strings": strings, "version": "1.0"}, open(os.path.join(root, 'Voce/Resources/Localizable.xcstrings'), 'w'), ensure_ascii=False, indent=2)
info = plistlib.load(open(os.path.join(root, 'Voce/Resources/Info.plist'), 'rb'))
istrings = {}
for k, de in INFOPLIST_DE.items():
    istrings[k] = {"localizations": {"en": {"stringUnit": {"state": "translated", "value": info[k]}}, "de": {"stringUnit": {"state": "translated", "value": de}}}}
json.dump({"sourceLanguage": "en", "strings": istrings, "version": "1.0"}, open(os.path.join(root, 'Voce/Resources/InfoPlist.xcstrings'), 'w'), ensure_ascii=False, indent=2)
print(f"{len(strings)} strings, {len(missing)} missing")
