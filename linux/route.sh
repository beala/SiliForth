#!/bin/bash
set -eu
cd "${OUT:-build/linux}"
s=$1
nextpnr-ecp5 --25k --package CABGA256 --speed 7 --freq 40 --lpf full.lpf --seed "$s" \
    --json top.json --textcfg "$s.config" --report "$s.json" -l "$s.log" -q
ecppack --compress --svf "$s.svf" "$s.config" "$s.bit"
grep -E 'TRELLIS_(FF|COMB):|DP16KD:|MULT18X18D:|Max frequency' "$s.log"|tail -6
