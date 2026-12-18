# QuadRF computer

> Implementation update — Linux 6.12 and BusyBox now run on the physical 25F with Pi-backed RAM over MIPI. See [README.md](README.md) for the actual memory map and [PROGRESS.md](PROGRESS.md) for measurements. The proposals below describe the original plan.

Build a single-core RV32IMA computer on the ECP5-25F. Give it physical RAM backed by the Raspberry Pi 5 over MIPI. First run a program whose **instructions and data both come from the Pi**, then boot Linux to a shell. Once that works, build a Forth system that can turn new words into running circuits.

The FPGA executes the guest. The Pi owns the backing store and serves transactions. Keep the first implementation simple enough that we can later replace the CPU, memory scheduler or hardware compiler independently.

## 1. First machine

### What we know about this board

- The 25F has about 24k LUTs, 56 embedded 18-Kibit RAM blocks (126 KiB total) and 28 hardware 18×18 multipliers. The board has a 40 MHz reference. Assume a dedicated computer bitstream with the RF transmit path disabled and the SDR datapath removed.
- The installed QuadRF stack on the Pi 5 exposes four-lane CSI-2 from FPGA to Pi through `/dev/csi_stream0` and two-lane DSI from Pi to FPGA through `/dev/dsi_stream0`. Both use memory-mapped buffers. Coordinate exclusive access with QuadRF services before testing.
- The inspected driver sources live in `/usr/src/quadrf-fpga-1.0.50/{csi,dsi}/`. See also `/usr/share/quadrf/agent/docs/system_pipeline.md`. Record the actual versions and active geometry for each benchmark.
- Use a **separate build host** for heavy builds, synthesis, place-and-route and simulation. Keep the Pi for device access, serving RAM and collecting measurements. Save the original configuration and establish a way to reload the stock image before programming hardware.

### Proposed datapath

```text
ECP5   VexRiscv + Sv32 → I/D caches and uncached I/O path
                                  ↓
                             Wishbone bus
                                  ├── local ROM, scratch RAM, timer, IRQ, UART
                                  └── shared write-back cache
                                              ↕ misses and dirty evictions
                                      remote memory controller
                                       ↓ CSI-2       ↑ DSI
Pi 5                                request ring   response ring
                                       └── memory server ──┘
                                               128 MiB
```

Use LiteX and a Linux-capable VexRiscv configuration with M/S/U privilege modes, integer multiply/divide, atomics, Sv32 translation and a TLB. Start at 50 MHz. Try 75–100 MHz only after timing closure. Use a local timer and interrupt controller so guest timekeeping doesn't require a MIPI round trip. Provide a serial console through a separate FIFO, initially accessible over the control link.

Start with the reference CPU's caches. A possible later budget is 8 KiB each for I/D, 64 KiB shared cache, 8 KiB boot ROM and scratch, 12 KiB FIFOs and protocol buffers, and 4 KiB CPU state. That leaves about 20 KiB for tags, other state and packing losses. Count actual EBRs after synthesis. The rough 11k–22k LUT estimate for the whole machine is unverified. Shrink the shared cache first if necessary.

### The first experiment is a round trip

The installed DSI configuration requests a 350 MHz DDR clock over two lanes, about 175 MB/s raw. A 3,072-byte × 1,080-line frame at roughly 52 Hz takes about 19 ms. The driver copies staging data to scanout and queues framebuffer flips. CSI also batches data, with 1,024 × 128 RAW8 documented as a default. Verify both directions on the running system.

At 50 MHz, 10 µs costs 500 cycles, 100 µs costs 5,000 and one 19 ms frame costs 950,000. **Frame duration is not measured request latency.** A 256-byte payload takes only about 1.46 µs on the raw DSI link. The wait for the payload to start may dominate.

