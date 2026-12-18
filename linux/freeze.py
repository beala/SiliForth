"""Turn a frozen Forth word into a bitstream and hand it to a live session.

Run on the workstation from the project root while a guest is running:

    python3 linux/freeze.py agent          # serve requests until stopped
    python3 linux/freeze.py agent --once   # serve one request, then exit
    python3 linux/freeze.py verilog FILE   # print the module for a request

The guest's `freeze NAME` leaves a request in the session directory on the
Pi. The agent writes a Verilog module for it, builds the FPGA image on the
build host with several routing seeds, and copies the best one that
met timing back to the Pi. The waiting guest suspends to move onto it.

Only numbers from the request reach the Verilog. Nothing in it is passed
to a shell.
"""
import hashlib
import json
import os
import subprocess
import sys
import time



def site():
    """Settings from site.env in the project root. The environment wins."""
    values = {}
    try:
        for line in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'site.env')):
            key, mark, value = line.strip().partition('=')
            if mark and not key.startswith('#'):
                values[key.strip()] = value.strip().strip('"\'')
    except OSError:
        pass
    values.update((k, v) for k, v in os.environ.items() if k.startswith(('QUADRF_', 'BUILD_', 'FREEZE_')))
    return values


SITE = site()
PI = SITE.get('QUADRF_HOST', '')
SEEDS = tuple(int(s) for s in SITE.get('FREEZE_SEEDS', '18 19 20 21').split())
TREE = SITE.get('BUILD_TREE', '')
TOOLS = SITE.get('BUILD_PATH', '/opt/oss-cad-suite/bin')
NAMES = {1: '+', 2: '-', 3: '*', 4: '&', 5: '|', 6: '^'}
LIT = 7
MASK = 0xffffffff


LT, EQ, SHL, SHR, SAR, SELECT = 13, 14, 16, 17, 18, 32
NAMES.update({LT: '<', EQ: '==', SHL: '<<', SHR: '>>', SAR: '>>>', SELECT: '?'})
LIMIT = 4096


# F003 blocks encode (action, loop target, wire count, wires...). The last
# wires supply operands consumed at the boundary, e.g. limit and start.
END, EMIT, CR, BEGIN, UNTIL, DO, LOOP = 0, 21, 22, 26, 27, 28, 29
POPS = {END: 0, EMIT: 1, CR: 0, BEGIN: 0, UNTIL: 1, DO: 2, LOOP: 0}
# F005 machines add branches, an endless loop and coprocessor memory. Each
# block also names the next value of the four persistent registers.
IF, ELSE, THEN, AGAIN, MFETCH, MSTORE = 23, 24, 25, 34, 35, 36
MACHINE_POPS = {**POPS, IF: 1, ELSE: 0, THEN: 0, AGAIN: 0, MFETCH: 1, MSTORE: 2}
CELLS = 1 << 22
# F006 is F005 plus a 512-cell local RAM. Gate SFETCH reads it and each block
# names one store: enable, address and data wires.
SFETCH, LOCAL = 38, 512
# Gate CFETCH reads a 1,024-cell code memory that only the guest writes.
CFETCH, ROM = 40, 1024
# Cheap gates and what each adds to a path, in estimated nanoseconds. A
# chain of them may run up to CHAIN before a register. The longest path is
# then CHAIN plus one adder, comparison or shifter, well inside the 25 ns
# clock. RAM_OUT is a block RAM's clock to output.
CHEAP = {4: 1.5, 5: 1.5, 6: 1.5, SELECT: 2.5}
CHAIN, RAM_OUT = 10.0, 4.0


def parse_blocks(fields, machine=False, local=False):
    length, count = fields[3:5] if machine else fields[2:4]
    pops = MACHINE_POPS if machine else POPS
    if not 1 <= length <= 24:
        raise ValueError('block count')
    pos, blocks = 5 if machine else 4, []
    for _ in range(length):
        if pos+3 > len(fields):
            raise ValueError('missing block')
        op, target, width = fields[pos:pos+3]
        pos += 3
        if op not in pops or not 0 <= width-pops[op] <= 8 or pos+width+4*machine+3*local > len(fields):
            raise ValueError('invalid block')
        if machine:
            store = fields[pos+width+4:pos+width+7] if local else None
            blocks.append((op, target, fields[pos:pos+width], fields[pos+width:pos+width+4], store))
            pos += 4+3*local
        else:
            blocks.append((op, target, fields[pos:pos+width]))
        pos += width
    return blocks, count, pos


