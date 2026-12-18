"""Inspect build/run.trace.new. These are timed demand fills, after prefetch."""
import argparse
from collections import Counter
from statistics import median, mean
import struct


def summary(trace, start, end):
    rows = [(t, x) for t, x in trace if start <= t < end]
    gaps = [b[0]-a[0] for a,b in zip(rows,rows[1:]) if 0 < b[0]-a[0] < 1000]
    if not gaps:
        raise ValueError("no sub-millisecond fill gaps in interval")
    # Optimistic one-page lookaside buffer. A dirty victim needs a real
    # request even if we already have its replacement. Ignore UART/device
    # invalidations and transfer time. Existing stream hits aren't in this log.
    hits = dirty = bursts = 0
    page = None
    available = set()
    for _, x in rows:
        address = x & 0x7ffffff
        dirty += x >> 31
        if x >> 31 == 0 and address in available:
            hits += 1
            available.remove(address)
        else:
            page = address & ~4095
            bursts += 1
            available = set(range(page, page+4096, 128)) - {address}
    print(f'{len(rows)} fills, {dirty} dirty. Gaps <1 ms: median {median(gaps):.0f}, mean {mean(gaps):.1f} us')
    periods = Counter(round(g / 45.6) for g in gaps)
    print('Nearest CSI periods: ' + ' '.join(f'{k}={periods[k]/len(gaps):.1%}' for k in range(2,7)))
    print(f'Ideal page hits {hits}/{len(rows)} ({hits/len(rows):.1%}), '
          f'{bursts} pages, {len(rows)/bursts:.2f} lines used per page')


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('trace', nargs='+')
    p.add_argument('--start',type=float,default=0,help='seconds from server start')
    p.add_argument('--end',type=float,default=float('inf'))
    args = p.parse_args()
    for path in args.trace:
        with open(path,'rb') as f:
            print(path)
            summary(struct.iter_unpack('<II', f.read()), args.start*1e6, args.end*1e6)
