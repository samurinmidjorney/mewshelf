#!/bin/sh
# Packs the extension for the Chrome Web Store into build/Mewshelf-extension-<version>.zip.
set -e
cd "$(dirname "$0")/.."
mkdir -p build
python3 -I - <<'PY'
import json, pathlib, re, zipfile
source = pathlib.Path("ChromeExtension")
manifest = json.loads((source / "manifest.json").read_text("utf-8"))
version = re.search(r"MARKETING_VERSION: *\"?([0-9.]+)", pathlib.Path("project.yml").read_text("utf-8")).group(1)
assert manifest["version"] == version, f"The extension is {manifest['version']}, the app is {version}"
# The store signs the extension with a key of its own and rejects ours.
del manifest["key"]
# The card uses light-dark(), action.openPopup() and dynamic addresses. Older browsers have none of them.
manifest["minimum_chrome_version"] = "130"
target = pathlib.Path(f"build/Mewshelf-extension-{version}.zip")
with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as pack:
    for file in sorted(source.rglob("*")):
        if file.is_dir() or file.name.startswith("."): continue
        data = json.dumps(manifest, ensure_ascii=False, indent=2).encode() if file.name == "manifest.json" else file.read_bytes()
        # A fixed date: the same source always gives the same file.
        pack.writestr(zipfile.ZipInfo(file.relative_to(source).as_posix(), (2026, 1, 1, 0, 0, 0)), data, zipfile.ZIP_DEFLATED)
print(target)
PY
