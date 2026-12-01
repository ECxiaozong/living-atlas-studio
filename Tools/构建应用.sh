#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Tools/校验文案.py
swift build -c release -j 6
products="$(swift build -c release --show-bin-path)"
app="$PWD/dist/Living Atlas.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers"
SIGN_ID="${LIVING_ATLAS_SIGN_IDENTITY:--}"
install -m 0755 "$products/atlas" "$app/Contents/Helpers/atlas"
codesign --force --sign "$SIGN_ID" "$app/Contents/Helpers/atlas"
cp "$products/LivingAtlas" "$app/Contents/MacOS/LivingAtlas"
for bundle in "$products"/*.bundle; do
    dest="$app/Contents/Resources/$(basename "$bundle")"
    mkdir -p "$dest"
    rsync -a --delete "$bundle/" "$dest/"
done
install -m 0644 Tools/LivingAtlas.icns "$app/Contents/Resources/LivingAtlas.icns"
install -m 0644 .build/checkouts/GRDB.swift/LICENSE "$app/Contents/Resources/GRDB-LICENSE.txt"
install -d "$app/Contents/Resources/Skills/living-atlas-board"
install -m 0644 Resources/Skills/living-atlas-board/SKILL.md "$app/Contents/Resources/Skills/living-atlas-board/SKILL.md"
python3 - "$app" <<'PYTHON'
import os
import plistlib
import sys
from pathlib import Path

contents = Path(sys.argv[1]) / "Contents"
catalog = contents / "Resources/LivingAtlasMac_LivingAtlas.bundle/Contents/Resources"
with Path("Tools/Info.plist").open("rb") as stream:
    info = plistlib.load(stream)
if os.environ.get("LIVING_ATLAS_VERSION"):
    info["CFBundleShortVersionString"] = os.environ["LIVING_ATLAS_VERSION"]
if os.environ.get("LIVING_ATLAS_BUILD"):
    info["CFBundleVersion"] = os.environ["LIVING_ATLAS_BUILD"]
languages = {path.stem for path in catalog.glob("*.lproj")}
development = info["CFBundleDevelopmentRegion"]
if not {development, "en"} <= languages:
    sys.exit(f"Missing packaged localization in {catalog}: {sorted(languages)}")
info["CFBundleLocalizations"] = [development, *sorted(languages - {development})]
with (contents / "Info.plist").open("wb") as stream:
    plistlib.dump(info, stream)
PYTHON
codesign --force --sign "$SIGN_ID" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
for language in zh-Hans en; do
    "$app/Contents/MacOS/LivingAtlas" --verify-localizations "$language" -AppleLanguages "($language)"
done
printf '%s\n' "$app"
