"""Stop-and-wait RAM service shared by the ER1 diagnostic and MIPI streams."""
import struct
import zlib

BASE = 0x40000000
SIZE = 128 << 20
SEQ_MASK = (1 << 19) - 1


def record(tag, addr, data):
    body = struct.pack('<III', tag, addr, data)
    return body + struct.pack('<I', zlib.crc32(body))


class Memory:
    def __init__(self, image=b''):
        self.buf = bytearray(SIZE)
        self.load(BASE, image)
        self.seq = 1
        self.previous = self.response = None
        self.reads = self.writes = 0

    def load(self, addr, data):
        offset = addr - BASE
        if offset < 0 or offset + len(data) > SIZE:
            raise ValueError('image outside RAM')
        self.buf[offset:offset + len(data)] = data

    def handle(self, raw):
        if len(raw) != 16 or raw[0] != 0xd3:
            return None
        if raw == self.previous:
            return self.response
        tag, addr, value, crc = struct.unpack('<IIII', raw)
        if zlib.crc32(raw[:12]) != crc or tag >> 13 != self.seq:
            return None
        pos = addr - BASE
        if pos & 3 or not 0 <= pos <= SIZE - 4:
            return None
        if tag & 0x1000:
            for lane in range(4):
                if tag & (0x100 << lane):
                    self.buf[pos + lane] = (value >> (8*lane)) & 255
            self.writes += 1
        else:
            self.reads += 1
        word, = struct.unpack_from('<I', self.buf, pos)
        self.previous = bytes(raw)
        self.response = record((tag & ~255) | 0x5a, addr, word)
        self.seq = (self.seq + 1) & SEQ_MASK
        return self.response


class SmokeMemory(Memory):
    def __init__(self, image):
        import secrets
        super().__init__(image)
        words = [secrets.randbits(32) for _ in range(4)]
        for i, v in enumerate(words):
            self.load(BASE+0x30000+i*0x10000, struct.pack('<I',v))
        a,b,c,d = words
        self.expected = (((a^b^c^d)+a) & 0xffff00ff) | 0xab00
        self.refills = self.output_writes = 0
        print('inputs', *(hex(x) for x in words), 'expected',hex(self.expected))

    def handle(self, raw):
        old = self.seq
        response = super().handle(raw)
        if self.seq != old:
            tag, addr = struct.unpack_from('<II', raw)
            if addr == BASE+0x30000 and not tag & 0x1000:
                self.refills += 1
            if addr == BASE+0x20000 and tag & 0x1000:
                self.output_writes += 1
        return response

    def passed(self):
        result, = struct.unpack_from('<I',self.buf,0x20000)
        stack, = struct.unpack_from('<I',self.buf,0xfffc)
        return (self.output_writes==1 and self.refills>=2 and self.writes==3
                and result==stack==self.expected)
