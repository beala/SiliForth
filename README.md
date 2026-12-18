# SiliForth

Linux on a QuadRF 25F FPGA with its memory and disk served by a Raspberry Pi, and a Forth that freezes its words into circuits.

**Linux 6.12.0 boots on the physical FPGA.** A single RV32IMA VexRiscv hart runs at 40 MHz with Sv32, a timer, a serial console and a 64 KiB write-back cache. The Raspberry Pi 5 serves RAM over CSI-2 and DSI. It does no guest instruction emulation. Linux sees 32 MiB of the 128 MiB backing store. The root filesystem lives in guest RAM.

A 76-second hardware replay of the previous 23.5-second build can be rendered to build/QuadRF-Linux.mp4, which is not kept in the repository. The terminal and counters come from [timed PTY output](results/console.jsonl). The replay filters repetitive loader diagnostics, splits telemetry from console text, and adds captions and diagrams. The raw file retains the loader warnings. To render again use python3 demo/render.py with Pillow, JetBrains Mono, DejaVu Sans and FFmpeg. To capture another demo on the initialized board use bash demo/stage.sh with pexpect and password authentication. It writes build/record/events.jsonl. Review it before replacing the recording. The demo spaces scripted commands by 1.8 seconds and samples counters every 160 ms.

## Browser dashboard

Run `./web/deploy.sh` to launch the temporary [LAN dashboard](web/README.md) on the Pi. Open the address it prints to boot Linux, type in the serial terminal, explore the live address map and replay prefetch decisions, and restore the radio. Only use this HTTP interface on a trusted LAN. Rebooting the Pi removes it.

## Start a session

With the tested files in build/ on this workstation, run from the project root.

```sh
./run-linux.sh
```

Site settings live in `site.env`, which Git ignores: copy [site.env.example](site.env.example) and fill in the Pi, the dashboard address and the build host. The launcher uses SSH to `QUADRF_HOST` and checks the artifact hashes. It stages the files in a private temporary directory, compiles a temporary CSI module against the running Pi kernel and invokes a transient service. It logs in with the project key in keys/pi_ed25519 when that file exists. The key is ignored by Git, so a fresh clone needs its own key installed on the Pi. It needs the existing initialized factory radio configuration, passwordless sudo on the Pi and exclusive access to both streams. The radio GUI pauses during the session. See the restoration notes below before running it.

Wait for `qr>` and enter `sh` for BusyBox. A typical session looks like this.

```text
qr> sh
rv32$ uname -smr
Linux 6.12.0 riscv32
rv32$ head -n 3 /proc/meminfo
rv32$ echo linux-works > /tmp/check && cat /tmp/check
linux-works
rv32$ exit
qr> mem
RAM test passed
```

**Ctrl-] ends the session and restores factory operation.** Allow the wrapper to finish. Interactive sessions have no time limit. The Pi fan runs at full speed during the session and for two minutes after restoration. The [watchdog](web/README.md) monitors the Pi CPU, fan and memory server. Files in the guest disappear on shutdown. Guest time pauses during external memory and console stalls, so guest-reported durations can differ substantially from wall time. This is a single-user experimental kernel with no network, persistent disk, virtual consoles, PTYs or job control. The kernel reports that memory protection is disabled in this configuration. Use trusted programs and data.

See the [interactive hardware transcript](results/interactive.txt) for a session with the PTY launcher. For a bounded automated boot and command test use `./run-linux.sh shell-test`. The shorter `./run-linux.sh test` stops after the RAM test. Override QUADRF_HOST only for an equivalent, verified board and QUADRF_KNOWN_HOSTS for a different SSH host-key file.

## Physical measurements

**The prefetch build reached the Linux prompt in 16.62 and 16.68 seconds on the board.** The clock starts when the Pi memory server is ready, after SSH staging, FPGA programming and predictor setup. The guest images are unchanged. Run `./run-linux.sh shell-test` with the default profile, or `QUADRF_PREFETCH=0 ./run-linux.sh shell-test` for the same bitstream with nonzero prefetch disabled. Both modes retain zero prediction, faster writeback CRC and earlier DSI publication.

