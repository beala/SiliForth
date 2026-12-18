import pathlib
import subprocess
import sys
import struct
from ram import SmokeMemory

mem = SmokeMemory(pathlib.Path('build/smoke.bin').read_bytes())
proc = subprocess.Popen(sys.argv[1:], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
reply = bytes(16)
passed = False
try:
    for line in proc.stdout:
        if line.strip() == 'READY':
            break
    for i in range(500):
        print(' '.join('%08x' % v for v in struct.unpack('<4I', reply)), file=proc.stdin, flush=True)
        line = proc.stdout.readline()
        if not line:
            raise RuntimeError('OpenOCD closed its output')
        if i < 5 or i % 100 == 0:
            print(i, line.strip(), flush=True)
        if not line.startswith('SCAN '):
            continue
        a,b,c,d,status = (int(x,16) for x in line.split()[1:])
        reply = mem.handle(struct.pack('<4I', a,b,c,d)) or bytes(16)
        if status:
            passed = (status == 80 and mem.passed())
            break
finally:
    if proc.poll() is None:
        print('end',file=proc.stdin,flush=True)
        proc.wait(timeout=5)
print('reads',mem.reads,'writes',mem.writes,'result',mem.buf[0x20000:0x20004].hex())
if not passed or proc.returncode:
    raise SystemExit('ER1 smoke failed')
print('PASS ER1 RV32')
