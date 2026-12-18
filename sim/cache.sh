#!/bin/bash
set -eu
mkdir -p build
iverilog -g2012 -s cache_tb -o build/cache_tb sim/cache_tb.sv linux/{cache,pack,unpack}.sv
vvp build/cache_tb
