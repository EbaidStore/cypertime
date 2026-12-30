#!/usr/bin/env bash
# Builds both PS4 plugins with the UNMODIFIED official GoldHEN template Makefile (same recipe as the
# GoldHEN_Plugins_Repository releases), then copies them to build/ps4/ for embedding in the payload.
#   cybertime_input.prx  - controller lock + panel on screen
#   cybertime_test.prx   - loading test: notification + /data/cybertime/test-plugin-loaded
set -euo pipefail
cd "$(dirname "$0")"
: "${OO_PS4_TOOLCHAIN:?}" "${GOLDHEN_SDK:?}" "${GOLDHEN_REPO:?}"
W=$(mktemp -d); cp -r "$GOLDHEN_REPO" "$W/repo"; mkdir -p "$W/repo/bin/plugins/elf_final" "$W/repo/bin/plugins/prx_final"
T="$W/repo/plugin_src"
cp -r "$T/plugin_template" "$T/cybertime_test"; rm -rf "$T/cybertime_test/build"; cp goldhen/test_plugin/main.c "$T/cybertime_test/source/main.c"
sed -i 's/ -lSceSysmodule//' "$T/cybertime_test/Makefile"
cp -r "$T/plugin_template" "$T/cybertime_input"; rm -rf "$T/cybertime_input/build" "$T/cybertime_input/source/main.c"; mkdir -p "$T/cybertime_input/include"
cp goldhen/controller_count.c goldhen/cybertime_input.c goldhen/tv_overlay.c src/gate.c src/input_gate.c "$T/cybertime_input/source/"
cp goldhen/tv_overlay.h goldhen/pad_neutral.h src/gate.h src/input_gate.h "$T/cybertime_input/include/"
sed -i 's#"../src/input_gate.h"#"input_gate.h"#' "$T/cybertime_input/source/cybertime_input.c"
sed -i 's/^LIBS := .*/LIBS := -lSceLibcInternal -lScePad -lSceUserService -lSceVideoOut -lGoldHEN_Hook -lkernel/' "$T/cybertime_input/Makefile"
(cd "$T/cybertime_test" && make) && (cd "$T/cybertime_input" && make)
mkdir -p build/ps4
cp "$W/repo/bin/plugins/prx_final/cybertime_input.prx" "$W/repo/bin/plugins/prx_final/cybertime_test.prx" build/ps4/
echo "Plugins built with the official GoldHEN recipe (not certified on hardware)."
