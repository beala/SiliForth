#!/bin/bash
# Compile a temporary copy of the installed CSI driver. No installation.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/short-csi
cp /usr/src/quadrf-fpga-1.0.50/csi/{fpga-csi.c,fpga_csi.h} build/short-csi/
cd build/short-csi
sed -i "s/cd->geom.bytes_per_line = ov_bpl;/cd->geom.bytes_per_line = 128;/" fpga-csi.c
grep -q "geom.bytes_per_line = 128;" fpga-csi.c
sed -i 's/cd->geom.lines          = ov_lines;/cd->geom.lines          = 17;/' fpga-csi.c
grep -q 'geom.lines          = 17;' fpga-csi.c
echo 'obj-m := fpga-csi.o' >Makefile
make -C /lib/modules/"$(uname -r)"/build M="$PWD" modules
cd ../..
gcc -std=gnu11 -O3 -Wall -Wextra -Werror -o build/server linux/server.c
