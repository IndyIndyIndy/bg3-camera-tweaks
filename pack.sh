#!/bin/bash
# Install BG3 Mac Zoom into the BG3 Mod Loader.
#   ./pack.sh            build the dylib
#   ./pack.sh --install  build it and install into ~/Library/Application Support/BG3Mods/BG3MacZoom/
# The mod's own config.toml (written by the game on first run) lives in that same folder and is
# left untouched; only the dylib + manifest are (re)written.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
DYLIB="$DIR/build/bg3zoom.dylib"

if [ ! -f "$DYLIB" ]; then
    echo "Building bg3zoom.dylib..."
    mkdir -p "$DIR/build"
    xcrun clang++ -arch arm64 -std=c++17 -O2 -Wall -fobjc-arc -dynamiclib \
        -framework Foundation -framework GameController \
        -o "$DYLIB" "$DIR/src/bg3zoom.mm" "$DIR/src/config.cpp"
    codesign -s - -f "$DYLIB"
fi
echo "Built: $DYLIB"

if [ "${1:-}" = "--install" ]; then
    MODDIR="${BG3MODS_HOME:-$HOME/Library/Application Support/BG3Mods}/BG3MacZoom"
    mkdir -p "$MODDIR"
    cp "$DYLIB" "$MODDIR/bg3zoom.dylib"
    cat > "$MODDIR/mod.toml" <<'EOF'
name  = "BG3 Mac Zoom"
dylib = "bg3zoom.dylib"
EOF
    echo "Installed: $MODDIR"
fi
