# SiliForth: Forth reference

The Forth inside PID 1 of the QuadRF Linux guest. Type `forth` at `qr>` to enter it and `bye` to leave.

This page was written from `sw/forth.h` as it stood on 2026-12-17. If the two disagree, the source is right. `words` at the `ok>` prompt lists what the running guest actually has.

## Basics

- **Cells** are 32 bits. Arithmetic wraps. `.` and `.s` print cells as signed decimal.
- **Numbers** are decimal, with an optional leading `-`. There is no hex input.
- **Comments** start with `\` as a separate word and run to the end of the line.
- **A line** holds at most 254 characters. A definition must fit on one line.
- **The stack** holds 128 cells. On a stack error the stack is cleared and the rest of the line is skipped.
- **True and false:** comparisons give -1 for true and 0 for false. `if` and `until` treat any nonzero cell as true.
- **Definitions:** `: NAME words ... ;`. Up to 64 definitions, 16,384 instructions in all, names up to 23 characters. A name cannot be a number or a built-in word.
- **Using a word inside a definition copies its body in.** Redefining a word later does not change definitions that already used it.

Stack effects below read `( before -- after )`, with the top of the stack on the right.

## Words

The last two columns say where a word may appear: in a word given to `accelerate`, and in a word given to `freeze`. The three forms of `freeze` are explained further down.

### Arithmetic and logic

| Word | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `+` | `( a b -- a+b )` | Add | yes | yes |
| `-` | `( a b -- a-b )` | Subtract | yes | yes |
| `*` | `( a b -- a*b )` | Multiply, low 32 bits | yes | yes |
| `and` | `( a b -- a&b )` | Bitwise and | yes | yes |
| `or` | `( a b -- a\|b )` | Bitwise or | yes | yes |
| `xor` | `( a b -- a^b )` | Bitwise exclusive or | yes | yes |
| `lshift` | `( a n -- a<<n )` | Shift left by the low five bits of n | no | yes |
| `rshift` | `( a n -- a>>n )` | Shift right, filling with zeros | no | yes |
| `arshift` | `( a n -- a>>n )` | Shift right, keeping the sign | no | yes |

### Comparison

| Word | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `<` | `( a b -- flag )` | Signed less-than | no | yes |
| `=` | `( a b -- flag )` | Equal | no | yes |
| `0=` | `( a -- flag )` | Equal to zero | no | yes |

### Stack

| Word | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `dup` | `( a -- a a )` | Copy the top cell | yes | yes |
| `drop` | `( a -- )` | Discard the top cell | yes | yes |
| `swap` | `( a b -- b a )` | Exchange the top two | yes | yes |
| `over` | `( a b -- a b a )` | Copy the second cell | yes | yes |
| `rot` | `( a b c -- b c a )` | Bring the third cell to the top | yes | yes |
| `2swap` | `( a b c d -- c d a b )` | Exchange the top two pairs | no | yes |
| `pick` | `( ... n -- ... x )` | Copy the cell n places down. `0 pick` is `dup`, `1 pick` is `over` | no | yes, with a constant n |
| `roll` | `( ... n -- ... x )` | Move the cell n places down to the top. `1 roll` is `swap`, `2 roll` is `rot` | no | yes, with a constant n |

Stack words cost nothing in hardware. They only decide which wire goes where.

### Output

| Word | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `.` | `( a -- )` | Print a cell and a newline. Prompt only | | |
| `.s` | `( -- )` | Print the whole stack without changing it. Prompt only | | |
| `emit` | `( c -- )` | Write the low byte of c as one character | no | printing form |
| `cr` | `( -- )` | Start a new line | no | printing form |

### Control flow

These work only inside a definition. Typed at the prompt they answer `Control words require a definition`.

| Words | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `if ... then` | `if ( flag -- )` | Run the body when the flag is nonzero | no | yes |
| `if ... else ... then` | `if ( flag -- )` | Run the first body when nonzero, otherwise the second | no | yes |
| `begin ... until` | `until ( flag -- )` | Repeat the body until it leaves a nonzero flag | no | yes |
| `do ... loop` | `do ( limit start -- )` | Repeat with a counter running from start up to limit-1 | no | printing form |
| `i` | `( -- n )` | The counter of the innermost `do` loop | no | printing form |
| `begin ... again` | | Repeat forever. Hardware only | no | register form |

- A `do` loop always runs its body at least once.
- Loops nest up to 32 deep in software.
- A word run from the prompt may take a million backward jumps. After that it stops with a stack error, so a runaway loop returns to `ok>`.
- `begin ... again` does not run in software. It answers `Freeze this machine before starting it`.

### Registers

Four named cells that keep their values between calls.

| Word | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `register NAME` | `( -- )` | Create a register. Prompt only, at most four | | |
| `NAME` | `( -- r )` | Push the register's number | no | register form |
| `@` | `( r -- value )` | Read a register | no | register form |
| `!` | `( value r -- )` | Write a register | no | register form |
| `halt` | `( -- )` | Stop a free-running frozen machine. Prompt only | | |

Writing a register while a frozen machine is running stops it between two steps, makes the change and starts it again. The machine never sees a half-written bank.

### Coprocessor memory

4,194,304 cells of memory that belong to Forth and its frozen machines. They live on the Pi like the rest of RAM, at guest addresses 0x45000000 to 0x45ffffff, outside what Linux uses. They start as zero, and they survive a suspend and an FPGA reload.

| Word | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `m@` | `( index -- value )` | Read a cell | no | machine form |
| `m!` | `( value index -- )` | Write a cell | no | machine form |

- An index wraps at 4,194,304, so no index can reach Linux memory.
- At the prompt these go through a small window in the FPGA, so they work in every image, frozen or not, and while a machine runs.
- A cell that is in the FPGA's cache answers in a few clocks. One that is not costs a round trip to the Pi, about 0.2 ms. Linux shares that cache and evicts idle lines within a second or so.

### The display

The guest's 320x240 display is part of coprocessor memory. Cell 1048576 + x + 320 * y is the pixel at (x, y), and its value is the colour: 65536 * red + 256 * green + blue. The dashboard's Display tab draws it.

```forth
: plot dup 8 lshift swap 6 lshift + + 1048576 + m! ;   \ ( colour x y -- )
16711680 10 5 plot                                      \ a red pixel
```

[demo/draw.fs](demo/draw.fs) has this and `paint`, a machine that draws the Mandelbrot set a pixel per unit of `fuel`. Frozen, it paints about two frames a second. Multiply by constants with shifts in a word you mean to freeze: the FPGA has multiplier blocks to spare for only three 32-bit products.


### Sound

The dashboard's **Listen** button plays a ring of samples that is also part of coprocessor memory.

| Cell | Meaning |
|---|---|
| 1179648 | How many samples have been written so far. It only counts up |
| 1179649 | Sample rate, 8000 to 48000. Anything else plays at 16000 |
| 1212416 + (k and 32767) | Sample k, a signed 16-bit value |

- Write the samples first and then the count. The browser plays what a count covers, about a second after you store it.
- Nothing slows a producer down or waits for it. Stay ahead of playback, and no more than 32,768 samples ahead. A frozen machine with `fuel` does both: `32000 ring` is two seconds.
- A count that goes backwards is taken as a fresh start.

`demo/sound.fs` is a bell: `strike` sets eleven modes going, `bell` is the machine that steps them and writes samples, `32000 ring` strikes and lets it play, and `4000 play` does the same in the interpreter, too slowly to listen to as it goes.

### Local memory

512 cells that belong to one frozen machine and sit inside its circuit, a clock away instead of a trip through the cache. Software keeps them until a machine that uses them is frozen, then they move into the FPGA with it, like registers. A CPU's stacks belong here.

| Word | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `s@` | `( index -- value )` | Read a cell | no | machine form |
| `s!` | `( value index -- )` | Write a cell | no | machine form |

- An index wraps at 512.
- Within one block of a machine every `s@` sees the memory as it was when the block began, and the block may end with one `s!`. So read first, then store. A read or a second store after a store is refused, except in the other arm of an `if`.
- A store inside an `if` becomes a store with a condition. It does not cut the block.
- A machine may have at most three different `s@` addresses in all, or two if it also uses code memory. Each is its own block RAM and the FPGA has four to spare. Choose the address with `if` instead of reading twice.
- At the prompt they work in every image. Writing one while its machine runs halts it at the end of a step, writes and restarts it.
- They survive a suspend and an FPGA reload, saved by the guest like the registers.

### Code memory

1,024 cells for a program that a frozen machine reads but never writes. Only the prompt writes them, so the guest's copy is always the truth and the circuit's copy is filled from it.

| Word | Stack effect | Meaning | accelerate | freeze |
|---|---|---|---|---|
| `c@` | `( index -- value )` | Read a cell | no | machine form |
| `c!` | `( value index -- )` | Write a cell | no | no |

- An index wraps at 1,024.
- A frozen machine may read it at one address. The read takes one clock and never touches the cache Linux shares, which is why the Forth CPU keeps its program here.
- They survive a suspend and an FPGA reload.

### Commands

Typed at the prompt, not inside definitions.

| Command | Meaning |
|---|---|
| `: NAME ... ;` | Define a word |
| `words` | List the built-in words, then your definitions |
| `see NAME` | Print a definition as its flat list of instructions |
| `clear` | Empty the stack |
| `accelerate NAME` | Route a small word onto the four-node fabric. Takes effect at once |
| `verify` | Recheck the routed word against software on 256 inputs |
| `freeze NAME` | Build a new FPGA image with a circuit for the word, then reload onto it |
| `native` | Call the frozen circuit directly, whatever the dictionary now says |
| `circuit` | Show the frozen circuit as read from the FPGA, and the routed one |
| `bench` | Time hardware against the interpreter |
| `timing` | What the frozen machine has cost since it last started: passes, clocks each, and clocks each spent waiting for coprocessor memory |
| `load NAME` | Translate a word for the Forth CPU and hand it the stack. See below |
| `run NAME` | `load`, then run it on the CPU and bring back the stack and the output |
| `software` | Stop using hardware for both the routed and the frozen word |
| `reset` | Forget every word and register, zero the local cells and empty the stack. A frozen circuit is stopped first and stays unused in the FPGA until the next `freeze` |
| `bye` | Return to `qr>` |

## accelerate

Routes one word onto four fixed nodes that are in every FPGA image. Nothing is rebuilt, so it is instant.

- Only numbers, `+ - * and or xor` and `dup drop swap over rot`.
- At most two inputs and exactly one result.
- At most four operations after constants are folded and repeats are shared.
- Routing a second word replaces the first.

A refusal says why, for example `Does not fit: needs 8 nodes, fabric has 4. Kept software word.`

```forth
: dsq over over + rot rot - * ;   \ (x+y)(x-y), three operations
accelerate dsq
7 3 dsq .                         \ 40
```

### Inside the four ALUs

Each node in [rtl/fabric.sv](rtl/fabric.sv) is an arithmetic and logic unit (ALU). A multiplexer is a digital switch that routes one of several inputs to an output. Each node uses two multiplexers to pick its operands and another to pick its result. Nine configuration bits control the switches.

| Bits | What they select |
|---|---|
| `cfg[2:0]` | Operand A from either word input or an earlier node |
| `cfg[5:3]` | Operand B from the same sources |
| `cfg[8:6]` | A, A+B, A−B, the registered product, AND, OR, XOR or the node's literal |

Independent circuits can compute candidate results in parallel. The output register captures the selected result on a clock edge. The multiplier has its own register, which captures A×B every clock even when the node selects addition. FPGA synthesis can share logic between operations.

For `7 3 dsq`, the sum and difference can start together. The multiply needs both results.

```text
7, 3 ──► ADD ──► 10 ──┐
                      ├──► MUL ──► 40
