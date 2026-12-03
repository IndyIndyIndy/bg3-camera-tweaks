#!/bin/bash
# Build BG3 Mac Camera Tweaks and optionally install it into the shared BG3Mods folder.
#   ./pack.sh            build the dylib
#   ./pack.sh --install  build it and install into ~/Library/Application Support/BG3Mods/BG3MacCameraTweaks/
# The mod's own config.toml (written by the game on first run) lives in that same folder and is
# left untouched; only the dylib + manifest are (re)written. On --install, a former BG3MacZoom
# install folder is migrated (config carried over) and removed so it doesn't double-load.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
DYLIB="$DIR/build/bg3cameratweaks.dylib"

echo "Building bg3cameratweaks.dylib..."
mkdir -p "$DIR/build"
xcrun clang++ -arch arm64 -std=c++17 -O2 -Wall -fobjc-arc -dynamiclib \
    -framework Foundation -framework GameController -framework AppKit -framework CoreGraphics \
    -o "$DYLIB" "$DIR/src/bg3zoom.mm" "$DIR/src/config.cpp"
codesign -s - -f "$DYLIB"
echo "Built: $DYLIB"

if [ "${1:-}" = "--install" ]; then
    HOME_DIR="${BG3MODS_HOME:-$HOME/Library/Application Support/BG3Mods}"
    MODDIR="$HOME_DIR/BG3MacCameraTweaks"
    OLDDIR="$HOME_DIR/BG3MacZoom"
    mkdir -p "$MODDIR"
    # Carry over an existing config from the former BG3MacZoom folder, then retire it.
    if [ -f "$OLDDIR/config.toml" ] && [ ! -f "$MODDIR/config.toml" ]; then
        cp "$OLDDIR/config.toml" "$MODDIR/config.toml"
    fi
    [ -d "$OLDDIR" ] && rm -rf "$OLDDIR"
    cp "$DYLIB" "$MODDIR/bg3cameratweaks.dylib"
    cat > "$MODDIR/mod.toml" <<'EOF'
name  = "BG3 Mac Camera Tweaks"
dylib = "bg3cameratweaks.dylib"
EOF
    echo "Installed: $MODDIR"
fi
