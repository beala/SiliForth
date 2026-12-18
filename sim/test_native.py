"""Drive the generated Verilog through the same slots as the Linux guest."""
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, 'linux')
import freeze


def test(name, vectors):
    request = freeze.parse(Path(f'build/{name}.req').read_text())
    prefix = Path('build') / name
    prefix.with_suffix('.sv').write_text(freeze.verilog(request))
    bench = """
module tb;
    integer n,t;
    reg clk=0,reset=1,wr=0;
    reg [5:0] slot;
    reg [31:0] data;
    wire [31:0] result;
    wire mem_valid,mem_we;
    wire [21:0] mem_addr;
    wire [31:0] mem_wdata;
    reg mem_ready=0;
    reg [31:0] mem_rdata=0;
    fabric dut(.*);
    always #1 clk=!clk;
    task write_slot(input [5:0] addr,input [31:0] value);
        begin slot=addr;data=value;wr=1;@(negedge clk);wr=0;end
    endtask
    task check_slot(input [5:0] addr,input [31:0] value);
        begin
            slot=addr; #0;
            if(result!==value)$fatal(1,"vector %d slot %d got %h expected %h",n,addr,result,value);
        end
    endtask
    reg [31:0] values[0:VECTOR_END];
    initial begin
        $readmemh("VECTOR_PATH",values);
        @(negedge clk);reset=0;n=0;
        check_slot(13,32'hSIGNATURE);
        for(n=0;n<VECTORS;n=n+1)begin
            WRITE_INPUTS
            write_slot(15,1);
            check_slot(15,0);
            for(t=0;t<300000 && result===0;t=t+1)@(negedge clk);
            CHECK_OUTPUTS
        end
        $display("PASS NAME RTL: %0d vectors",n);
        $finish;
    end
endmodule
"""
    data = []
    ins, outs = request['arity'], len(request['results'])
    stride = ins+outs+1
    for args, expected in vectors:
        try:
            value = freeze.evaluate(request, *args)
        except TimeoutError:
            value = None
        assert value == expected, (name, args, value, expected)
        results = (0,)*outs if value is None else (value,) if outs == 1 else value
        data.extend((*args, 2 if value is None else 1, *results))
    vector_path = prefix.with_suffix('.hex')
    vector_path.write_text(''.join('%08x\n' % (x & freeze.MASK) for x in data))
    writes = [f'write_slot({i if i<2 else i+16},values[n*{stride}+{i}]);' for i in range(ins)]
    checks = [f'check_slot(15,values[n*{stride}+{ins}]);']
    checks += [f'if(values[n*{stride}+{ins}]==1)check_slot({24+i},values[n*{stride}+{ins+1+i}]);'
               for i in range(outs)]
    for key, value in dict(VECTORS=len(data)//stride, VECTOR_END=len(data)-1, VECTOR_PATH=vector_path,
                           SIGNATURE='%08x' % request['sign'], NAME=name, WRITE_INPUTS='\n'.join(writes),
                           CHECK_OUTPUTS='\n'.join(checks)).items():
        bench = bench.replace(key, str(value))
    tb = prefix.with_suffix('.tb.sv')
    tb.write_text(bench)
    binary = prefix.with_suffix('.vvp')
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-s', 'tb', '-o', binary,
                    'rtl/fabric.sv', prefix.with_suffix('.sv'), tb], check=True)
    subprocess.run(['vvp', binary], check=True, timeout=60)


def pixels():
    for y in range(-4608, 4609, 384):
        for x in range(-8192, 4097, 192):
            r = i = 0
            for count in range(1, 33):
                r, i = x + (r*r-i*i)//4096, y + r*i//2048
                if r*r+i*i > 4*4096**2:
                    break
            yield (x, y), count


test('pixel', pixels())
test('choice', [((1, 3, 7), (7, 3)), ((0, 3, 7), (3, 8)), ((-2, 9, -1), (0xffffffff, 9))])
test('poly', [((x,), (3*x*x+5*x+7) & freeze.MASK) for x in range(-128, 128)])
test('bounded', [((0,), None), ((1,), 1), ((4096,), 4096), ((4097,), None)])
test('shifts', [((-2,), (0xfffffff0, 0x7fffffff)), ((0,), (0, 9)), ((7,), (56, 3))])


