#!/bin/bash
set -eu
rev=0b753ec77b18da33a056ff77c5b100309cfe6b59
if [[ ! -d smp ]]; then
    git init -q smp
    git -C smp fetch --depth 1 https://github.com/litex-hub/pythondata-cpu-vexriscv-smp "$rev"
    git -C smp checkout -q --detach FETCH_HEAD
fi
test "$(git -C smp rev-parse HEAD)" = "$rev"
cp smp/*/verilog/*Cc1_Iw32Is8192Iy2_Dw32Ds8192Dy2_ITs4DTs4_Ood_Wm.v cluster.v
cp smp/*/verilog/Ram_1w_1rs_Generic.v ram.v
