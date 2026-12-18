import struct
import unittest
from ram import BASE, SIZE, Memory, record
from mipi import encode, BLACK


class Protocol(unittest.TestCase):
    def test_transactions(self):
        m = Memory(b'abcd')
        req = record(0x2fd3, BASE, 0)
        self.assertEqual(m.handle(req), record(0x2f5a, BASE, 0x64636261))
        self.assertEqual(m.handle(req), m.response)
        self.assertEqual(m.reads, 1)
        for bad in [req[:-1], record(0x6fd3, BASE, 0), record(0x4fd3, BASE+1, 0),
                    record(0x4fd3, BASE-4, 0), record(0x4fd3, BASE+SIZE, 0)]:
            self.assertIsNone(m.handle(bad))
        write = record(0x52d3, BASE, 0x7700)
        for i in range(128):
            self.assertIsNone(m.handle((int.from_bytes(write,'little')^(1<<i)).to_bytes(16,'little')))
        self.assertEqual(m.handle(write), record(0x525a, BASE, 0x64637761))
        self.assertEqual(m.handle(write), m.response)
        self.assertEqual(m.writes, 1)
        self.assertEqual(m.buf[:4], b'awcd')
        self.assertIsNone(m.handle(req))

    def test_frame(self):
        words = (0x12345678,0x90abcdef,0,0xffffffff)
        f = encode(struct.pack('<4I',*words))
        self.assertEqual(len(f), len(BLACK))
        for i, word in enumerate(words):
            row=f[i*3072:(i+1)*3072:3]
            pulses=[len(p) for p in row.split(b'\0') if p]
            self.assertEqual(pulses[0],56)
            self.assertEqual(len(pulses),35)
            self.assertEqual(sum((n==16)<<j for j,n in enumerate(pulses[1:])),word<<2|i)


if __name__ == '__main__':
    unittest.main()
