#!/usr/bin/env bash
# Run on a developer's own Ubuntu/WSL machine, not on the PlayStation.
set -euo pipefail
dest="$HOME/.local/ps4-payload-sdk"
if [[ -f "$dest/toolchain/orbis.mk" ]]; then
  echo "SDK already present: $dest"; exit 0
fi
if [[ -e "$dest" ]]; then
  echo "Partial or existing SDK directory; refusing to overwrite: $dest"; exit 2
fi
for cmd in curl unzip make clang-18 ld.lld-18; do
  if ! command -v "$cmd" >/dev/null; then
    echo "Missing: $cmd"
    echo "Ubuntu 24.04: sudo apt update && sudo apt install curl unzip make clang-18 lld-18"
    exit 2
  fi
done
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Official SDK release distribution; download is opt-in by running this script.
curl --fail --location --silent --show-error --retry 2 \
  'https://github.com/ps4-payload-dev/sdk/releases/latest/download/ps4-payload-sdk.zip' -o "$tmp/sdk.zip"
unzip -tq "$tmp/sdk.zip"
mkdir -p "$tmp/unpacked" "$HOME/.local"
unzip -q "$tmp/sdk.zip" -d "$tmp/unpacked"
root="$tmp/unpacked/ps4-payload-sdk"
if [[ ! -f "$root/toolchain/orbis.mk" ]]; then root="$tmp/unpacked"; fi
[[ -f "$root/toolchain/orbis.mk" ]] || { echo "SDK structure not recognized; no install performed."; exit 2; }
mv "$root" "$dest"
echo "SDK installed at $dest"
echo "Next: bash build-ps4.sh"
