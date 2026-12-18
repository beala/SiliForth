#!/bin/bash
set -euo pipefail
d=build/linux
test -s "$d/$1.svf"
cp "$d/$1.svf" "$d/top.svf"
sha256sum "$d/top.svf" build/{Image,fw_jump.bin,root.cpio,quad.dtb} >"$d/SHA256SUMS"
