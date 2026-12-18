#!/bin/bash
set -euo pipefail
mkdir -p build/record
tar cf - board linux run-linux.sh demo/capture.py build/{Image,root.cpio,fw_jump.bin,quad.dtb,linux/top.svf,linux/SHA256SUMS} | tar xf - -C build/record
cd build/record
sed -i 's/gcc -std/gcc -DRECORD -std/' linux/prepare-pi.sh
python3 demo/capture.py
