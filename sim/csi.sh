#!/bin/bash
# The Linux board's outgoing CSI frame, decoded as the Pi would receive it.
set -eu
mkdir -p build
iverilog -g2012 -DLINUX_BOARD -DSIM -s csi_tb -o build/csi_tb sim/csi_tb.sv board/csi.sv linux/pack.sv
vvp build/csi_tb | grep -v '^ *Time'