7, 3 ──► SUB ──►  4 ──┘
```

This shows the data dependencies. Each node registers its inputs and output, and multiplication adds a register stage. Software holds the inputs steady for at least 12 clocks before reading the final result. The switches keep their settings across calls until another word is routed.

## freeze

Builds a circuit for one word into a new FPGA image. Forth waits at that spot, shows build progress, reloads the FPGA by itself and then checks the circuit against the software word before using it. Expect one to three minutes. Enter stops the wait and keeps the software word.

One frozen word fits in an image. Freezing another replaces it. A circuit can have at most 128 operations, counting each distinct constant as one.

Which form you get depends on what the word contains.

### A word that returns values

Takes up to eight inputs and leaves one to eight results.

- May use arithmetic, comparisons, shifts, stack words, `pick` with a constant index, and `if else then`.
- Both arms of an `if` must leave the stack at the same depth. Both arms are built and the flag selects between them.
- May contain one `begin ... until` loop, not nested. One to eight cells are carried round the loop. The body must leave them at the same depth with the exit flag on top.
- A loop that has not finished after 4,096 turns reports a timeout.
- No `do` loops, `emit` or registers.

```forth
: poly dup dup * 3 * swap 5 * + 7 + ;   \ 3x² + 5x + 7
freeze poly
2 poly .                                \ 29
```

### A word that prints

Any word containing `emit` or `cr`. The whole word runs in hardware from one start, and Linux collects the characters.

- Must take nothing from the stack and leave nothing on it.
- May use `do ... loop` with `i`, up to four active at once, and `begin ... until`.
- May use `if else then` to choose a value, but `emit` must come after the `then`, not inside an arm.
- The word is cut into at most 24 blocks at each `do`, `loop`, `begin`, `until`, `emit` and `cr`. At most eight stack cells pass from one block to the next.
- Output is limited to 4,096 characters.

```forth
: letters 3 0 do i 65 + emit 2 0 do i 48 + emit loop cr loop ;
freeze letters
letters        \ A01, B01 and C01 on three lines
```

`demo/mandelbrot.fs` is the larger example: `freeze mandel` puts the whole renderer in hardware.

### A word that uses registers

Any word containing `@` or `!`. The registers move into the FPGA when the circuit is adopted.

- Up to two inputs and four results.
- Register numbers must be constants, which they are when you use the register's name.
- With `emit` or `cr` it becomes a machine, described below.
- Wrapping a word with no inputs and no results in `begin ... again` makes a machine that runs on its own. Type its name to start it and `halt` to stop it.

```forth
register counter
: tick counter @ 1 + counter ! ;
: clock begin tick again ;
freeze clock
clock              \ starts counting in hardware
counter @ .        \ read it a few times to watch it move
halt
```

`software` or a suspend stops the machine and saves the registers. Start it again by name afterwards.

### A machine: registers, memory, branches and output together

Any word that uses `m@` or `m!`, or that uses registers together with `emit` or `cr`. The word is cut into steps of a small controller, as for a word that prints. Registers and memory are the machine's own.

- Must take nothing from the stack and leave nothing on it.
- May use `do ... loop` with `i` up to four deep, and `begin ... until`.
- An `if` whose arms contain a loop, a memory access or output becomes a real branch: only the chosen arm runs. Other `if`s are built as a selection, as before.
- Cut into at most 24 blocks, at each `do`, `loop`, `begin`, `until`, `emit`, `cr`, `m@`, `m!` and each branching `if`, `else` and `then`. At most eight stack cells pass from one block to the next.
- Wrapped in `begin ... again` it runs by itself. `halt`, a register write, `software` and suspend all stop it at the end of a pass through the loop, never in the middle. A machine that runs by itself cannot print.
- The check runs 64 passes in a row from the registers and memory the machine has when you freeze it, in step with the interpreter. Each pass, the interpreter's writes go to a shadow, the machine then writes the real cells and the two are compared. Afterwards the registers and every touched cell are put back. So set up a small case first: a pass may write at most 256 different cells and the whole check at most 1,024.
- A machine stops at the end of a pass, so a loop inside it that never ends cannot be halted. `halt` then reports that the machine did not reach the end of its step.

`demo/life32.fs` is the example: a 32x32 wrapping Life grid in coprocessor memory, one row per cell, two pages that swap each generation.

```forth
freeze life        \ 77 gates, 9 blocks: if do m@ m@ m@ m! loop then again
life
100 fuel !  show
-1 fuel !          \ run free
peek               \ a grid from one generation
0 fuel !
```

### A Forth CPU, written in Forth

[demo/cpu.fs](demo/cpu.fs) describes a stack CPU in Forth. Once frozen, it runs compiled words without a rebuild for each.

```forth
\ after Define CPU
: fact 1 swap 1 + 1 do i * loop ;
5 run fact .          \ 120, by interpreting step
freeze cpu            \ 151 gates, 12 blocks, checked on 64 instructions of selftest
5 run fact .          \ 120, from the coprocessor
run mandel            \ the Mandelbrot demo as a program
timing                \ 1627653 passes in 25994712 clocks, 15.9 each ...
```

- `load NAME` translates the word's flat instruction list into CPU instructions in code memory from cell 0 and puts the Forth stack on the CPU's stack. `run NAME` then runs to the halt instruction, in the frozen CPU if this image has it and otherwise by interpreting `step`, and brings back the stack. Output goes to a ring at cell 0x300000 and is printed when the word ends.
- An instruction is one cell: opcode in the low byte, argument above. Jumps are absolute. `rot`, `2swap`, `do` and `cr` are spelled out as several instructions, because a step makes one local store.
- Registers: `pc`, `sp`, `top` and `rp`. The data stack is local cells 1 up, the return stack 257 up, the output count cell 500.
- Programs may use arithmetic, comparisons, shifts, the stack words including `pick`, `if else then`, `do loop i`, `begin until`, `m@`, `m!`, `emit` and `cr`. Not yet: registers, `roll`, `s@`, `s!`, or calls that are not inlined, so no recursion.
- A program may be 1,024 instructions long once translated. Everything is inlined, so that is the whole program.
- On the board an instruction takes 14 clocks at 40 MHz, about 2.8 million a second. An instruction that reads or writes coprocessor memory waits for the cache as well.
- A program that never halts is stopped after a while with a message.
- The CPU source uses all four registers and defines short names such as `a`, `b`, `code` and `base`. Define your programs before it or avoid those names.

#### How the CPU selects a result

The frozen CPU has its own ALU described in Forth. Its instruction opcode controls the result selection on each step. The four `accelerate` nodes get that choice from configuration bits set when you route a word.

```forth
: code 255 and ;
: when 2 pick = if rot drop swap else drop then ;
: alu
    second top @ +   128 when
    second top @ -   129 when
    second top @ *   130 when
    second top @ and 131 when
    second top @ or  132 when
    second top @ xor 133 when ;
