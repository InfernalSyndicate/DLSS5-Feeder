#!/usr/bin/env bash
# Cross-compile the DLSS5-Feeder pieces that run under Proton -- the 32-bit add-on, the 64-bit
# helper-mode add-on and the host64 helper -- from Linux, with clang-cl + lld-link.
#
# Equivalent of tools\build-addon32.bat, tools\build-helper64.bat and host\build-host.bat.
#
# Needs:
#   * clang + lld          (Arch/CachyOS: sudo pacman -S --needed clang lld llvm)
#   * the Windows SDK + MSVC CRT, laid out by xwin (https://github.com/Jake-Shadle/xwin):
#       cargo install xwin   (or the AUR package)
#       xwin --accept-license --arch x86,x86_64 splat --output ~/.cache/xwin
#     Running that accepts Microsoft's license terms for those files; this script never does.
#   * Khronos Vulkan-Headers, fetched into ~/.cache/khronos-vulkan-headers (headers only).
#   * NVIDIA's DLSS SDK for the NGX headers and nvsdk_ngx_d.lib (host only). Fetched below with a
#     sparse clone into ~/.cache/nvidia-dlss-sdk; nothing from it is copied into this repository.
#
# Output: build/linux/{dlss5-feed.addon32, dlss5-feed-helper.addon64, host64/dlss5-feed-host64.exe}
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
XWIN="${XWIN:-$HOME/.cache/xwin}"
DLSS_SDK="${DLSS_SDK:-$HOME/.cache/nvidia-dlss-sdk}"
VK_HEADERS="${VK_HEADERS:-$HOME/.cache/khronos-vulkan-headers}"
OUT="$ROOT/build/linux"

die() { echo "error: $*" >&2; exit 1; }

CLANG_CL="$(command -v clang-cl || true)"
[ -n "$CLANG_CL" ] || { command -v clang >/dev/null && CLANG_CL="clang --driver-mode=cl"; } || die "clang not found (sudo pacman -S clang lld llvm)"
command -v lld-link >/dev/null || die "lld-link not found (sudo pacman -S lld)"
[ -d "$XWIN/crt/include" ] && [ -d "$XWIN/sdk/include" ] || die "no xwin output in $XWIN -- see the header of this script"

if [ ! -f "$DLSS_SDK/include/nvsdk_ngx.h" ]; then
    echo ">> fetching NVIDIA DLSS SDK headers + import library (sparse) into $DLSS_SDK"
    rm -rf "$DLSS_SDK"
    git clone --depth 1 --filter=blob:none --sparse https://github.com/NVIDIA/DLSS "$DLSS_SDK"
    git -C "$DLSS_SDK" sparse-checkout set include lib/Windows_x86_64/x64
fi
NGX_LIB="$DLSS_SDK/lib/Windows_x86_64/x64/nvsdk_ngx_d.lib"
[ -f "$NGX_LIB" ] || die "missing $NGX_LIB"

if [ ! -f "$VK_HEADERS/include/vulkan/vulkan_core.h" ]; then
    echo ">> fetching Khronos Vulkan-Headers (Apache-2.0) into $VK_HEADERS"
    rm -rf "$VK_HEADERS"
    git clone --depth 1 https://github.com/KhronosGroup/Vulkan-Headers "$VK_HEADERS"
fi

BUILD_ID="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)-winesync"
mkdir -p "$OUT/x86" "$OUT/x64" "$OUT/host" "$OUT/host64"

# $1 = arch dir name used by xwin (x86 | x86_64), $2 = clang target
sysinc() {
    echo "-imsvc $XWIN/crt/include -imsvc $XWIN/sdk/include/ucrt -imsvc $XWIN/sdk/include/um -imsvc $XWIN/sdk/include/shared -imsvc $XWIN/sdk/include/winrt"
}
syslib() {
    echo "/libpath:$XWIN/crt/lib/$1 /libpath:$XWIN/sdk/lib/um/$1 /libpath:$XWIN/sdk/lib/ucrt/$1"
}

COMMON="/nologo /EHsc /O2 /MD /W3 /std:c++20 -fuse-ld=lld -Wno-unused-command-line-argument -Wno-microsoft -Wno-unknown-pragmas"
INC="/I$ROOT/external/reshade/include /I$ROOT/external/imgui /I$VK_HEADERS/include /I$ROOT/external/minhook/include"
MINHOOK="$ROOT/external/minhook/src/buffer.c $ROOT/external/minhook/src/hook.c $ROOT/external/minhook/src/trampoline.c"
ADDON_LIBS="d3d11.lib dwmapi.lib kernel32.lib user32.lib advapi32.lib"

echo ">> dlss5-feed.addon32 (32-bit games)"
( cd "$OUT/x86" && $CLANG_CL --target=i686-pc-windows-msvc $COMMON $(sysinc) $INC \
    "/DFEED_BUILD_ID=\"$BUILD_ID\"" /LD \
    "$ROOT/src/dlss5-feed32.cpp" $MINHOOK "$ROOT/external/minhook/src/hde/hde32.c" \
    /link $(syslib x86) /OUT:"$OUT/dlss5-feed.addon32" $ADDON_LIBS )

echo ">> dlss5-feed-helper.addon64 (64-bit helper mode)"
( cd "$OUT/x64" && $CLANG_CL --target=x86_64-pc-windows-msvc $COMMON $(sysinc) $INC \
    /DFEED_HELPER64 "/DFEED_BUILD_ID=\"$BUILD_ID-helper64\"" /LD \
    "$ROOT/src/dlss5-feed32.cpp" $MINHOOK "$ROOT/external/minhook/src/hde/hde64.c" \
    /link $(syslib x86_64) /OUT:"$OUT/dlss5-feed-helper.addon64" $ADDON_LIBS )

echo ">> host64/dlss5-feed-host64.exe"
LLVM_RC="$(command -v llvm-rc || true)"
HOST_RES=""
if [ -n "$LLVM_RC" ]; then
    ( cd "$ROOT/host" && "$LLVM_RC" /nologo /fo "$OUT/host/dlss5-feed-host64.res" dlss5-feed-host64.rc ) && HOST_RES="$OUT/host/dlss5-feed-host64.res"
else
    echo "   (llvm-rc not found: building without the window icon)"
fi
( cd "$OUT/host" && $CLANG_CL --target=x86_64-pc-windows-msvc $COMMON $(sysinc) \
    "/I$DLSS_SDK/include" "/DFEED_BUILD_ID=\"$BUILD_ID\"" \
    "$ROOT/host/dlss5-feed-host64.cpp" /Fe"$OUT/host64/dlss5-feed-host64.exe" \
    /link $(syslib x86_64) $HOST_RES "$NGX_LIB" version.lib winmm.lib kernel32.lib user32.lib gdi32.lib advapi32.lib ole32.lib )

rm -f "$OUT"/*.lib "$OUT"/*.exp "$OUT"/host64/*.lib "$OUT"/host64/*.exp
echo
echo "built ($BUILD_ID):"
( cd "$OUT" && sha256sum dlss5-feed.addon32 dlss5-feed-helper.addon64 host64/dlss5-feed-host64.exe )