def check_machine(blocks, count, continuous):
    """Shape only. The guest checks the machine against its own software."""
    last = AGAIN if continuous else END
    for index, (op, target, wires, update, store) in enumerate(blocks):
        if (op in (END, AGAIN)) != (index == len(blocks)-1) or (index == len(blocks)-1 and op != last):
            raise ValueError('missing or premature end')
        if any(w >= 16+count for w in wires+update+(store or [])):
            raise ValueError('unknown wire')
        if op in (IF, ELSE, LOOP, UNTIL):
            if not 0 <= target < len(blocks):
                raise ValueError('branch out of range')
        elif target:
            raise ValueError('unexpected branch')
        if op == MFETCH and len(wires) > 8:
            raise ValueError('stack too deep for a fetch')
    if continuous and any(b[0] in (EMIT, CR) for b in blocks):
        raise ValueError('an endless machine cannot print')


def check_blocks(blocks, gates):
    # Check transitive references at each use, even for shared expressions.
    refs = [{i} for i in range(16)]
    for op, a, b, arg in gates:
        used = set() if op == LIT else refs[a] | refs[b]
        refs.append(used | refs[arg] if op == SELECT else used)
    stack, height, level = [], 0, 0
    for index, (op, target, wires) in enumerate(blocks):
        if (op == END) != (index == len(blocks)-1):
            raise ValueError('missing or premature end')
        allowed = set(range(height)) | set(range(8, 8+level))
        if any(w >= len(refs) or not refs[w] <= allowed for w in wires):
            raise ValueError('uninitialised block operand')
        height = len(wires)-POPS[op]
        if op in (LOOP, UNTIL):
            if not stack or stack.pop() != (op, target, height):
                raise ValueError('unbalanced loop')
            level -= op == LOOP
        elif target:
            raise ValueError('unexpected branch')
        elif op in (DO, BEGIN):
            stack.append((LOOP if op == DO else UNTIL, index+1, height))
            level += op == DO
            if level > 4:
                raise ValueError('too many counters')
    if stack or height or not any(b[0] in (EMIT, CR) for b in blocks):
        raise ValueError('not a closed output word')


def stream_controller(blocks, names, delay):
    # Each block is a state, with the stack slots hard-wired to its results.
    # A pending byte holds the machine until the CPU acknowledges slot 16.
    lines = ['    reg [4:0] pc;', '    reg [6:0] wait_count;',
             '    reg [19:0] steps;', '    reg [7:0] data;',
             "    assign answers = {248'd0,data};",
             '    always @(posedge clk) begin',
             '        if(reset) begin pc<=0; status<=0; end',
             '        else if(start) begin',
             f'            pc<=1; steps<=0; status<=0; wait_count<={delay};',
             '        end else if(status==3) begin',
             '            if(take) status<=0;',
             '        end else if(pc!=0) begin',
             '            if(wait_count!=0) wait_count<=wait_count-1;',
             '            else if(steps==999999) begin pc<=0; status<=2; end',
             '            else begin',
             f'                steps<=steps+1; wait_count<={delay}; pc<=pc+1;',
             '                case(pc)']
    level = 0
    for index, (op, target, wires) in enumerate(blocks, 1):
        lines.append(f'                    {index}: begin')
        args = [names[w] for w in wires]
        body = [f's{i}<={v};' for i, v in enumerate(args[:len(args)-POPS[op]]) if v != f's{i}']
        if op == DO:
            body += [f'idx{level}<={args[-1]}; limit{level}<={args[-2]};']
            level += 1
        elif op == LOOP:
            level -= 1
            body += [f'idx{level}<=idx{level}+1;',
                     f"if(idx{level}+32'd1!=limit{level}) pc<={target+1};"]
        elif op == UNTIL:
            body += [f'if({args[-1]}==0) pc<={target+1};']
        elif op in (EMIT, CR):
            value = args[-1]+'[7:0]' if op == EMIT else "8'd10"
            body += [f'data<={value}; status<=3;']
        elif op == END:
            body += ['pc<=0; status<=1;']
        lines.extend('                        '+statement for statement in body)
        lines.append('                    end')
    lines += ['                    default: begin pc<=0; status<=2; end',
              '                endcase', '            end', '        end', '    end', 'endmodule', '']
    return lines


