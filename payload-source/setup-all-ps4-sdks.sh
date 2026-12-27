#!/usr/bin/env bash
# One-shot setup of every toolchain needed to build BOTH PS4 targets on Ubuntu 24.04 / WSL:
#   playtime_guard.elf   (ps4-payload-dev SDK)
#   cybertime_input.prx  (OpenOrbis + GoldHEN Plugins SDK)
# Verified working on Ubuntu 24.04 with clang-18 / lld-18 (CyberTime 1.6 build).
set -euo pipefail
dest="${1:-$HOME/.local}"
mkdir -p "$dest"
sudo apt-get update
sudo apt-get install -y curl unzip make git clang-18 lld-18 llvm-18
command -v clang  >/dev/null || sudo ln -sf /usr/bin/clang-18  /usr/local/bin/clang
command -v ld.lld >/dev/null || sudo ln -sf /usr/bin/ld.lld-18 /usr/local/bin/ld.lld
command -v llvm-ar >/dev/null || sudo ln -sf /usr/bin/llvm-ar-18 /usr/local/bin/llvm-ar

if [[ ! -f "$dest/ps4-payload-sdk/toolchain/orbis.mk" ]]; then
  tmp="$(mktemp -d)"
  curl -fL --retry 2 https://github.com/ps4-payload-dev/sdk/releases/latest/download/ps4-payload-sdk.zip -o "$tmp/sdk.zip"
  unzip -q "$tmp/sdk.zip" -d "$dest"
  rm -rf "$tmp"
fi
if [[ ! -f "$dest/openorbis/include/orbis/Pad.h" ]]; then
  tmp="$(mktemp -d)"
  curl -fL --retry 2 https://github.com/OpenOrbis/OpenOrbis-PS4-Toolchain/releases/download/v0.5.2/v0.5.2.tar.gz -o "$tmp/oo.tar.gz"
  tar xzf "$tmp/oo.tar.gz" -C "$tmp"
  mv "$tmp/OpenOrbis/PS4Toolchain" "$dest/openorbis"
  rm -rf "$tmp"
fi
[[ -d "$dest/GoldHEN_Plugins_SDK" ]] || git clone --depth 1 https://github.com/GoldHEN/GoldHEN_Plugins_SDK "$dest/GoldHEN_Plugins_SDK"
[[ -d "$dest/GoldHEN_Plugins_Repository" ]] || git clone --depth 1 https://github.com/GoldHEN/GoldHEN_Plugins_Repository "$dest/GoldHEN_Plugins_Repository"

cat <<EOF
All SDKs ready in $dest. Build with:
  export PS4_PAYLOAD_SDK=$dest/ps4-payload-sdk
  export OO_PS4_TOOLCHAIN=$dest/openorbis GOLDHEN_SDK=$dest/GoldHEN_Plugins_SDK GOLDHEN_REPO=$dest/GoldHEN_Plugins_Repository
  make -f Makefile.ps4 && bash build-input-prx.sh
EOF
