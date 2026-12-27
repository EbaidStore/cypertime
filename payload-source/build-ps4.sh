#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ -z "${PS4_PAYLOAD_SDK:-}" ]]; then
  if [[ -f "$HOME/.local/ps4-payload-sdk/toolchain/orbis.mk" ]]; then
    export PS4_PAYLOAD_SDK="$HOME/.local/ps4-payload-sdk"
  else
    export PS4_PAYLOAD_SDK=/opt/ps4-payload-sdk
  fi
fi
test -f "$PS4_PAYLOAD_SDK/toolchain/orbis.mk" || { echo "Real PS4 SDK missing. Run install-sdk-wsl.sh or set PS4_PAYLOAD_SDK."; exit 2; }
# Always rebuild the GoldHEN plugin into build/ps4 FIRST, so the payload can never embed a stale prx.
# (A past release shipped an old plugin because build/ps4/cybertime_input.prx was left over from an
# earlier build; the payload embeds whatever is there, so it must be rebuilt from source every time.)
make -C goldhen
test -s build/ps4/cybertime_input.prx
rm -f build/ps4/prx_blob.h build/ps4/playtime_guard.elf   # force re-embed of the fresh prx
make -f Makefile.ps4
test -s build/ps4/playtime_guard.elf
test -s build/ps4/freeze_probe.elf
echo "PS4-target binaries built locally. Neither has been validated on physical hardware."
echo "playtime_guard.elf: timer and cooperative gate; freeze_probe.elf: separate test game loop only."