| Hardware test | Linux prompt | BusyBox after help, echo, mem | Nine commands complete |
|---|---:|---:|---:|
| [Prefetch off](results/linux-stream-off.txt) | 19.630 s | 22.480 s | 27.203 s |
| [Prefetch on](results/linux-stream-first.txt) | 16.618 s | 19.241 s | 23.511 s |
| [Prefetch repeat](results/linux-stream.txt) | 16.680 s | 19.262 s | 23.627 s |

The repeat reported 38,140 speculative hits and 48,998 demand fills before the first prompt. Without nonzero prediction the server handled 87,058 demand fills. Predicting streams saved about three seconds in this comparison. It also raised retries across the full script from 1,608 to 8,262. Many predictions go unused and the profile is specific to this guest workload.

### Earlier hardware runs

The [128-byte row test](results/linux-short.txt) and [original 1,024-byte row test](results/linux-hardware.txt) ran the same nine commands with identical guest images. A [repeat test](results/linux-short-repeat.txt) reached qr> in 30.89 s and finished in 42.53 s. Times below start at server readiness after staging and FPGA programming. They include the initial link delay.

| Milestone | Original CSI | Short CSI | Short CSI + new DSI |
|---|---:|---:|---:|
| First RAM request | 1.58 s | 1.57 s | 1.57 s |
| First qr> prompt | 50.71 s | 30.92 s | 23.53 s |
| BusyBox prompt after help, echo and mem | 58.03 s | 35.23 s | 26.93 s |
| Return from BusyBox after all checks | 69.93 s | 42.33 s | 32.47 s |

The [new DSI benchmark](results/linux-dual.txt) used the same guest and no demo pauses. The 128 KiB RAM test took 1.11 s. The server handled 129,581 commands including 124,190 fills (8,850 compressed) and 33,918 writebacks, averaging 0.25 ms per command including guest execution. The recording separately reached the prompt in about 23.6 s.

The 128 KiB memory test exceeds both L1 and L2. Prompt-to-prompt times with short rows included 0.27 s for help, 0.42 s for uname, 1.36 s for mem and 3.53 s for a file write and cat. The first Linux build took [271 seconds](results/linux-hardware-first.txt) to finish its smaller test. Disabling unneeded terminal devices was the biggest kernel improvement. The original [one-word transport](results/mipi.txt) averaged 19.27 ms per transaction. The short CSI baseline handled 137,396 commands, including 131,299 line fills and 33,740 piggybacked dirty writebacks, in 42.33 seconds. The mean interval is about 0.31 ms across all command types. It includes guest computation.

## Forth with a hardware word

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

At `qr>` enter `suspend`. Linux freezes its processes and saves the processor state into RAM. The firmware pushes every modified line of the FPGA-side cache back to the Pi and signals the memory server, which reprograms the FPGA and restarts the link. The new image resets into the firmware, which sees a resume is pending and returns to the kernel. Guest RAM never leaves the Pi, so processes, files and the Forth dictionary carry over. The pause is about 7 seconds: 5 for the JTAG load and CSI module, 1.6 for the link and 0.3 for the kernel.

`./run-linux.sh reload-test` does this twice with the same image and checks a file, a background process, a routed Forth word and the RAM test afterwards. See [results/reload-same-image.txt](results/reload-same-image.txt).

Guest clocks do not advance across the pause. If a reload fails the server exits and the wrapper restores the factory image, which ends the guest. A guest that suspends with no server listening waits forever.

## Freezing a Forth word into its own circuit

`accelerate` routes a word onto four fixed nodes. `freeze NAME` has no such limit: it asks for a new FPGA image that contains a circuit made for that word.

