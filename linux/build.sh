#!/bin/bash
set -euo pipefail
out=${OUT:-build/linux}
mkdir -p "$out"
# Count runnable clocks. Without this, display latency causes timer livelock.
sed '/^module VexRiscvLitexSmpCluster_.* (/a\  input freeze_time,
     /^module BmbClint (/a\  input freeze_time,
     /BmbClint clint_logic (/a\    .freeze_time(freeze_time),
     s/if(when_Clint_l28) begin/if(when_Clint_l28 \&\& !freeze_time) begin/' cluster.v >"$out/cluster.v"
test "$(grep -c freeze_time "$out/cluster.v")" = 4
ecppll -i 40 -o 320 --clkout1 320 --phase1 90 -f "$out/pll.v"
cat board/{board,mipi}.lpf >"$out/full.lpf"
yosys -ql "$out/synth.log" -p "read_verilog -sv -DLINUX_BOARD -DFORTH ${DEFINES:-} rtl/fabric.sv $out/cluster.v ram.v $out/pll.v ${NATIVE_SRC:-} rtl/soc.sv board/csi.sv linux/*.sv; synth_ecp5 -no-rw-check -top board -json $out/top.json"
if [[ ${SYNTH_ONLY:-0} == 0 ]]; then OUT="$out" bash linux/route.sh "${SEED:-18}"; fi