def parse(text):
    """F002: signature, version, arity, output count, state count, stop wire,
    gate count, output wires, (initial, next) pairs and (op, a, b, arg) gates.
    Wires 0..7 are arguments, 8..15 current state, 16 onward gate outputs.
    F003: signature, version, block count, gate count, blocks and gates.
    Wires 0..7 are stack slots and 8..11 are loop indices.
    """
    fields = [int(f, 16) for f in text.split()]
    if len(fields) < 4 or any(not 0 <= f <= MASK for f in fields):
        raise ValueError('malformed request')
    sign = fields[0]
    blocks = []
    persistent = fields[1] == 0xf004
    local = fields[1] == 0xf006
    machine = local or fields[1] == 0xf005
    continuous = 0
    if machine:
        if len(fields) < 5 or fields[2] > 1:
            raise ValueError('short machine request')
        continuous = fields[2]
        blocks, count, pos = parse_blocks(fields, True, local)
        arity, states, flag, base = 0, 0, 0, 16
        results, init, update = [], [], []
    elif persistent:
        if len(fields) < 10:
            raise ValueError('short register request')
        arity, outputs, continuous, count = fields[2:6]
        if arity > 2 or outputs > 4 or continuous > 1 or (continuous and (arity or outputs)):
            raise ValueError('invalid register dimensions')
        pos = 10+outputs
        results = fields[6:6+outputs]
        update = fields[6+outputs:pos]
        states, flag, base, init = 4, 0, 16, []
    elif fields[1] == 0xf003:
        blocks, count, pos = parse_blocks(fields)
        arity, states, flag, base = 0, 0, 0, 16
        results, init, update = [], [], []
    elif fields[1] == 0xf002 and len(fields) >= 7:
        _, _, arity, outputs, states, flag, count = fields[:7]
        pos = 7 + outputs + 2*states
        if arity > 8 or states > 8 or not 1 <= outputs <= 8 or (not states and flag):
            raise ValueError('bad circuit dimensions')
        results = fields[7:7+outputs]
        init = fields[7+outputs:pos:2]
        update = fields[8+outputs:pos:2]
        base = 16
    else:
        # Already deployed guests send the original two-wire graph.
        _, arity, result, count = fields[:4]
        if arity > 2:
            raise ValueError('bad version or arity')
        results, init, update, flag, states, pos, base = [result], [], [], 0, 0, 4, 2
    if count > 256 or len(fields) != pos+4*count:
        raise ValueError('request out of range')
    valid = set(range(arity)) | set(range(8, 8+states))
    if blocks:
        valid = set(range(16 if machine else 12))
    depends = set(range(8, 8+states))
    gates = []
    for i in range(count):
        op, a, b, arg = fields[pos+4*i:pos+4*i+4]
        refs = set() if op == LIT else {a, b}
        if op == SELECT:
            refs.add(arg)
        if op == SFETCH and (not local or a != b):
            raise ValueError('invalid local read %d' % i)
        if op == CFETCH and (not local or a != b or any(g[0] == CFETCH for g in gates)):
            raise ValueError('invalid code read %d' % i)
        if (op != LIT and op != SFETCH and op != CFETCH and op not in NAMES) or not refs <= valid or (op == LIT and (a or b)):
            raise ValueError('invalid gate %d' % i)
        if sum(g[0] == SFETCH for g in gates) == 3 and op == SFETCH:
            raise ValueError('more than three local read ports')
        if op in (SFETCH, CFETCH) and sum((g[0] == SFETCH)+2*(g[0] == CFETCH) for g in gates+[(op,)]) > 4:
            raise ValueError('more memory ports than the FPGA has block RAMs')
        if refs & depends:
            depends.add(base+i)
        valid.add(base+i)
        gates.append((op, a, b, arg))
    if not set(results+init+update+([flag] if init else [])) <= valid or depends.intersection(init):
        raise ValueError('invalid result or loop wiring')
    if machine:
        check_machine(blocks, count, continuous)
    elif blocks:
        check_blocks(blocks, gates)
    check = 2166136261
    for value in fields[1:]:
        check = ((check ^ value)*16777619) & MASK
    if check != sign:
        raise ValueError('signature does not match the graph')
    return dict(sign=sign, arity=arity, results=results, gates=gates,
                init=init, update=update, flag=flag, base=base, blocks=blocks, persistent=persistent,
                continuous=continuous, machine=machine, local=local)