```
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

[demo/life.fs](demo/life.fs) keeps an 8x8 wrapping grid in two registers and computes every cell of the next generation at once. `freeze life` turns the whole rule into one 117-gate circuit that runs by itself at 5 clocks per generation, about 7.9 million generations a second on the board. Linux only looks in.

In the browser use **Define Life**, **Freeze life** and **Start life**. The machine idles until it is given fuel. **Watch 4** shows four generations one at a time, **Run free** lets it go, **Peek** samples a consistent grid with its generation number and **Pause** stops it. From a serial prompt the same words are `life`, `4 watch`, `-1 fuel !`, `peek`, `gen @ .` and `0 fuel !`.

On the board the free run measured about 1.98 million generations per second from two readings of `gen` 10 s apart, against 2.0 million expected at 40 MHz. The grid matched an independent cell-by-cell rule at every sampled generation, including after a second suspend and FPGA reload. See [results/life-board.txt](results/life-board.txt) and [results/life-board.png](results/life-board.png).

A frozen circuit may now use 256 gates and the dictionary holds 16,384 instructions. Writing a register while a machine runs halts it between steps, swaps the bank and restarts it.

### Coprocessor memory and machines

Frozen words can now use memory. `m@` and `m!` address 4,194,304 cells of Pi-backed RAM at 0x45000000, outside the 32 MiB Linux uses. A small arbiter in [rtl/soc.sv](rtl/soc.sv) lets the fabric use the cache's RAM port whenever the CPU and console leave it free, one request at a time, and forces every address into that region. At the prompt the same cells are reached through four fabric slots, so the CPU's own caches never hold them.

A word that uses memory, or registers together with output, freezes as a machine: a block controller with the four registers, counted loops, real branches and a memory port. Wrapped in `begin ... again` it runs by itself and stops only at the end of a pass.

[demo/life32.fs](demo/life32.fs) is a 32x32 wrapping Life grid in that memory. In the browser use **Define Life 32**, then the same **Freeze life**, **Start life**, **Watch 4**, **Run free**, **Peek** and **Pause** buttons. Define only one of the two Life demos in a session, because they share register names.

On the board the frozen machine runs about 20,000 generations per second while idle Linux uses the same cache. The grid matched a cell-by-cell rule at generation 86,646 and again after a second suspend and FPGA reload, with the registers restored by the guest and the grid by the Pi. See [results/life32-board.txt](results/life32-board.txt), [results/life32-board.png](results/life32-board.png) and [results/life32-sim.txt](results/life32-sim.txt).

[demo/lifebig.fs](demo/lifebig.fs) is the same idea at 1024x1024: 32 words per row, so one row is one cache line, and two pages of 128 KiB that swap. That is four times the FPGA's whole cache, so the grid lives on the Pi and streams through. Use **Define big Life**, **Freeze life** (it checks 64 generations of a four-row strip), **Fill 1024 rows**, **Start life** and **Run free**. The **Life grid** tab draws the Pi's copy of the grid twice a second, and **Pause & sync** pushes the last rows out of the cache for an exact picture. The dashboard can read only the first MiB of coprocessor memory, never Linux memory.

### A Forth CPU, written in Forth

[demo/cpu.fs](demo/cpu.fs) is a stack CPU described in Forth and frozen with the same tools. Its word `step` runs one instruction from a 1,024-cell code memory inside the circuit (`c@`), with its stacks in a 512-cell RAM beside it (`s@` and `s!`). Frozen as `cpu` it runs compiled Forth words: `run NAME` translates a word, runs it there and brings back the stack and output. New programs need no rebuild. In the browser: **Define CPU**, **Freeze cpu**, then for example **Run mandel on CPU** after **Define Mandelbrot**.

`step` is ordinary Forth, so before any build the same `run` works by interpreting it, and the freeze is checked against it instruction by instruction. See the CPU section of [FORTH.md](FORTH.md).

On the board the CPU takes 14 clocks an instruction, about 2.8 million a second. Mandelbrot runs in 1.5 s on it against 12.3 s in the Linux-side interpreter, and a counted loop of 600,000 instructions in 0.2 s of circuit time. `timing` prints these counts from the circuit. An earlier version fetched each instruction through the cache Linux shares and took 74 clocks, because a fetch had to wait whenever a Linux cache miss was in flight. See [results/cpu-board.txt](results/cpu-board.txt).

Selects, bitwise operations and constant shifts are cheap, so the generator lets a few of them follow one another inside a clock and registers everything else. That roughly halved the clocks every frozen word needs.

Measured before building this: a cache miss costs about 0.21 ms (4,700 round trips per second when saturated), and idle Linux alone makes about 1,500 misses per second. So the link is busy about a third of the time and the whole 64 KiB cache turns over in well under a second. A machine with a small working set mostly hits. One that wanders will mostly wait for the Pi.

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

### Freezing words that print

A word containing `emit` or `cr` must run on an empty stack and finish with an empty stack. For example, try `: letters 3 0 do i 65 + emit 2 0 do i 48 + emit loop cr loop ;` followed by `freeze letters`. It prints A01, B01 and C01 on separate lines.

The compiler splits the word into at most 16 blocks at `do`, `loop`, `begin`, `until`, `emit` and `cr`, including the final completion block. A block carries up to eight stack cells forward. Loop bodies must preserve depth after consuming the exit flag. Up to four counted loops can be active, and `i` reads the innermost counter. Conditional expressions can select a character within a block. Place `emit` after `then`. The shared graph has a 64-gate limit. Output is capped at 4,096 bytes and the controller stops before a million block executions.

A write to slot 15 starts the renderer. Status 3 means a byte is waiting in slot 12. The circuit holds it until a write to slot 16 acknowledges it. Status 1 means complete and 2 means timeout. This one-byte handshake lets the CPU stall without dropping characters.

The interpreter supports `if else then`, `begin until`, and `limit start do ... i ... loop` inside definitions. Comparisons `< = 0=` return -1 or 0. Less-than is signed. `lshift rshift arshift` use the low five bits of the shift count. Only `arshift` sign-extends. `0 pick` copies the top cell, `2swap` exchanges two pairs, `emit` writes one byte and `cr` starts a new line. A keyboard invocation can take up to a million backward branches.

Run these checks from the repository root.

* `bash sim/forth.sh` runs the host model, checks all 1,625 counts and characters, checks both one native call per pixel and one per frame, and writes requests under `build/`.
* `python3 sim/test_native.py` uses those requests with Icarus Verilog to test the fabric registers, arithmetic, branch selection, output ordering and timeout.
* `bash sim/mandelbrot.sh` requires a built Linux guest, the CPU sources and Verilator. It boots with the generated renderer already present, emulates the agent reply and reset, compares the Linux drawing to the host picture and runs the RAM test. The simulated reload retains the same hardware on both sides. Pass `pixel` to run the original pixel-only check.

## Build and test

Use a build host or container with the tools below, named in `site.env` as `BUILD_SSH`, `BUILD_ENTER` and `BUILD_TREE`. The tested Debian 13 setup has OSS CAD Suite in /opt, Git, curl, xz-utils, bzip2, rsync, build-essential, Python 3, Verilator, Icarus, gcc-riscv64-linux-gnu, gcc-riscv64-unknown-elf, device-tree-compiler, bc, flex, bison, libelf-dev and libssl-dev. Run inside a clean source directory.

```sh
bash linux/all.sh
```

The script fetches pinned CPU RTL, tests the link and cache, routes the 25F design with seed 18, builds Linux, OpenSBI, musl and BusyBox, creates the root filesystem and hashes the deployment files. The FPGA build uses Yosys, nextpnr-ecp5 and ecppack. Check the final clock reports on every rebuild. The tested design with the Forth fabric used 11,775 combinational cells, 6,687 flip-flops, 52 of 56 EBRs and 16 of 28 multipliers. Post-route estimates were 180.41 MHz for the 160 MHz serializer fabric and 70.29 MHz for the 40 MHz system domain. Before the fabric it used 8,934 cells, 5,947 flip-flops and four multipliers.

Transfer build/linux/{top.svf,SHA256SUMS} and build/{Image,fw_jump.bin,root.cpio,quad.dtb} back to the same relative paths on the workstation. These generated artifacts are ignored by Git. For simulation after building, run `bash sim/build.sh && obj_dir/Vsoc`. Set TRACE to a path to capture guest bus addresses and use `g++ -O3 sim/profile.cpp -o build/profile && build/profile "$TRACE"` to sweep cache parameters. This profiler models LRU. The hardware chooses victims round-robin. The Verilator simulation uses ideal RAM. The cache and link have a separate test in sim/cache.sh.

## Memory path

- A reset trampoline jumps to OpenSBI at 0x40f00000. The Pi preloads the kernel at 0x40000000, DTB at 0x40ef0000 and initramfs at 0x41000000. Bit 31 selects uncached I/O. The UART is at 0xf0001000, CLINT at 0xf0010000 and PLIC at 0xf0c00000.
- An eight-way 64-set cache with tree PLRU replacement handles byte writes locally. On a miss, the FPGA holds Wishbone until four checked 32-byte fragments arrive or it can reconstruct an all-zero line. A dirty victim rides with the request. The Pi validates all fragments before committing the eviction and serving the fill.
- The FPGA generates 17-line RAW8 frames. The first 16 lines contain the optional victim, and the last line holds a command. Each record includes a 24-bit sequence, fragment identifier and CRC32. Frames can straddle a buffer change. The server rejects mixed generations and waits for the repeated frame. The transcript's bad counter includes those rejected records. The temporary module sets the CSI geometry to 17 rows of 128 bytes in a copy of the installed driver. Each row still carries one 16-byte record. Reducing padding and idle time cuts each frame from 121.6 to 45.6 microseconds (19 slots including frame start and end, 384 ticks each at 160 MHz).
- For all-zero fills the Pi sends one repeated part 4 with a 128-bit bitmap of zero lines in the surrounding aligned 16 KiB region. This speculatively prefetches information about adjacent lines without reading additional MIPI rows. The FPGA consults the bitmap only after a directory miss with a clean victim. Any dirty eviction invalidates it. The Pi computes a replacement bitmap after committing the writeback. Only the server modifies the backing buffer.
- The Pi matches up to eight recent addresses against linux/boot.trace, breaking ties by proximity to the last match. This file contains 87,584 little-endian 32-bit offsets from a prior boot with nonzero prediction disabled. Bit 31 marks a dirty victim and bit 30 marks nonzero data. The file contains no RAM payloads. All speculative bytes come from current Pi memory after writeback. The server can send up to seven predicted lines, with sequential fallback for unknown addresses.
- The FPGA has one line of speculative storage outside L2. Each CRC-checked hint names the next line, whose four fragments must match the same request sequence and next stream position. Only a matching directory miss with a clean victim can consume the buffered line. Incomplete data times out after 160 microseconds, causing a normal request. A new demand or UART request resets the stream. The next RAM command reports consumed depth in the low three alignment bits, so hits immediately before UART traffic may go uncounted.
- The Pi presents an all-black stream frame to select the correct DRM plane, verifies RGB888 geometry, then maps only the QuadRF DSI scanout. Using vblank timestamps it updates rows near the estimated scan position and repeats a response if a fragment is missed. White pulses and black gaps of 2, 4, 6 or 8 pixels carry two bits each. Each 44-byte packet has a tag, a stream position and next-line hint word, 32 bytes of data and CRC32. The host complements all symbols if this shortens the packet, indicated by a 24-pixel preamble instead of 16 pixels. This bounds the body to 880 pixels. CRC and sequence checks protect against torn rows. The server clears the frame on exit.
- The console uses acknowledged output bytes and batches up to 15 input bytes per poll. The 24-bit sequence is scoped to a powered session. There is no reconnection or persistent write journal.

## Disk

Linux has a persistent disk, /dev/qda, backed by a 1 GiB image file on the Pi (`QUADRF_DISK`, by default /var/lib/quadrf-linux/disk.img). A new image is created sparse with an ext2 filesystem.

```sh
mount -t ext2 /dev/qda /mnt
echo hello > /mnt/test.txt
sync
```

- Guest memory lives on the Pi, so the Pi copies a 4 KiB block between the image and a guest page by itself. The driver (sw/qr_disk.c) sends one device request a block: block number at 0xf0001010, guest page at 0xf0001014, and the operation written to 0xf0001018, which is held until the reply.
- Before a request leaves, the cache walks the page's 32 lines. If the Pi is about to write the page they are forgotten. If the Pi is about to read it the dirty ones are sent home first.
- On the board a 1 MiB file written in one session was read back with the same SHA-256 in the next, after the FPGA had been restored in between.
- The disk itself costs about 0.7 s a MiB. Reading a file is limited by Linux moving data through the 64 KiB cache, about 0.25 MB/s, the same as a file held in RAM.
- Run `sync` before stopping a session. Linux holds file data until then.
- After boot the Pi also learns which lines follow which and sends them ahead. That cut link round trips by 15 to 33% and time by 4 to 9%.

## Network and SSH

The guest has a network interface, `qr0`, whose other end is a tunnel device
on the Pi. It needs no FPGA logic of its own. A packet is a page of guest
memory, and guest memory lives on the Pi, so the Pi copies packets in and out
by itself using the same two requests as the disk. The guest asks for waiting
packets on its timer tick.

Set `QUADRF_GUEST` in `site.env` to an unused address on the Pi's network and
the guest appears there: the Pi answers for that address and forwards. A small
SSH server (dropbear, key login only) starts at boot:

    ssh root@<address>
    echo '2 3 + .' | ssh root@<address> forth

Without the setting, only the Pi can reach the guest, at 10.118.0.2. Put the
public keys that may log in into `keys/guest_authorized_keys` before building
the root filesystem. Connecting takes about 12 seconds on the 40 MHz CPU, and
transfers run at about 20 KiB/s.

## Factory safeguards

The wrapper is specific to this initialized QuadRF 25F and its existing factory installation. Consult the [Rev 3.5 schematic](https://scalerf.com/docs/QuadRF_schematics.pdf) and [QuadRF sources](https://github.com/ScaleRF/QuadRF). The RF standby sequence, cooling guard and inactive pin assignments are adapted from the sibling slot/fpga/quadrf project. The transceiver enable is strapped high. **Never cold-start the test image or send the DSI pattern into stock SDR logic.** Use the wrapper from a trusted directory with the matching, freshly built SRAM SVF. Do not install a custom image at boot.

The wrapper checks the installed factory SVF digest, pauses an active GUI, refuses busy streams, requests and checks TX standby, temporarily boosts cooling, unloads CSI for the GPIO TAP and programs SRAM. The Linux branch loads a temporary copy of the CSI driver from /tmp. The stock loader unloads it when restoring the original image. During cleanup the installed loader restores the original FPGA configuration and the wrapper checks TX standby and the digest before restarting the GUI. The fan guard releases after 120 seconds. The wrapper does not repeat radio calibration or preserve transient radio settings. A normal reboot restores factory startup. If restoration fails, leave the GUI stopped and reboot. No flash, OTP or boot changes are required.

### Earlier bare-metal diagnostics

For the **earlier bare-metal tests only**, stage `board/`, `host/`, `build/smoke.bin` and `build/mipi/top.svf` with their relative paths in a private temporary directory on the Pi. From that directory run the wrapper as a transient systemd unit so its cleanup survives SSH loss.

```sh
sudo systemd-run --wait --pipe --collect --working-directory="$PWD" /bin/bash board/test-pi.sh mipi
```

For the diagnostic JTAG version stage build/top.svf and replace mipi with er1. ER1 is independent of both MIPI streams. The stock loader probes a 45F before the 25F. An initial mismatch for 0x41112043 is expected, but the actual TAP must report 0x41111043.

## Original bare-metal test protocol

- The bridge holds a single Wishbone transfer until a validated reply arrives. All records are 16 bytes, little endian. Word 0 contains a 19-bit sequence in bits 31–13, write bit 12, byte enables 11–8 and magic 0xd3 for a request or 0x5a for a response. Words 1–3 are physical address, data and IEEE CRC32 of the first 12 bytes. Sequence starts at 1 per SRAM load. The server only applies a new request once and caches its reply. Start with fresh streams each time. There is no persistent session protection across resets or sequence wrap.
- CSI sends RAW8 frames of 128 lines × 1024 bytes. Each line repeats the request, a little-endian CSI CRC16 over the request, then zeros. The appended remainder makes the final line CRC zero. The clock starts after a delay to let the Pi receiver initialize. The server ignores invalid records.
- DSI uses full RGB frames. Each four-line group transmits the four response words with a two-bit index, using a 56-pixel sync pulse and 8/16-pixel white pulses separated by eight black pixels. The FPGA samples one differential lane at 40 MHz. This uses very little of the available bandwidth. The transport relies on the installed 3072-byte by 1080-line geometry.

[Progress and measurements](PROGRESS.md) · [Architecture and future Forth ideas](IDEAS.md)
