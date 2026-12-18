#!/bin/bash
set -eu
mkdir -p build
riscv64-unknown-elf-gcc -march=rv32ima -mabi=ilp32 -Os -ffreestanding -nostdlib -msmall-data-limit=0 -Wl,--no-relax -o build/init sw/init.c
cat >build/files <<LIST
dir /dev 755 0 0
nod /dev/console 600 0 0 c 5 1
file /init $PWD/build/init 755 0 0
LIST
linux-6.12/usr/gen_init_cpio build/files >build/root.cpio
