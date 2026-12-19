# SiliForth

**Linux on an FPGA that can redesign the chip it is running on, from a Forth prompt, without rebooting.**

Type a Forth word. Type `freeze`. Three minutes later the FPGA under the running Linux is swapped for a new one that contains a circuit made for that word. Your shell, your files and your Forth session are still there. The pause is about 7 seconds.

![Mandelbrot drawn by a stack CPU that was written in Forth and frozen into the FPGA](results/cpu-board.png)

*The dashboard after `freeze cpu`: a stack CPU written in about 30 lines of Forth, now a circuit, drawing Mandelbrot. The yellow graph is that circuit.*

It runs on a [QuadRF](https://github.com/ScaleRF/QuadRF), an open phased-array radio kit from ScaleRF: a small Lattice ECP5-25F FPGA wired to a Raspberry Pi 5 by a camera cable and a display cable. The board was built to be an RF camera. This project borrows its FPGA and uses those two cables for something else entirely. The radio stays off.

## What it does

- **Linux 6.12 on a 24k-LUT FPGA with no RAM chip.** A 40 MHz RISC-V core (RV32IMA VexRiscv, with an MMU) boots a real kernel to a shell in about 20 seconds. The FPGA has no memory to speak of, so all 32 MiB of RAM lives on the Pi and is paged in over the two video cables. The Pi emulates nothing; it only serves memory.
- **Hot-swapping the hardware under a running OS.** Because RAM lives on the Pi, the whole FPGA can be reprogrammed while Linux is suspended. Processes, files and open sessions carry over.
- **Forth words become circuits.** `freeze NAME` turns a Forth definition into Verilog, builds a new FPGA image around it, swaps it in, and checks the circuit against the software word before using it.
- **A CPU written in Forth, running as hardware.** [demo/cpu.fs](demo/cpu.fs) describes a stack CPU as a Forth word. Frozen, it runs compiled Forth about six times faster than the interpreter on the RISC-V core, and new programs need no rebuild.
- **Game of Life as a coprocessor.** An 8x8 grid runs at about 2 million generations a second next to Linux. A 1024x1024 grid lives in Pi memory and streams through the FPGA ([video](results/lifebig-board.mp4)).
- **Memory over MIPI.** The FPGA asks for memory by pretending to be a camera, and the Pi answers by drawing bytes on a "display". A cache miss costs about 0.12 ms. The first version took 19 ms.
- **A screen with nothing plugged in.** The guest has a 320x240 colour display whose pixels are Pi-backed memory, so the browser dashboard just draws them. Linux runs a console on it that you type into from the browser, and a frozen Forth word paints it directly.
- **A bell you can hear, struck in hardware.** Sound is a ring of samples in the same Pi-backed memory, played by the dashboard's **Listen** button. An 11-mode bell written in Forth freezes into a 40-gate circuit that renders two seconds of sound in 0.4 s ([hear it](results/bell.wav)).
- **SSH, networking and a disk, with no extra hardware logic.** The guest has an address on your LAN and a persistent 1 GiB disk. `ssh root@<address>` gets a shell; `ssh root@<address> forth` gets the Forth.

## Synthesizing a new coprocessor on the fly

```text
ok> : poly dup dup * 3 * swap 5 * + 7 + ;
ok> freeze poly
Build requested for poly, 8 gates. Waiting here, about 3 minutes. Enter stops waiting.
[build: synthesising, about 3 minutes in all]
[build: placing and routing 4 seeds]
[circuit built in 185 s: reloading the FPGA]
Resumed
Fabric 51465231 -> 51465232
Frozen poly: 256/256 native results match software
ok> 2 poly .
29
```

What happened there:

1. Forth reduced the word to a graph of operations and sent it out through the console.
2. A build machine wrote a Verilog module for the graph and built the whole FPGA image, RISC-V core included, with Yosys and nextpnr. Synthesis does not run on the 40 MHz core.
3. Linux suspended itself and pushed its modified cache lines back to the Pi. The Pi reprogrammed the FPGA over JTAG.
4. The new FPGA came up, found a resume pending and returned to the kernel. Forth found its circuit, tested it on 256 inputs against the software word, and from then on calls go to hardware.

The same command scales up. A word with loops and memory becomes a small state machine. A word that is a CPU becomes a CPU:

| Frozen word | What it is | Measured on the board |
|---|---|---|
| `power` (routed, no rebuild) | Two multiplies and an add | 1.4 µs a call against 23 µs interpreted |
| `life` | 8x8 Game of Life, every cell at once | 1.98 million generations a second |
| `life` in [life32.fs](demo/life32.fs) | 32x32 Life in Pi-backed memory | about 27,500 generations a second |
| `mandel` | The whole Mandelbrot renderer, loops and output | 1,650 bytes match software |
| `cpu` | A stack CPU, described in Forth | Mandelbrot in 1.25 s against 7.67 s interpreted |
| `paint` | A colour Mandelbrot painter for the display | 76,800 pixels about twice a second |
| `bell` | An 11-mode bell by modal synthesis | 80,000 samples a second, five times faster than it plays |

To be exact about the claim: the CPU written in Forth is a coprocessor. The RISC-V core that runs Linux is ordinary Verilog. It is rebuilt and swapped along with everything else on each freeze, but Forth does not describe it.

## Memory over two video cables

```text
                 CSI-2, the camera link: requests and dirty lines
   +----------------+ ---------------------------------> +-----------------+
   | ECP5-25F FPGA  |                                    | Raspberry Pi 5  |
   | RISC-V + Linux |                                    | guest RAM, disk,|
   | 64 KiB cache   | <--------------------------------- | network, JTAG   |
   +----------------+   DSI, the display link: memory    +-----------------+
                        lines sent as pixels
```

The FPGA keeps a 64 KiB cache. On a miss it sends a request as a tiny camera frame. The Pi answers by writing the line into a framebuffer row that the display link is about to scan out. Every record in both directions carries a CRC32, and a missed reply is simply drawn again.

The parts I like most:

- **A real display receiver in the FPGA.** The link's 350 MHz clock drives a 1:7 deserialiser, so the FPGA reads true bytes at 700 Mbit/s. At start-up it sweeps its own input delay, counts rows with good checksums at each setting, and parks in the middle of the good range.
- **One row, nine answers.** A display row has room for nine cache lines, so the Pi sends the line that was asked for plus up to eight it expects to be asked for next.
- **12 microsecond requests.** A request frame is three short lines. If a dirty line has to be evicted, it rides along in the same frame.
- **The Pi predicts.** It replays a trace of a previous boot, and after boot it learns which lines follow which. Lines that are all zeros are never sent: a bitmap describes the zero lines of a whole 16 KiB region.
- **Devices for free.** A disk block or a network packet is just a page of guest memory, and guest memory is already on the Pi. So the Pi copies the block or packet in place and the FPGA only has to forget or flush 32 cache lines. The disk, the network, the display and its keyboard needed no new link and no new FPGA logic.

| | Round trip for one memory request |
|---|---:|
| First working transport | 19.27 ms |
| Short camera rows | about 0.31 ms |
| Pulse-coded display link with prefetch | about 0.21 ms |
| Clocked display link, 12 µs requests | 0.12 ms median |

The first Linux build took 271 seconds to pass its test. [HISTORY.md](HISTORY.md) has the older measurements and protocols.

## A display made of memory

| A frozen Forth machine painting | A Linux console, typed from the browser |
|---|---|
| ![The Display tab showing a Mandelbrot set painted by a frozen Forth word](results/display-forth.png) | ![The Display tab showing a Linux shell](results/display-console.png) |

There is no video output. The display is 76,800 cells of the memory the Pi already holds, and the dashboard's **Display** tab draws the Pi's copy four times a second. Three things can write to it:

- **Linux** has it as `/dev/fb0`, with a text console on top. Click the picture in the dashboard and type; keys travel back to a keyboard device in the guest.
- **Forth** has it as plain memory, one cell a pixel: `16711680 10 5 plot` is a red dot.
- **Frozen circuits** reach the same cells through the FPGA's memory port. [demo/draw.fs](demo/draw.fs) freezes a Mandelbrot painter that redraws the whole screen about twice a second while Linux carries on.

Sound works the same way. A ring of 32,768 samples sits in memory after the display, with a count of how many have been written. Press **Listen** in the dashboard and the browser plays whatever the count covers. [demo/sound.fs](demo/sound.fs) is a bell: eleven decaying sine waves, each a point stepped round a circle, summed into one sample. In software it is far slower than you can listen. Frozen, it is a circuit that fills the ring five times faster than the browser empties it ([a recording of the Pi's copy](results/bell.wav)).

## A normal Linux box, more or less

```sh
ssh root@<address>            # about 12 seconds to connect on a 40 MHz CPU
mount -t ext2 /dev/qda /mnt   # 1 GiB, kept on the Pi between sessions
wget http://example.com/
echo '2 3 + .' | ssh root@<address> forth
```

- **Network:** set `QUADRF_GUEST` in `site.env` to an unused address on the Pi's network. The Pi answers for that address and forwards, and gives the guest its name server, the time and entropy. Without the setting only the Pi can reach the guest, at 10.118.0.2. The link carries bare IP, so there is no DHCP.
- **SSH:** dropbear, key login only. Put the public keys that may log in into `keys/guest_authorized_keys` before building the root filesystem. Transfers run at about 20 KiB/s.
- **Disk:** `/dev/qda` is an image file on the Pi (`QUADRF_DISK`). A 1 MiB file written in one session read back with the same SHA-256 in the next. Run `sync` before stopping a session.
- **Console:** besides SSH and the serial terminal, a shell runs on the display, 53 columns by 24 rows. `show mandel` and `show bars` draw on `/dev/fb0`. Scrolling is slow, because every changed character crosses the memory link.
- **Userland:** BusyBox with a shell, vi, wget, nc, httpd, top, awk, sed, tar and the usual file tools. About 25 MiB of RAM is free after boot.
- **Limits:** one hart, 32 MiB, a root filesystem held in RAM, and the guest clock stops while the FPGA is being swapped. This is an experiment. Run trusted programs on a trusted network.

## Run it

You need a QuadRF with its Pi 5, and a Linux machine with the [build tools](#build-and-test). Copy [site.env.example](site.env.example) to `site.env` and fill in the Pi, the dashboard address and the build host.

```sh
./web/deploy.sh      # puts the dashboard on the Pi and prints its address
```

Open that address, click **Boot Linux** and type in the terminal. `sh` is BusyBox, `forth` is the Forth, and the buttons under the terminal walk through every demo. **Stop & restore** puts the factory radio image back. Details are in [web/README.md](web/README.md). Without a browser, `./run-linux.sh` gives the same console over SSH and Ctrl-] ends it.

Everything loaded onto the FPGA is volatile. Nothing here writes flash, and a reboot of the Pi restores the stock board. Read [Factory safeguards](#factory-safeguards) first.

---

# Details

- [The Forth](#the-forth)
- [Reloading the FPGA under a running Linux](#reloading-the-fpga-under-a-running-linux)
- [Freezing](#freezing)
- [Memory path](#memory-path)
- [Disk, network, display, sound and keyboard](#disk-network-display-sound-and-keyboard)
- [Build and test](#build-and-test)
- [Factory safeguards](#factory-safeguards)
- [Licences](#licences)

[FORTH.md](FORTH.md) is the language reference. [IDEAS.md](IDEAS.md) has the architecture notes, [PROGRESS.md](PROGRESS.md) the full log of what was tried and measured.

## The Forth

At `qr>` enter `forth` for a small 32-bit Forth inside PID 1. The original straight-line subset includes numbers, `+ - * and or xor`, `dup drop swap over rot`, and earlier definitions, which are inlined. `accelerate NAME` routes one word onto a four-node array in the FPGA ([rtl/fabric.sv](rtl/fabric.sv)) by writing registers, with no rebuild, then checks it against the software definition on 25 corner cases and 231 random inputs. After that the word runs in hardware when typed at the prompt. `verify` repeats the check and `bench` times 10,000 calls each way.

```text
ok> : square dup * ;
ok> : power square swap square + ;
ok> accelerate power
FPGA power ( x y -- n3 )
n0 = y * y
n1 = x * x
n2 = n0 + n1
n3 = n2
256/256 FPGA results match software
ok> 5 12 power .
169
ok> bench
10000 calls: FPGA 13933 us, software 229640 us
```

That bench line is from the real board: about 1.4 µs per hardware call against 23 µs for the same word in this Forth's interpreter, roughly 16 times faster. The comparison is with interpreted Forth, not compiled RISC-V code, and guest time excludes stalls while the Pi serves memory.

A word fits if it takes at most two inputs, leaves one result and needs at most four nodes after the compiler folds constant arithmetic, shares identical operations and drops results that are never used. `2 3 + 4 *` costs one node. A refusal says which limit was hit and the word stays in software. Only one word is routed at a time. Other commands are `words`, `.s`, `.`, `clear`, `see NAME`, `circuit`, `software` and `bye`. An accelerated word used inside another definition is inlined as software. This is the interactive tier from [IDEAS.md](IDEAS.md). There is no `h:` syntax, pipelining, state or control flow yet.

`bash sim/forth.sh` tests the compiler on the workstation with plain gcc. It replays scripted sessions, then checks 200,000 random words against an independent evaluator and a settled-value model of the fabric. It does not exercise the RTL, its latency or the bus. The Verilator run in [results/forth-sim.txt](results/forth-sim.txt) covers those, including four chained multipliers, the slowest path.

## Reloading the FPGA under a running Linux

At `qr>` enter `suspend`. Linux freezes its processes and saves the processor state into RAM. The firmware pushes every modified line of the FPGA-side cache back to the Pi and signals the memory server, which reprograms the FPGA and restarts the link. The new image resets into the firmware, which sees a resume is pending and returns to the kernel. Guest RAM never leaves the Pi, so processes, files and the Forth dictionary carry over. The pause is about 7 seconds: 5 for the JTAG load and camera driver, 1.6 for the link and 0.3 for the kernel.

`./run-linux.sh reload-test` does this twice with the same image and checks a file, a background process, a routed Forth word and the RAM test afterwards. See [results/reload-same-image.txt](results/reload-same-image.txt).

Guest clocks do not advance across the pause. If a reload fails the server exits and the wrapper restores the factory image, which ends the guest. A guest that suspends with no server listening waits forever.

## Freezing

`accelerate` routes a word onto four fixed nodes. `freeze NAME` has no such limit: it asks for a new FPGA image that contains a circuit made for that word. The transcript is at the top of this page. In more detail:

1. Forth reduces the word to a graph of operations, the same one `accelerate` uses, and sends it to the Pi as a hidden console line. It then waits at that spot.
2. The build agent on the workstation (user service `quadrf-freeze`, or `python3 linux/freeze.py agent`) picks the request up, writes a Verilog module for the graph, and builds the whole FPGA image on the build host with four routing seeds at once. Its progress appears in the terminal and as the dashboard's status.
3. The fastest image that met timing is copied to the Pi with its hash. The memory server then sends Forth a hidden reply.
4. Forth suspends Linux from where it stands, the FPGA is reloaded, and after about 7 seconds it carries on. It finds the graph's signature in the new hardware, compares 256 inputs against the software word and from then on sends calls of that word to the circuit.

Pressing Enter during the wait returns to `ok>` with the word still in software. The build continues, and `suspend` at `qr>` adopts it once the terminal says it is ready. If the build fails Forth says so and keeps the software word.

See [results/freeze-board.txt](results/freeze-board.txt). `./run-linux.sh freeze-test` repeats it and needs the agent running. `bash sim/forth.sh` checks the export, the wait and the generator on the workstation.

One frozen word fits in an image. A new freeze replaces the previous one. A value-returning circuit can use up to eight inputs, eight results and 128 gates. Both arms of an `if` must leave the same stack depth. One top-level `begin ... until` may carry one to eight cells and must leave an exit flag above the updated state. A circuit that runs for 4,096 iterations without exiting reports a timeout. `pick` needs a constant index. The original four-node `accelerate` interface still takes up to two inputs and one result.

The agent needs SSH access to the Pi and the build host named in `site.env`. Later reloads in the same session keep the delivered image. The four-node fabric remains available alongside the frozen circuit. `circuit` reads the signature and pipeline depth from the FPGA and prints the circuit that the dashboard draws. For value-returning words, `bench` compares 10,000 calls with the interpreter. `x y native` calls a verified circuit directly, even after redefinition. For the original single-result words with zero or one input, pad unused arguments with zero. Wider circuits consume their declared inputs and return all results in stack order.

### Persistent registers and autonomous loops

At `ok>`, enter the [counter definitions](demo/counter.fs) once.

```forth
register counter
: tick counter @ 1 + counter ! ;
: clock begin tick again ;
```

Use `40 counter !` to set a value and `counter @ .` to read it. Try `freeze tick`, wait for verification, then `tick tick counter @ .` prints 42. To run continuously, use `freeze clock` instead. Wait for verification and type `clock` to start. Read the counter a few times, enter `halt`, then read again. The value wraps modulo 2³² and prints as signed. The loop is intended for hardware execution only.

Up to four named cells share a bank. A frozen state transition supports up to two stack inputs and four results, constant register addresses, arithmetic and conditional expressions. A continuous machine wraps a stack-neutral transition with no inputs in `begin ... again`. A write to a running machine halts it between steps and restarts it. Verification single-steps 256 test states and restores the original values. Switching to `software` or suspending stops the loop and saves its state in RAM. Restart it explicitly after resume. Stopping the guest discards everything.

### Game of Life as a coprocessor

[demo/life.fs](demo/life.fs) keeps an 8x8 wrapping grid in two registers and computes every cell of the next generation at once. `freeze life` turns the whole rule into one 117-gate circuit that runs by itself. Linux only looks in.

In the browser use **Define Life**, **Freeze life** and **Start life**. The machine idles until it is given fuel. **Watch 4** shows four generations one at a time, **Run free** lets it go, **Peek** samples a consistent grid with its generation number and **Pause** stops it. From a serial prompt the same words are `life`, `4 watch`, `-1 fuel !`, `peek`, `gen @ .` and `0 fuel !`.

On the board the free run measured about 1.98 million generations per second from two readings of `gen` 10 s apart. The grid matched an independent cell-by-cell rule at every sampled generation, including after a second suspend and FPGA reload. See [results/life-board.txt](results/life-board.txt) and [results/life-board.png](results/life-board.png).

### Coprocessor memory and machines

Frozen words can now use memory. `m@` and `m!` address 4,194,304 cells of Pi-backed RAM at 0x45000000, outside the 32 MiB Linux uses. A small arbiter in [rtl/soc.sv](rtl/soc.sv) lets the fabric use the cache's RAM port whenever the CPU and console leave it free, one request at a time, and forces every address into that region. At the prompt the same cells are reached through four fabric slots, so the CPU's own caches never hold them.

A word that uses memory, or registers together with output, freezes as a machine: a block controller with the four registers, counted loops, real branches and a memory port. Wrapped in `begin ... again` it runs by itself and stops only at the end of a pass.

[demo/life32.fs](demo/life32.fs) is a 32x32 wrapping Life grid in that memory. In the browser use **Define Life 32**, then the same **Freeze life**, **Start life**, **Watch 4**, **Run free**, **Peek** and **Pause** buttons. Define only one of the two Life demos in a session, because they share register names.

On the board the frozen machine runs about 20,000 generations per second while idle Linux uses the same cache. The grid matched a cell-by-cell rule at generation 86,646 and again after a second suspend and FPGA reload, with the registers restored by the guest and the grid by the Pi. See [results/life32-board.txt](results/life32-board.txt), [results/life32-board.png](results/life32-board.png) and [results/life32-sim.txt](results/life32-sim.txt).

[demo/lifebig.fs](demo/lifebig.fs) is the same idea at 1024x1024: 32 words per row, so one row is one cache line, and two pages of 128 KiB that swap. That is four times the FPGA's whole cache, so the grid lives on the Pi and streams through. Use **Define big Life**, **Freeze life** (it checks 64 generations of a four-row strip), **Fill 1024 rows**, **Start life** and **Run free**. The **Life grid** tab draws the Pi's copy of the grid twice a second, and **Pause & sync** pushes the last rows out of the cache for an exact picture. The dashboard can read only the first MiB of coprocessor memory, never Linux memory.

![A 1024x1024 Life grid held in Pi memory and computed by a frozen machine](results/lifebig-grid.png)

### A Forth CPU, written in Forth

[demo/cpu.fs](demo/cpu.fs) is a stack CPU described in Forth and frozen with the same tools. Its word `step` runs one instruction from a 1,024-cell code memory inside the circuit (`c@`), with its stacks in a 512-cell RAM beside it (`s@` and `s!`). Frozen as `cpu` it runs compiled Forth words: `run NAME` translates a word, runs it there and brings back the stack and output. New programs need no rebuild. In the browser: **Define CPU**, **Freeze cpu**, then for example **Run mandel on CPU** after **Define Mandelbrot**.

`step` is ordinary Forth, so before any build the same `run` works by interpreting it, and the freeze is checked against it instruction by instruction. See the CPU section of [FORTH.md](FORTH.md).

On the board the CPU takes 14 clocks an instruction, about 2.8 million a second. In the latest run seven test programs agreed between the interpreted `step` and the frozen CPU, Mandelbrot took 1.25 s on it against 7.67 s in the Linux-side interpreter, and 200,000 loop passes took 0.48 s against 2.97 s. `timing` prints the clock counts from the circuit. An earlier version fetched each instruction through the cache Linux shares and took 74 clocks, because a fetch had to wait whenever a Linux cache miss was in flight. See [results/cpu-board.txt](results/cpu-board.txt).

Selects, bitwise operations and constant shifts are cheap, so the generator lets a few of them follow one another inside a clock and registers everything else. That roughly halved the clocks every frozen word needs.

### Mandelbrot in Forth

Enter `forth`, click **Define Mandelbrot**, and wait for all nine definitions. Choose **Freeze mandel** to build the whole renderer. Wait for `Frozen mandel: 1650 output bytes match software` and the next `ok>`, then click **Draw Mandelbrot**.

At a serial prompt, paste the definitions from [demo/mandelbrot.fs](demo/mandelbrot.fs) one line at a time. Its final line runs the software version. With the build agent running, enter these commands one at a time.

```forth
freeze mandel
mandel
bench
```

The FPGA handles the two counted loops, coordinate generation, escape test, shades and line breaks. Each call starts the circuit once. Linux drains 1,625 ASCII pixels and 25 line breaks and writes them to the console. During adoption the guest runs the original software definition once with output captured, then compares every hardware byte before enabling dispatch. `bench` times one hardware run including the drain, excluding terminal printing. `software` switches back to the interpreter.

**Freeze pixel** remains available for comparison. That version starts the circuit once per pixel, while Forth handles the outer loops and output. `pixel` takes two signed coordinates scaled by 4096 and returns an escape count capped at 32. Starting at z = c lets the circuit share squares between the magnitude check and the next real part, using three variable products per step.

### Painting the display

[demo/draw.fs](demo/draw.fs) draws on the display from Forth. `plot ( colour x y -- )` stores one cell. `paint` is a machine like Life: each unit of `fuel` computes one Mandelbrot pixel and stores it, and after the last pixel the palette turns and it starts again. In the browser use **Define drawing**, **Freeze paint**, **Start paint**, then **Paint a frame** or **Run free**.

On the board `freeze paint` built a 67-gate circuit in 127 s and matched software on 64 passes. A frame was complete 0.7 s after `76800 fuel !`, and running free it drew 21 frames in about 11 s.

Write constant multiplies as shifts in a word you mean to freeze. The FPGA has multiplier blocks to spare for only three 32-bit products, and the first version of `paint` used them up multiplying by 37 and 320. The build then reports that the circuit does not fit.

### Ringing a bell

[demo/sound.fs](demo/sound.fs) is modal synthesis: a struck object rings as a sum of decaying sine waves, one for each way it can vibrate. Each mode is a point going round a circle, `x = x - e*y` then `y = y + e*x`, each then losing `1/2^k` of itself. `e` sets the pitch and `k` the decay. The eleven modes are Risset's bell on A 440.

`bell` is a machine: a pass does half of one mode, so it needs one multiplier and makes one local store, and after 22 passes it writes a sample and the count. The states live in the machine's local cells and the coefficients in code memory. In the browser use **Define bell**, **Freeze bell**, **Start bell**, press **Listen**, then **Ring**.

On the board the freeze took 168 s for 40 gates and 7 blocks. `32000 ring` then put two seconds of sound on the Pi in about 0.4 s, and all 32,000 samples matched a model of the same arithmetic in Python. In Chromium the Listen button handed the same samples to Web Audio as one unbroken run.

### Freezing words that print

A word containing `emit` or `cr` must run on an empty stack and finish with an empty stack. For example, try `: letters 3 0 do i 65 + emit 2 0 do i 48 + emit loop cr loop ;` followed by `freeze letters`. It prints A01, B01 and C01 on separate lines.

The compiler splits the word into at most 16 blocks at `do`, `loop`, `begin`, `until`, `emit` and `cr`, including the final completion block. A block carries up to eight stack cells forward. Loop bodies must preserve depth after consuming the exit flag. Up to four counted loops can be active, and `i` reads the innermost counter. Conditional expressions can select a character within a block. Place `emit` after `then`. The shared graph has a 64-gate limit. Output is capped at 4,096 bytes and the controller stops before a million block executions.

A write to slot 15 starts the renderer. Status 3 means a byte is waiting in slot 12. The circuit holds it until a write to slot 16 acknowledges it. Status 1 means complete and 2 means timeout. This one-byte handshake lets the CPU stall without dropping characters.

The interpreter supports `if else then`, `begin until`, and `limit start do ... i ... loop` inside definitions. Comparisons `< = 0=` return -1 or 0. Less-than is signed. `lshift rshift arshift` use the low five bits of the shift count. Only `arshift` sign-extends. `0 pick` copies the top cell, `2swap` exchanges two pairs, `emit` writes one byte and `cr` starts a new line. A keyboard invocation can take up to a million backward branches.

Run these checks from the repository root.

* `bash sim/forth.sh` runs the host model, checks all 1,625 counts and characters, checks both one native call per pixel and one per frame, and writes requests under `build/`.
* `python3 sim/test_native.py` uses those requests with Icarus Verilog to test the fabric registers, arithmetic, branch selection, output ordering and timeout.
* `bash sim/mandelbrot.sh` requires a built Linux guest, the CPU sources and Verilator. It boots with the generated renderer already present, emulates the agent reply and reset, compares the Linux drawing to the host picture and runs the RAM test. The simulated reload retains the same hardware on both sides. Pass `pixel` to run the original pixel-only check.

## Memory path

- **Boot:** a reset trampoline jumps to OpenSBI at 0x40f00000. The Pi preloads the kernel at 0x40000000, the device tree at 0x40ef0000 and the root filesystem at 0x41000000. Bit 31 selects uncached I/O. The UART is at 0xf0001000, CLINT at 0xf0010000 and PLIC at 0xf0c00000.
- **Cache:** eight ways, 64 sets, 128-byte lines, tree PLRU replacement, write-back. On a miss the FPGA holds the bus until a checked line arrives or it can tell the line is all zeros. A dirty victim rides with the request, and the Pi commits it before serving the fill.
- **FPGA to Pi, the camera link:** a frame is three RAW8 lines of 128 bytes, 12 microseconds in all. Each line holds eight 16-byte records with a serial number, a type and a CRC32. Sixteen records can carry a victim line and one carries the command. The Pi loads a temporary copy of its camera driver set to this geometry.
- **Pi to FPGA, the display link:** the Pi maps the display's scanout and, using vblank timestamps, writes replies into the rows about to be sent. A reply record is a sync word, a tag, a hint naming the next line, 128 data bytes and a CRC32. A row carries up to nine: the line asked for, then predicted ones.
- **The receiver:** [linux/clocked.sv](linux/clocked.sv) takes the link's own 350 MHz clock through an edge-clock divider into a 1:7 input deserialiser on one data lane. At start it tries 32 input delays 100 ps apart for 26 ms each and keeps the middle of the longest run that scores well. In use 99.2 to 99.6% of records pass their CRC and the rest are repeated.
- **Fallbacks:** two older receivers that sample the lane without its clock are still in the image. The files `build/dense` and `build/legacy` on the Pi select them.
- **Zero lines:** for an all-zero fill the Pi sends a bitmap of the zero lines in the surrounding 16 KiB. The FPGA uses it only for a miss with a clean victim, and any dirty eviction invalidates it.
- **Prediction:** the Pi matches recent addresses against [linux/boot.trace](linux/boot.trace), a list of line addresses from an earlier boot with no memory contents. After boot it also learns which seven lines followed each line last time. All predicted bytes come from current Pi memory. A predicted line is used only if it matches the next miss.
- **Console:** output bytes are acknowledged and up to 15 input bytes are batched per poll. Sequence numbers are scoped to one powered session. There is no reconnection.

## Disk, network, display, sound and keyboard

None of these has logic of its own in the FPGA. They all lean on the fact that guest memory is on the Pi.

Disk and network use a device request: the guest writes a number at 0xf0001010, a guest page at 0xf0001014 and an operation at 0xf0001018, which is held until the Pi replies. Before the request leaves, the cache walks the page's 32 lines. If the Pi is about to write the page they are forgotten. If the Pi is about to read it the dirty ones are sent home first.

- **Disk** ([sw/qr_disk.c](sw/qr_disk.c)): one request a 4 KiB block. A new image is created sparse with an ext2 filesystem. The disk costs about 0.7 s a MiB; reading a file is limited by Linux moving data through the 64 KiB cache.
- **Network** ([sw/qr_net.c](sw/qr_net.c)): the same requests with the top bit of the number set. The other end is a tunnel device on the Pi. The Pi cannot interrupt the guest, so the guest asks on every timer tick whether anything is waiting. That polling costs a few percent of CPU speed and gives inbound packets 35 to 70 ms of delay.
- **On the guest's LAN address:** the Pi adds a route to the tunnel, answers ARP for the address and switches forwarding on for those two interfaces only. It undoes all three when the session ends.
- **Display:** 320x240 cells at 0x45400000, inside coprocessor memory and beyond the RAM Linux manages. The device tree describes it as a `simple-framebuffer`, the Pi maps that range to a file, and the dashboard serves the file. While someone has the Display tab open the guest has the cache send two of the display's 75 pages home each tick, so the Pi's copy is at most about half a second behind. Without that, a small change could wait in the cache for seconds.
- **Sound:** a count and a sample rate at 0x45480000 and a ring of 32,768 one-cell samples at 0x454a0000, in the same file as the display. While someone is listening the guest sends the count's page and two ring pages home each tick. The browser plays what a count covers half a second after first seeing it, by when those samples are on the Pi. Nothing paces a producer: it must stay ahead of playback without lapping the ring, so sound is played in strikes of up to two seconds for now.
- **Keyboard:** the dashboard turns browser key events into Linux key codes and appends them to a file on the Pi. The once-a-tick question the network driver already asks also says whether a key is waiting, and the driver feeds keys to an input device. A shell on `/dev/tty1` does the rest.

## Build and test

Use a build host or container with the tools below, named in `site.env` as `BUILD_SSH`, `BUILD_ENTER` and `BUILD_TREE`. The tested Debian 13 setup has OSS CAD Suite in /opt, Git, curl, xz-utils, bzip2, rsync, build-essential, Python 3, Verilator, Icarus, gcc-riscv64-linux-gnu, gcc-riscv64-unknown-elf, device-tree-compiler, bc, flex, bison, libelf-dev and libssl-dev. Run inside a clean source directory.

```sh
bash linux/all.sh
```

The script fetches pinned CPU RTL, tests the link and cache, routes the 25F design, builds Linux, OpenSBI, musl and BusyBox, creates the root filesystem and hashes the deployment files. The FPGA build uses Yosys, nextpnr-ecp5 and ecppack. Check the final clock reports on every rebuild: the 160 MHz serialiser logic has little margin, and the current design routes at 173 to 182 MHz across seeds. `sw/dropbear.sh` builds the SSH server and is run after `sw/busybox.sh`.

Transfer build/linux/{top.svf,SHA256SUMS} and build/{Image,fw_jump.bin,root.cpio,quad.dtb} back to the same relative paths on the workstation. These generated files are ignored by Git.

The build agent for `freeze` is `python3 linux/freeze.py agent` on the workstation. It needs SSH access to the Pi and the build host.

Tests that need no board:

- `bash sim/cache.sh` checks the cache and the link's packing and unpacking in Icarus Verilog.
- `bash sim/clocked.sh`, `bash sim/dense.sh` and `bash sim/csi.sh` check the display receivers and the camera transmitter.
- `bash sim/forth.sh` checks the Forth compiler and the circuit generator with plain gcc, including 200,000 random words against an independent evaluator.
- `python3 sim/test_native.py` runs generated circuits in Icarus Verilog.
- `bash sim/build.sh && obj_dir/Vsoc` boots the guest in Verilator with ideal RAM. `bash sim/mandelbrot.sh` boots it with a frozen renderer present.

On the board, `./run-linux.sh shell-test`, `reload-test` and `freeze-test` run bounded automated sessions.

## Factory safeguards

The wrapper is specific to this initialized QuadRF 25F and its existing factory installation. Consult the [Rev 3.5 schematic](https://scalerf.com/docs/QuadRF_schematics.pdf) and [QuadRF sources](https://github.com/ScaleRF/QuadRF). The RF standby sequence, cooling guard and inactive pin assignments are adapted from the sibling slot/fpga/quadrf project. The transceiver enable is strapped high. **Never cold-start the test image or send the DSI pattern into stock SDR logic.** Use the wrapper from a trusted directory with the matching, freshly built SRAM SVF. Do not install a custom image at boot.

The wrapper checks the installed factory SVF digest, pauses an active GUI, refuses busy streams, requests and checks TX standby, temporarily boosts cooling, unloads CSI for the GPIO TAP and programs SRAM. The Linux branch loads a temporary copy of the CSI driver from /tmp. The stock loader unloads it when restoring the original image. During cleanup the installed loader restores the original FPGA configuration and the wrapper checks TX standby and the digest before restarting the GUI. The fan guard releases after 120 seconds. The wrapper does not repeat radio calibration or preserve transient radio settings. A normal reboot restores factory startup. If restoration fails, leave the GUI stopped and reboot. No flash, OTP or boot changes are required.

## Licences

Everything in this repository is under the [MIT licence](LICENSE). It contains no third-party code and no built images. The build scripts fetch what they need, pinned to a version, and each piece keeps its own licence:

| Fetched by | What | Licence |
|---|---|---|
| `rtl/fetch.sh` | VexRiscv SMP core, generated Verilog | MIT |
| `sw/build.sh` | Linux 6.12 | GPL-2.0 |
| `sw/build.sh` | OpenSBI, the LiteX VexRiscv branch | BSD-2-Clause |
| `sw/busybox.sh` | BusyBox 1.37.0 | GPL-2.0 |
| `sw/busybox.sh` | musl 1.2.5 | MIT |
| `sw/dropbear.sh` | Dropbear | MIT-style |
| `web/deploy.sh` | xterm.js | MIT |
| `linux/prepare-pi.sh` | ScaleRF's CSI kernel driver, copied from the QuadRF's own installed sources and patched on the Pi | GPL-2.0 |

- The three guest drivers, `sw/qr_net.c`, `sw/qr_disk.c` and `sw/qr_fabric.c`, are compiled into Linux, so they are offered under GPL-2.0 or MIT at your choice.
- A kernel, BusyBox or CSI module you build from this is a GPL work. If you pass a built image on, pass on its source as the GPL requires.
- No FPGA design or bitstream of ScaleRF's is used or included. The factory image is only checked by its digest and reloaded from where the QuadRF's installer put it. The pin locations in `board/` come from ScaleRF's published Rev 3.5 schematic.
