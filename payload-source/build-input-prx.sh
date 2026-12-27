#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${OO_PS4_TOOLCHAIN:=$HOME/.local/openorbis}"
: "${GOLDHEN_SDK:=$HOME/.local/GoldHEN_Plugins_SDK}"
: "${GOLDHEN_REPO:=$HOME/.local/GoldHEN_Plugins_Repository}"
export OO_PS4_TOOLCHAIN GOLDHEN_SDK GOLDHEN_REPO
for needed in "$OO_PS4_TOOLCHAIN/include/orbis/Pad.h" "$GOLDHEN_SDK/Makefile" "$GOLDHEN_REPO/common/plugin_common.h"; do
  [[ -f "$needed" ]] || { echo "Required SDK file absent: $needed"; exit 2; }
done
for cmd in clang ld.lld make; do command -v "$cmd" >/dev/null || { echo "Missing $cmd"; exit 2; }; done
# Build external open-source SDK using its own recipe; no competitor code is used.
make -C "$GOLDHEN_SDK" PRINTF=1 DEBUGFLAGS=1
make -C goldhen
test -s build/ps4/cybertime_input.prx
echo 'PRX candidate built. Not tested or certified on PS4.'
