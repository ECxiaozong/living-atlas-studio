#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Tools/校验文案.py
swift build -c release -j 6
products="$(swift build -c release --show-bin-path)"
app="$PWD/dist/Living Atlas.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
mkdir -p "$app/Contents/Helpers"
SIGN_ID="${LIVING_ATLAS_SIGN_IDENTITY:--}"
install -m 0755 "$products/atlas" "$app/Contents/Helpers/atlas"
codesign --force --sign "$SIGN_ID" "$app/Contents/Helpers/atlas"
cp "$products/LivingAtlas" "$app/Contents/MacOS/LivingAtlas"
for bundle in "$products"/*.bundle; do
    dest="$app/Contents/Resources/$(basename "$bundle")"
    mkdir -p "$dest"
    rsync -a --delete "$bundle/" "$dest/"
done
icons="$(mktemp -d)/LivingAtlas.iconset"
mkdir -p "$icons"
for points in 16 32 128 256 512; do
    sourceIcon="../../03_设计原型/品牌与Logo/开发资源/AppIcon.appiconset/icon-$points"
    cp "$sourceIcon@1x.png" "$icons/icon_${points}x${points}.png"
    cp "$sourceIcon@2x.png" "$icons/icon_${points}x${points}@2x.png"
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/LivingAtlas.icns"
rm -r "$(dirname "$icons")"
install -m 0644 .build/checkouts/GRDB.swift/LICENSE "$app/Contents/Resources/GRDB-LICENSE.txt"
for skill in living-atlas-board living-atlas-lecture; do
    dest="$app/Contents/Resources/Skills/$skill"
    [[ -f "Resources/Skills/$skill/SKILL.md" && ! -L "$dest" ]]
    mkdir -p "$dest"
    rsync -a --delete "Resources/Skills/$skill/" "$dest/"
    cmp "Resources/Skills/$skill/SKILL.md" "$dest/SKILL.md"
done
# macOS reads the main app's language list when offering per-app languages.
python3 - "$app" <<'PYTHON'
import json
import os
import plistlib
import subprocess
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
# Local network privacy prompts read the main bundle, outside SwiftPM resource bundles.
for language in languages:
    table = catalog / f"{language}.lproj/Localizable.strings"
    strings = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", "--", table]))
    key = "NSLocalNetworkUsageDescription"
    localized = contents / "Resources" / f"{language}.lproj"
    localized.mkdir(exist_ok=True)
    (localized / "InfoPlist.strings").write_bytes(plistlib.dumps({key: strings["lan.networkUsage"]}))
    if language == development:
        info[key] = strings["lan.networkUsage"]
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
