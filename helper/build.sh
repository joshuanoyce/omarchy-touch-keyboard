#!/bin/bash
# Build tkbd-helper into ~/.local/libexec/touch-keyboard/. Run again after a
# wayland or xkbcommon soname bump.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out="${XDG_DATA_HOME:-$HOME/.local/share}/touch-keyboard"
gen=$(mktemp -d)
trap 'rm -rf "$gen"' EXIT
mkdir -p "$out"
for p in input-method-unstable-v2 virtual-keyboard-unstable-v1; do
  wayland-scanner client-header "$here/proto/$p.xml" "$gen/$p-client-protocol.h"
  wayland-scanner private-code "$here/proto/$p.xml" "$gen/$p-protocol.c"
done
cc -O2 -Wall -Wextra -I"$gen" -o "$out/tkbd-helper.new" "$here/tkbd-helper.c" "$gen"/*-protocol.c \
  $(pkg-config --cflags --libs wayland-client xkbcommon)
mv -f "$out/tkbd-helper.new" "$out/tkbd-helper"
echo "built $out/tkbd-helper"
