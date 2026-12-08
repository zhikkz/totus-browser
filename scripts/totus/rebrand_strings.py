#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""Replaces the Firefox and Mozilla names in user-visible strings with Totus.

Only values are changed, never keys, comments or code identifiers:
- `"key" = "value";` lines of every .strings file under firefox-ios/
- <string> elements of every .stringsdict file under firefox-ios/
- the `value:` argument of MZLocalizedString in firefox-ios/Shared/Strings.swift

Brand names inside URLs and domains (support.mozilla.org, firefox.com/pair) are
left alone: they only appear in features Totus hides. The fox emoji is removed.

Usage:
  rebrand_strings.py           rewrite the files
  rebrand_strings.py --check   list remaining brand names in values, exit 1 if any
"""

import re
import sys
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "firefox-ios"
EXCLUDED_DIRS = {"firefox-ios-tests"}
NEW_NAME = "Totus"

LATIN = [
    (re.compile(r"Firefo(?:x|ks|ĉ)|Firefo(?![a-zA-Z])"), NEW_NAME),
    (re.compile(r"FIREFOX"), NEW_NAME.upper()),
    (re.compile(r"Mozill[a-z]*"), NEW_NAME),
    (re.compile(r"MOZILLA"), NEW_NAME.upper()),
    (re.compile(r"(?<![./@:\w-])(?:firefox|mozilla)(?![.\w/@:-])"), NEW_NAME),
]

# Transliterations found in the shipped locales. Scripts that inflect by suffix
# consume the rest of the word; CJK and Korean keep their particles.
TRANSLITERATIONS_WITH_SUFFIX = [
    "فايرفوكس", "فَيَرفُكس", "فایرفاکس", "فائرفاکس", "فائر فاکس", "موزيلا", "موزیلا",
    "ফায়ারফক্স", "মোজিলা", "মজিলা",
    "ફાયરફોક્સ", "મોઝિલા",
    "फ़ायरफ़ॉक्स", "फायरफॉक्स", "फ़ायरफ़ाक्स", "मोज़िला", "मोजिला",
    "ಫೈರ್\u200cಫಾಕ್ಸ", "ಫೈರ್ಫಾಕ್ಸ", "ಮೊಜಿಲ್ಲಾ",
    "ഫയർ\u200cഫോക്സ", "ഫയർഫോക്സ", "ഫയര്\u200dഫോക്സ", "ഫയര്\u200cഫോക്സ", "മോസില്ല",
    "ଫାୟାରଫକ୍ସ", "ମୋଜିଲା",
    "ਫਾਇਰਫਾਕਸ", "ਮੋਜ਼ਿਲਾ", "ਮੋਜ਼ੀਲਾ",
    "ෆයර්ෆොක්ස", "මොසිල්ලා",
    "பயர்பாஃச", "பயர்பாக்ஸ", "பயர்பாக்ச", "ஃபயர்பாக்ஸ", "மொசில்லா",
    "ఫైర్\u200cఫాక్స", "ఫైర్ఫాక్స", "మొజిల్లా",
    "ⴼⴰⵢⵔⴼⵓⴽⵙ", "ⵎⵓⵣⵉⵍⵍⴰ",
    "မီးမြေခွေး", "မော်ဇီလာ",
    "ᱢᱚᱡᱤᱞᱟ",
    "ไฟร์ฟอกซ์", "มอซิลลา",
    "Файрфокс", "Фаерфокс", "Мозилла",
    "פיירפוקס", "מוזילה",
]
TRANSLITERATIONS_WHOLE = ["ファイアフォックス", "モジラ", "파이어폭스", "모질라", "火狐"]
WORD_TAIL = r"[^\s!-~　-〿＀-￯،؛؟。、]*"

TRANSLITERATIONS_WITH_SUFFIX = sorted({
    unicodedata.normalize(form, stem) for stem in TRANSLITERATIONS_WITH_SUFFIX for form in ("NFC", "NFD")
}, key=len, reverse=True)

TRANSLITERATED = [
    (re.compile("(?:%s)%s" % ("|".join(map(re.escape, TRANSLITERATIONS_WITH_SUFFIX)), WORD_TAIL)), NEW_NAME),
    (re.compile("|".join(map(re.escape, TRANSLITERATIONS_WHOLE))), NEW_NAME),
]
FOX_EMOJI = re.compile("\U0001F98A\\s?")
REMAINING = re.compile(r"(?i)firefo|mozill|\U0001F98A|" + "|".join(
    map(re.escape, TRANSLITERATIONS_WITH_SUFFIX + TRANSLITERATIONS_WHOLE)))
URLISH = re.compile(r"(?i)[\w.-]*(?:firefox|mozilla)[\w-]*\.(?:com|org|net|social|github\.io)[^\s\"]*|"
                    r"[\w.-]+\.(?:mozilla|firefox)\.(?:com|org|net)[^\s\"]*|mzl\.la[^\s\"]*")

LITERAL = r'"((?:[^"\\\n]|\\.)*)"'
# Keys may be quoted or bare (NSCameraUsageDescription = "..."); values may span lines.
STRINGS_LINE = re.compile(r'^(\s*(?:' + LITERAL + r'|[A-Za-z_][\w.-]*)\s*=\s*")((?:[^"\\]|\\.)*)("\s*;)', re.M)
STRINGSDICT_VALUE = re.compile(r"(<string>)([^<]*)(</string>)")
SWIFT_VALUE = re.compile(r"(MZLocalizedString\(\s*key:\s*" + LITERAL + r",\s*tableName:\s*(?:" + LITERAL +
                         r"|nil),\s*value:\s*\")((?:[^\"\\\n]|\\.)*)(\")")


def rebrand(value):
    protected = {}

    def protect(match):
        token = f"\x00{len(protected)}\x00"
        protected[token] = match.group(0)
        return token

    text = URLISH.sub(protect, value)
    for pattern, replacement in LATIN + TRANSLITERATED:
        text = pattern.sub(replacement, text)
    text = FOX_EMOJI.sub("", text)
    for token, original in protected.items():
        text = text.replace(token, original)
    return text


def remaining(value):
    return REMAINING.search(URLISH.sub("", value)) is not None


def files():
    for pattern in ("*.strings", "*.stringsdict"):
        for path in sorted(APP.rglob(pattern)):
            if not EXCLUDED_DIRS.intersection(path.relative_to(APP).parts):
                yield path
    yield APP / "Shared/Strings.swift"


def process(path, check):
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".strings":
        pattern, value_group = STRINGS_LINE, 3
    elif path.suffix == ".stringsdict":
        pattern, value_group = STRINGSDICT_VALUE, 2
    else:
        pattern, value_group = SWIFT_VALUE, 4
    findings = []

    def replace(match):
        value = match.group(value_group)
        if check:
            if remaining(value):
                findings.append(value)
            return match.group(0)
        new_value = rebrand(value)
        start, end = match.span(value_group)
        offset = match.start(0)
        return match.group(0)[:start - offset] + new_value + match.group(0)[end - offset:]

    new_text = pattern.sub(replace, text)
    if not check and new_text != text:
        path.write_text(new_text, encoding="utf-8")
        return 1, findings
    return 0, findings


def main():
    check = "--check" in sys.argv
    changed = 0
    leftovers = []
    for path in files():
        did_change, findings = process(path, check)
        changed += did_change
        leftovers += [(path, value) for value in findings]
    if check:
        for path, value in leftovers:
            print(f"{path.relative_to(ROOT)}: {value}")
        print(f"{len(leftovers)} values still contain a brand name", file=sys.stderr)
        return 1 if leftovers else 0
    print(f"rewrote {changed} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
