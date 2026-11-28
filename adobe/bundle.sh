#!/bin/bash
# Assemble the After Effects / Premiere .plugin bundle from the cargo build.
#
#   ./bundle.sh            debug build, native arch
#   ./bundle.sh release    universal (arm64 + x86_64), what ships
#
# The bundle layout and the eFKT/FXTC markers are what MediaCore requires;
# the .rsrc is the PiPL that build.rs generates during the cargo build.
set -euo pipefail
cd "$(dirname "$0")"

PROFILE="${1:-debug}"
NAME="LumaKey"
BIN_LIB="liblumakey_adobe.dylib"
BIN_RSRC="lumakey-adobe.rsrc"
TARGET="${CARGO_TARGET_DIR:-target}"

if [ "$PROFILE" = "release" ]; then
    rustup target add aarch64-apple-darwin x86_64-apple-darwin >/dev/null 2>&1 || true
    cargo build --release --target aarch64-apple-darwin
    cargo build --release --target x86_64-apple-darwin
else
    cargo build
fi

# The PiPL. pipl's build script writes it to OUT_DIR/../../../<crate>.rsrc, which
# is <target>/<triple>/release/ only for as long as cargo keeps OUT_DIR exactly
# three levels down. The CI runner's newer cargo stopped doing that on
# 2026-11-28 (v1.3.7's first build: the build passed, then cp found no .rsrc):
# OUT_DIR went one level deeper and the PiPL landed in
# <target>/<triple>/release/build/. Cargo 1.98 on the Mac still used the old
# place. So look for it rather than assume the path, and
# say what happened if it is nowhere.
find_rsrc() {
    local f
    f="$(find "$1" -maxdepth 4 -name "$BIN_RSRC" -type f -print 2>/dev/null | head -1)"
    if [ -z "$f" ]; then
        # Anywhere under the target dir, as long as the content is a PiPL: the
        # file is identical for both triples.
        f="$(find "$TARGET" -name "$BIN_RSRC" -type f -print 2>/dev/null | head -1)"
    fi
    if [ -z "$f" ]; then
        echo "no $BIN_RSRC anywhere under $TARGET ($(cargo --version)): pipl writes" >&2
        echo "it at OUT_DIR/../../../. Every .rsrc there:" >&2
        find "$TARGET" -name '*.rsrc' >&2
        exit 1
    fi
    echo "PiPL: $f" >&2
    echo "$f"
}

OUT="$TARGET/$PROFILE/$NAME.plugin"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

printf 'eFKTFXTC' > "$OUT/Contents/PkgInfo"
/usr/libexec/PlistBuddy -c 'add CFBundlePackageType string eFKT' "$OUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'add CFBundleSignature string FXTC' "$OUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'add CFBundleIdentifier string com.stoatworks.lumakey.adobe' "$OUT/Contents/Info.plist"

if [ "$PROFILE" = "release" ]; then
    # Either target's PiPL will do: build.rs declares both Mac entry points.
    cp "$(find_rsrc "$TARGET/x86_64-apple-darwin/release")" "$OUT/Contents/Resources/$NAME.rsrc"
    lipo "$TARGET/aarch64-apple-darwin/release/$BIN_LIB" \
         "$TARGET/x86_64-apple-darwin/release/$BIN_LIB" \
         -create -output "$OUT/Contents/MacOS/$NAME"
else
    cp "$(find_rsrc "$TARGET/$PROFILE")" "$OUT/Contents/Resources/$NAME.rsrc"
    cp "$TARGET/$PROFILE/$BIN_LIB" "$OUT/Contents/MacOS/$NAME"
fi

# Ad-hoc by default; a real identity can be supplied as SIGN_IDENTITY.
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$OUT"

echo "built $OUT"