def evaluate(request, *args, registers=None, memory=None, local=None, rom=None):
    """Reference semantics, including simultaneous register updates.
    A machine runs one step on four registers and a dict of memory cells.
    """
    def signed(x):
        return (x ^ 0x80000000) - 0x80000000

    def settle(state, registers=None):
        wires = [0]*request['base']
        for i in range(request['arity']):
            wires[i] = args[i] & MASK
        wires[8:8+len(state)] = state
        if registers is not None:
            wires[:len(registers)] = registers
        for op, a, b, arg in request['gates']:
            p, q = wires[a], wires[b]
            if op == LIT:
                v = arg
            elif op == SFETCH:
                v = local[p % LOCAL]
            elif op == CFETCH:
                v = rom[p % ROM]
            elif op == SELECT:
                v = p if wires[arg] else q
            elif op in (LT, EQ):
                v = -(signed(p) < signed(q) if op == LT else p == q)
            elif op in (SHL, SHR, SAR):
                v = p << (q&31) if op == SHL else (p if op == SHR else signed(p)) >> (q&31)
            else:
                v = (p+q, p-q, p*q, p&q, p|q, p^q)[op-1]
            wires.append(v & MASK)
        return wires

    if request['machine']:
        if registers is None or len(registers) != 4 or memory is None:
            raise ValueError('expected four registers and a memory')
        if request['local'] and (local is None or len(local) != LOCAL):
            raise ValueError('expected the local memory')
        slots, limits, data, pc = [0]*12, [], bytearray(), 0
        for _ in range(999999):
            op, target, refs, update, store = request['blocks'][pc]
            pc += 1
            w = settle([], slots+registers)
            args = [w[i] for i in refs]
            registers[:] = [w[i] for i in update]
            if store and w[store[0]]:
                local[w[store[1]] % LOCAL] = w[store[2]]
            if op in (END, AGAIN):
                return bytes(data)
            if op == DO:
                slots[8+len(limits)] = args.pop()
                limits.append(args.pop())
            elif op == LOOP:
                i = 7+len(limits)
                slots[i] = (slots[i]+1) & MASK
                if slots[i] == limits[-1]:
                    limits.pop()
                else:
                    pc = target
            elif op in (UNTIL, IF):
                if not args.pop():
                    pc = target
            elif op == ELSE:
                pc = target
            elif op in (EMIT, CR):
                data.append(10 if op == CR else args.pop() & 255)
            elif op == MFETCH:
                args.append(memory.get(args.pop() % CELLS, 0))
            elif op == MSTORE:
                address = args.pop() % CELLS
                memory[address] = args.pop()
            slots[:len(args)] = args
        raise TimeoutError('block limit')
    if request['persistent']:
        if registers is None or len(registers) != 4:
            raise ValueError('expected four mutable registers')
        w = settle(registers)
        registers[:] = [w[i] for i in request['update']]
        return tuple(w[i] for i in request['results'])
    if request['blocks']:
        registers, limits, data, pc = [0]*12, [], bytearray(), 0
        for _ in range(999999):
            op, target, refs = request['blocks'][pc]
            pc += 1
            w = settle([], registers)
            args = [w[i] for i in refs]
            if op == END:
                return bytes(data)
            if op == DO:
                registers[8+len(limits)] = args.pop()
                limits.append(args.pop())
            elif op == LOOP:
                i = 7+len(limits)
                registers[i] = (registers[i]+1) & MASK
                if registers[i] == limits[-1]:
                    limits.pop()
                else:
                    pc = target
            elif op == UNTIL:
                if not args.pop():
                    pc = target
            elif op in (EMIT, CR):
                if len(data) == 4096:
                    raise TimeoutError('output limit')
                data.append(10 if op == CR else args.pop() & 255)
            registers[:len(args)] = args
        raise TimeoutError('block limit')
    w = settle([])
    if request['init']:
        state = [w[i] for i in request['init']]
        for _ in range(LIMIT):
            w = settle(state)
            state = [w[i] for i in request['update']]
            if w[request['flag']]:
                break
        else:
            raise TimeoutError('iteration limit')
        w = settle(state)
    answers = tuple(w[i] for i in request['results'])
    return answers[0] if len(answers) == 1 else answers


def register_controller(request, names, delay):
    # TAKE atomically loads a snapshot from 18..21. START samples command
    # slot 23: 0 = one step, 1 = run continuously, 2 = halt at current state.
    lines = ['    reg [127:0] result;', '    reg [6:0] wait_count;',
             '    reg busy, run;', '    assign answers = {s3,s2,s1,s0,result};',
             '    always @(posedge clk) begin',
             '        if(reset || take) begin',
             '            busy<=0; run<=0; status<=0; result<=0;',
             '            {s3,s2,s1,s0}<=reset ? 0 : extra[127:0];',
             '        end else if(start) begin',
             '            busy<=!extra[161]; status<=0;',
             "            run<=%s;" % ("extra[160]" if request['continuous'] else "1'b0"),
             f'            wait_count<={delay};',
             '        end else if(busy) begin',
             '            if(wait_count!=0) wait_count<=wait_count-1;',
             '            else begin',
             f'                wait_count<={delay}; busy<=run; status<=run ? 0 : 1;']
    for i, w in enumerate(request['update']):
        lines.append(f'                s{i}<={names[w]};')
    for i, w in enumerate(request['results']):
        lines.append(f'                result[{32*i}+:32]<={names[w]};')
    return lines + ['            end', '        end', '    end', 'endmodule', '']


