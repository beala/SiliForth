#!/bin/bash
set -eu
mkdir -p build
iverilog -g2012 -DPAGE_ROWS -s page_tb -o build/page_tb sim/page_tb.sv linux/{cache,page_buffer}.sv
vvp build/page_tb
cc -std=gnu11 -Wall -Wextra -Werror -O2 sim/page_host.c -o build/page_host
build/page_host
