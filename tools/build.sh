#!/usr/bin/env bash
# Reproducible local build: stage assets → import (two passes with the extracted-texture
# fix in between) → tests → export Windows and/or Web.
#
#   tools/build.sh            # everything
#   tools/build.sh web        # web only (1K car textures)
#   tools/build.sh windows    # windows only
set -euo pipefail
cd "$(dirname "$0")/.."
WHAT="${1:-all}"
GODOT="${GODOT:-godot}"
PROFILE=desktop
[ "$WHAT" = "web" ] && PROFILE=web

import_all() {
  python3 tools/assets/stage_assets.py --profile "$PROFILE"
  "$GODOT" --headless --path game --import || true
  if [ "$PROFILE" = "web" ]; then
    python3 tools/assets/fix_extracted_imports.py --max-cars 1024
  else
    python3 tools/assets/fix_extracted_imports.py
  fi
  "$GODOT" --headless --path game --import
}

import_all
"$GODOT" --headless --path game res://tests/TestRunner.tscn

if [ "$WHAT" != "web" ]; then
  mkdir -p build/windows
  "$GODOT" --headless --path game --export-release "Windows Desktop" ../build/windows/Slipstream.exe
  cp CREDITS.md README.md AI_DISCLOSURE.md build/windows/
  echo "Windows: build/windows/Slipstream.exe"
fi
if [ "$WHAT" != "windows" ]; then
  mkdir -p build/web
  "$GODOT" --headless --path game --export-release "Web" ../build/web/index.html
  # the cross-origin-isolation service worker is a plain file next to the page
  cp game/export/coi-serviceworker.js build/web/
  ( cd build/web && zip -qr ../Slipstream-web.zip . )
  echo "Web: build/web/index.html (+ build/Slipstream-web.zip)"
fi