def machine_controller(blocks, names, depth, continuous, gates=()):
    """Blocks as for a stream, plus registers that commit with each block,
    real branches and a memory port. Slots 25 to 27 count clocks since the
    last start, clocks of those spent waiting for memory, and passes made.
    START samples slot 23: 0 runs one step,
    1 runs until halted, 2 asks a running machine to stop at the end of its
    step. TAKE acknowledges a byte, or loads the registers while stopped.
    """
    # A block waits only as long as the wires it uses take to settle.
    lines = ['    reg [6:0] wait_count, need;', '    always @* case(pc)']
    for index, (op, target, wires, update, store) in enumerate(blocks, 1):
        lines.append("        %d: need = 7'd%d;" % (index, max(depth[w] for w in wires+update+(store or [0]))))
    lines += ["        default: need = 7'd0;", '    endcase']
    lines += ['    reg [19:0] steps;', '    reg [31:0] c_run, c_mem, c_pass;',
             '    reg [7:0] data;', '    reg run, stop, mv, mw;', '    reg [2:0] mslot;',
             '    reg [21:0] ma;', '    reg [31:0] md;',
             '    assign m_valid = mv;', '    assign m_we = mw;',
             '    assign m_addr = ma;', '    assign m_wdata = md;',
             "    assign answers = {r3,r2,r1,r0,c_pass,c_mem,c_run,24'd0,data};",
             '    always @(posedge clk) begin',
             '        lw<=0;',
             '        if(pc!=0 && status!=3) c_run<=c_run+1;',
             '        if(mv) c_mem<=c_mem+1;',
             '        if(reset) begin',
             '            pc<=0; status<=0; run<=0; stop<=0; mv<=0; {r3,r2,r1,r0}<=0;',
             '        end else begin',
             '            if(start && extra[161]) stop<=1;',
             '            if(take && status==3) status<=0;',
             '            else if(take && pc==0) {r3,r2,r1,r0}<=extra[127:0];',
             '            else if(start && !extra[161] && pc==0) begin',
             '                pc<=1; steps<=0; status<=0; run<=extra[160]; stop<=0; wait_count<=0;',
             '                c_run<=0; c_mem<=0; c_pass<=0;',
             '            end else if(mv) begin',
             '                if(m_ready) begin',
             '                    mv<=0; wait_count<=0;',
             '                    if(!mw) case(mslot)']
    lines += [f'                        {i}: s{i}<=m_rdata;' for i in range(8)]
    lines += ['                    endcase', '                end',
              '            end else if(pc!=0 && status!=3) begin',
              '                if(wait_count<need) wait_count<=wait_count+1;',
              '                else if(!run && steps==999999) begin pc<=0; status<=2; end',
              '                else begin',
              '                    steps<=steps+1; wait_count<=0; pc<=pc+1;',
              '                    case(pc)']
    level = 0
    for index, (op, target, wires, update, store) in enumerate(blocks, 1):
        lines.append(f'                        {index}: begin')
        args = [names[w] for w in wires]
        body = [f's{i}<={v};' for i, v in enumerate(args[:len(args)-MACHINE_POPS[op]]) if v != f's{i}']
        body += [f'r{j}<={names[w]};' for j, w in enumerate(update) if w != 12+j]
        # The store is registered here and lands in the RAM a clock later.
        if store and gates[store[0]-16][:1] + gates[store[0]-16][3:] != (LIT, 0):
            body += [f'lw<={names[store[0]]}!=0; la<={names[store[1]]}[8:0]; ld<={names[store[2]]};']
        if op == DO:
            body += [f'idx{level}<={args[-1]}; limit{level}<={args[-2]};']
            level += 1
        elif op == LOOP:
            level -= 1
            body += [f'idx{level}<=idx{level}+1;',
                     f"if(idx{level}+32'd1!=limit{level}) pc<={target+1};"]
        elif op in (UNTIL, IF):
            body += [f'if({args[-1]}==0) pc<={target+1};']
        elif op == ELSE:
            body += [f'pc<={target+1};']
        elif op in (EMIT, CR):
            value = args[-1]+'[7:0]' if op == EMIT else "8'd10"
            body += [f'data<={value}; status<=3;']
        elif op == MFETCH:
            body += [f'mv<=1; mw<=0; ma<={args[-1]}; mslot<={len(args)-1};']
        elif op == MSTORE:
            body += [f'mv<=1; mw<=1; ma<={args[-1]}; md<={args[-2]};']
        elif op == AGAIN:
            body += ['c_pass<=c_pass+1;', 'if(run && !stop) pc<=1;', 'else begin pc<=0; status<=1; run<=0; end']
        elif op == END:
            body += ['c_pass<=c_pass+1;', 'pc<=0; status<=1;']
        lines.extend('                            '+statement for statement in body)
        lines.append('                        end')
    lines += ['                        default: begin pc<=0; status<=2; end',
              '                    endcase', '                end', '            end',
              '        end', '    end', 'endmodule', '']
    return lines


