#!/bin/bash
# Build a self-contained bg3zoom.mod package for the BG3 Mod Loader (bundles the dylib + a
# package-relative manifest).
#   ./pack.sh              build ./bg3zoom.mod
#   ./pack.sh --install    build it and drop it into the loader's enabled/ folder
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
DYLIB="$DIR/build/bg3zoom.dylib"

if [ ! -f "$DYLIB" ]; then
    echo "Building bg3zoom.dylib..."
    mkdir -p "$DIR/build"
    xcrun clang++ -arch arm64 -std=c++17 -O2 -Wall -fobjc-arc -dynamiclib \
        -framework Foundation -o "$DYLIB" "$DIR/src/bg3zoom.mm" "$DIR/src/config.cpp"
    codesign -s - -f "$DYLIB"
fi

STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT
cp "$DYLIB" "$STAGE/bg3zoom.dylib"
cat > "$STAGE/mod.toml" <<'EOF'
name  = "BG3 Mac Zoom"
dylib = "bg3zoom.dylib"
EOF

OUT="$DIR/bg3zoom.mod"; rm -f "$OUT"
( cd "$STAGE" && zip -jq "$OUT" mod.toml bg3zoom.dylib )
echo "Packed: $OUT"

if [ "${1:-}" = "--install" ]; then
    EN="${BG3MODS_HOME:-$HOME/Library/Application Support/BG3Mods}/enabled"
    mkdir -p "$EN"
    cp "$OUT" "$EN/"
    echo "Installed: $EN/$(basename "$OUT")"
fi
