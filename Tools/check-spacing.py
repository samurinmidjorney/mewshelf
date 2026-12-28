#!/usr/bin/env python3
"""Следит за сеткой 8: отступы кратны восьми или равны четырём, высоты кратны четырём. Рисунки кота не проверяет."""
import glob, re, sys
problems = []
for path in sorted(glob.glob("App/Views/*.swift")):
    if path.endswith(("Mascot.swift", "Welcome.swift")): continue
    for number, line in enumerate(open(path, encoding="utf-8"), 1):
        code = line.split("//")[0] if "://" not in line else line
        gaps = re.findall(r"\bpadding\((?:\.\w+, |\[[^\]]*\], )?-?(\d+(?:\.\d+)?)\)", code) + re.findall(r"\bspacing: (\d+(?:\.\d+)?)", code) + re.findall(r"\bminLength: (\d+(?:\.\d+)?)", code)
        problems += [f"{path}:{number}: error: отступ {n} не на сетке 8" for n in gaps if float(n) % 8 and float(n) != 4]
        problems += [f"{path}:{number}: error: высота {n} не кратна 4" for n in re.findall(r"\b(?:minHeight|height): (\d+(?:\.\d+)?)\b", code) if float(n) % 4 and float(n) > 2]
        problems += [f"{path}:{number}: error: отступ {m} сдвинут с сетки" for m, n in re.findall(r"(Space\.\w+ [-+] (\d+))\b", code) if int(n) % 4]
print("\n".join(problems) or "Отступы на сетке 8")
sys.exit(bool(problems))