def stream():
    request = freeze.parse(Path('build/mandel.req').read_text())
    picture = bytearray()
    for i, (_, k) in enumerate(pixels(), 1):
        picture.extend(b'#' if k == 32 else b' ' if k < 3 else b'.' if k < 5 else b'+' if k < 9 else b'*')
        if i % 65 == 0:
            picture.append(10)
    assert len(picture) == 1650 and freeze.evaluate(request) == picture
    Path('build/mandel.hex').write_text(''.join('%02x\n' % c for c in picture))
    Path('build/mandel.sv').write_text(freeze.verilog(request))
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-s', 'stream_tb', '-o', 'build/stream.vvp',
                    'rtl/fabric.sv', 'build/mandel.sv', 'sim/stream_tb.sv'], check=True)
    subprocess.run(['vvp', 'build/stream.vvp'], check=True, timeout=60)


stream()


for name in ('tick', 'clock', 'acc'):
    req = freeze.parse(Path(f'build/{name}.req').read_text())
    bank = [40, 5, 3, 9]
    if name == 'acc':
        assert freeze.evaluate(req, 7, registers=bank) == (12,)
        assert freeze.evaluate(req, -1, registers=bank) == (12,)
    else:
        assert freeze.evaluate(req, registers=bank) == ()
        assert bank == [41, 5, 3, 9]
    module = Path(f'build/{name}.sv')
    module.write_text(freeze.verilog(req))
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-D'+name.upper(), '-s', 'register_tb',
                    '-o', 'build/register.vvp', 'rtl/fabric.sv', module, 'sim/register_tb.sv'], check=True)
    subprocess.run(['vvp', 'build/register.vvp'], check=True, timeout=10)


def life():
    """Life as a free-running machine, against a rule written cell by cell."""
    def generation(lo, hi):
        grid = [[((lo, hi)[r >> 2] >> (8*(r & 3)+c)) & 1 for c in range(8)] for r in range(8)]
        out = [0, 0]
        for r in range(8):
            for c in range(8):
                k = sum(grid[(r+dr) & 7][(c+dc) & 7] for dr in (-1, 0, 1) for dc in (-1, 0, 1)) - grid[r][c]
                if k == 3 or (k == 2 and grid[r][c]):
                    out[r >> 2] |= 1 << (8*(r & 3)+c)
        return tuple(out)

    req = freeze.parse(Path('build/life.req').read_text())
    assert req['continuous'] and len(req['gates']) > 64
    glider = 459778
    bank = [glider, 0, 32, 0]
    for _ in range(40):
        assert freeze.evaluate(req, registers=bank) == ()
    assert bank == [glider, 0, 0, 32], bank
    lo, hi = 0x6c1f93a5, 0x39e0c7d2
    gens = 1400
    table = []
    bank = [lo, hi, MASK, 0]
    for g in range(gens+1):
        assert bank == [lo, hi, MASK-g, g], g
        table += [lo, hi]
        lo, hi = generation(lo, hi)
        freeze.evaluate(req, registers=bank)
    Path('build/life.hex').write_text(''.join('%08x\n' % v for v in table))
    text = freeze.verilog(req)
    Path('build/life.sv').write_text(text)
    latency = int(text.split("assign latency = 32'd")[1].split(';')[0])
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-DSOUP_GENS=%d' % gens, '-DSOUP_PATH="build/life.hex"',
                    "-DSIGNATURE=32'h%08x" % req['sign'], "-DGLIDER=32'd%d" % glider, '-DLATENCY=%d' % latency,
                    '-s', 'life_tb', '-o', 'build/life.vvp', 'rtl/fabric.sv', 'build/life.sv', 'sim/life_tb.sv'],
                   check=True)
    subprocess.run(['vvp', 'build/life.vvp'], check=True, timeout=60)
    print('Life latency', latency, 'clocks per generation plus one')


