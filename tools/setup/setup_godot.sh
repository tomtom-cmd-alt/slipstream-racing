#!/usr/bin/env bash
# Reproducible toolchain install: Godot editor + export templates (and the gh CLI).
# Everything lands under $TOOLS_DIR (default ~/.local/tools). Edit GODOT_VERSION if needed.
set -euo pipefail

TOOLS_DIR="${TOOLS_DIR:-$HOME/.local/tools}"
GODOT_VERSION="${GODOT_VERSION:-4.7.2-stable}"
GH_VERSION="${GH_VERSION:-2.108.0}"
mkdir -p "$TOOLS_DIR"
cd "$TOOLS_DIR"

log() { echo "[toolchain] $*"; }

# --- gh CLI -----------------------------------------------------------------
if [ ! -x "$TOOLS_DIR/gh/bin/gh" ]; then
  log "installing gh $GH_VERSION"
  curl -fsSL --retry 3 -o gh.tgz \
    "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_amd64.tar.gz"
  tar xzf gh.tgz && mv "gh_${GH_VERSION}_linux_amd64" gh && rm gh.tgz
fi

# --- Godot editor -----------------------------------------------------------
if [ ! -x "$TOOLS_DIR/godot/godot" ]; then
  log "downloading Godot $GODOT_VERSION linux editor"
  curl -fsSL --retry 3 -o godot_editor.zip \
    "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_linux.x86_64.zip"
  mkdir -p godot && unzip -oq godot_editor.zip -d godot && rm godot_editor.zip
  mv "godot/Godot_v${GODOT_VERSION}_linux.x86_64" godot/godot
  chmod +x godot/godot
fi

# --- Export templates -------------------------------------------------------
TPL_DIR="$HOME/.local/share/godot/export_templates/${GODOT_VERSION%.[-]*}"
TPL_DIR="$HOME/.local/share/godot/export_templates/$(echo "$GODOT_VERSION" | sed 's/-stable$//')"
if [ ! -f "$TPL_DIR/web_nothreads_release.zip" ] && [ ! -f "$TPL_DIR/version.txt" ]; then
  log "downloading export templates"
  curl -fsSL --retry 3 -o templates.tpz \
    "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}/Godot_v${GODOT_VERSION}_export_templates.tpz"
  rm -rf templates && mkdir templates
  unzip -oq templates.tpz -d templates
  mkdir -p "$TPL_DIR"
  cp -r templates/templates/* "$TPL_DIR/"
  rm -rf templates templates.tpz
fi
echo "$GODOT_VERSION" > "$TOOLS_DIR/godot_version.txt"

log "done"
"$TOOLS_DIR/godot/godot" --version
"$TOOLS_DIR/gh/bin/gh" --version | head -1
ls "$TPL_DIR" | head -5