def verilog(request):
    """Hold each input vector stable until the longest registered path settles.
    Capture the entire next state together, including on the final iteration.

    Selects, bitwise operations and constant shifts are cheap, so a few of
    them may follow one another inside a clock. Everything else, and every
    wire a controller reads, is registered. depth counts registers.
    """
    base = request['base']
    init, update = request['init'], request['update']
    names = ['x', 'y'] + ['extra[%d+:32]' % (32*i) for i in range(6)]
    names += ['s%d' % i for i in range(8)]
    names = names[:base]
    depth = [0]*base
    # Estimated nanoseconds of logic since the last register on each wire.
    settle = [0.0]*base
    sinks = set(request.get('init') or []) | set(request.get('update') or []) | set(request.get('results') or [])
    if request.get('flag') is not None:
        sinks.add(request['flag'])
    for block in request.get('blocks') or []:
        for wires in block[2:]:
            sinks.update(wires or [])
    lines = ['// Generated by linux/freeze.py. Do not edit.',
             'module native_word(input wire clk, reset, start, take, input wire [31:0] x, y,',
             '    input wire [191:0] extra, output wire [255:0] answers,',
             '    output wire [31:0] signature, latency, output reg [1:0] status,',
             '    output wire m_valid, m_we, output wire [21:0] m_addr, output wire [31:0] m_wdata,',
             '    input wire m_ready, input wire [31:0] m_rdata,',
             '    input wire l_we, input wire [8:0] l_addr, input wire [31:0] l_wdata,',
             '    output wire [31:0] l_rdata,',
             '    input wire c_we, input wire [9:0] c_addr, input wire [31:0] c_wdata);']
    if request['machine']:
        lines.append('    reg [4:0] pc;')
    reads = [i for i, g in enumerate(request['gates']) if g[0] == SFETCH]
    if any(g[0] == CFETCH for g in request['gates']):
        lines += ['    reg [31:0] rom[0:1023];', '    always @(posedge clk) if(c_we) rom[c_addr]<=c_wdata;']
    if request.get('local'):
        # One write port shared by the controller and the guest's window.
        # Each read is its own registered port, and so its own block RAM.
        # The window reads through the first of them while the machine is
        # stopped, which saves one.
        lines += ['    reg [31:0] ram[0:511];', '    reg [31:0] ld;', '    reg lw;', '    reg [8:0] la;',
                  '    integer k;', '    initial for(k=0;k<512;k=k+1) ram[k]=0;',
                  '    always @(posedge clk) begin',
                  '        if(l_we) ram[l_addr]<=l_wdata;',
                  '        else if(lw) ram[la]<=ld;',
                  '    end']
        if not reads:
            lines += ['    reg [31:0] lread;', '    assign l_rdata = lread;',
                      '    always @(posedge clk) lread<=ram[l_addr];']
    else:
        lines += ['    assign l_rdata = 0;']
        if request['machine']:
            lines += ['    reg lw;']
    if not request['machine']:
        lines += ['    assign m_valid = 0;', '    assign m_we = 0;',
                  '    assign m_addr = 0;', '    assign m_wdata = 0;']
    if request['blocks']:
        names = [f's{i}' for i in range(8)] + [f'idx{i}' for i in range(4)]
        names += [f'r{i}' for i in range(4)] if request['machine'] else ['']*4
        lines.append('    reg [31:0] ' + ', '.join(names[:12]) + ';')
        lines.append('    reg [31:0] limit0, limit1, limit2, limit3;')
    if request['machine']:
        lines.append('    reg [31:0] r0,r1,r2,r3;')
    if request['persistent']:
        lines.append('    reg [31:0] s0,s1,s2,s3;')
    for i in range(len(init)):
        lines.append('    reg [31:0] s%d;' % i)
    assignments = []
    for i, (op, a, b, arg) in enumerate(request['gates']):
        names.append('g%d' % i)
        if op == LIT:
            lines.append("    wire [31:0] g%d = 32'h%08x;" % (i, arg))
            depth.append(0)
            settle.append(0.0)
            continue
        p, q = names[a], names[b]
        d = max(depth[a], depth[b])
        late = max(settle[a], settle[b])
        cost = CHEAP.get(op)
        if op == SFETCH:
            # One more clock than a gate: the block's store lands late.
            lines.append(f'    reg [31:0] g{i};')
            where = f'{p}[8:0]' if i != reads[0] else f'(pc==0 ? l_addr : {p}[8:0])'
            assignments.append(f'        g{i} <= ram[{where}];')
            depth.append(2+d)
            settle.append(RAM_OUT)
            continue
        if op == CFETCH:
            lines.append(f'    reg [31:0] g{i};')
            assignments.append(f'        g{i} <= rom[{p}[9:0]];')
            depth.append(1+d)
            settle.append(RAM_OUT)
            continue
        if op == SELECT:
            expr = f'{names[arg]} != 0 ? {p} : {q}'
            d = max(d, depth[arg])
            late = max(late, settle[arg])
        elif op in (LT, EQ):
            expr = f'{{32{{($signed({p}) {NAMES[op]} $signed({q}))}}}}'
        elif op in (SHL, SHR, SAR):
            lhs = f'$signed({p})' if op == SAR else p
            expr = f'{lhs} {NAMES[op]} ({q} & 31)'
            if b >= base and request['gates'][b-base][0] == LIT:
                cost = 0.5
        else:
            expr = f'{p} {NAMES[op]} {q}'
            # Preserve scarce DSPs for variable products. Two-bit strides
            # such as 192 and 384 take one adder and wiring.
            if op == 3 and request['blocks']:
                for w, other in ((a, q), (b, p)):
                    if w >= base and request['gates'][w-base][0] == LIT:
                        k = request['gates'][w-base][3]
                        bits = [i for i in range(32) if k & (1 << i)]
                        if 1 <= len(bits) <= 2:
                            expr = ' + '.join(f'({other} << {i})' for i in bits)
                            break
        if cost is not None and late+cost <= CHAIN and base+i not in sinks:
            lines.append(f'    wire [31:0] g{i} = {expr};')
            depth.append(d)
            settle.append(late+cost)
            continue
        lines.append(f'    reg [31:0] g{i};')
        settle.append(0.0)
        if op == 3 and late and expr == f'{p} * {q}':
            # A product takes its operands from registers.
            lines.append(f'    reg [31:0] g{i}a, g{i}b;')
            assignments += [f'        g{i}a <= {p};', f'        g{i}b <= {q};', f'        g{i} <= g{i}a * g{i}b;']
            depth.append(2+d)
            continue
        assignments.append(f'        g{i} <= {expr};')
        depth.append(1+d)
    if assignments:
        lines += ['    always @(posedge clk) begin'] + assignments + ['    end']
    if request.get('local') and reads:
        lines += [f'    assign l_rdata = g{reads[0]};']
    if request['persistent']:
        lines += ["    assign signature = 32'h%08x;" % request['sign'],
                  "    assign latency = 32'd%d;" % max(depth)]
        return '\n'.join(lines + register_controller(request, names, max(depth)))
    if request['machine']:
        lines += ["    assign signature = 32'h%08x;" % request['sign'],
                  "    assign latency = 32'd%d;" % max(depth)]
        return '\n'.join(lines + machine_controller(request['blocks'], names, depth, request['continuous'],
                                                    request['gates']))
    if request['blocks']:
        lines += ["    assign signature = 32'h%08x;" % request['sign'],
                  "    assign latency = 32'd%d;" % max(depth)]
        return '\n'.join(lines + stream_controller(request['blocks'], names, max(depth)))
    for i in range(8):
        value = names[request['results'][i]] if i < len(request['results']) else "32'd0"
        lines.append(f'    assign answers[{32*i}+:32] = {value};')
    delay = max(depth)
    lines += ["    assign signature = 32'h%08x;" % request['sign'],
              "    assign latency = 32'd%d;" % delay,
              '    reg [6:0] wait_count;',
              '    reg [1:0] phase;',
              '    localparam IDLE=0, INIT=1, STEP=2, FINISH=3;']
    if init:
        lines.append('    reg [11:0] iteration;')
    lines += ['    always @(posedge clk) begin',
              '        if(reset) begin phase<=IDLE; status<=0; end',
              '        else if(start) begin',
              '            phase<=%s; status<=0;' % ('INIT' if init else 'FINISH'),
              f'            wait_count<=7\'d{delay};',
              '        end else if(phase!=IDLE) begin',
              '            if(wait_count!=0) wait_count<=wait_count-1;',
              '            else case(phase)']
    if init:
        lines += ['                INIT: begin',
                  f"                    phase<=STEP; iteration<=0; wait_count<=7'd{delay};"]
        lines += [f'                    s{i}<={names[w]};' for i, w in enumerate(init)]
        lines += ['                end', '                STEP: begin',
                  f"                    wait_count<=7'd{delay}; iteration<=iteration+1;"]
        lines += [f'                    s{i}<={names[w]};' for i, w in enumerate(update)]
        lines += [f"                    if({names[request['flag']]}!=0) phase<=FINISH;",
                  f"                    else if(iteration=={LIMIT-1}) begin phase<=IDLE; status<=2; end",
                  '                end']
    lines += ['                default: begin phase<=IDLE; status<=1; end',
              '            endcase', '        end', '    end', 'endmodule', '']
    return '\n'.join(lines)


