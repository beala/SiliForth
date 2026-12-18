#!/bin/bash
# Linux integration test. Use the same generated fabric on both sides of
# the simulated reset and send the agent's ready reply in the input stream.
set -euo pipefail
bash sim/forth.sh >build/mandel-host.log
word=${1:-mandel}
case "$word" in mandel|pixel) ;; *) exit 2;; esac
python3 linux/freeze.py verilog "build/$word.req" >build/frozen.sv
verilator --cc --exe --build -j 6 -Wno-fatal --top-module soc -DFORTH -DNATIVE \
    build/frozen.sv rtl/fabric.sv rtl/soc.sv cluster.v ram.v sim/run.cpp
script=$(printf 'forth\n'; grep '^: ' demo/mandelbrot.fs; printf 'freeze %s\n\036R\nmandel\nbye\nmem' "$word")
QR_INPUT="$script"$'\n' obj_dir/Vsoc >build/mandel-linux.log
python3 - "$word" <<'PY'
import sys
from pathlib import Path
host = Path('build/mandel-host.log').read_text().splitlines()[:25]
guest = Path('build/mandel-linux.log').read_bytes().replace(b'\r', b'').decode()
check = ('Frozen mandel: 1650 output bytes match software' if sys.argv[1]=='mandel'
         else 'Frozen pixel: 256/256 native results match software')
assert '[reload 1 ' in guest and check in guest
assert 'ok> ' + '\n'.join(host) + '\n' in guest
assert 'RAM test passed' in guest
print('PASS Linux reload, native', sys.argv[1], 'and RAM')
PY
