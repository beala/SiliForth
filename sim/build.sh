#!/bin/bash
set -eu
mkdir -p build
if [[ ! -e build/quad.dtb ]]; then dtc -I dts -O dtb -o build/quad.dtb sw/quad.dts; fi
verilator --cc --exe --build -j 12 -Wno-fatal --top-module soc -DFORTH -DDEVICE rtl/fabric.sv rtl/soc.sv cluster.v ram.v sim/run.cpp