```

`code` extracts the low eight bits of the instruction. Each `when` compares that opcode with a number and selects either the new candidate or the result carried forward so far. These choices appear as a chain of `select` nodes in the circuit diagram. With 7 beneath 3 on the stack, the sum, difference and product are 10, 4 and 21. Opcode 130 selects 21 for the new stack top.

```forth
: step pc @ c@ mem exec ;
: cpu begin step again ;
```

`step` fetches the instruction from code memory. `mem` branches for loads, stores and output so only the requested memory operation takes place. In `exec`, the words `newtop`, `newsp`, `newpc` and `newrp` read the old register values to calculate the next ones. The CPU can also make one local stack write.

`begin ... again` tells the hardware controller to start another step after this one finishes. The FPGA clock advances the controller and registers. Independent calculations can run in parallel even though a complete instruction takes several clocks.

### Game of Life as a machine

`demo/life.fs` is the larger register example. An 8x8 wrapping grid lives in two registers, `lo` and `hi`. `step` computes a whole generation at once with bit planes, and `life` is `begin step again`. A third register, `fuel`, says how many generations to run, and `gen` counts them. With no fuel the machine idles.

```forth
freeze life        \ 117 gates, about two minutes
life               \ start the machine. It idles, there is no fuel
show               \ print the grid
32 fuel !  show    \ exactly 32 generations: the glider is back where it began
4 watch            \ four generations, one at a time
-1 fuel !          \ run free, about two million generations a second
gen @ .            \ sample it as often as you like
peek               \ a grid from one single generation
0 fuel !           \ pause
```

- `show` reads `lo` and `hi` one after the other, so on a free run its two halves can come from different generations. `peek` pauses, shows and resumes.
- `watch` and `show` are ordinary software words. Only `life` is in hardware.
- Before freezing, `4 watch` runs the same rule in the interpreter.

## Checking that hardware is in use

- After a freeze, the line `Frozen NAME: ... match software` means Forth compared the circuit's answers with the interpreter's and they agreed.
- `circuit` reads the circuit's signature from the FPGA and lists its gates. The dashboard draws the same list under the terminal.
- `native` asks the circuit directly. Redefine the word in software and `native` still answers with the frozen one. For a frozen word with one result and fewer than two inputs, put two cells on the stack and pad with zero: `2 0 native .` for `poly`.
- `bench` prints the time for hardware and for the interpreter.

## Messages

| Message | Cause |
|---|---|
| `Stack error, cleared` | Too few cells, too many, a failed `pick`, or a loop limit reached |
| `? NAME` | Not a word and not a number |
| `Invalid definition or dictionary full` | Missing `;`, unbalanced control words, a reserved name, or no room left |
| `Control words require a definition` | `if`, `do`, `i` and the like typed at the prompt |
| `Expected a defined word` | `see`, `accelerate` or `freeze` without the name of a definition |
| `Does not fit: ...` | `accelerate` refused the word. The message gives the reason |
| `Cannot freeze: ...` | `freeze` refused the word. It names an unsupported word, or asks you to check stack effects, loop shape and the eight-cell limits |
| `Request too large` | The circuit description does not fit in one request |
| `Build failed. Kept software word.` | The build did not produce an image that met timing |
