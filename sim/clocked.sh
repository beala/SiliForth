#!/bin/bash
# The clocked display-link receiver against rows made by the server's encoder.
set -euo pipefail
mkdir -p build
gcc -O2 -Wall -o build/clocked_host sim/clocked_host.c -lz
build/clocked_host 40
words=$(wc -l < build/clocked.words)
iverilog -g2012 -DSIM -s clocked_tb -P clocked_tb.WORDS=$words -o build/clocked_tb sim/clocked_tb.sv linux/clocked.sv
vvp build/clocked_tb | grep -v '^ *Time'
