#!/bin/bash
set -eu
mkdir -p build
riscv64-unknown-elf-gcc -march=rv32ima -mabi=ilp32 -nostdlib -Ttext=0x40000000 sw/smoke.S -o build/smoke.elf
riscv64-unknown-elf-objcopy -O binary build/smoke.elf build/smoke.bin
