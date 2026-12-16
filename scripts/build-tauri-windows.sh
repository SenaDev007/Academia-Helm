#!/bin/bash
# ============================================================================
# Tauri Windows Cross-Compilation Build Script
# ============================================================================
# Builds the Academia Helm desktop app for Windows (.exe + NSIS installer)
# from a Linux host using cargo-xwin + clang-cl + lld-link.
#
# Prerequisites (already installed in this environment):
#   - Rust stable + x86_64-pc-windows-msvc target
#   - cargo-xwin (cargo install cargo-xwin)
#   - LLVM/Clang 19 at /home/z/my-project/.clang/
#   - NSIS 3.11 at /home/z/my-project/.nsis/
#   - Tauri CLI (npm install -g @tauri-apps/cli)
#
# Usage:
#   ./scripts/build-tauri-windows.sh          # Full build + installer
#   ./scripts/build-tauri-windows.sh --check  # Just verify compilation
# ============================================================================

set -e

# ── Environment Setup ──────────────────────────────────────────────────────

export PATH="/home/z/my-project/.nsis/usr/bin:/home/z/my-project/.clang/usr/lib/llvm-19/bin:$HOME/.cargo/bin:$PATH"
export LD_LIBRARY_PATH="/home/z/my-project/.clang/usr/lib/x86_64-linux-gnu:$LD_LIBRARY_PATH"
export NSISDIR="/home/z/my-project/.nsis/usr/share/nsis"

# C/C++ compiler for cross-compilation (clang-cl = MSVC-compatible clang)
export CC_x86_64_pc_windows_msvc="clang-cl"
export CXX_x86_64_pc_windows_msvc="clang-cl"
export AR_x86_64_pc_windows_msvc="llvm-lib"

# Include paths: MSVC SDK (via xwin) + clang built-in headers
CLANG_INCLUDE="/home/z/my-project/.clang/usr/lib/llvm-19/lib/clang/19/include"
XWIN_SDK="/home/z/.cache/cargo-xwin/xwin"
export CFLAGS_x86_64_pc_windows_msvc="--target=x86_64-pc-windows-msvc -Wno-unused-command-line-argument -fuse-ld=lld-link /imsvc $XWIN_SDK/crt/include /imsvc $XWIN_SDK/sdk/include/ucrt /imsvc $XWIN_SDK/sdk/include/um /imsvc $XWIN_SDK/sdk/include/shared /imsvc $XWIN_SDK/sdk/include/winrt /imsvc $CLANG_INCLUDE"

# ── Build ─────────────────────────────────────────────────────────────────

REPO="/home/z/my-project/Academia-Helm"
cd "$REPO/apps/desktop/src-tauri"

if [ "$1" = "--check" ]; then
    echo "==> Checking Rust compilation for Windows..."
    cargo xwin check --release --target x86_64-pc-windows-msvc
    echo "✓ Code compiles successfully for Windows"
    exit 0
fi

echo "==> Building Windows .exe binary..."
cargo xwin build --release --target x86_64-pc-windows-msvc

EXE_PATH="target/x86_64-pc-windows-msvc/release/academia-helm-desktop.exe"
echo "✓ Built: $EXE_PATH ($(du -h "$EXE_PATH" | cut -f1))"

echo ""
echo "==> Creating NSIS installer..."
# Use tauri CLI to generate the NSIS script, then run makensis directly
# (tauri's bundler has issues finding makensis on Linux)
cd "$REPO/apps/desktop"
tauri build --target x86_64-pc-windows-msvc --bundles nsis 2>&1 | tail -5 || true

# If tauri's bundler failed, run makensis manually
NSI_SCRIPT="src-tauri/target/x86_64-pc-windows-msvc/release/nsis/x64/installer.nsi"
if [ -f "$NSI_SCRIPT" ]; then
    echo "==> Running makensis manually..."
    cd "src-tauri/target/x86_64-pc-windows-msvc/release/nsis/x64/"
    makensis installer.nsi
    cd -
fi

# ── Artefact final : « Academia Helm Setup <version>.exe » ────────────────
# ⭐ 2026-12-16 — nom « grand éditeur » + publication directe sur le canal
#    du site (public/desktop/nsis/x86_64/files/) + empreinte SHA-256.
VERSION=$(grep '"version"' "$REPO/apps/desktop/src-tauri/tauri.conf.json" | sed 's/.*: *"\([^"]*\)".*/\1/')
SETUP_NAME="Academia Helm Setup ${VERSION}.exe"

for CAND in \
    "src-tauri/target/x86_64-pc-windows-msvc/release/nsis/x64/nsis-output.exe" \
    "src-tauri/target/x86_64-pc-windows-msvc/release/nsis/x64/academia-helm-desktop_${VERSION}_x64-setup.exe" \
    "src-tauri/target/x86_64-pc-windows-msvc/release/nsis/x64/academia-helm_${VERSION}_x64-setup.exe"; do
    if [ -f "$CAND" ]; then
        RAW_INSTALLER="$CAND"
        break
    fi
done

if [ -n "$RAW_INSTALLER" ]; then
    # Signature Authenticode OPTIONNELLE (supprime « Éditeur inconnu » et
    # accélère la réputation SmartScreen) : HELM_PFX=<cert.pfx>
    # HELM_PFX_PASSWORD=… ./scripts/build-tauri-windows.sh
    if [ -n "$HELM_PFX" ] && [ -f "$HELM_PFX" ] && command -v osslsigncode >/dev/null 2>&1; then
        echo "==> Signature Authenticode (osslsigncode)…"
        osslsigncode sign \
            --pkcs12 "$HELM_PFX" --pass "$HELM_PFX_PASSWORD" \
            -t "http://timestamp.digicert.com" \
            --in "$RAW_INSTALLER" --out "$RAW_INSTALLER.signed"
        mv "$RAW_INSTALLER.signed" "$RAW_INSTALLER"
        echo "✓ Installateur signé Authenticode"
    else
        echo "▸ Sans signature (HELM_PFX absent / osslsigncode absent) — SmartScreen affichera l'avertissement standard."
    fi

    PUBLISH_DIR="$REPO/apps/web-app/public/desktop/nsis/x86_64/files"
    mkdir -p "$PUBLISH_DIR" /home/z/my-project/download
    cp "$RAW_INSTALLER" "$PUBLISH_DIR/$SETUP_NAME"
    cp "$RAW_INSTALLER" "/home/z/my-project/download/$SETUP_NAME"
    echo "✓ Installer: $PUBLISH_DIR/$SETUP_NAME"
    sha256sum "$PUBLISH_DIR/$SETUP_NAME"
    # Purge des anciens setups du canal (garde les 3 plus récents)
    ls -t "$PUBLISH_DIR"/*.exe 2>/dev/null | tail -n +4 | while read -r old; do rm -f "$old"; echo "purgé : $old"; done
    echo "→ Mettre à jour public/desktop/nsis/x86_64/latest.json (url + version + signature) puis commit/push."
else
    echo "✗ Installateur NSIS introuvable — vérifier tauri build"
fi

echo ""
echo "=== Build Complete ==="
ls -lh "/home/z/my-project/download/$SETUP_NAME" 2>/dev/null