MASK = freeze.MASK
life()


def local_machine(name, steps, bank, seed=11, fill=None):
    """A machine with local memory against the agent's model, step by step."""
    import random
    req = freeze.parse(Path('build/%s.req' % name).read_text())
    assert req['machine'] and req['local']
    rng = random.Random(seed)
    local = fill or [rng.getrandbits(32) for _ in range(512)]
    table, memory, trace = list(local), {}, list(bank)
    for _ in range(steps):
        assert freeze.evaluate(req, registers=bank, memory=memory, local=local) == b''
        trace += bank
    assert not memory
    Path('build/%s.hex' % name).write_text(''.join('%08x\n' % v for v in table+local+trace))
    Path('build/%s.sv' % name).write_text(freeze.verilog(req))
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-DSTEPS=%d' % steps, '-DTABLE_PATH="build/%s.hex"' % name,
                    "-DSIGNATURE=32'h%08x" % req['sign'], '-s', 'local_tb', '-o', 'build/%s.vvp' % name,
                    'rtl/fabric.sv', 'build/%s.sv' % name, 'sim/local_tb.sv'], check=True)
    subprocess.run(['vvp', 'build/%s.vvp' % name], check=True, timeout=300)


def processor(name):
    """The frozen Forth CPU running a loaded word, an instruction at a time,
    against the agent's model: registers after each, then memory."""
    req = freeze.parse(Path('build/cpu.req').read_text())
    assert req['machine'] and req['local'] and req['continuous']
    values = [int(x, 16) for x in Path('build/cpu-%s.img' % name).read_text().split()]
    bank, halt = values[:4], values[4]
    code, local = values[5:-512], values[-512:]
    assert bank[0] == 0 and halt == len(code)-1 and len(code) <= 1024
    code += [0]*(1024-len(code))
    memory = {}
    table, trace, steps = list(local), list(bank), 0
    while bank[0] != halt:
        assert freeze.evaluate(req, registers=bank, memory=memory, local=local, rom=code) == b''
        trace += bank
        steps += 1
        assert steps < 3000
    pairs = sorted(memory.items())
    assert all(a >> 19 == 6 or a < 4096 for a, v in pairs)
    Path('build/cpu-%s.hex' % name).write_text(''.join('%08x\n' % v for v in table+local+trace))
    Path('build/cpu-%s.code' % name).write_text(''.join('%08x\n' % v for v in code))
    Path('build/cpu-%s.pairs' % name).write_text(''.join('%08x\n%08x\n' % p for p in pairs+[(0, 0)]))
    Path('build/cpu.sv').write_text(freeze.verilog(req))
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-DCPU', '-DSTEPS=%d' % steps, '-DPAIRS=%d' % len(pairs),
                    '-DPROGRAM="%s"' % name, '-DTABLE_PATH="build/cpu-%s.hex"' % name,
                    '-DCODE_PATH="build/cpu-%s.code"' % name, '-DPAIRS_PATH="build/cpu-%s.pairs"' % name,
                    "-DSIGNATURE=32'h%08x" % req['sign'], '-s', 'local_tb', '-o', 'build/cpu.vvp',
                    'rtl/fabric.sv', 'build/cpu.sv', 'sim/local_tb.sv'], check=True)
    subprocess.run(['vvp', 'build/cpu.vvp'], check=True, timeout=600)


