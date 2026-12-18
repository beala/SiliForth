#!/bin/bash
set -euo pipefail
out=build
sources="cluster.v ram.v rtl/*.sv board/top.sv"
lpf=board/board.lpf
if [[ ${1:-er1} == mipi ]]; then
    out=build/mipi
    mkdir -p "$out"
    ecppll -i 40 -o 320 --clkout1 320 --phase1 90 -f "$out/pll.v"
    lpf=$out/full.lpf
    cat board/{board,mipi}.lpf >"$lpf"
    sources="-DMIPI $out/pll.v board/csi.sv board/dsi.sv $sources"
fi
mkdir -p "$out"
rm -f "$out/top.svf"
yosys -ql "$out/synth.log" -p "read_verilog -sv $sources; synth_ecp5 -top board -json $out/top.json"
nextpnr-ecp5 --25k --package CABGA256 --speed 7 --freq 40 --lpf "$lpf" --seed "${SEED:-1}" \
    --json "$out/top.json" --textcfg "$out/top.config" --report "$out/report.json" -l "$out/pnr.log" -q
ecppack --compress --svf "$out/top.svf" "$out/top.config" "$out/top.bit"
grep -E 'TRELLIS_(FF|COMB):|DP16KD:|MULT18X18D:|Max frequency' "$out/pnr.log"
