#!/usr/bin/env python3
"""Сверяет тексты в коде с Localizable.xcstrings: у каждого должен быть перевод на все языки. С ключом --keys печатает список."""
import glob, json, re, sys
LANGS = ["en", "ru", "uk", "zh-Hans", "es", "de", "fr", "sr-Latn"]
keys = set()
for path in glob.glob("build/Build/Intermediates.noindex/Mewshelf.build/Debug/Mewshelf.build/**/*.stringsdata", recursive=True):
    for table in json.load(open(path)).get("tables", {}).values():
        keys |= {item["key"] for item in table}
# Причины ошибок хранятся в базе по-русски и переводятся при показе.
for path in glob.glob("App/Services/*.swift"):
    text = open(path).read()
    for found in re.findall(r'(?:CaptureError\(|linkError = |\.gone\(|case NSURLError[^\n"]*: )"((?:[^"\\]|\\.)*)"', text) + re.findall(r': CaptureError\("((?:[^"\\]|\\.)*)"', text):
        keys.add(re.sub(r"\\\([^)]*\)", "%lld", found))
keys = {k for k in keys if re.search("[а-яА-Я]", k)}
if "--keys" in sys.argv:
    print("\n".join(sorted(keys))); sys.exit()
table = json.load(open("App/Resources/Localizable.xcstrings"))["strings"]
def value(key, lang): return table.get(key, {}).get("localizations", {}).get(lang, {}).get("stringUnit", {}).get("value")
def marks(text): return sorted(re.sub(r"\d+\$", "", m) for m in re.findall(r"%(?:\d+\$)?(?:lld|@)", text))
problems = [f"error: нет перевода [{lang}]: {k}" for k in sorted(keys) for lang in LANGS if not value(k, lang)]
problems += [f"error: не те подстановки [{lang}]: {k}" for k in sorted(keys) for lang in LANGS if value(k, lang) and marks(value(k, lang)) != marks(k)]
problems += [f"warning: лишний текст: {k}" for k in sorted(set(table) - keys)]
print("\n".join(problems) or f"Переводы на месте: {len(keys)} текстов, языков: {len(LANGS)}")
sys.exit(any(p.startswith("error") for p in problems))