Build an FPGA test engine that timestamps a request, sends a pseudorandom address over CSI and checks the matching DSI reply against a known memory pattern. Start with one dependent read at a time so streaming throughput cannot mask latency. Then add writes, readback, bursts and multiple outstanding IDs.

Record minimum, median, p95, p99 and maximum FPGA-observed latency, useful bytes/s, retries, CRC failures and timeouts. Sweep 64 B through 4 KiB transfers and vary host load. Compare the stock path with smaller CSI frames, earlier DMA completion visibility, shorter DSI frames and polling on a dedicated Pi core. Investigate safe updates ahead of scanout only if DMA visibility and scan position can be established. Treat 10–50 µs as an experimental goal.

### Memory contract

- Allocate a private 128 MiB guest buffer. Address it by checked offsets. Preload firmware, kernel, device tree and initramfs while the CPU is held in reset. During execution the FPGA owns the guest memory view, including dirty cache lines.
- Send READ and WRITE requests over CSI. Return DATA and WRITE_ACK over DSI. Include a session ID, sequence number, offset, length and CRC. Distinguish idle fill from valid records. Expect repeated display frames, dropped frames and stale replies after reset.
- Begin with one outstanding transaction. Retry with the same ID, suppress duplicate writes and acknowledge only after applying the write. Retain dirty data until acknowledged. Reject invalid ranges and fail visibly on exhausted retries. Keep UART and other side effects outside the replayable RAM protocol.
- First make a blocking bus bridge work. Then add a physically addressed write-back cache below both L1s. Check byte stores, eviction ordering, instruction visibility after FENCE.I, page-table walks, LR/SC and AMOs. Keep MMIO uncached. A lone CPU with no other RAM writer simplifies atomics.
- Compare 64-byte lines with 256 B–4 KiB fetches. Return the critical word or line first, then prefetch adjacent lines. Measure conflict misses and wasted traffic. Try pinning exception handlers and hot page tables. Avoid full-RAM boot tests and bulk zeroing over the link where possible.

### Bring-up milestones

| Step | Evidence of success |
|---|---|
| 1. Reproduce the board build | Verify 25F part, package, constraints, clocks and safe RF pins against the board HDL. Build the MIPI endpoints and CPU separately and together with Yosys, nextpnr-ecp5 and Trellis. Save utilization and timing reports. |
| 2. Prove transport | Run the round-trip test above. Verify random writes, reads, reset recovery and a long integrity run. Decide whether stock framing is usable. |
| 3. Prove CPU and bridge | Run a local ROM program that prints a banner and verifies remote RAM across page and cache boundaries. Test duplicate, corrupted and delayed packets in simulation. |
| 4. Execute remotely | Jump to a Pi-preloaded RV32 program with its stack and data in remote RAM. Run code and data larger than the caches, force dirty evictions and compare a final checksum after flushing. |
| 5. Boot Linux in simulation | Use LiteX/Verilator with a memory model driven by the latency distribution. Validate firmware, device tree, interrupts, timer, MMU and console. Run the same image with ideal memory as a control. |
| 6. Boot on the 25F | Reach a BusyBox shell, run a fork/exec and memory stress test, and record boot time, miss rates and stall cycles. Repeat from a cold reset. |

### Linux target

