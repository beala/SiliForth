"""Use only inside board/test-pi.sh after the custom SRAM image is loaded."""
import fcntl
import os
from pathlib import Path
import select
import struct
import time
from ram import SmokeMemory

WIDTH = 3072
HEIGHT = 1080
BLACK = bytes(WIDTH * HEIGHT)


def encode(raw):
    lines = []
    for i, word in enumerate(struct.unpack('<4I', raw)):
        bits = i | word << 2
        row = bytearray(16*3)
        row.extend(b'\xff' * (56*3))
        for k in range(34):
            row.extend(bytes(8*3))
            row.extend(b'\xff' * ((16 if bits >> k & 1 else 8)*3))
        lines.append(row.ljust(WIDTH, b'\0'))
    return b''.join(lines) * (HEIGHT//4)


def write_frame(fd, frame):
    limit = time.monotonic()+2
    pos = 0
    while pos < len(frame):
        try:
            n = os.write(fd, frame[pos:])
        except BlockingIOError:
            if time.monotonic()>limit:
                raise
            time.sleep(.01)
        else:
            if not n:
                raise IOError("DSI stopped")
            pos += n


def run():
    ram = SmokeMemory(Path('build/smoke.bin').read_bytes())
    csi = os.open('/dev/csi_stream0', os.O_RDONLY | os.O_NONBLOCK)
    dsi = None
    t0 = time.monotonic()
    last = t0
    n = 0
    samples = []
    try:
        while time.monotonic()-last < 5 and time.monotonic()-t0 < 15:
            if not select.select([csi], [], [], .2)[0]:
                continue
            try:
                data = os.read(csi, 131072)
            except BlockingIOError:
                continue
            if not data:
                continue
            if not n:
                print('CSI first',len(data),data[:32].hex())
            n += len(data)
            pos = data.find(b'\xd3')
            if pos < 0:
                continue
            raw = data[pos:pos+16]
            if raw == ram.previous:
                continue
            response = ram.handle(raw)
            if not response:
                continue
            now = time.monotonic()
            if ram.seq > 3:
                samples.append(now-last)
            last = now
            print('CSI',ram.seq-1,raw.hex(),round(now-t0,5))
            if dsi is None:
                dsi = os.open('/dev/dsi_stream0', os.O_WRONLY)
            write_frame(dsi,encode(response))
            if ram.passed():
                print('PASS CSI/DSI',ram.reads,ram.writes,'refills',ram.refills,'result',ram.buf[0x20000:0x20004].hex())
                print('mean host interval ms',1000*sum(samples)/len(samples))
                samples.sort()
                print("host interval ms min median p95 max", *(round(samples[i]*1000,3) for i in (0,len(samples)//2,int(len(samples)*.95),-1)))
                time.sleep(.1)
                return
        raise RuntimeError('MIPI timed out')
    finally:
        if dsi is not None:
            write_frame(dsi,BLACK)
            time.sleep(.1)
            os.close(dsi)
        print("link",struct.unpack("<16I6Q",fcntl.ioctl(csi,0x80704303,bytes(112))))
        phy = fcntl.ioctl(csi,0x80084304,bytes(8))
        print('CSI bytes',n,'phy',phy.hex(),'reads',ram.reads,'writes',ram.writes)
        os.close(csi)


if __name__ == '__main__':
    run()
