#!/bin/bash
# The dense display-link receiver against rows made by the server's encoder.
set -euo pipefail
mkdir -p build
gcc -O2 -Wall -o build/dense_host sim/dense_host.c -lz
cells=$(build/dense_host 40)
for rate in ${RATES:-0.99 1.0 1.01}; do
    iverilog -g2012 -DSIM -s dense_tb -P dense_tb.CELLS=$cells -P dense_tb.RATE=$rate -o build/dense_tb sim/dense_tb.sv linux/dense.sv
    vvp build/dense_tb | grep -v '^ *Time'
done
