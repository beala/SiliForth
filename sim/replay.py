"""Verify the captured hardware session against a fresh RAM server."""
import pathlib
import struct
import sys

root = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / 'host'))
from ram import BASE, Memory  # noqa: E402

memory = Memory((root/'build/smoke.bin').read_bytes())
lines = (root/'results/mipi.txt').read_text().splitlines()
inputs = next(s.split() for s in lines if s.startswith('inputs '))
expected = int(inputs[-1],16)
for i, x in enumerate(inputs[1:5]):
    memory.load(BASE + 0x30000+i*65536, struct.pack('<I',int(x,16)))
refills = 0
for line in lines:
    fields = line.split()
    if len(fields) != 4 or fields[0] != 'CSI' or not fields[1].isdigit():
        continue
    raw = bytes.fromhex(fields[2])
    assert memory.seq == int(fields[1]), line
    assert memory.handle(raw), line
    if struct.unpack_from('<I',raw,4)[0] == BASE+0x30000:
        refills += 1
assert (refills,memory.reads,memory.writes) == (2,128,3)
for offset in (0xfffc,0x20000):
    assert struct.unpack_from('<I',memory.buf,offset)[0] == expected
print(f'PASS hardware trace, 131 CRCs, stack and mailbox = {expected:#010x}')
