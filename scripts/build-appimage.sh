#!/usr/bin/env bash
#
# Build a Linux AppImage for Bearby.
#
# Usage:
#   ./scripts/build-appimage.sh
#
# Environment overrides:
#   ARCH=x86_64                     Target architecture (x86_64 or aarch64)
#   DIST_DIR=/path                  Where the .AppImage is written (default: ./dist)
#   BUILD_ROOT=/path                Working directory (default: ./build/appimage)
#   BEARBY_APPIMAGE_TOOLS=/path     Tool cache (default: ~/.cache/bearby-appimage-tools)
#   LINUXDEPLOY=/path               Use a specific linuxdeploy binary
#   LINUXDEPLOY_PLUGIN_APPIMAGE=... Use a specific appimage output plugin
#   LINUXDEPLOY_PLUGIN_GTK=...      Use a specific GTK plugin script
#   SKIP_FLUTTER_BUILD=1            Reuse the existing Flutter release bundle
#   BEARBY_SMOKE_TEST=1             Launch the resulting AppImage for 15 seconds
#
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="Bearby"
APP_ID="com.bearby.wallet"
BINARY_NAME="bearby"

DIST_DIR="${DIST_DIR:-$ROOT/dist}"
BUILD_ROOT="${BUILD_ROOT:-$ROOT/build/appimage}"
APPDIR="$BUILD_ROOT/AppDir"
TOOLS_DIR="${BEARBY_APPIMAGE_TOOLS:-${XDG_CACHE_HOME:-$HOME/.cache}/bearby-appimage-tools}"
TOOL_BIN="$BUILD_ROOT/tool-bin"

ARCH="${ARCH:-$(uname -m)}"
case "$ARCH" in
    x86_64|amd64)
        ARCH="x86_64"
        FLUTTER_ARCH="x64"
        ;;
    aarch64|arm64)
        ARCH="aarch64"
        FLUTTER_ARCH="arm64"
        ;;
    *)
        echo "Unsupported architecture: $ARCH (expected x86_64 or aarch64)" >&2
        exit 1
        ;;
esac

# Keep these pinned. They are downloaded from the official release pages.
LINUXDEPLOY_VERSION="1-alpha-20251107-1"
APPIMAGE_PLUGIN_VERSION="1-alpha-20250213-1"
GTK_PLUGIN_COMMIT="7a3fbc31a9e5075073ff8790f26effbac5f84453"

case "$ARCH" in
    x86_64)
        LINUXDEPLOY_SHA256="c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d"
        APPIMAGE_PLUGIN_SHA256="992d502a248e14ab185448ddf6f6e7d25558cb84d4623c354c3af350c25fccb3"
        ;;
    aarch64)
        LINUXDEPLOY_SHA256="620095110d693282b8ebeb244a95b5e911cf8f65f76c88b4b47d16ae6346fcff"
        APPIMAGE_PLUGIN_SHA256="83c292149274965a865dcd44c135cfca8ba28c6b7de3eb628d4b8b5f248af17c"
        ;;
esac
GTK_PLUGIN_SHA256="b0f4cbc684a0103a9651f0955b635eaea0096b3a66c0f5a2c2aa337960375171"

LINUXDEPLOY_URL="https://github.com/linuxdeploy/linuxdeploy/releases/download/${LINUXDEPLOY_VERSION}/linuxdeploy-${ARCH}.AppImage"
APPIMAGE_PLUGIN_URL="https://github.com/linuxdeploy/linuxdeploy-plugin-appimage/releases/download/${APPIMAGE_PLUGIN_VERSION}/linuxdeploy-plugin-appimage-${ARCH}.AppImage"
GTK_PLUGIN_URL="https://raw.githubusercontent.com/linuxdeploy/linuxdeploy-plugin-gtk/${GTK_PLUGIN_COMMIT}/linuxdeploy-plugin-gtk.sh"

VERSION="$(awk '/^version:/ { print $2; exit }' pubspec.yaml | cut -d+ -f1)"
BUILD_NUMBER="$(awk '/^version:/ { print $2; exit }' pubspec.yaml | cut -d+ -f2)"
BUILD_NUMBER="${BUILD_NUMBER:-0}"
[ -n "$VERSION" ] || { echo "Could not read version from pubspec.yaml" >&2; exit 1; }

log() {
    printf '\n\033[1;34m==> %s\033[0m\n' "$*"
}

