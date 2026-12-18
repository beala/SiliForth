#!/bin/bash
# Linux integration test for a frozen machine that uses coprocessor memory.
# The same generated module is present on both sides of the simulated
# reset, the agent's ready reply is in the input stream, and memory requests
# go through the real arbiter in rtl/soc.sv.
set -euo pipefail
bash sim/forth.sh >build/host.log
python3 linux/freeze.py verilog build/life32.req >build/frozen.sv
verilator --cc --exe --build -j 6 -Wno-fatal --top-module soc -DFORTH -DNATIVE \
    build/frozen.sv rtl/fabric.sv rtl/soc.sv cluster.v ram.v sim/run.cpp
script=$(printf 'forth\n'; grep -v '^\\' demo/life32.fs | grep .
         # The machine needs a few thousand clocks for two generations.
         printf ': nap 3000 0 do loop ;\n64 fuel ! freeze life 0 fuel !\n\036R\nlife 2 fuel ! nap gen @ . page @ . show 9 100 m! 100 m@ .\ntiming\nhalt\nbye\nmem')
QR_INPUT="$script"$'\n' obj_dir/Vsoc >build/life32-linux.log
python3 - <<'PY'
from pathlib import Path
guest = Path('build/life32-linux.log').read_bytes().replace(b'\r', b'').decode()
assert '[reload 1 ' in guest and 'Frozen life: 64/64 passes match software' in guest
assert 'Controller: if do m@ m@ m@ m! loop then again' in guest
rows = [0]*32
rows[14], rows[15], rows[16] = 196608, 98304, 65536
for _ in range(2):
    rows = [sum(1 << c for c in range(32)
                if (k := sum((rows[(r+dr) & 31] >> ((c+dc) & 31)) & 1 for dr in (-1, 0, 1) for dc in (-1, 0, 1))
                    - (rows[r] >> c & 1)) == 3 or (k == 2 and rows[r] >> c & 1))
            for r in range(32)]
picture = ''.join(''.join('#' if row >> c & 1 else '.' for c in range(32))+'\n' for row in rows)
assert 'ok> 2\n0\n'+picture+'9\nok> ' in guest, guest[-3000:]
assert 'RAM test passed' in guest
print('PASS Linux reload, a frozen machine with coprocessor memory, the window and RAM')
PY
