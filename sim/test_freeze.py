"""Check the Verilog generator against the request sim/forth.sh exports."""
import sys
sys.path.insert(0, 'linux')
import freeze

request = freeze.parse(open('build/poly.req').read())
assert request['arity'] == 1 and len(request['gates']) == 8
for x in (2, -4, 0, 123456789, 0xffffffff):
    want = (3*x*x + 5*x + 7) & 0xffffffff
    assert freeze.evaluate(request, x, 0) == want, x
text = freeze.verilog(request)
assert 'g0 <= x * x;' in text and "32'h00000003" in text
assert "assign signature = 32'h%08x;" % request['sign'] in text
assert "assign latency = 32'd4;" in text, text
damaged = open('build/poly.req').read().replace(' 7 0 0 3 ', ' 7 0 0 4 ', 1)
try:
    freeze.parse(damaged)
except ValueError:
    pass
else:
    raise SystemExit('a changed request kept its signature')
for bad in ('', '0 0 0', 'zz', '0 3 0 0', '0 0 9 0'):
    try:
        freeze.parse(bad)
    except ValueError:
        continue
    raise SystemExit('accepted ' + repr(bad))
print('PASS freeze generator')
print(text)


def signed(fields):
    value = 2166136261
    for f in fields:
        value = ((value ^ f)*16777619) & freeze.MASK
    return ' '.join('%08x' % f for f in [value]+fields)


# Requests from the previous guest still work on an updated agent.
old = freeze.parse(signed([1, 2, 1, 3, 0, 0, 0]))
assert freeze.evaluate(old, 9) == 81
assert 'g0 <= x * x;' in freeze.verilog(old)
assert freeze.evaluate(freeze.parse(open('build/letters.req').read())) == b'A01\nB01\nC01\n'
for bad in [
    [0xf003, 1, 0, 22, 0, 0],  # no end
    [0xf003, 2, 0, 21, 0, 1, 0, 0, 0, 0],  # uninitialized stack slot
    [0xf003, 2, 0, 21, 0, 1, 8, 0, 0, 0],  # uninitialized index
    [0xf003, 2, 1, 21, 0, 1, 16, 0, 0, 0, 1, 0, 0, 0],  # indirect uninitialized use
    [0xf003, 3, 0, 22, 0, 0, 29, 1, 0, 0, 0, 0],  # loop without do
    [0xf003, 2, 0, 22, 1, 0, 0, 0, 0],  # jump on cr
    [0xf002, 1, 1, 0, 0, 0, 1],  # nonexistent argument
    [0xf002, 1, 1, 1, 8, 0, 8, 8, 8],  # initial state depends on itself
    [0xf002, 1, 1, 0, 0, 1, 16, 32, 0, 0, 16],  # cyclic select
    [0xf002, 1, 1, 0, 0, 1, 16, 7, 0, 1, 42],  # invalid literal
    [0xf002, 2, 2, 0, 0, 0, 0],  # missing output
]:
    try:
        freeze.parse(signed(bad))
    except ValueError:
        continue
    raise SystemExit('accepted malformed circuit ' + repr(bad))
print('PASS legacy requests and circuit validation')

# Names vary across placements. The third clock can fail independently.
import json
clocks = {name: dict(achieved=mhz, constraint=target) for name, mhz, target in
          [('core', 65, 40), ('lane1.sclk', 102, 100.01), ('dense_rx.fast', 179, 160)]}
assert freeze.timing(json.dumps(dict(fmax=clocks))) == 179
for name in clocks:
    partial = clocks.copy()
    del partial[name]
    assert freeze.timing(json.dumps(dict(fmax=partial))) is None
    partial[name] = dict(clocks[name], achieved=1)
    assert freeze.timing(json.dumps(dict(fmax=partial))) is None
assert freeze.timing(b'') is None
print('PASS freeze checks all three routed clocks')