def pi(command, **kw):
    opts = ['-F', '/dev/null', '-o', 'BatchMode=yes']
    if os.path.exists('keys/pi_ed25519'):
        opts += ['-i', 'keys/pi_ed25519', '-o', 'IdentitiesOnly=yes']
    return subprocess.run(['ssh'] + opts + [PI, command], check=True, capture_output=True, **kw).stdout


def builder(command, **kw):
    """Run a command on the build host, inside its container if there is one."""
    enter = SITE.get('BUILD_ENTER', '')
    return subprocess.run(['ssh', '-o', 'BatchMode=yes', SITE['BUILD_SSH'],
                           (enter+' ' if enter else '')+"bash -lc '%s'" % command],
                          check=True, capture_output=True, **kw).stdout


def session():
    """Working directory of the running board wrapper, or None."""
    out = pi('p=$(pgrep -n -f "[b]oard/test-pi.sh linux") && sudo -n readlink /proc/$p/cwd || true').decode().strip()
    return out if out.startswith('/tmp/quad-') and "'" not in out and ' ' not in out else None


def tell(where, text):
    """Progress for the terminal and dashboard. Fixed text only."""
    pi('cd %s && echo "%s" > build/freeze.part && mv build/freeze.part build/freeze.status' % (where, text))


def timing(report):
    """Check every routed clock. Return the CSI frequency only on success."""
    # nextpnr may rename a shared net to any consumer, e.g. dense_rx.fast.
    # Use constraints, and ignore the preliminary clock estimates in the log.
    if not report:
        return None
    clocks = json.loads(report)['fmax'].values()
    if any(c['achieved'] < c['constraint'] for c in clocks):
        return None
    domains = {round(c['constraint']): c['achieved'] for c in clocks}
    if not {40, 100, 160} <= domains.keys():
        return None
    return domains[160]


