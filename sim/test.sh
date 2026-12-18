#!/bin/bash
set -eu
mkdir -p build
python3 host/test_ram.py
iverilog -g2012 -s link_tb -o build/link sim/link_tb.sv board/dsi.sv rtl/bridge.sv
vvp build/link