Start with the [Linux-on-LiteX-VexRiscv Buildroot configuration](https://github.com/litex-hub/linux-on-litex-vexriscv/blob/master/buildroot/configs/litex_vexriscv_defconfig), its matching OpenSBI and [kernel configuration](https://github.com/litex-hub/linux-on-litex-vexriscv/blob/master/buildroot/board/litex_vexriscv/linux.config). Pin known-working revisions. Target **Linux 6.12 LTS, RV32IMA, ILP32 soft float, one hart, MMU enabled**. Start with the reference build, then trim it.

Keep ELF, initramfs, early console, timer, interrupts, procfs, sysfs and a static BusyBox with a minimal init. Disable SMP, floating point, modules, debug tracing, networking, graphics, USB, PCI, audio, swap and unused filesystems. A no-MMU kernel is a fallback with process and userspace compromises. It still needs external RAM.

Illustrative addresses only. Generate the device tree from the actual SoC and check firmware reservations, image sizes, alignment and overlap before boot.

| Guest address | Proposed contents |
|---|---|
| `0x00000000` | Local reset ROM |
| `0x10000000` | Console |
| `0x20000000` | Control registers |
| `0x80000000` | Start of RAM and OpenSBI |
| `0x80400000` | Linux Image |
| `0x82000000` | Device tree |
| `0x82400000` | Initramfs |
| `0x87ffffff` | Last byte of RAM |

The Pi can later provide virtual disks, networking and snapshots. Other CPU experiments include VexiiRiscv, Rocket, OpenRISC mor1kx, a MicroBlaze-compatible core or our own RV32 implementation. PicoRV32 is an option for bare-metal tests. Keep VexRiscv as the reference while debugging the memory system.

## 2. If memory latency dominates

1. **Hybrid link.** Check whether the control harness exposes usable FPGA pins or a JTAG user register. Try RP1 PIO for short requests and MIPI for bulk transfers. Verify both directions independently since faster requests cannot fix slow scanout.
2. **Circulating memory.** Treat DSI like a rotating drum. Repeatedly stream a small hot set, giving popular blocks more slots, and use CSI for updates and cold misses. At 175 MB/s raw, 64 KiB circulates in about 375 µs while 128 MiB takes about 0.77 s. Try scheduling code layout to match arrival order.
3. **Local memory tier.** If spare pins and timing permit, add PSRAM or HyperRAM between block RAM and Pi memory. Keep the pure MIPI design as the baseline.
4. **Trace-driven tuning.** Record requests and replay them against alternative cache sizes, replacement policies, stream schedules and prefetchers before committing to new hardware.

## 3. Forth as a hardware compiler

The key idea from [JonesForth](https://github.com/nornagon/jonesforth/blob/master/jonesforth.S) is an extensible dictionary and compiler. Add a hardware compilation mode where the stack holds **references to wires**. A definition constructs a graph. Calling it from software submits operands and waits for a result. Calling it inside another hardware definition can instantiate its graph.

```forth
:  square  dup * ;                  ( software )
h: square-h  dup * ;h               ( hardware )
h: sumsq  square-h swap square-h + ;h
p: sumsq-p  sumsq ;p                ( request pipelining )
```

```text
x ──→ mul(x,x) ──┐
                 ├──→ add ──→ x² + y²
y ──→ mul(y,y) ──┘
```

DUP fans out a wire. SWAP, OVER and ROT rearrange references. DROP removes a reference. Constants become fixed signals. Arithmetic creates operators. Pure IF branches can feed a mux. DELAY introduces a register. Loads, stores, control flow and persistent state require explicit ordering and clock semantics.

Begin with fixed-width wrapping integers and pure straight-line words. Specify width, signedness, stack effects, reset, latency, initiation interval and valid/ready behavior. Balance pipeline stages at joins. Report resource use and reject unsupported graphs cleanly. Compare every generated circuit against the software word on edge cases and randomized inputs.

A hardware dictionary entry can hold the name, link, execution handler, ports, graph, configuration, timing and resource ownership. Extend SEE to display the graph and RESOURCES to show remaining units. Use IMMEDIATE, CREATE and compiler words to implement the language extensions in Forth itself.

### Implementation tiers

| Tier | How a word runs |
|---|---|
| Software | Interpret or compile on the existing RV32 CPU. A small [J1-like Forth core](https://www.excamera.com/files/j1.pdf) with a local dictionary is another option. |
| Interactive hardware | Configure a resident array of ALUs, DSPs, registers and routing multiplexers by writing registers. Quiesce affected circuits before switching. Measure how much of the 25F the routing costs. |
| Native hardware | Generate Verilog from the same graph, synthesize on the build host, checkpoint state on the Pi, reload the full FPGA image, restore compatible state and reconnect the REPL. |
| Direct bitstreams | Explore a Forth assembler for LUT truth tables and routing using [Project Trellis](https://github.com/YosysHQ/prjtrellis). Native live partial reconfiguration on this board remains unproven. |

A possible REPL would offer `' square accelerate` to map a word onto the array and `' square freeze` to include it in the next native build. Profile frequent words for automatic promotion. Preserve software execution when resources run out. Keep a separate fabric image if the Linux SoC leaves too little room.

For a first demo, compute sum-of-squares on test vectors. Then stream samples through a registered moving average, power meter, scope or spectrum analyzer. Start with synthetic inputs, then receive-only ADC data. The original SDR pipeline and the memory bridge compete for MIPI and FPGA resources, so simultaneous use needs an explicit plan.

Longer term, define new defining words, describe a Forth processor in its own language and use it to host the compiler. The ambitious demo is to compose RV32IMA, Sv32, timer and MIPI memory words, synthesize the resulting computer and boot Linux on it.

## 4. Other architecture experiments

- **Metamorphic CPU.** Profile hot instruction sequences on the Pi. Generate specialized execution units on the build host. Install them in the configurable array or include them in a checkpointed rebuild. Start with pure functions whose results can be checked against ordinary RV32 execution.
- **Barrel processor.** Start with eight hardware contexts sharing a pipeline. Skip contexts blocked on memory. Explore 32–64 later. Sixty-four sets of 32 integer registers cost 8 KiB before privilege, translation and scheduling state. Linux SMP needs per-hart timers, interrupts, atomics and synchronization. Measure aggregate throughput separately from single-thread stalls.
- **Bit-serial Linux.** Explore a [SERV](https://github.com/olofk/serv)-inspired one-bit ALU. Trade execution cycles for fabric space and measure whether memory stalls dominate. Full Linux needs additional privilege, MMU and atomic support.
- **Translated wide instructions.** Let the Pi translate RV32 basic blocks into scheduled bundles for several FPGA execution units. The FPGA commits guest state. Handle precise exceptions, branches, code invalidation and memory ordering before trying arbitrary Linux code.
- **Dataflow execution.** Translate a block into operations that fire when their inputs arrive. Tag outstanding memory reads so replies wake dependent operations. Start with pure kernels before tackling side effects.

### Janus — a Pi that runs ahead of the FPGA

Run a speculative RV32 emulator on the Pi against a private copy-on-write view. Predict future instruction fetches, data reads and page-table accesses. Send likely blocks over DSI before demand. The FPGA remains authoritative. Never deliver speculative writes or I/O to the guest. Validate prefetched versions against committed stores and dirty FPGA lines.

Start with sequential prefetch, then branch traces, then the emulator. Use checkpoints and branch outcomes to resynchronize after divergence. Measure useful, late and wasted prefetches, bandwidth and actual guest speedup. Compare against the same machine with prediction disabled.

### Reversible execution

Checkpoint registers, CSRs, device state and RAM at a quiescent boundary after draining transactions and flushing dirty lines. Log nondeterministic inputs, timer and interrupt delivery, and memory changes between checkpoints. Remote traffic alone misses cache-resident state. Restore an earlier checkpoint and replay to a chosen instruction count. Verify matching state hashes before attempting to fork a timeline, modify a register or rewind a kernel panic.

## References

- [Lattice ECP5 device family](https://www.latticesemi.com/Products/FPGAandCPLD/ECP5)
- [QuadRF hardware and software](https://github.com/ScaleRF/QuadRF)
- [VexRiscv](https://github.com/SpinalHDL/VexRiscv) and [Linux on LiteX-VexRiscv](https://github.com/litex-hub/linux-on-litex-vexriscv)
- [Linux long-term releases](https://www.kernel.org/category/releases.html)