def build(module, where):
    """Returns (seed, MHz, svf bytes) for the best seed that met timing."""
    builder('mkdir -p %s/build/native && rm -f %s/build/native/*.svf && cat > %s/build/native/native.sv'
          % (TREE, TREE, TREE), input=module.encode())
    tell(where, 'synthesising, about 3 minutes in all')
    builder('cd %s && export PATH=$PATH:%s && '
          'OUT=build/native DEFINES=-DNATIVE NATIVE_SRC=build/native/native.sv SYNTH_ONLY=1 bash linux/build.sh >build/native/synth.txt 2>&1' % (TREE, TOOLS))
    tell(where, 'placing and routing %d seeds' % len(SEEDS))
    seeds = ' '.join(str(s) for s in SEEDS)
    builder('cd %s && export PATH=$PATH:%s && '
          'for s in %s; do (OUT=build/native bash linux/route.sh $s >build/native/route$s.txt 2>&1) & done; wait' % (TREE, TOOLS, seeds))
    best = None
    for seed in SEEDS:
        report = builder('cd %s/build/native && test -s %d.svf && cat %d.json || true'
                         % (TREE, seed, seed))
        mhz = timing(report)
        if mhz is not None:
            # Take the first seed that passes, not the fastest report. Seed
            # 18 has run on the board every time. A seed 19 image that
            # reported more margin did not bring the link up after reload.
            best = (seed, mhz)
            break
    if not best:
        # Say so when the circuit was too big to place, which is not a
        # timing failure and no other seed would cure.
        full = builder('cd %s/build/native && grep -l "no BELs remaining" route*.txt *.log 2>/dev/null | head -1 || true' % TREE)
        return 'fit' if full.strip() else None
    return best + (builder('cat %s/build/native/%d.svf' % (TREE, best[0])),)


def serve(once):
    print('Waiting for a guest session', flush=True)
    while True:
        try:
            where = session()
        except subprocess.CalledProcessError:
            # The Pi is unreachable. Keep waiting for it.
            time.sleep(10)
            continue
        text = pi('cat %s/build/freeze.req 2>/dev/null || true' % where).decode() if where else ''
        if not text.strip():
            time.sleep(3)
            continue
        start = time.time()
        try:
            request = parse(text)
        except ValueError as error:
            print('Refused request:', error, flush=True)
            pi('rm -f %s/build/freeze.req' % where)
            tell(where, 'failed, request was refused')
            continue
        print('Request %08x: %d inputs, %d gates' % (request['sign'], request['arity'], len(request['gates'])), flush=True)
        why = 'failed, no routing seed met timing'
        try:
            result = build(verilog(request), where)
        except subprocess.CalledProcessError as error:
            print('Build failed:', error.stderr.decode(errors='replace')[-400:], flush=True)
            result = None
            why = 'failed, the build did not complete'
        if result == 'fit':
            result, why = None, 'failed, the circuit does not fit: the FPGA has no multipliers or cells left for it'
        if not result:
            print('No seed met timing. Nothing delivered.', flush=True)
            pi('rm -f %s/build/freeze.req' % where)
            tell(where, why)
        else:
            seed, mhz, svf = result
            digest = hashlib.sha256(svf).hexdigest()
            pi('cat > %s/build/linux/next.part' % where, input=svf)
            pi('cd %s && echo "%s  build/linux/next.svf" > build/linux/next.sha256 && '
               'mv build/linux/next.part build/linux/next.svf && sha256sum -c build/linux/next.sha256 >/dev/null && '
               'rm -f build/freeze.req && touch build/freeze.ready' % (where, digest))
            print('Delivered seed %d at %.2f MHz, sha256 %s, %.0f s after the request was seen'
                  % (seed, mhz, digest[:16], time.time()-start), flush=True)
        if once:
            return 0 if result else 1


if __name__ == '__main__':
    if sys.argv[1:2] == ['verilog'] and len(sys.argv) == 3:
        sys.stdout.write(verilog(parse(open(sys.argv[2]).read())))
    elif sys.argv[1:2] == ['agent']:
        if not PI or not TREE or 'BUILD_SSH' not in SITE:
            sys.exit('Set QUADRF_HOST, BUILD_SSH and BUILD_TREE in site.env. See site.env.example')
        sys.exit(serve('--once' in sys.argv[2:]))
    else:
        sys.exit(__doc__)