def machines():
    """Machines with coprocessor memory, branches, registers and printing."""
    def generation(rows):
        out = []
        for r in range(32):
            word = 0
            for c in range(32):
                k = sum((rows[(r+dr) & 31] >> ((c+dc) & 31)) & 1 for dr in (-1, 0, 1) for dc in (-1, 0, 1))
                alive = (rows[r] >> c) & 1
                if k-alive == 3 or (k-alive == 2 and alive):
                    word |= 1 << c
            out.append(word)
        return out

    req = freeze.parse(Path('build/life32.req').read_text())
    assert req['machine'] and req['continuous']
    import random
    rng = random.Random(5)
    rows = [rng.getrandbits(32) & rng.getrandbits(32) for _ in range(32)]
    gens = 40
    table, memory, bank = [], dict(enumerate(rows)), [0, MASK, 0, 77]
    for g in range(gens+1):
        page = 32*(g & 1)
        assert bank == [page, MASK-g, g, 77], (g, bank)
        assert [memory.get(page+r, 0) for r in range(32)] == rows, g
        table += rows
        rows = generation(rows)
        assert freeze.evaluate(req, registers=bank, memory=memory) == b''
    bank = [0, 0, 5, 77]
    freeze.evaluate(req, registers=bank, memory=memory)
    assert bank == [0, 0, 5, 77]
    Path('build/life32.hex').write_text(''.join('%08x\n' % v for v in table))
    Path('build/life32.sv').write_text(freeze.verilog(req))
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-DGENS=%d' % gens, '-DTABLE_PATH="build/life32.hex"',
                    "-DSIGNATURE=32'h%08x" % req['sign'], '-s', 'machine_tb', '-o', 'build/machine.vvp',
                    'rtl/fabric.sv', 'build/life32.sv', 'sim/machine_tb.sv'], check=True)
    subprocess.run(['vvp', 'build/machine.vvp'], check=True, timeout=120)
    # 1024 columns by 3 rows: nested loops and a row count in a register.
    req = freeze.parse(Path('build/lifebig.req').read_text())
    assert req['machine'] and req['continuous']
    height, gens = 3, 3
    def wide(g):
        out = []
        for r in range(height):
            for w in range(32):
                word = 0
                for b in range(32):
                    c = w*32+b
                    k = sum((g[((r+dr) % height)*32+((c+dc) & 1023)//32] >> ((c+dc) & 31)) & 1
                            for dr in (-1, 0, 1) for dc in (-1, 0, 1))
                    alive = (g[r*32+w] >> b) & 1
                    if k-alive == 3 or (k-alive == 2 and alive):
                        word |= 1 << b
                out.append(word)
        return out
    g = [rng.getrandbits(32) for _ in range(32*height)]
    table, memory, bank = list(g), dict(enumerate(g)), [0, gens, 0, height]
    for n in range(gens):
        g = wide(g)
        table += g
        assert freeze.evaluate(req, registers=bank, memory=memory) == b''
        assert [memory.get(bank[0]+i, 0) for i in range(32*height)] == g, n
    assert bank == [32768*(gens & 1), 0, gens, height]
    Path('build/lifebig.hex').write_text(''.join('%08x\n' % v for v in table))
    Path('build/lifebig.sv').write_text(freeze.verilog(req))
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-DBIG', '-DRAMBITS=17', '-DGENS=%d' % gens, '-DROWS=%d' % height,
                    '-DTABLE_PATH="build/lifebig.hex"', "-DSIGNATURE=32'h%08x" % req['sign'], '-s', 'machine_tb',
                    '-o', 'build/lifebig.vvp', 'rtl/fabric.sv', 'build/lifebig.sv', 'sim/machine_tb.sv'], check=True)
    subprocess.run(['vvp', 'build/lifebig.vvp'], check=True, timeout=300)
    local_machine('local', 60, [1, 0, 0, 0])
    for name in ('collatz', 'grid', 'memory', 'shuffle', 'fact'):
        processor(name)
    req = freeze.parse(Path('build/spell.req').read_text())
    assert req['machine'] and not req['continuous']
    bank = [0, 1, 7, 0]
    assert freeze.evaluate(req, registers=bank, memory={}) == b'B--D\n' and bank == [0, 1, 8, 0]
    Path('build/spell.sv').write_text(freeze.verilog(req))
    subprocess.run(['iverilog', '-g2012', '-DNATIVE', '-DSPELL', "-DSIGNATURE=32'h%08x" % req['sign'],
                    '-s', 'machine_tb', '-o', 'build/spell.vvp',
                    'rtl/fabric.sv', 'build/spell.sv', 'sim/machine_tb.sv'], check=True)
    subprocess.run(['vvp', 'build/spell.vvp'], check=True, timeout=60)


machines()