die() {
    printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

is_appimage() {
    [ -f "$1" ] || return 1
    [ "$(od -An -tx1 -j8 -N3 "$1" 2>/dev/null | tr -d ' \n')" = "414902" ]
}

run_tool() {
    local tool="$1"
    shift
    if is_appimage "$tool"; then
        # AppImages need libfuse2 to self-mount. Extracting and running is
        # equivalent and works in containers/CI without FUSE.
        "$tool" --appimage-extract-and-run "$@"
    else
        "$tool" "$@"
    fi
}

download_verified() {
    local url="$1"
    local dest="$2"
    local expected_sha="$3"

    if [ -f "$dest" ]; then
        local current_sha
        current_sha="$(sha256sum "$dest" | awk '{ print $1 }')"
        if [ "$current_sha" = "$expected_sha" ]; then
            return 0
        fi
        rm -f "$dest"
    fi

    log "Downloading $(basename "$dest")"
    mkdir -p "$(dirname "$dest")"
    curl -fL --retry 3 --connect-timeout 20 -o "$dest.part" "$url"
    local actual_sha
    actual_sha="$(sha256sum "$dest.part" | awk '{ print $1 }')"
    if [ "$actual_sha" != "$expected_sha" ]; then
        rm -f "$dest.part"
        die "Checksum mismatch for $(basename "$dest")"
    fi
    mv "$dest.part" "$dest"
    chmod +x "$dest"
}

# ---------------------------------------------------------------------------
# Prerequisites
# ---------------------------------------------------------------------------
require_command flutter
require_command cargo
require_command cmake
require_command ninja
require_command pkg-config
require_command curl
require_command mksquashfs
require_command sha256sum
require_command od

# ---------------------------------------------------------------------------
# Tools
# ---------------------------------------------------------------------------
mkdir -p "$TOOLS_DIR" "$TOOL_BIN"

if [ -n "${LINUXDEPLOY:-}" ]; then
    [ -x "$LINUXDEPLOY" ] || die "LINUXDEPLOY is not executable: $LINUXDEPLOY"
else
    LINUXDEPLOY="$TOOLS_DIR/linuxdeploy-${ARCH}.AppImage"
    download_verified "$LINUXDEPLOY_URL" "$LINUXDEPLOY" "$LINUXDEPLOY_SHA256"
fi

if [ -n "${LINUXDEPLOY_PLUGIN_APPIMAGE:-}" ]; then
    [ -x "$LINUXDEPLOY_PLUGIN_APPIMAGE" ] || die "LINUXDEPLOY_PLUGIN_APPIMAGE is not executable: $LINUXDEPLOY_PLUGIN_APPIMAGE"
else
    LINUXDEPLOY_PLUGIN_APPIMAGE="$TOOLS_DIR/linuxdeploy-plugin-appimage-${ARCH}.AppImage"
    download_verified "$APPIMAGE_PLUGIN_URL" "$LINUXDEPLOY_PLUGIN_APPIMAGE" "$APPIMAGE_PLUGIN_SHA256"
fi

if [ -n "${LINUXDEPLOY_PLUGIN_GTK:-}" ]; then
    [ -f "$LINUXDEPLOY_PLUGIN_GTK" ] || die "LINUXDEPLOY_PLUGIN_GTK not found: $LINUXDEPLOY_PLUGIN_GTK"
    install -m 0755 "$LINUXDEPLOY_PLUGIN_GTK" "$TOOL_BIN/linuxdeploy-plugin-gtk.sh"
else
    GTK_PLUGIN="$TOOLS_DIR/linuxdeploy-plugin-gtk.sh"
    download_verified "$GTK_PLUGIN_URL" "$GTK_PLUGIN" "$GTK_PLUGIN_SHA256"
    install -m 0755 "$GTK_PLUGIN" "$TOOL_BIN/linuxdeploy-plugin-gtk.sh"
fi

# ---------------------------------------------------------------------------
# Flutter build
# ---------------------------------------------------------------------------
BUNDLE="$ROOT/build/linux/$FLUTTER_ARCH/release/bundle"

if [ "${SKIP_FLUTTER_BUILD:-0}" != "1" ]; then
    log "Building Flutter Linux release ($ARCH)"
    flutter pub get
    flutter build linux --release --build-name="$VERSION" --build-number="$BUILD_NUMBER"
fi

[ -x "$BUNDLE/$BINARY_NAME" ] || die "Flutter bundle not found at $BUNDLE (run without SKIP_FLUTTER_BUILD=1)"
[ -d "$BUNDLE/lib" ] || die "Flutter bundle is missing lib/"
[ -d "$BUNDLE/data" ] || die "Flutter bundle is missing data/"

# ---------------------------------------------------------------------------
# AppDir
# ---------------------------------------------------------------------------
log "Assembling AppDir"
rm -rf "$APPDIR"
install -d "$APPDIR/usr/bin" "$APPDIR/usr/lib" "$APPDIR/usr/share/applications" "$APPDIR/usr/share/metainfo"

install -m 0755 "$BUNDLE/$BINARY_NAME" "$APPDIR/usr/bin/$BINARY_NAME"
cp -a "$BUNDLE/lib/." "$APPDIR/usr/lib/"
cp -a "$BUNDLE/data" "$APPDIR/usr/bin/data"

# Flutter's engine looks for libapp.so in <executable dir>/lib. Keep the
# bundle's lib layout while storing the actual libraries in usr/lib.
ln -s ../lib "$APPDIR/usr/bin/lib"

install -m 0644 "linux/packaging/$APP_ID.desktop" "$APPDIR/usr/share/applications/$APP_ID.desktop"
sed -e "s|<release version=\"[^\"]*\" date=\"[^\"]*\"/>|<release version=\"$VERSION\" date=\"$(date +%F)\"/>|" \
    "linux/packaging/$APP_ID.appdata.xml" > "$APPDIR/usr/share/metainfo/$APP_ID.appdata.xml"

[ -f "$APPDIR/usr/lib/librust_lib_zilpay.so" ] || die "librust_lib_zilpay.so is missing from the Flutter bundle"
[ -f "$APPDIR/usr/lib/libapp.so" ] || die "libapp.so is missing from the Flutter bundle"

# ---------------------------------------------------------------------------
# Bundle GTK and shared-library dependencies
# ---------------------------------------------------------------------------
log "Deploying GTK and shared-library dependencies"
# Graphics drivers must come from the host: bundling Mesa/EGL breaks NVIDIA
# and other vendor drivers.
PATH="$TOOL_BIN:$PATH" run_tool "$LINUXDEPLOY" \
    --appdir "$APPDIR" \
    --executable "$APPDIR/usr/bin/$BINARY_NAME" \
    --deploy-deps-only "$APPDIR/usr/lib" \
    --exclude-library "libGL.so*" \
    --exclude-library "libEGL.so*" \
    --exclude-library "libGLESv2.so*" \
    --exclude-library "libGLdispatch.so*" \
    --exclude-library "libGLX.so*" \
    --exclude-library "libOpenGL.so*" \
    --exclude-library "libglapi.so*" \
    --exclude-library "libgbm.so*" \
    --exclude-library "libdrm.so*" \
    --desktop-file "$ROOT/linux/packaging/$APP_ID.desktop" \
    --icon-file "$ROOT/linux/packaging/$APP_ID.png" \
    --icon-filename "$APP_ID" \
    --custom-apprun "$ROOT/linux/packaging/AppRun" \
    --plugin gtk

# linuxdeploy may replace the lib symlink while scanning; make sure the engine
# can still resolve <exe dir>/lib/libapp.so.
if [ ! -e "$APPDIR/usr/bin/lib/libapp.so" ]; then
    rm -rf "$APPDIR/usr/bin/lib"
    ln -s ../lib "$APPDIR/usr/bin/lib"
fi

[ -e "$APPDIR/usr/bin/lib/libapp.so" ] || die "AppDir/usr/bin/lib/libapp.so is missing"
[ -x "$APPDIR/AppRun" ] || die "AppRun was not installed"
[ -f "$APPDIR/$APP_ID.desktop" ] || die "Desktop file symlink was not created"
[ -f "$APPDIR/$APP_ID.png" ] || die "Icon symlink was not created"

# ---------------------------------------------------------------------------
# Package
# ---------------------------------------------------------------------------
log "Creating AppImage"
mkdir -p "$DIST_DIR"
OUT_DIR="$BUILD_ROOT/out"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

(
    cd "$OUT_DIR"
    ARCH="$ARCH" LINUXDEPLOY_OUTPUT_VERSION="$VERSION" \
        run_tool "$LINUXDEPLOY_PLUGIN_APPIMAGE" --appdir "$APPDIR"
)

GENERATED="$(find "$OUT_DIR" -maxdepth 1 -type f -name '*.AppImage' -print -quit)"
[ -n "$GENERATED" ] || die "The AppImage plugin did not produce an AppImage"

OUTPUT="$DIST_DIR/${APP_NAME}-${VERSION}-${ARCH}.AppImage"
mv "$GENERATED" "$OUTPUT"
chmod +x "$OUTPUT"
ln -sfn "$(basename "$OUTPUT")" "$DIST_DIR/${APP_NAME}-${ARCH}.AppImage"
(
    cd "$DIST_DIR"
    sha256sum "$(basename "$OUTPUT")" > "$(basename "$OUTPUT").sha256"
)

# ---------------------------------------------------------------------------
# Optional smoke test
# ---------------------------------------------------------------------------
if [ "${BEARBY_SMOKE_TEST:-0}" = "1" ]; then
    if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
        log "Skipping smoke test: no display available"
    else
        log "Smoke-testing AppImage for 15 seconds"
        SMOKE_LOG="$BUILD_ROOT/smoke-test.log"
        set +e
        timeout 15 "$OUTPUT" --appimage-extract-and-run >"$SMOKE_LOG" 2>&1
        SMOKE_EXIT=$?
        set -e

        if [ "$SMOKE_EXIT" -ne 0 ] && [ "$SMOKE_EXIT" -ne 124 ]; then
            tail -n 50 "$SMOKE_LOG" >&2 || true
            die "AppImage exited with status $SMOKE_EXIT"
        fi

        if grep -qE "Unhandled Exception|error while loading shared libraries|cannot open shared object file" "$SMOKE_LOG"; then
            tail -n 50 "$SMOKE_LOG" >&2 || true
            die "AppImage failed the startup smoke test"
        fi

        log "Smoke test passed"
    fi
fi

log "Done"
printf 'AppImage: %s (%s)\n' "$OUTPUT" "$(du -h "$OUTPUT" | cut -f1)"
printf 'Checksum: %s\n' "$DIST_DIR/$(basename "$OUTPUT").sha256"
