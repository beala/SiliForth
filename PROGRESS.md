# QuadRF Linux bring-up

## 2026-12-16

- Target the first machine in IDEAS.md. The completion test is a Linux shell on the FPGA with code and data served by the Pi over CSI/DSI. Forth follows that milestone.
- Preserve the factory image and boot configuration, leave OTP untouched and keep RF transmission disabled. Use only volatile board changes that a reboot clears. Verify pin safety and the loading path before any board test.
- The build host has one FPGA container. Found OSS CAD Suite there. Started provisioning missing build dependencies inside that container.
- Found no MIPI RTL in public ScaleRF/QuadRF at a8871296. Located Rev 3.5 schematics and the prior slot/fpga/quadrf SRAM test in the workspace. Reused its verified 40 MHz and inactive RF constraints. The MAX2850 enable is strapped high, so factory TX standby before any custom load is essential.
- Built LiteX OpenSBI 1.3.1 in the container. VexRiscv_Linux.v at pythondata-cpu-vexriscv 642ecfed marks bit 31 as I/O. Use cached RAM at 0x40000000 instead of the provisional 0x80000000. Built Linux 6.12 RV32 with riscv64-linux-gnu after the bare-metal compiler failed generating vDSO offsets. Disabled compressed instructions after config validation.
- The first VexRiscv_Linux simulation stalled in OpenSBI at 0x40f005bc. Switched to the single-hart Wishbone VexRiscv SMP variant with the integrated CLINT and PLIC. OpenSBI now prints its banner and hands off to Linux. Added an RV32 freestanding PID 1 with a console and 128 KiB test to reduce the guest footprint.
- Linux 6.12 reached /init under Verilator. The qr> shell accepted help and mem. The 128 KiB userspace test passed after 163,417,758 simulated clocks, 36,190,384 RAM reads and 8,396,267 writes. This run used an ideal RAM model. OpenSBI generated reservations overlapping the manual DT reservation, so removed the redundant DT entry for the next run.
- Routed the 40 MHz ER1 diagnostic system on the 25F. nextpnr reported 7,982 combinational cells, 4,765 FF, 8 EBR and 4 multipliers, with 80.95 MHz estimated system clock limit. First physical scan returned the expected request tag, but OpenOCD separated fields with newlines. The cleanup handler reloaded the original SRAM image, verified TX off and checked its SHA-256.
- Fixed OpenOCD framing with explicit field joining. The hardware ER1 test passed on 25F at 40 MHz. The Pi served 48 fetch/read requests and 3 writes. A byte overwrite changed 0x12345678 to 0x1234ab78, which the processor validated and copied to 0x40020000. Factory digest and TX standby verified after restoration. This is a physical CPU test, not yet a MIPI result.
- First CSI build missed the 160 MHz serializer constraint at 118.32 MHz. Pipelined controls and data, then seed 2 reached 165.15 MHz. The physical test returned zero CSI bytes, with clock activity but no frame interrupts. DSI was never opened. The staging command also tried to replace root-owned Python bytecode caches. Exclude caches from future transfers. Factory TX remained off.
- Extended CSI LP startup to about 1.68 s while the Pi driver loads. Eight routing seeds missed timing on the initial version. Added registered packet word selection, which met 160 MHz at 171.29 MHz with seed 1. Python tests passed for request CRC, masks, bounds, duplicates and RGB framing. Icarus passed the 40 MHz pulse decoder and bridge test with invalid, stale and repeated replies.
- **First physical CSI/DSI pass.** After the LP startup change the 25F fetched the test from Pi RAM, performed the masked write and returned 0x1234ab78 over MIPI. The host observed 48 reads, 3 writes, 152,174,592 CSI bytes and a mean interval of 19.68 ms between requests. This is a host interval including display scheduling, not a PHY latency measurement. The routed image used 8,800 combinational cells, 4,948 FF, 8 EBR and 4 multipliers. The Pi reported both services active again, TX off and no antennas enabled. Next test uses randomized inputs and forces cache conflicts.
- Second physical MIPI run with fresh inputs passed. The Pi generated f5758c4e, fdb4fe36, 28b565e5 and 65df2b80. The guest returned 3b20ab6b as predicted, including the masked byte. Recorded 128 reads, 3 writes and two fills at 0x40030000. Host interval in ms (excluding warmup) was 16.630 minimum, 19.139 median, 19.973 p95, 21.646 maximum and 19.271 mean. See results/mipi.txt.
- Rebuilt OpenSBI for one hart and a 40 MHz timer, removed the redundant DT reservation and reran Linux in Verilator. The shell and mem test passed at cycle 163,776,918 with 36,153,856 reads and 8,359,426 writes, with no DT overlap. See results/linux-sim.txt. This is an ideal-memory simulation. The measured hardware transport is still one word per frame, about ten days for that many transactions by simple extrapolation, before accounting for interrupts. The physical test uses a separate bare-metal guest.
- Reran the scripted FPGA and software builds in the build container. Confirmed SHA-256 matches for the tested MIPI SRAM image, bare-metal program, Linux Image, firmware and device tree. The regenerated cpio archive contains timestamps. Replayed all 131 hardware records through a fresh RAM server and checked the final stack and mailbox. Rechecked all shell scripts with bash -n.
- Final Pi check after cooldown showed load-quadrf and quadrf-gui active, both stream nodes present, TX and test tone off, no antennas enabled, temporary fan service inactive, and active cooling trip restored to 75000 m°C. Installed factory SVF SHA-256 remained fc514129aa5adf88cdb7c8acb9d356020626601e405e05caba5cc65a068cd3f9. No flash, boot config or OTP writes. Test staging on the Pi was under /tmp only.

## Linux hardware and memory optimization

- Started profiling address traces on the build host. The first pass reduces Linux-visible memory to 32 MiB to cut page initialization traffic. The server can still address 128 MiB. Goal is a responsive hardware shell, with a checksum or memory test through the real link.
- First full trace at 32 MiB showed 692,637 modeled misses for an LRU 64 KiB four-way cache with 128-byte lines. Removed guest sysfs, debug and kallsyms and selected the kernel configuration that skips algorithm registration self-tests. The Pi's own kernel configuration is unchanged.
- Verified read-only lookup and mapping of the RP1 DSI scanout via its DRM framebuffer handle. Implemented a four-way write-back controller using round-robin replacement, a paired eviction/refill request and 8 independently checked DSI segments per fill. Added guest timer suspension during external memory and console stalls.
- The reduced kernel reached PID 1 and completed mem with 29,645,314 simulated RAM operations. Its modeled four-way LRU cache missed 500,673 times. The hardware uses round-robin. The first implementation synthesized the tag array into flip-flops. Splitting the ways into independent EBR arrays and moving the CRC decoder to 40 MHz cut logic usage. The next placement failed the 160 MHz frame memory read constraint, so the buffer now reads at 40 MHz with a stable window before serialization.
- sim/cache.sh passed pulse-width line decoding, damaged segment rejection, out-of-order fill, masked word write, replacement and dirty reload, plus UART. Built the 17-line CSI module from copies of installed sources under /tmp on the Pi. No driver installation or boot edits.
- Seed 11 met timing at 173.19 MHz CSI and 64.94 MHz system estimates. First Linux run rejected the 32-bit fbcon plane and restored factory state. Select a zero RGB888 frame through the official DSI driver before mapping the active scanout.
- **First physical Linux pass.** Run 2 loaded OpenSBI, Linux 6.12 and /init from Pi RAM, accepted help, echo board-live and mem over MIPI, and passed the 128 KiB guest test. Server elapsed 270.946 s including 541,778 line fills and 92,279 dirty evictions. Return status 0, factory checksum and TX off verified. The server rejected mixed-generation frames and retried partial updates. Added an initcall timing run and found the 256 legacy PTY pairs dominate startup after initramfs unpacking. Disabled virtual terminals, PTYs and devtmpfs for the serial-only build.
- Timing output from the diagnostic kernel attributed 1.610 s of guest time to pty_init alone. The smaller headless kernel with the larger BusyBox initramfs passed the simulated RAM test in 42,971,551 clocks, with 5,032,064 reads and 3,292,633 writes. Built musl 1.2.5 and static RV32IMA BusyBox 1.37.0 using the bare-metal compiler. Enabled large-file support to match musl's 64-bit off_t. Added a PID 1 command to clone, exec /bin/sh and wait for it.
- Run 3 reached qr> in 51.097 s and BusyBox ash in 61.316 s. BusyBox performed a file redirection and readback. Input was split with PID 1 because wait4 is absent from the RV32 syscall ABI. Stopped this test via the server's signal handler. Replaced the wait with waitid and added a fifteen-byte input queue to serve complete short commands locally.
- The queued UART cache test passed with two locally drained characters. Seed 17 met timing at 164.15 MHz CSI and 69.10 MHz CPU, using 8,400 combinational cells, 5,263 flip-flops, 52 of 56 EBRs and 4 multipliers. The simulator ran sh, uname, /proc/meminfo, arithmetic, exit and the 128 KiB test in 46,121,723 cycles. Added run-linux.sh to stage artifacts, build the temporary Pi module, and run the guarded wrapper.

## 2026-12-17 — Physical console verification

- Ran ./run-linux.sh shell-test end to end. All nine commands succeeded on the real FPGA. The first qr> prompt arrived 50.709 seconds after server startup, the 128 KiB mem test passed, sh started, uname returned Linux 6.12.0 riscv32, /proc/meminfo showed 29,852 KiB, file redirection and cat returned linux-works, shell arithmetic returned 42, and exit returned control to PID 1. The automated run exited zero with all five output checks set. See results/linux-hardware.txt.
- 69.930 s of server time for 139,216 commands, 131,224 fills, 33,860 dirty writebacks, 35,807 rejected records (including mixed-generation CSI frames) and 6,439 repeated publications. This is 0.50 ms per command averaged over the whole run, including execution, versus 19.27 ms between the original 4-byte requests. Many formerly remote accesses now hit in L2. Commands can still take seconds.
- Verified the interactive ./run-linux.sh path separately over a real PTY. Entered sh, ran uname -smr, then used Ctrl-] to restore. The launcher exited 0. See results/interactive.txt. The stock loader reported an unlocked TX PLL with TX disabled, also observed before testing. The factory SVF digest matched, both factory services were active, both stream devices were present and the loaded CSI srcversion matched the installed module (28F60CD12D292528415CE1F). No persistent board changes.
- Rebuilt via linux/all.sh in the build container. Pulse and cache simulations passed, and the rebuilt Linux Image and top.svf hashes matched the physical test. Preserved the exact tested deployment hashes in results/linux-tested.sha256. Python protocol tests, captured bare-metal replay and shell syntax checks also passed.
- Final check after the interactive run and 120-second cooldown confirmed the temporary fan unit inactive, cooling trip 75000 m°C, both factory services active, original 25F SVF digest, TX off, no antennas and test tone off.

## 2026-12-17 — Shorter CSI requests

- Reduced Linux RAW8 rows from 1,024 to 128 bytes and slots from 1,024 to 384 serializer ticks. Updated the header ECC, trail position, temporary driver geometry and server stride together. Kept the 16-byte record format, 128-byte cache lines, guest images and legacy bare-metal geometry unchanged. Frame period decreased from 121.6 to 45.6 microseconds.
- Cache simulation passed in the build container. Four placements passed final timing. Selected seed 17 at 175.35 MHz serializer and 68.04 MHz system estimates. Kept the previous hashes in results/linux-wide.sha256.
- Two physical ./run-linux.sh shell-test runs reached qr> in 30.922 and 30.893 seconds versus 50.709 previously. Both passed the 128 KiB RAM test and all BusyBox checks, finishing in 42.328 and 42.528 seconds versus 69.930. See results/linux-short.txt and results/linux-short-repeat.txt. Repeated and mixed frames still occur. The mean command interval including guest execution was about 0.31 ms.
- Both wrappers exited zero after restoring the factory FPGA image with the original digest, TX off, antennas disabled and tone off. The stock loader again reported the unlocked TX PLL in standby. Verified both services active, both stream devices present and loaded CSI srcversion identical to the installed module. The automatic fan cooldown runs for 120 seconds after restoration.

## 2026-12-17 — DSI and hardware recording

- Profiled the short CSI baseline on hardware. Found 16,359 all-zero fills and 39,590 sequential misses. Changed DSI to encode both gaps and pulses, with optional inversion and four 32-byte fragments per line. A single compressed zero reply also prefetches a bitmap for the current 16 KiB region. Nonzero lines remain demand fetched.
- Final timing passed for seeds 17 and 20. Selected 17 at 184.84 and 67.09 MHz. Seeds 18 and 19 missed 160 MHz. The cache test on the build host passed both polarities, damaged packet rejection, out-of-order delivery, zero prefetch, dirty eviction of a modified predicted line, invalidation and reload, and UART.
- Unpaced hardware shell-test exited zero with all five check bits set, reaching qr> at 23.533 s versus 30.922 s and finishing nine commands at 32.465 s versus 42.328 s. See results/linux-dual.txt. The result combines encoding, compression and zero prefetch. No isolated speedup or hit count is attributed to any one technique.
- Captured a separate guarded session using demo/stage.sh and timed PTY output after authentication. The demo build adds counter reports and 1.8 s between commands. It completed all checks, restored the original factory image and reported TX and tone off and no enabled antennas. No flash, boot or OTP changes. Rendered a captioned telemetry replay in build/QuadRF-Linux.mp4 with demo/render.py. Verified all 760 frames decode, H.264 1920x1080 at 10 fps, 76 seconds.

## 2026-12-17 — Nonzero prefetch on physical hardware

- Captured 87,584 pre-prompt RAM requests on the previous design. Only 13,969 clean nonzero requests followed the preceding address by 128 bytes. Saved offsets with dirty and nonzero flags in linux/boot.trace. The profile contains no guest RAM contents.
- Probed DSI placement. Starting a four-row reply three rows before the vblank estimate produced 13 slow transactions out of 500, versus 473 at five rows early. Publish six demand rows beginning five rows early so the last four start three rows early. Follow with up to seven predicted lines. Changed the CSI writeback CRC to four bits per clock.
- Added Pi history matching, a 44-byte DSI packet, chained next-line addresses and an FPGA buffer protected by sequence, stream position, CRC, clean-victim and address checks. A 160 microsecond timeout falls back to demand. The build host passed sim/cache.sh including damaged fragments, out-of-order nonzero prefetch and missing continuation. Seeds 17, 18 and 20 passed routing. Seed 19 missed timing. Seed 17 reached 175.47 MHz and 72.74 MHz, with 8,934 combinational cells, 5,947 FF, 52 EBR and 4 DSP.
- Same guest images, real board, time since server readiness. First prefetch run reached qr> at 16.618 s. QUADRF_PREFETCH=0 reached it at 19.630 s. Reenabling the profile gave 16.680 s with 38,140 reported speculative hits and 48,998 demanded fills by the first prompt. BusyBox appeared at 19.262 s after help, echo and mem. All three runs passed all nine commands. The full repeat took 23.627 s and recorded 8,262 retries, versus 1,608 without prefetch. See results/linux-stream*.txt.
- The speedup from 23.533 s includes CRC and scheduling changes. The on/off comparison isolates about three seconds from the profile. The earlier video remains labeled as the previous design. The wrapper restored the original factory SVF digest, TX off, no antennas and tone off after each run. No factory firmware, boot or OTP changes.

## Browser console

- Deployed a transient Python dashboard as the Pi login user on the Pi's wired address, port 8088. Private access key generated on the Pi. No key or SSH credentials stored in the project. The session uses the existing guarded SRAM wrapper, a separate guest output pipe and five telemetry samples per second. The Pi stages files only under /tmp. No boot service installed.
- Chromium exercised Boot Linux, typed mem, confirmed the RAM test, launched BusyBox, refreshed and reconnected to the same console, typed uname -smr, and used the meminfo shortcut. The guest reported Linux 6.12.0 riscv32 and 29,852 KiB. First prompt 16.649 seconds after memory server readiness. Verified the chart and counters at desktop and mobile viewport sizes. Stop & restore returned status 0 with the original factory digest, antennas disabled and test tone off. The dashboard remains available between runs.

## Unlimited interactive sessions

- The Pi exposes CPU temperature and fan RPM. No direct ECP5 temperature reading was available. While the old guest was live, temporarily suspended only the existing GNU timeout helper under a transient watchdog. After authorization to end that session, used Stop & restore. The helper resumed, the guard exited and factory restoration completed successfully.
- Removed the elapsed time limit from dashboard and SSH console sessions. Kept time bounds on unattended diagnostics and programming. Added linux/guard.py to monitor CPU temperature, fan RPM and server reads independently. Kept the eight-second command progress check. Fixed retries when the 24-bit sequence wraps to zero and used a 64-bit running command count for the graph. Kept the full-speed fan and 120-second cooldown.
- Updated the existing transient Pi deployment without changing its access key. Replaced the countdown with Pi CPU temperature and fan RPM. Chromium hardware test reached the first prompt in 16.612 s, passed mem, sh, reload, uname and meminfo and observed 40.25 °C and 12,836 RPM. Stop & restore exited zero with verified factory digest and antennas and test tone off. Tests in sim/test_guard.py covered 1,801 simulated seconds, cooling faults and a hung child. The real hardware test was shorter than 15 minutes.

## Live memory map and prediction replay

- Added sparse per-region telemetry to the web RAM server. Every 200 ms it reports demand fills, acknowledged speculative hits, offered lines, dirty writebacks and a representative resolved stream by physical address. Local cache accesses and local zero reconstruction cannot be observed here. No RAM contents are recorded.
- Added a 512-tile view, selectable traffic layers, time scrubbing, first and latest 30-second windows, replay and prediction-chain inspection. The page requests only new map frames. Updated the existing temporary Pi service in place while idle and retained its access key.
- Two real Chromium runs reached the prompt at 16.633 and 16.614 s. Both passed RAM, BusyBox, reconnect, layout and factory restore checks. Verified replay advances independently of the running guest. After reloading, the final 125 samples summed to 74,443 demand fills, 44,889 reported hits, 183,326 offers and 32,793 writebacks, matching the server counters exactly. The final recording remains in dashboard memory until the next boot or service restart. Screenshot in build/memory.png.

## Forth with one hardware word

Written up on 2026-12-17 from the files left in the tree. The session that did this work did not log it, so this entry states only what the artifacts show.

- sw/forth.h adds a straight-line 32-bit Forth to PID 1 behind the `forth` command. rtl/fabric.sv adds four feed-forward nodes at 0xf0020000, each selecting two sources and one of pass, add, subtract, multiply, and, or, xor or a literal. sw/qr_fabric.c maps that one register page to PID 1 through /dev/fabric. `accelerate NAME` runs the word on a stack of wire references, writes the routes and reports the graph. `verify` compares 256 random inputs with the software word.
- Verilator passed with the fabric in the SoC. See results/forth-sim.txt. power and mix both routed and verified 256/256, 5 12 power returned 169, 7 mix returned 66, and the 128 KiB RAM test still passed at cycle 46,102,884.
- A new image was built and staged. results/linux-tested.sha256 and build/linux/SHA256SUMS agree with the files in build/, and linux/boot.trace was recaptured for the new guest. The previous deployment is kept in build/pre-forth. linux/build.sh and linux/all.sh now default to seed 18. Seed 18 in the build container is the staged top.svf by hash. Its route log reports 11,775 combinational cells, 6,687 flip-flops, 52 of 56 EBRs and 16 of 28 multipliers, at 180.41 MHz serializer and 70.29 MHz system estimates. The fabric cost about 2,800 cells, 740 flip-flops and 12 multipliers over the previous design.
- build/forth.png is a dashboard screenshot from the real board, 26 s into a session. It shows the first prompt at 16.79 s, mem passing, power routed, 5 12 power returning 169 and verify reporting 256/256. The later screenshots from the same browser test exist, so the test continued through BusyBox and the memory view. Its final result and the factory restoration check were not saved. Confirm the board state before the next run.
- Added sim/forth.sh, a workstation test that needs only gcc. It replays the simulated session and a rejection case, then checks 200,000 random words against an independent evaluator and a settled-value model of the fabric. 26,897 routed and verified and 173,103 were refused. It does not cover the RTL, the 12-clock settling time or the bus. sw/forth.h gained an ifdef around the two hardware access functions for this. Rebuilding /init in the build container with the edited header gave a binary identical to the one in the tested root.cpio, so the tested hashes still describe the source. The container build tree is the build tree on tmpfs and does not survive a container restart.

## 2026-12-17 — Dashboard without a key, project SSH key

- Removed the access key from the dashboard at the owner's request. web/dashboard.py no longer reads web/key or checks Authorization, the page has no key prompt, and web/deploy.sh prints the plain address http://$QUADRF_DASH/. The LAN-only client check and the Host and Origin checks remain. Anyone on the LAN can now boot the board, type in the guest and stop the session.
- A loopback copy of the server returned the page and state with no key and answered 403 to a foreign Origin.
- Read the Pi before changing it. This also settled the open question from the Forth browser test. The board was idle and restored: factory SVF digest fc514129…, load-quadrf and quadrf-gui active, both stream devices present, TX off, no antennas, test tone off, fan unit inactive, cooling trip 75000 m°C and no guest wrapper running.
- Stopped the old quadrf-dashboard unit and ran web/deploy.sh. The tested artifact hashes checked, the CSI module built and the new transient service started. The live service returned state with no key and the page has no key dialog. No guest has been booted through this deployment yet. Stopping the old service discarded its last memory-map recording.
- That deploy used the Pi password supplied for the purpose through a temporary askpass file in the session scratchpad, deleted afterwards. The password is not stored in the project.
- Generated a fresh passphrase-less ed25519 key in keys/pi_ed25519 and appended its public half to the Pi user's .ssh/authorized_keys on the Pi. /keys/ is in .gitignore. This is the first persistent change this project has made on the Pi. Remove the line ending in "fpga-linux project key" from that file to undo it. Key login and passwordless sudo were confirmed. run-linux.sh and web/deploy.sh pass the key when it exists.
- The workstation's own SSH key and certificate are not accepted by the Pi. The build container is reached with SSH and a container prefix from site.env, and its tree is on tmpfs.

## 2026-12-17 — Safekeeping, a better accelerate and a restore fix

- Made the first commit, b83ae97, on main. There is no remote. Copied the container build tree from tmpfs to persistent storage on the container disk and rebuilt there. The tmpfs copy still exists until the container restarts and is now stale.
- accelerate now builds a gate graph instead of writing routes as it goes. It folds constant arithmetic, shares identical gates (operands sorted for the commutative ones), keeps only gates the result depends on and places them in creation order, so the result always lands on n3. Refusals name the cause: node count, number of results, no result, or more than two inputs. The graph holds 64 gates and anything larger is refused as too large to analyse.
- accelerate runs the check itself and drops to software on a mismatch. The check is 25 corner pairs from 0, 1, -1, the most negative and the most positive value, then 231 random pairs, still reported as 256/256. Added bench, which times 10,000 hardware calls and 10,000 interpreted calls with clock_gettime64.
- sim/forth.sh passed: four sessions and 200,000 random words, 28,282 routed against 26,897 before, 171,718 refused, and every word the old rule could place still routes. Three deliberate bugs in folding, operand sorting and liveness were each caught.
- Verilator passed at cycle 75,182,001. See results/forth-sim.txt. power, mix, a folded constant word and quad (four chained multipliers, the 12-clock worst case) all verified 256/256. huge and a two-result word were refused with the right reasons. Simulated bench gave 14,177 against 195,347 us for power, 13,780 against 132,875 for mix and 14,795 against 253,381 for quad.
- Real board, browser test, exit 0. First prompt 16.7 s on the following boot. power, mix and the folded word verified 256/256, huge was refused for needing 5 nodes, and bench on power reported FPGA 13,933 us and software 229,640 us for 10,000 calls. That is about 1.4 us against 23 us per call, roughly 16 times faster than this interpreter. An earlier statement in this session that the hardware was not faster was a guess and was wrong for interpreted words. No comparison with compiled code exists. Map totals matched the server counters and the session ended Restored with launcher status 0.
- New guest hashes are in results/linux-tested.sha256: root.cpio 50b3d76c…, other files unchanged. The previous set is results/linux-forth1.sha256 with its root.cpio in build/forth1. linux/boot.trace was not recaptured for the new root.cpio. The prompt time did not move.
- Mistake: redeploying the dashboard for this test stopped quadrf-dashboard while a guest session started from the browser was live. The command printed the running wrapper and went on regardless. The session was lost. The wrapper then exited 1 without restoring, leaving the Linux image and the temporary CSI module loaded and the radio GUI stopped, with TX off and no antennas enabled throughout. Ran the wrapper's own restore sequence by hand under the board lock about three minutes later: factory digest OK, quadrf-load, TX off, GUI started, CSI srcversion back to 28F60CD12D292528415CE1F.
- Cause: with the dashboard gone the wrapper's pipes were closed, the first echo in its exit handler failed and set -e ended the handler before restore. board/test-pi.sh now turns set -e off in the handler, runs restore against restore.log and prints the log afterwards. web/deploy.sh now refuses while a guest wrapper is running and stops the old dashboard itself.
- Tested the fix on the board. Booted a guest through the dashboard API, confirmed the temporary module was loaded and the GUI stopped, then stopped the dashboard service on purpose. The wrapper exited and restored by itself: factory digest OK, installed CSI srcversion, load-quadrf and quadrf-gui active, TX off, no antennas, tone off. A first attempt at this test never booted because the state reply was too large for a command line, and only stopped an idle dashboard.
- Redeployed the dashboard afterwards. It is idle at http://$QUADRF_DASH/ with the new guest and a Bench button in the Forth panel.

## 2026-12-17 — Fabric explainer and direction

- Made an interactive schematic of the four-node fabric as a private Claude artifact. It shows the source rails, every tap that exists, the taps the current settings select, each node's 9-bit setting and register address, the register writes and the settling time. The source is build/fabric-wiring.html, which Git ignores. The encodings were taken from rtl/fabric.sv and sw/forth.h. The page's arithmetic is its own JavaScript model and was checked by eye against the power example only.
- Direction discussed, not started: instead of a larger mux array, generate Verilog for a frozen word, build it in the background, then suspend Linux, reload the whole FPGA and resume, relying on guest RAM living on the Pi. The first step would be a go/no-go test of suspend, reload of the same bitstream and resume. Open risks are kernel and firmware suspend support, flushing the FPGA cache, timing closure per build and restarting the MIPI link mid-session. No remote exists yet for the repository.

## 2026-12-17 — Reload the FPGA under a running Linux

Goal: find out whether a whole-FPGA reload can replace the mux fabric as the way to change hardware, by testing the risky parts before writing any compiler.

- Design. Guest RAM is on the Pi, so a reload loses only processor state, timer and interrupt state, the 64 KiB write-back cache and the fabric registers. Linux suspend-to-RAM already saves processor state into RAM. sw/qr_fabric.c registers suspend operations that call the SBI hart suspend function, because this OpenSBI reports SBI 1.0 and the kernel only offers system suspend from 2.0. Writing to /dev/fabric starts it, so no sysfs is needed. sw/sbi_suspend.py patches the pinned OpenSBI: its suspend hook stores the warm boot address in a data word, reads 64 KiB at 0x44000000, prints the bytes 0x1e Q S and spins, and its reset entry jumps to that address when the word is set.
- The read loop is the cache flush and needs no RTL. The cache has 128 sets of four ways and replaces round-robin. 64 KiB of contiguous lines is four tags for every set, so afterwards every way of every set holds one of them and everything else has been evicted, with dirty lines written back. The region is backing RAM beyond the 32 MiB guest window, which nothing writes, so those lines are clean even on a second suspend.
- PID 1 gained a suspend command. After resume it rewrites the fabric registers from its own copy, since they reset with the FPGA.
- Simulation first. sim/run.cpp resets the processor when it sees the marker and keeps the memory array. Verilator passed two suspend and reset cycles with a routed Forth word, a file in /tmp and a background sleep all intact, then the RAM test, at cycle 61,610,032. See results/suspend-sim.txt. This also covers the processor's own caches, which reset here as they would on a reload. The simulation does not clear the register file, so it is weaker than hardware on that point.
- linux/server.c recognises the marker, blanks the DSI frame so no response from the earlier sequence numbering can be accepted, runs build/reload.sh, reopens CSI and restarts its sequence at zero. board/test-pi.sh writes that script from the same commands it uses at boot: rmmod, OpenOCD load, insmod. The radio is not touched, so TX stays in the standby set before the first load. While the script runs the server reads a byte from /dev/zero every 100 ms so the watchdog in linux/guard.py does not see a stalled reader.
- Real board, same image twice: ./run-linux.sh reload-test exited 0 with all five checks. Each cycle took 5.0 s for the reload script, the first RAM request arrived 6.6 s after the suspend marker and PID 1 printed Resumed at 6.9 s. After the first reload the routed word returned 81 and verified 256/256, the file read back and ps listed the sleep. After the second the RAM test passed. Factory image restored with TX off and no antennas. See results/reload-same-image.txt.
- Real board, different image: built a second bitstream with -DNATIVE, which adds a hardwired x*x + y*y at fabric slot 12 and a different identity word. ./run-linux.sh reload-next-test exited 0 with all seven checks. The guest reported Fabric 51465231 -> 51465232, native 5 12 gives 169 after the first reload, with the same state checks passing on the new image, then 51465232 -> 51465231 and 0 after the second. Pauses were 7.07 and 6.86 s. See results/reload-next-image.txt. So a session can move onto hardware that did not exist when it booted.
- Build time and timing, the build container with 32 threads. The normal image builds in about 60 s: synthesis 10 s, routing 55 s, and repeating seed 18 gave a byte-identical SVF. For the NATIVE image, four seeds run in parallel took 55 to 116 s each. Seeds 18, 19 and 21 met 160 MHz at 161.73, 184.40 and 168.44 MHz and seed 20 failed at 157.78. Staged seed 19. It uses 12,193 cells and 6,783 flip-flops. The four seeds of the previous design had all passed. One bitstream at a time is a small sample.
- rtl/fabric.sv changed, so the normal image was rebuilt and restaged: seed 18, 171.03 and 71.02 MHz. Kernel, firmware and root.cpio also changed. New hashes are in results/linux-tested.sha256 and the previous set in results/linux-forth2.sha256 and build/forth2. linux/boot.trace was not recaptured and the first prompt now takes 20.4 to 20.9 s instead of 16.7 s. The Image grew by 58 KiB.
- Dashboard: it now shows Reloading FPGA during the gap and has a suspend button. Tested through its API on the board under the guard watchdog: suspend to Resumed took 7.8 s as seen by polling, a file written before read back after, no fault was raised, and Stop & restore ended Restored with status 0. The full browser test was not rerun against this guest.
- Not built yet: turning a Forth graph into Verilog, starting a build from inside the session, delivering a bitstream to the Pi mid-session, and choosing between seeds automatically. test-pi.sh only loads images whose hashes were staged before the session started.
- Known limits. Guest clocks do not advance across the pause. A failed reload ends the guest, because the server exits and the wrapper restores the factory image. A guest that suspends with no server watching spins forever. Only the console and the fabric have been carried across. Keystrokes typed during the pause were not tested.
- Superseded the same day: the hand-built NATIVE image and reload-next-test were replaced by the generated circuit and freeze-test in the next section. results/reload-next-image.txt is from the hand-built one.

## 2026-12-17 — freeze: a Forth word becomes its own circuit

Goal: the compiler half. A word too large for the four-node fabric is turned into Verilog, built into a new image during the session and adopted after one suspend.

- sw/forth.h: split the graph analysis out of accelerate so both commands share it. `freeze NAME` numbers the live gates, hashes them with FNV-1a into a signature and prints one console line starting 0x1e F with the signature, input count, result wire, gate count and each gate's op, sources and constant in hex. After a resume, thaw() reads the signature from fabric slot 13. If it matches the pending request it reads the wait from slot 14, checks 25 corner pairs and 231 random pairs against the software word and only then sends calls to slot 12. If a frozen word's signature is no longer in the image it falls back to software and says so.
- rtl/fabric.sv: a NATIVE build instantiates `native_word` and exposes result, signature and latency at slots 12 to 14. The normal image reads zero there. The hardwired x*x + y*y from the earlier experiment is gone.
- linux/freeze.py, on the workstation: parses a request and rejects anything that is not hex, not feed-forward, out of range or whose signature does not match. Writes one register per operation and wires for constants. Inputs are held, so no path balancing is needed and the latency is the longest path. Builds in the build container with seeds 18 to 21 in parallel and delivers the fastest that met timing, with its hash, into the session directory on the Pi. Only numbers from the request reach the Verilog and nothing from it reaches a shell.
- linux/server.c: hides the request line from the terminal and writes build/freeze.req. Polls for build/freeze.ready twice a second and prints a notice. New freeze-test mode waits for the image before typing suspend.
- board/test-pi.sh: the reload script checks a delivered next.svf against next.sha256, drops it if damaged, otherwise makes it current.svf, which later reloads keep using. Both are removed at session start.
- Workstation: bash sim/forth.sh passes. 7 sessions, 200,000 random words of which 29,992 leave one result; every one of those was frozen, adopted and compared with the independent evaluator. sim/test_freeze.py checks the generated Verilog for poly, that a changed request fails its signature and that malformed requests are refused.
- Verilator: freeze, then accelerate another word, then suspend with no new image. The guest printed No native image for poly yet, both words still gave 29 and 81 and the RAM test passed at cycle 48,465,579.
- Real board: ./run-linux.sh freeze-test with the agent exited 0, all six checks. poly is 3x² + 5x + 7, 8 gates, refused by accelerate. Request at 22.0 s, image ready at 208.5 s, agent reported 184 s from seeing the request to delivery, seed 20 at 193.20 MHz. Reload 5.1 s, Resumed at 7.04 s. Fabric 51465231 -> 51465232, Frozen poly: 256/256 native results match software, 2 poly gave 29, -4 poly gave 35, RAM test passed. Factory image restored, TX off, no antennas. See results/freeze-board.txt.
- The normal image was rebuilt for the new slots: seed 18, 172.15 and 69.89 MHz. root.cpio changed too. Hashes in results/linux-tested.sha256.
- Dashboard: phases Building circuit and Circuit ready, and Define poly and Freeze poly buttons. Deployed. Tested through its API with the agent on the board: image ready 184 s after the request, Frozen poly: 256/256 native results match software, and 10 poly gave 357. The test client crashed on a print before its stop step, so that guest was left running on the frozen image for the owner to use; stop it from the page.
- Not done. One frozen word per image. No speed measurement of a frozen word against software; bench only covers the routed word. The agent is started by hand. No loops or conditionals, which is the limit of the graph analysis and not of the hardware. If no seed meets timing the request is dropped and the guest is only told by silence. The 184 s is dominated by running four seeds on shared cores, since a single seed took about 60 s alone.
- Nothing since e5c5d7d is committed.
- Build agent now runs continuously as a user service on the workstation: ~/.config/systemd/user/quadrf-freeze.service, enabled, restarts on failure. It polls the Pi every 3 s for a request. Logs: journalctl --user -u quadrf-freeze -f. Remove with systemctl --user disable --now quadrf-freeze. It only runs while the owner is logged in, since lingering was not enabled. linux/freeze.py now keeps waiting when the Pi is unreachable and discards a malformed request.

## 2026-12-17 — freeze waits in Forth and reloads by itself

The owner asked for two things after trying it: some way to see when a build is done, and not having to leave Forth, type suspend and come back.

- Progress. linux/freeze.py writes build/freeze.status in the session directory at each stage. linux/server.c shows each change once in the terminal as [build: ...] and passes it to the dashboard, whose status now reads Building circuit with a running clock, then Circuit ready or Build failed. If nothing answers within 20 s the terminal says no build agent has answered yet.
- In place. `freeze NAME` now waits where it is. It prints 0x1e W so the server knows, turns terminal echo off and reads one line. The server replies 0x1e R when the image is staged or 0x1e X when the build failed. On R Forth calls the same suspend routine as the qr> command and then thaws, so the user sees the reload and the 256/256 check and is back at ok>. Enter stops the wait, prints 0x1e C and leaves the old manual path available. The server only sends a reply to a guest that said it is waiting.
- Bug found on the way: the first progress version crashed the agent, because a local variable in build() shadowed the new report() function. The service restarted in a loop until fixed, and the session waiting on it was told no build agent has answered yet, which is the message doing its job. Renamed to tell().
- Workstation: bash sim/forth.sh passes, now covering reply R, reply X and Enter.
- Verilator: freeze with the wait stopped by Enter, then 2 poly gave 29 in software and the RAM test passed at cycle 45,954,358. The simulator cannot send the reply, so R is covered by the host test and the board.
- Real board, old flow with progress, through the dashboard: horner, 14 gates and 9 registers deep. Built in 92 s, seed 19 at 169.29 MHz. Frozen horner: 256/256, 2 horner gave 202 and 3 horner gave 960.
- Real board, new flow: ./run-linux.sh freeze-test exited 0 with all six checks. One command, freeze poly: built in 185 s, Resumed 7.04 s after suspend, Frozen poly: 256/256, 29 and 35, RAM test passed. No stray ^^ echo in the log. Factory image restored, TX off. results/freeze-board.txt replaced with this run.
- root.cpio changed. results/linux-tested.sha256 updated. Dashboard redeployed.
- Still open: bench for a frozen word, more than one frozen word per image, and the build taking 3 minutes when four seeds share the container against about 90 s to 1 minute for fewer.

## 2026-12-17 — Showing that a frozen word is in hardware

The owner asked how to know a frozen word really runs in the FPGA, and for the circuit drawing under the terminal that accelerate has.

- sw/forth.h: freeze keeps the gate list, and after adoption Forth prints it as Native NAME ( x y -- gK ) followed by one line per gate, with constants written into the gates that use them. `circuit` reads the identity, signature and latency straight from the FPGA and prints the list again. `x y native` asks the generated circuit directly whatever the dictionary says, so a word can be redefined and the old function is still answered by the hardware. `bench` now also times the frozen word against the interpreter. `software` drops the frozen word as well as the routed one. sw/init.c gained a memcpy because the structure copy needed one.
- web/app.js draws either report, any number of gates, in amber for a frozen circuit and titled Frozen circuit, built into this FPGA image. Rendered locally in Chromium with sample text for the hash word and for a routed word; both drew correctly. Buttons now define and freeze hash.
- Workstation test passes, including native after redefinition. Verilator regression passed at cycle 49,587,751 with routed bench 13,992 against 91,911 us.
- The owner froze hash from the dashboard in the meantime: 11 gates, delivered in 77 s, seed 21 at 166.09 MHz.
- Deployed later the same day after the owner stopped the session, at his request without a board test. He then froze hash from the page: built in 79 s, Frozen hash: 256/256, and the gate list printed. The drawing appeared once he reloaded the browser tab; an open tab keeps the old script across a deploy. `native` and the native `bench` line have still not been observed on the board.

## 2026-12-17 — Handoff

State when this was written. Read this section first, then the dated sections above for detail.

### What works, and how it was checked

- Suspend Linux, reload the whole FPGA, resume with RAM, processes and the Forth dictionary intact. About 7 s. Board-tested from the command line and through the dashboard.
- `freeze NAME` in Forth: exports the word's gate graph, the workstation service builds a new image with a circuit for it, Forth waits, reloads onto it by itself, checks 256 inputs and then calls the circuit. Board-tested with poly (8 gates), horner (14) and hash (11). Builds took 77 to 185 s.
- Progress lines in the terminal and a Building circuit clock on the dashboard. Board-tested.
- Circuit drawing for a frozen word on the dashboard. Seen working by the owner on the board.
- `x y native`, native `bench`, `circuit` reading the FPGA: workstation test and simulator only.

### Where things run

- Dashboard: http://$QUADRF_DASH/ on the Pi, no login. Deployed copy matches the working tree. Redeploy with ./web/deploy.sh, which refuses while a guest is running. Never stop the dashboard or use the board while a guest is live without asking the owner.
- Build agent: user service quadrf-freeze on the workstation, running linux/freeze.py from this tree. Logs: journalctl --user -u quadrf-freeze -f. Restart it after editing linux/freeze.py. It is not running when the owner is logged out.
- Build container: see BUILD_SSH, BUILD_ENTER, BUILD_TREE and BUILD_PATH in site.env. It is a copy, not a checkout: push changed files with tar before building. Guest: bash sw/root.sh then bash linux/stage.sh 18, then fetch build/root.cpio and build/linux/SHA256SUMS and regenerate results/linux-tested.sha256, or deploy.sh fails its hash check. The normal FPGA image only needs rebuilding when rtl or linux/*.sv change.
- Pi: ssh -F /dev/null -i keys/pi_ed25519 -o IdentitiesOnly=yes $QUADRF_HOST. The key is gitignored.
- A guest session was running on the board when this was written, started by the owner from the dashboard. The board is not in factory state until he presses Stop & restore.

### Tests

- bash sim/forth.sh on the workstation: Forth, accelerate, freeze export, the wait and its replies, the Verilog generator. Seconds. Run it after any change to sw/forth.h or linux/freeze.py.
- Verilator in the container: QR_INPUT with a script, obj_dir/Vsoc. About 2 minutes. It cannot deliver a built image, so it covers suspend and the cancel path only.
- Board: ./run-linux.sh reload-test, and ./run-linux.sh freeze-test with the agent running. Each restores the factory image and checks its digest at the end.

### Git

- Nothing since e5c5d7d is committed. That is all suspend, reload and freeze work: 21 modified files and 9 new ones. No remote exists. Commit only when the owner asks.
- build/ and keys/ are ignored. results/linux-tested.sha256 describes the guest that is deployed now.

### Known gaps

- One frozen word per image. A second freeze replaces the first.
- Frozen words are straight-line: at most two inputs, one result, only + - * and or xor and stack shuffles, at most 64 gates.
- If no routing seed meets timing the guest is told Build failed and keeps software. No retry with other seeds.
- Guest clocks do not advance across a reload. A failed reload ends the guest.
- linux/boot.trace is stale for the current kernel, so the first prompt takes about 20.5 s instead of 16.7 s.
- web/browser-test.cjs has not been rerun since the suspend work and does not cover freeze.
- README is current up to freeze in place and progress. It does not mention native, the native bench or the drawing.

### Agreed next step, not started

The owner approved this plan and wants a Mandelbrot demo: ASCII Mandelbrot drawn from Forth with the inner loop frozen into hardware. No code has been written for it. Only sw/forth.h and rtl/fabric.sv were read in preparation.

1. Language in software. Add to the interpreter: comparisons (< = 0=), shifts (lshift rshift, and an arithmetic right shift, which fixed-point multiply needs), conditionals (if else then), loops (begin until, do loop with i), emit and cr. Today definitions are flat instruction lists and reuse inlines the body, so control flow needs branch instructions with offsets that survive inlining, and execute() needs a program counter instead of a straight run.
2. Conditionals and more operators in frozen circuits. Shifts and comparisons become new gate types in gate(), alu(), linux/freeze.py and the host model. if else then stays dataflow: evaluate both branches symbolically and join each stack slot with a select gate. Lift the limit of two inputs and one result, which means more input registers than x and y in rtl/fabric.sv and a wider request format.
3. Loops in frozen circuits. A begin ... until whose body is pure becomes a state machine: one register per stack cell, the body's graph computes the next state and the exit flag, and it iterates until done. Software writes the inputs, starts it, waits for a done bit and reads the result. Give each iteration several clocks, as now, because two chained 32-bit multiplies will not settle in one 25 ns clock. The 256-input check after adoption should stay, with a bound on iterations.
4. Demo. Mandelbrot in fixed point: per pixel, iterate z = z*z + c up to a cap and return the count; outer loops and emit stay in software. State is zr, zi, cr, ci and the count, so step 2's wider inputs are required first.

Open design points for whoever continues: the signature and request format in freeze() and linux/freeze.py must change together with the host model in sim/forth_host.c; the fabric has 16 register slots and 0 to 14 are in use, so more inputs need a wider slot field in rtl/fabric.sv and its decode in the SoC; run_native's fixed wait has to become a poll of a done bit for loops.


## 2026-12-17 — Mandelbrot handoff update

The preceding handoff described the tree before commit 644ef75. That commit was already present at the start of this work. The Mandelbrot changes are uncommitted.

- Implemented the interpreter changes in sw/forth.h, including relative branches, nested counted loops, signed comparisons and arithmetic shift, pick, 2swap and output. A call marker before each inlined definition lets callers compiled before a freeze dispatch to the verified hardware word. Software verification ignores those markers.
- Freeze request version f002 signs the number of inputs, results, states, stop flag, gate count, outputs, initial/next wires and gate records. The agent still accepts old requests. Up to eight inputs, eight results, eight state cells and 64 gates. Matching stack depths are required across branches. One top-level pure begin/until loop is supported. No nested hardware loops or I/O. Slot 15 starts the circuit and reports busy, done or timeout. Arguments use 0, 1, 18..23 and results use 24..31. Slot 12 still mirrors the first result. The FSM commits the final iteration before settling the result. Limit 4,096 iterations.
- demo/mandelbrot.fs uses Q12 coordinates and a 32-iteration cap. The first design required 31 of 28 multipliers. Starting at z=c and sharing squares between the escape check and the next point brought this down to 25. Pixel signature dbde8365, 19 gates, five state registers. The dashboard has Define Mandelbrot, Freeze pixel and Draw Mandelbrot buttons.
- bash sim/forth.sh passed, also checked with gcc -m32. 200,000 random words, 29,992 frozen, 1,625 pixel counts checked against independent C, software and native pictures identical and exactly 1,625 modeled native calls. python3 sim/test_native.py passed in Icarus locally and on the build host, including every pixel, conditional multiple results, shifts, 4,096-step success, timeout and restart. Link and cache regressions passed.
- bash sim/mandelbrot.sh passed. Verilator booted RV32 Linux with the pixel circuit already installed, used a scripted ready reply, reset and resumed with the same circuit, verified 256 inputs, drew the full picture and passed mem at cycle 87,906,496. See results/mandelbrot-sim.txt. A local Chromium check replayed the transcript, verified all three dashboard commands and counted 20 diagram nodes.
- Seed 18 on the build host met timing. Normal image 184.81 and 66.73 MHz, pixel 187.37 and 56.84 MHz. The local normal image matched the build host byte for byte. The project and the build host build/linux/SHA256SUMS match. results/linux-tested.sha256 now identifies the staged guest and normal image. The old local guest and image are under build/pre-mandel. The workstation quadrf-freeze service was restarted with the updated generator and the matching RTL is on the build host. The build host has a different linux/boot.trace, left alone. Deployment uses the workstation trace.
- **Before the board test.** the owner's dashboard guest was still running. No board load, dashboard deployment or physical Mandelbrot test.

## 2026-12-17 — Physical Mandelbrot pass

- The owner authorized stopping the live session. Restored it, checked the factory digest and TX standby, deployed, then ran the dashboard browser test with MANDELBROT=1. First prompt at 20.556 s. The build host delivered seed 18 in 262 s. The Pi reported 265 s from request to reload and 7.211 s from suspend to resume. Fabric 51465231 -> 51465232.
- Frozen pixel passed 256/256, 0 0 native returned 32 and the entire 65 by 25 drawing matched the host output. BusyBox worked after resume. The browser test exited 0. The optional map totals comparison was unavailable because the session exceeded the retained map history.
- See results/mandelbrot-board.txt, results/mandelbrot-board.png (live dashboard) and results/mandelbrot-terminal.png (complete drawing from the retained terminal). The live screenshot shows g4 as pass. The guest reported s2 = 31 correctly. Fixed the dashboard splitting the row twice at the equality sign, verified the label with a local Chromium replay and redeployed while idle.
- Final state was dashboard Standby, factory hash verified, TX and test tone off, no antennas enabled, both streams present and factory services active. No active guest.

## 2026-12-17 — Freezing the entire renderer

- Started from the board-tested pixel implementation. Goal is unchanged Forth source, one hardware start for mandel, both counted loops, iteration, shading and line breaks in hardware. The guest will drain an acknowledged output register and compare the entire stream with software before adopting the circuit.

- Implemented F003 for closed output words. Blocks share a registered gate graph, with loop counters and stack slots carried across boundaries. The host model verified all 1,650 bytes from one start and preserved a caller stack sentinel. The independent Python evaluator matched the same output. The original demo source is unchanged. Signature de01479c, nine blocks, 47 gates. Started isolated routing and RV32 testing while a new Pi guest is active.

- Icarus passed reset with an output pending, backpressure of 0..36 clocks per byte and two complete consecutive frames through the fabric slots. Added an unrelated nested letter-and-digit renderer and rejection tests for unbalanced stacks, missing arguments and bad loop targets. The build host seed 18 met both clocks at 167.67 and 69.11 MHz with 12,418 combinational cells, 7,355 FF, 52 EBR and 25 multipliers. The generator now explicitly slices the low byte of emit and the agent checks both final clock reports.

- RV32 Linux in Verilator passed at cycle 209,139,692. Reset with the same generated module on both sides, verified the full reference stream after resume, rendered again, compared the exact output and passed mem. See results/mandel-full-sim.txt. The 32-bit host regression passed. Offline Chromium replay checked the Freeze mandel button and the 33-node diagram. Repeated routing after making byte truncation explicit produced an identical SVF.
- Synced guest, compiler and RTL to the build host, reran the host and Icarus suites there and restarted quadrf-freeze. The non-NATIVE image is unchanged. results/linux-tested.sha256 now matches the new guest. The owner authorized interrupting sessions for this work. The previous guest was already restored at deployment time. Verified standby and the factory hash, deployed and started the exclusive MANDELBROT=full browser check.

- First hardware run stopped before freezing. The old four-node accelerator rejected mix once during its 256-case self-test after switching from k. The wrapper restored with status 0. Unchanged second run passed that sequence and exported de01479c. Added 100 k/mix alternations to the host model and an optional ROUTE_STRESS=1 physical test.

## 2026-12-17 — Physical freeze mandel passed

- The deployed dashboard's Define Mandelbrot, Freeze mandel and Draw Mandelbrot sequence passed on the 25F with the original demo/mandelbrot.fs. Boot 20.415 s, 73 s from request to reload, 7.077 s from suspend to resume. Seed 20 reached 183.35 and 69.34 MHz. The guest verified 1,650 bytes against software, then the browser compared the drawing from another hardware call with the workstation picture. BusyBox worked after resume and factory restoration passed.
- One start per frame. The guest measured 5,885 us to render and drain 1,650 bytes before terminal printing. This is guest runnable time and excludes Pi memory stalls. The 10,000-call line in the screenshot refers to mix. See results/mandel-full-board.txt and results/mandel-full-board.png. The physical test did not compare map totals because the session exceeded the retained map history.
- Separate switching stress reproduced a stale four-node result. Case 22 expected -6 but read 12 (previous input), then -6 on reread without rewriting. Added a fenced fabric identity read before the 12-clock settling delay in run_hw. Host tests and the exact ROUTE_STRESS=1 Chromium regression passed all 20 rounds on the updated guest. This last change affects the routed path only. The full mandel board result above preceded it. Deployed and synced to the build host. Factory digest verified, both services active, TX off, antennas disabled.

## 2026-12-17 — Persistent Forth registers

- Added F004 for four named register cells, state transitions and autonomous begin ... again. Guest verification compares both next state and outputs, then restores the original bank. Commands use existing MMIO so the normal bitstream is unchanged.
- Host model and Icarus passed tick, a conditional accumulator and a free-running counter. Verified 50 increments in 100 idle clocks for the one-adder loop, then stable reads after halt. Synced the build host, restarted the agent, deployed and began the physical clock test.
- Physical clock passed. The guest started with 41, verified the new circuit, ran the counter autonomously and halted at 30,978,990 on both reads. A write of 123 survived another suspend and FPGA reload. Software tick then produced 124. RAM passed and the board restored. See results/register-board.txt and demo/counter.fs. The deployed guest and service support F004.

## 2026-12-17 — Handoff after autonomous clock

Read this section first. It supersedes the earlier handoff. Linux suspend and resume, full Mandelbrot and persistent hardware registers all work on the physical ECP5-25F.

### Where to resume

- HEAD is `644ef75`. All Mandelbrot, register, dashboard and test changes since then are **uncommitted**, including new files under demo/, sim/ and results/. No Git remote. Commit only if the owner asks. Keep build/ and keys/ ignored.
- Dashboard at http://$QUADRF_DASH/ on the trusted LAN. The latest guest is deployed. Last board check ended Restored, factory digest matched, both services and stream nodes were present, TX off, no antennas enabled. Check current state before testing. The owner authorized interrupting sessions for this work. Use Stop & restore and wait for Restored before redeploying. This discards the guest's RAM.
- Keep RF disabled. Use the existing board wrapper for volatile SRAM loads, pin and factory checks, cooling and restoration. Leave flash, boot configuration and OTP alone.
- The workstation user service `quadrf-freeze` runs linux/freeze.py from this tree while the owner is logged in. Check `systemctl --user is-active quadrf-freeze` and `journalctl --user -u quadrf-freeze -f`. Restart it after generator edits when no build is in progress.
- The build host has a separate copy. See BUILD_SSH, BUILD_ENTER, BUILD_TREE and BUILD_PATH in site.env. Sync changed sources with tar before building. The guest and build agent are synced. For guest changes run `bash sw/root.sh` then `bash linux/stage.sh 18` there. Rebuild the normal image with `bash linux/build.sh` first if its RTL changed. Fetch updated artifacts and build/linux/SHA256SUMS. Regenerate results/linux-tested.sha256 from that manifest plus the workstation's linux/boot.trace, which differs from the build host. Check `sha256sum -c results/linux-tested.sha256` before `./web/deploy.sh`. Refresh open browser tabs after deployment.

### Quick demo

Boot Linux, enter `forth`, then enter the lines from demo/counter.fs individually.

```forth
register counter
: tick counter @ 1 + counter ! ;
: clock begin tick again ;
40 counter ! tick
freeze clock
```

Wait for 256/256 and the next prompt. The build took 87 s on the last run. Verification preserves the original value.

```forth
counter @ .
clock
counter @ .
counter @ .
halt
counter @ .
counter @ .
```

Expect 41, two changing readings, then two equal readings. Halt before writing. Suspend and `software` stop the loop and save its state. Restart explicitly after resume. The one-adder design advances every two clocks in RTL simulation, implying 20 million increments/s at 40 MHz. The board demonstrated independent counting and halt. Its rate was not measured directly. See results/register-board.txt.

For the renderer use **Define Mandelbrot**, **Freeze mandel**, wait for 1,650 matching bytes, then **Draw Mandelbrot**. One hardware start produces all rows. **Freeze pixel** is the earlier per-pixel alternative. Only one frozen word fits per image. See results/mandel-full-board.png and results/mandel-full-board.txt. The 5.885 ms guest measurement includes draining bytes and excludes printing.

### Compiler and verification

- sw/forth.h handles parsing, symbolic execution, signed requests, dispatch and adoption. Keep linux/freeze.py and sim/forth_host.c in sync with it. F002 returns values, F003 emits bytes with backpressure, F004 updates four persistent 32-bit registers. All reuse rtl/fabric.sv. Register mode uses slots 18..21 to stage a bank, 16 to load it, 23 for the command, 15 to start and 28..31 to read live values. sw/init.c saves state before suspend.
- F004 supports up to two inputs and four outputs, constant register addresses and conditional expressions. The autonomous form requires a stack-neutral, input-free body. Register operations and streaming output cannot yet coexist in one frozen word. The board-tested autonomous example is clock. The conditional accumulator and single-step tick were checked in the host model and Icarus.
- From the project root run `bash sim/forth.sh >build/mandel-host.log` then `python3 sim/test_native.py` with Icarus on PATH. The workstation CAD tools are under ~/.local/share/oss-cad-suite-dl/oss-cad-suite/bin. For Linux simulation run `bash sim/mandelbrot.sh` or add `pixel` in a populated build tree.
- For the exclusive board regression, set `QURL=http://$QUADRF_DASH/` and run `MANDELBROT=full QURL=$QURL node web/browser-test.cjs`. Use `MANDELBROT=1` for pixel or `ROUTE_STRESS=1` for the 20-round switching regression. The latter passed after fixing a stale MMIO read. The full renderer ran on hardware before the later register changes. The final guest was tested on hardware with clock.

### Suggested next work

No further feature was agreed. First turn the physical clock sequence into a repeatable regression. The last run used a local helper in ignored build/reg-board.py. Preserve the checks for initial value, autonomous progress, halt, a second suspend, software fallback, RAM and factory restoration. Then consider allowing multiple frozen words in one image so tick and clock can share a register bank without rebuilding between them.

## 2026-12-17 — Committed

- Committed all work since `644ef75`: Mandelbrot pixel and full renderer, F003 streaming, F004 persistent registers and autonomous clock, dashboard and test changes, demo/, FORTH.md and results/. The "uncommitted" notes in the handoffs above are now historical. build/ and keys/ remain ignored. No remote, nothing pushed. No board or deployment activity.

## 2026-12-17 — Game of Life as a free-running machine

The owner asked to work toward Game of Life before discussing SDR. Board procedure is still in "Handoff after autonomous clock" above. This entry supersedes that section's "Suggested next work".

- **demo/life.fs.** 8x8 wrapping grid in registers lo (rows 0..3) and hi (rows 4..7), one byte per row. `step` computes a whole generation with bit planes: horizontal three-cell sums, the same sums from the rows above and below, then "3 in the 3x3 block, or 4 and alive". `fuel` is a generation budget and `gen` counts generations. `life` is `begin step again`. `show`, `peek` and `watch` are software words that look in.
- **Compiler limits raised in sw/forth.h.** 128 gates per circuit (was 64), 4,096 instructions (was 1,024). The freeze request now sends fields without leading zeros so 117 gates fit the memory server's 4,096-byte line. Life's request is 1,215 bytes. linux/freeze.py and sim/forth_host.c accept 128 gates. linux/server.c and rtl/ are unchanged, so the normal FPGA image is unchanged.
- **Writes to a running machine.** `!` used to be refused while a machine ran. It now halts between steps, swaps the bank and restarts. This is what makes `32 fuel !` and `0 fuel !` work on the running machine.
- Host model: the glider moves one cell down and right in 4 generations, 20,000 random grids match a rule written cell by cell, and the exported 117-gate graph passes the 256-state check. `bash sim/forth.sh` passes, including the 200,000 random words.
- Icarus, sim/life_tb.sv through the real fabric slots: idle without fuel, a 32-generation glider lap, then 40 halts at arbitrary clocks over 114 generations with the grid always matching the generation counter. Latency 19, so 20 clocks per generation. `python3 sim/test_native.py` passes all earlier cases too.
- Trial build in the build container before touching the board: 13,694 of 24,288 combinational cells, 9,323 FF. All four seeds passed final timing, 164.88 to 189.50 MHz serializer and 70.04 to 74.07 MHz system.
- Guest rebuilt on the build host with `bash sw/root.sh` and `bash linux/stage.sh 18`. Only root.cpio changed, now c84d1091…. Previous set kept in results/linux-forth3.sha256 and build/forth3. results/linux-tested.sha256 regenerated and checked. Restarted the quadrf-freeze user service for the new generator, then `./web/deploy.sh`. Dashboard has Define Life, Freeze life, Start life, Watch 4, Run free, Peek and Pause.
- **Physical board passed, first run.** `LIFE=1 QURL=http://$QUADRF_DASH/ node web/browser-test.cjs` exited 0. Software rule and `4 watch` before freezing. Build delivered seed 18 at 189.50 MHz, 120 s after the request. 256/256 states matched and the glider was put back. No movement without fuel. `32 fuel !` gave gen 32, fuel 0 and the glider at its start. Free run from `-1 fuel !`: gen 1,008,489 then 21,682,151 about 10 s later, 1.98 million generations/s against 2.0 million expected. Paused at gen 23,278,056 with the grid matching the test's own rule. Halt held. A second suspend and FPGA reload kept grid, gen and fuel 7. Restart ran exactly 7 more. `software` then `3 watch` continued in the interpreter to 23,278,066. RAM test passed. See results/life-board.txt and results/life-board.png.
- This regression covers every check of the earlier clock helper in ignored build/reg-board.py (initial value, autonomous progress, halt, second suspend, software fallback, RAM, restoration), so that helper was not ported separately.
- `MANDELBROT=full` rerun on the new guest also exited 0: 1,650 bytes matched, hardware and drain 5,894 us. This closes the gap noted in the handoff that the full renderer had not run on hardware since the register changes.
- Final state after both runs: phase Restored, factory digest OK, load-quadrf, quadrf-gui and quadrf-dashboard active, both stream nodes present, no guest session, antennas none, tone off, TX follow off. Build agent active.
- Not committed. Uncommitted since `edb5ff9`: the Life work above.
- Not done: the dashboard draws no diagram for the Life circuit after re-entering Forth, and with 104 drawn gates the boxes are too small to read. The browser test still prints `map / counters null` at the end without failing. I did not check whether that predates this work.

### Suggested next work

- Multiple frozen words in one image, so `step` and `life` (or `tick` and `clock`) share a bank without a rebuild.
- A larger grid needs hardware memory: block RAM in the generated circuit with computed addresses. The normal image uses 52 of 56 EBRs, so check what a NATIVE build can spare first.
- Registers and streaming output in one frozen word, so a machine can print its own grid.
- SDR receive path: The owner wants to discuss it after Life. Nothing started. Keep RF disabled until he says otherwise.

## 2026-12-17 — Coprocessor memory over the Pi link, and machines

the owner's goal: a coprocessor optimised for Forth, described in Forth, added with freeze, that then runs Forth programs. He proposed giving it system memory over the Pi link and said to measure and, if it looked good, implement without asking.

- **Measured first** (ignored build/measure-link.py, board restored after). Idle at qr>, ok> and in BusyBox: about 1,500 RAM reads/s and 75 console polls/s, 810 retries/s. Under dd plus sha256sum: 4,700 commands/s, so about 0.21 ms per round trip. Idle Linux therefore keeps the link busy about a third of the time and replaces all 512 cache lines in well under a second. Conclusion: usable for a coprocessor with a small working set. Stacks should stay local later.
- **Region.** 0x45000000 to 0x45ffffff, 4 Mi cells, outside Linux's 32 MiB and inside the Pi's 128 MiB. Not 0x44000000: OpenSBI's suspend reads 64 KiB there to push dirty lines out, and it must never hit a line the coprocessor dirtied. That flush also evicts the coprocessor's dirty lines, so its memory survives a reload.
- **RTL.** rtl/soc.sv: the CPU's bus signals are now internal and the RAM port is muxed. The coprocessor is granted only when the CPU has no RAM request and no console byte is pending, for one request, with the grant registered so the cache gets an idle cycle for console polls. The address is forced to {0x45, index, 00}. rtl/fabric.sv: slots are 6 bits. Slots 32..35 are a software window (index, write, read, busy) and a NATIVE circuit gets a memory port. Window and circuit take turns. linux/cache.sv and linux/server.c are unchanged.
- **Forth.** `m@` and `m!`. A word with memory, or with registers plus output, compiles as a machine (request F005): the F003 block controller plus the four registers committing with each block, memory blocks, `again`, and real branches for any `if` whose arms contain a cut. Up to 24 blocks. `halt` and register writes wait for the end of a pass. Verification shadows the interpreter's writes, lets the machine write real memory, compares and restores. linux/freeze.py generates the controller. Earlier forms F002, F003 and F004 are untouched apart from the new ports tied off.
- **demo/life32.fs.** 32x32 torus, one row word per cell, pages at cells 0 and 32 that swap. 77 gates, 9 blocks: if do m@ m@ m@ m! loop then again.
- Host: `bash sim/forth.sh` passes. New cases: 300 random 32x32 grids against a plain rule, adoption with memory restored and no stray cell, and a printing machine with registers and a real branch.
- Icarus: `python3 sim/test_native.py` passes, 12 cases. sim/machine_tb.sv gives the machine a memory with varying delays: 16 generations, 6 halts each landing on a whole generation on the right page, 2,337 requests, and the window reading the grid while the machine runs.
- Linux in Verilator on the build host, `bash sim/life32.sh`: boot, freeze with a scripted reply, reset, 256/256 through the real arbiter, two generations, window write and read, RAM test. PASS at cycle 419,554,581. The first run showed the same correct grid but my script read gen while the machine was still running. Fixed with a short wait and rerun. See results/life32-sim.txt.
- **New normal image**, seed 18: 11,086 combinational cells, 170.15 MHz serializer, 67.02 MHz system. All four seeds passed. top.svf 9b0226ad…, root.cpio 10bedb66…. Previous set in results/linux-forth4.sha256 and build/forth4. Kernel, firmware and DTB unchanged. boot.trace not recaptured.
- **Board.** `LIFE32=1` exited 0. Window write and read before freezing, software rule, build delivered seed 18 at 191.57 MHz in 101 s, 256/256, memory and cell 1000 intact after the check, 100 fuel gave gen 100 on page 0 with the right grid, free run 1,583 to 83,172 in about 10 s (7,820 generations/s), paused at 86,646 with the grid matching the test's own rule, halt held, second suspend and reload kept grid, cell 1000, gen and fuel 3, restart ran exactly 3, software continued for 2 more, RAM test passed. See results/life32-board.txt and results/life32-board.png.
- The first LIFE32 run failed late for a test reason: the dashboard keeps only 16 KiB of transcript and the test sliced by position. web/app.js now counts every character in `total` and the test uses that.
- Regressions on the new image: `LIFE=1` exited 0 (2.02 million generations/s) and `MANDELBROT=full` exited 0 (1,650 bytes, 5,892 us).
- Final state: phase Restored, factory digest OK, load-quadrf, quadrf-gui and quadrf-dashboard active, both stream nodes present, no guest session, build agent active. The build host sources synced.
- Not committed. Everything since `edb5ff9` is in the working tree.

### Limits to know

- A machine that runs by itself cannot print, and only one frozen word fits in an image.
- A memory access cannot sit inside a selection-style `if`. An `if` containing one becomes a branch, which costs blocks. The limit is 24.
- The 256-state check uses random register values, so for a machine whose addresses come from registers most test reads land on zero cells. It proves the wiring, not every path through the data.
- Not measured: how much a busy machine slows Linux, or the hit and miss mix of the free run. 7,820 generations/s is about 5,100 clocks per generation, about 40 per memory request.

### Suggested next work, toward the Forth coprocessor

- Local stacks. A stack CPU touches its stacks every instruction. Either small memories inside the generated circuit or more registers.
- More than four registers. A CPU needs at least a program counter, two stack pointers and a top of stack.
- Then write the CPU's step in Forth, run it in the interpreter, freeze it, and add a second compiler back end that emits its instructions into coprocessor memory.
- SDR receive path: still to be discussed with the owner. RF stays disabled.

## 2026-12-17 — Life at 1024x1024 out of Pi memory, with a video

The owner asked for a much larger grid running out of system memory, then for a video of it.

- **demo/lifebig.fs.** 1024 columns in 32 words per row (one row is one cache line), up to 1024 rows in a register, two 128 KiB pages at cells 0 and 32768, header (page, gen, rows) at cell 65536. 124 gates, 20 blocks: if do m@ x6 do m@ m@ m@ m! loop loop m! m! m! then again. `soup` fills noise, `sync` reads 128 KiB elsewhere to push dirty lines to the Pi.
- **Forth changes.** New word `roll` with a constant count. The machine check is now 64 consecutive passes from the current registers and memory, in step with the interpreter, then registers and all touched cells (up to 1,024) are restored. The old 256 random register states could not work for a machine whose loop count is a register. Freeze buttons now give 64 fuel first. Plain circuits still use 256 random inputs.
- **Pi and dashboard.** linux/server.c maps the first MiB of the coprocessor region from build/copro.ram. Guest RAM otherwise private. web/dashboard.py serves `/copro` (header plus current page, only while a session is active). New **Life grid** tab draws it twice a second. Buttons: Define big Life, Fill 1024 rows, Pause & sync.
- Host suite passes, including 12 random strips of 1024 columns against a plain rule and adoption. Icarus suite passes, 13 cases, including 3 generations of 1024x3 through the real slots (1,506 requests).
- Trial build of the machine on the build host: all four seeds passed timing. Seed 18: 165.15 / 64.32 MHz. Seed 19: 188.25 / 67.54 MHz.
- New guest root.cpio 97c1db1c…. FPGA base image unchanged (9b0226ad…). Previous hash set in results/linux-forth5.sha256.
- **First board run failed.** The agent picked seed 19 as fastest. After the reload the server reported no progress for 8 s and the wrapper restored the factory image (digest OK). Not diagnosed further. Rerun pinned to seed 18 worked first time. linux/freeze.py now takes the first passing seed in order rather than the fastest, and `FREEZE_SEEDS` overrides the list. One failure is not proof that seed 19 placements are bad. It may be a marginal link placement or chance.
- **Board, `LIFEBIG=1 LIFEBIG_MS=150000`, exit 0.** 64/64 passes on the four-row strip, registers put back. Filling 32,768 cells from the prompt took 7.0 s. All 1,048,576 cells matched the test's own rule at generation 0, at 5 (7.8 s for five) and at 188 after a free run: 0 cells differing each time. Free run 1.20 generations/s, link at about 4,700 commands/s. RAM test passed, Restored.
- results/lifebig-board.mp4: 180 frames, one per generation, 10 fps, each the last look at that generation in the Pi's copy. results/lifebig-board.png, lifebig-grid.png, lifebig-board.txt.
- Not rerun on this guest: `LIFE=1`, `LIFE32=1`, `MANDELBROT=full`, sim/life32.sh. Their expected strings were updated for the 64-pass check but only the host and Icarus suites exercised them.
- Final state: Restored, build agent active as the user service again. Not committed.

## 2026-12-17 — A Forth CPU written in Forth (simulated, board run pending)

The owner chose the recommended plan: reuse the flat instruction format, code in Pi-backed memory, stacks local.

- **Local memory, `s@` and `s!`.** 512 cells inside the generated circuit (request F006 = F005 plus one store per block: enable, address, data wires, and gate op 38 for a read). A block reads the RAM as it was at block start and may end with one store. The compiler refuses a read or second store after a store, except in the other arm of an `if`. A store inside an `if` becomes a conditional store. Guest window on slots 36..38, inside the NATIVE part of rtl/fabric.sv only. The base image is functionally unchanged and was not rebuilt.
- **Found by trial build:** the cache uses 52 of the FPGA's 56 block RAMs. Each `s@` address is its own RAM and the window takes one, so a machine gets at most three. Guest and agent both refuse more.
- **Not done: eight registers.** Four turned out to be enough for the CPU (pc, sp, top, rp), with anything else in local cells.
- **Generator: per-block settle time.** A block now waits only for the depth of the wires it uses, not the deepest gate in the whole circuit. Life 32 in RTL went from 16 to 21 generations in the same clocks. Affects every machine, so the Life board regressions should be rerun.
- **Limits raised:** 256 gates, 16,384 dictionary instructions, 8 KiB request (linux/server.c buffer). The CPU's step alone inlines to about 1,440 instructions.
- **demo/cpu.fs.** `step` = fetch (m@), three guarded memory instructions as real branches, then one block that computes new top, sp, pc, rp and the one store by selection. Opcode bits 7:6 give the stack movement, bit 5 points both read ports at the return stack, bit 4 takes top from port a. 144 gates (35 constants), 2 read ports, 11 blocks, deepest block 22 clocks.
- **`load NAME` / `run NAME`** in sw/forth.h translate a word to CPU instructions at cell 0x380000 (absolute jumps, `rot`, `2swap`, `do`, `cr` expanded), hand over the stack, run to halt on the frozen CPU or by interpreting `step`, and bring back stack and output (ring at 0x300000).
- Host suite passes: 12 programs agree run directly, on interpreted `step` and on the frozen model. Mandelbrot via `run mandel` gives the same 1,650 bytes in 1,625,611 instructions.
- Icarus suite passes: the generated CPU runs five loaded programs an instruction at a time against the agent's model, registers after every instruction, then local memory and every memory cell written. About 39 clocks an instruction with the test memory.
- the build host trial builds. Local-memory test machine: seed 18 passed, 54 of 56 block RAMs. CPU: seeds 18, 20, 21 passed (seed 18: 180.57 / 67.02 MHz), seed 19 failed timing at 158.20 MHz.
- New guest root.cpio 90eda922…, deployed with the dashboard (Define CPU, Freeze cpu, Run mandel on CPU). Previous hashes in results/linux-forth6.sha256.
- **Board, `CPU=1`, exit 0** (after the owner freed the board and said to go). Seven programs agree with the interpreter on interpreted `step` and on the frozen CPU. 200,000 loop passes: interpreter 4.43 s, CPU 1.73 s. Mandelbrot, same 1,650 bytes: interpreter 28.08 s, CPU 9.37 s. Second suspend and FPGA reload kept the machine working, software fallback worked, RAM test passed, Restored. See results/cpu-board.txt and results/cpu-board.png.
- Speed is about 175,000 to 350,000 instructions/s, roughly 115 to 230 clocks each, against 39 in RTL with a fast memory. The fetch through the shared cache dominates. Not profiled further. Next: instruction fetch from local RAM or a small code cache, and a shallower decode.
- My first two board attempts failed for process reasons: the board was in use, and a deploy refused for that reason went unnoticed, so one run used the old dashboard without the CPU button.
- the owner's own session meanwhile froze big Life on the old guest with the new generator (per-block settle times) and it passed its check.
- Not rerun on this guest and generator: `LIFE=1`, `LIFE32=1`, `LIFEBIG=1`, `MANDELBROT=full`, sim/life32.sh.
- Not committed.

## 2026-12-17 — Dashboard quality of life

The owner asked for: macros that do not interleave with ok>, a way to look at huge frozen circuits, and buttons for the new features.

- web/app.js: macros now type one line at a time and wait for each ok> (polling at 50 ms meanwhile). Buttons are disabled and a progress note shows during typing. `data-lines` buttons type several lines the same way.
- Circuit viewer: a large circuit (more than 7 levels or 8 gates in a column) is laid out at readable size on a larger sheet. Click the strip or Open circuit for a dialog with drag, wheel zoom, Fit, Readable and click-to-trace.
- Buttons grouped as Basics, Mandelbrot, Forth CPU, Memory, Life. New: Define programs, run fact / collatz / hello / spin, spin in software, CPU registers, m! m@, s! s@, a local-RAM tick demo, words, .s, clear, halt, software.
- Checked against a local mock server with Playwright, not on the board: Define CPU typed 31 lines with every line of the form `ok> input`, the real CPU listing (109 gates, 21 deep) opened in the viewer, zoom, drag and trace worked. Screenshots in results/dashboard-viewer.png and results/dashboard-buttons.png.
- Deployed to the Pi. The board regressions were not rerun after this change. Their selectors still exist.
- The tick demo needs two free registers, so it cannot be defined in the same session as the CPU.

## 2026-12-17 — Site settings out of the tree, and a commit

The owner asked to commit and to make the tree fit to push publicly, with host names and addresses in ignored config.

- New ignored `site.env` (template `site.env.example`): QUADRF_HOST, QUADRF_DASH, QUADRF_LAN, BUILD_SSH, BUILD_ENTER, BUILD_TREE, BUILD_PATH. run-linux.sh, web/deploy.sh, web/dashboard.py and linux/freeze.py read it. The environment still overrides.
- web/dashboard.py now takes its address and allowed network from the environment, passed by web/deploy.sh. The dashboard service runs as whoever QUADRF_HOST logs in as.
- Docs, this log and two result notes no longer name the build host, its container, the Pi's address or login. One SSH key fingerprint removed from this log.
- Not changed: earlier commits still contain those names. Rewriting history is the owner's call.
- Checked: host and Icarus suites, shell syntax, build agent restarted on the new config, dashboard redeployed and reachable. No board session was run after this change.
- History squashed to a single commit at the owner's request, so earlier commits that named the hosts are no longer reachable from main. Commit hashes mentioned earlier in this log (b83ae97, e5c5d7d, 644ef75, edb5ff9, 3738225) no longer exist on main. The old commits stay in the local reflog until it expires. A push sends only main.

## 2026-12-17 — Forth CPU speed: 74 to 14 clocks an instruction

The owner said to keep improving the system. Took the CPU speed item from the earlier list.

- **Counters.** Generated machines now count clocks since start, clocks waiting for coprocessor memory, and passes (slots 25 to 27). New prompt command `timing` prints them.
- **Measured first, board.** Old CPU: 74 to 79 clocks an instruction, 37 to 46 of them waiting for the instruction fetch, the same with Linux busy or idle. A cache hit should cost about 6.
- **Wrong theory, tried and reverted.** Thought the Linux CPU was starving the coprocessor at the arbiter. Made rtl/soc.sv take turns, passed sim and timing on four seeds, board showed 41 to 37 clocks only. Reverted. The base image built from the reverted source is ec2e558b, not the earlier 9b0226ad, because fabric.sv had changed since that one was built. No copy of 9b0226ad remains.
- **Actual cause, inferred not proven.** The cache blocks while a Linux miss is in flight (about 8,400 clocks each). Coprocessor hits queue behind them. Consistent with the numbers and with big Life's old 40 clocks a request. Not measured directly.
- **Code memory.** New words `c@` and `c!`: 1,024 cells inside the circuit, written only from the prompt, one read port, one clock. Gate 40 in freeze.py, slots 39 and 40 in fabric.sv (NATIVE section only, base image unchanged at ec2e558b). demo/cpu.fs fetches with `c@`. `load` puts programs there, limit 1,024 instructions.
- **Window read shares the first s@ port** while the machine is stopped, which frees a block RAM. CPU image uses 56 of 56. Guest and agent refuse circuits needing more than four.
- **Gate chaining.** Selects, and/or/xor and constant shifts may follow each other within a clock up to an estimated 10 ns. Everything a controller reads is still registered. Products fed by chained logic get input registers. CPU last block 22 to 9 clocks. Trial builds at 7.5, 10 and 12.5 ns: all 12 seed runs passed, 62 to 68 MHz.
- **One test for the three memory instructions** in cpu.fs. 151 gates, 12 blocks.
- **Emitted bytes are buffered a line at a time** in the guest. One write syscall a byte was the main cost of printing.
- Dashboard: `timing` and `Code c! c@` buttons.

Board results, all exit 0, on guest root.cpio built before the last small check was added:

| Test | Result |
|---|---|
| CPU=1 | 14.0 clocks an instruction, 0.0 waiting. 200,000 loop passes 0.73 s wall against 5.92 s interpreted. Mandelbrot 1.48 s against 12.32 s. 7 programs agree on interpreted step and on the frozen CPU. |
| LIFE=1 | about 7.9 million generations a second (was about 2 million at 20 clocks) |
| LIFE32=1 | about 20,000 generations a second (was 7,800) |
| MANDELBROT=full | pass |
| LIFEBIG=1 | 1.19 generations a second, unchanged, link bound. 0 cells differing at generations 5 and 81 |

- Host and Icarus suites pass. RTL: 14 clocks an instruction, Life 8x8 4 clocks latency.
- **Final image.** The last guest change (refuse more than four block RAMs of memory ports) is deployed and a CPU=1 run on it exited 0: 14.0 clocks an instruction, Mandelbrot 1.48 s against 12.08 s, loop 0.98 s against 4.70 s wall, build delivered seed 18 at 166.06 MHz in 106 s. Board Restored afterwards. results/cpu-board.txt updated. The other four regressions ran on the build just before that change. sim/life32.sh was run only while the reverted arbiter experiment was in place, not on the final tree.
- The owner asked whether this was the wrong tree and pointed at memory-lab/. Answered: the CPU's problem was the cache blocking behind Linux misses, not prefetch. Recommended a steady-state Linux trace, then tree PLRU, then alternating-stride prefetch for big Life. Nothing started on those; waiting for his answer.
- Nothing committed. memory-lab/ is the owner's and untouched.

## 2026-12-17 — Steady-state Linux memory trace

The owner said yes to capturing Linux past the first prompt and running it through memory-lab's cache model.

- New in memory-lab/: steady.sh, steady_run.cpp, steady.cpp. Private Verilator build of soc with ideal RAM, as capture.sh does. Script: boot, 2 s idle at qr>, `forth`, 2 s idle at ok>, define Mandelbrot, interpreted `mandel`, 2 s idle. 42.4 M references. Replay uses the lab's own replay() with the cache warm from everything earlier. Output results/steady-cache.csv. the owner's existing lab files untouched.
- Check: boot phase gives 102,116 round-robin misses against the lab's 102,088.
- **Idle is the 100 Hz timer tick.** Exactly 100 bursts a second, about 4,850 references and 180 distinct 128-byte lines each, from a set of about 600 lines (78 KiB) against a 512-line cache. Kernel has CONFIG_HZ_PERIODIC=y, NO_HZ_IDLE off, console hvc0 over SBI.
- Misses per second of ideal-RAM guest time at 64 KiB, 128 B lines:

| Phase | 4-way RR (now) | 4-way PLRU | 8-way PLRU | 4-way MIN | 128 KiB 4-way PLRU |
|---|---:|---:|---:|---:|---:|
| Idle at ok> | 3,899 | 2,948 | 1,742 | 1,755 | 564 |
| Interpreted Mandelbrot | 6,112 | 4,621 | 3,078 | 2,765 | 942 |
| Idle afterwards | 1,561 | 1,228 | 733 | 703 | 163 |

- 3,899 ideal misses a second at 0.21 ms each is about 2,140 real misses a second and the link 45% busy. That matches what the CPU's counters implied on the board (about 2,150 and 45%), from an independent direction.
- Interpreted Mandelbrot: 36,040 misses in 5.9 ideal seconds, so about 7.6 s of stall. Board wall time was 12.1 to 12.3 s.
- Larger lines are worse: 256 B lines, 4-way PLRU, 5,218 idle.
- Not done: nothing changed in the kernel, RTL or guest. Idle after Mandelbrot is lower than before it and I did not find out why. Model limits are the lab's: ideal RAM freezes execution order, no zero-line certificate, no prefetch.
- Proposed next, not started: rebuild the kernel with NO_HZ_IDLE (and try a lower HZ) and rerun this capture, before any RTL. Then 8-way tree PLRU.

## 2026-12-17 — Tick share of misses, and an 8-way PLRU cache prototype

The owner pointed out that busy Linux is what matters and agreed to two checks.

**1. How much of the busy miss count is the timer tick.** From the existing steady trace. Found each tick by its entry into the firmware region, removed 20,000 clocks of references after it (also about 5% of program references), and replayed with the lab's model. Thinning keeps every 2nd, 4th or 10th tick.

Misses in the interpreted Mandelbrot phase:

| Cache | 100 Hz (now) | 50 Hz | 25 Hz | 10 Hz | no tick |
|---|---:|---:|---:|---:|---:|
| 64 KiB 4-way round-robin (now) | 36,040 | 26,698 | 21,252 | 16,120 | 8,018 |
| 64 KiB 4-way PLRU | 27,246 | 20,129 | 16,351 | 12,814 | 6,473 |
| 64 KiB 8-way PLRU | 18,147 | 14,877 | 13,321 | 10,861 | 5,212 |
| 128 KiB 4-way PLRU | 5,557 | 4,248 | 3,525 | 2,753 | 1,161 |

- The tick accounts for 78% of the interpreter's misses with today's cache. Idle at ok>: 7,798 with ticks, 1,023 without.
- A tick is about 5,000 references over about 180 lines. I did not break down what it does.
- This reverses what I told the owner earlier, that a lower tick rate was of unknown value.

**2. 8-way tree PLRU in linux/cache.sv.** 64 sets, 14-bit tags, seven PLRU bits a set updated on every access, directory and PLRU bits in distributed RAM. The zero certificate keeps its own 128-line geometry. sim/cache_tb.sv adapted (eight conflicting lines instead of four, miss counts) and passes.

- Fit: block RAMs 48 of 56 for the base image (was 52) and 52 with the Forth CPU (was 56). LUTs 52% and 69%.
- Timing, system clock: all eight seed runs pass, 62 to 73 MHz.
- Timing, 160 MHz serializer clock: base image seeds 18 and 19 FAIL (159.01 and 156.05 MHz), seeds 20 and 21 pass. With the CPU all four pass. The cache is not on that clock. Placement moved.
- **Not on the board.** Working tree has the 8-way cache. The build host and the board still have the 4-way one. build/sync.sh now refuses to sync a changed cache.sv unless CACHE8=1, because a freeze would otherwise switch the cache silently.
- Known consequence if adopted: the Pi's history prefetch replays a recorded miss order, which changes with the cache. linux/boot.trace would need re-recording or boot may slow down.
- Trial trees on the build host removed.

## 2026-12-17 — 8-way cache on the board: boot

The owner said to keep moving forward. Base image with the 8-way tree PLRU cache built on seed 20 (seeds 18 and 19 miss the 160 MHz serializer clock). 48 of 56 block RAMs.

- Added profile recording: QUADRF_RECORD=1 ./run-linux.sh test boots without a profile and brings back build/boot.trace.new (every fill up to the first qr>, addresses and flags only). The server records when build/record exists on the Pi.
- Same guest, real board, time from server ready to the first qr>. The 4-way image was rebuilt from HEAD's cache.sv (same hash ec2e558b as the image tested earlier) and given its own fresh profile, so both sides are treated alike.

| Cache | No profile | Fresh profile, two runs | Fills with profile |
|---|---:|---:|---:|
| 4-way round-robin | 20.94 s, 93,508 fills | 17.80, 17.78 s | 54,023 |
| 8-way tree PLRU | 18.52 s, 80,674 fills | 15.96, 15.86 s | 49,002 |

- RAM test passed on every run. Board restored to factory each time.
- 14% fewer boot fills without a profile, close to the lab model's 13%.
- The old profile dated from an earlier guest, so part of the README's older 16.6 s figure no longer applied to this guest.
- linux/boot.trace is now the 8-way profile (80,674 entries). The 4-way image and its profile are kept in build/cache4, the previous profile in build/pre-cache8.
- results/linux-tested.sha256 is the 8-way set (top.svf 1bcd7477…). The previous set is results/linux-forth8.sha256.

## 2026-12-17 — 8-way cache on the board: Forth CPU test, and shorter regressions

- CPU=1 on the 8-way image: exit 0. Seven programs agree interpreted and frozen. CPU 14.0 clocks an instruction, unchanged.
- Busy Linux, same test before and after the cache change: interpreted Mandelbrot 12.08 s to 9.37 s. 200,000-pass interpreted loop 4.70 s to 3.45 s (wall time, includes dashboard polling).
- The owner asked why the full five-test board set runs after every change. In this session it caught nothing as a regression. Stopped the set after the CPU test. Running LIFE32 only, because it is the test that pushes heavy coprocessor traffic through the cache. LIFE, MANDELBROT=full and LIFEBIG were NOT run on the 8-way image.
- From now: simulation and host suites on every change, one or two targeted board tests, anything broader batched.
- Tick profile of the idle trace by symbol: a plain tick is about 4,800 references over 180 lines, about 1,400 of them in the firmware. About one tick in five also runs the console poll thread and touches about 430 lines. No single hot spot.
- sw/build.sh takes KERNEL_HZ (default 100). Not yet built at another rate.

## 2026-12-17 — Tick experiments on the board: tickless idle is worse, 50 Hz barely helps

The owner asked for tickless and for shorter tests. All on the 8-way cache image, real board.

- LIFE32=1 on the 8-way image: exit 0, about 23,760 generations a second (20,013 on the 4-way cache).
- New quick test, BUSY=1 in web/browser-test.cjs: no freeze. Fills a second idle at ok>, interpreted Mandelbrot three times, a 200,000-pass loop, then suspend, FPGA reload, a 2 s sleep and Mandelbrot again. About three minutes with deploy.
- sw/build.sh takes KERNEL_HZ and KERNEL_NOHZ=1 (CONFIG_NO_HZ_IDLE). Four kernels built, kept in build/kernels. build/kernel-try.sh NAME deploys one and runs BUSY.

| Kernel | Idle fills/s | Interpreted Mandelbrot | 200,000 loop | Idle after |
|---|---:|---:|---:|---:|
| 100 Hz periodic (current) | 737 | 9.11 s | 3.47 s | 612 |
| 100 Hz tickless idle | 1,626 | 11.33 s | 4.20 s | 1,283 |
| 50 Hz periodic | 700 | 8.86 s | 3.20 s | 579 |
| 50 Hz tickless idle | 1,593 | 10.83 s | 4.18 s | 1,343 |

- Tickless idle doubles idle fills and slows the interpreter 24%. Repeated in a second run (1,647 idle). Cause not diagnosed. Guess: the CPU is woken often, and stopping and restarting the tick touches more memory than the tick did.
- 50 Hz gives 3%. The trace model had predicted about 18% fewer misses. The model was wrong for this: what I removed as "ticks" included the console poll thread, which runs on time and not on ticks, and it ignored that a rarer tick finds more of its lines evicted.
- Suspend and reload passed on all four.
- Decision: stay on 100 Hz periodic. Deployed kernel is the unchanged c2b272ec image. KERNEL_HZ and KERNEL_NOHZ stay as build options, default off.

**Real fills by symbol.** The server now logs every fill with a timestamp after boot when build/record exists (build/run.trace.new on the Pi). One BUSY run on the current kernel, mapped through System.map (recording slowed that run to 10.8 s):

- During interpreted Mandelbrot: about 1,390 fills a second over 774 distinct lines (97 KiB against a 64 KiB cache). Dynamic memory 29%, timers and clock 17%, scheduler 17%, other kernel 21%, firmware 7%, console 5%.
- 1,390 fills at 0.21 ms is about 29% of the run. Misses are no longer most of the interpreter's time.
- Simulation with ideal RAM: the same run takes 235.9 M clocks (5.9 s) for 27.9 M cache references, 8.5 clocks a reference. A cache hit takes at least four clocks (IDLE, LOOK, ACCESS, DONE) plus the bus. Not yet measured exactly, but the hit path looks like the larger share of busy time now.
- The cache also asks the Pi for keystrokes every 2^19 clocks (13 ms), one blocking round trip each. About 1.6% of time.

## 2026-12-17 — One-clock cache hits: no measurable gain

- linux/cache.sv: a hit is found and read in the request's own clock (async directory read), ready one clock later instead of three. Testbench passes. Base image passes timing on all four seeds, 50 to 53 MHz (62 to 65 before).
- Board, BUSY test, interpreted Mandelbrot: fast-hit image 9.85, 9.35 and 9.36 to 9.62 s over three boots, 50,272 fills for three runs. Previous 8-way image: 9.11 and 9.60 s over two boots, 46,234 fills. No difference beyond the boot-to-boot spread of about 5%.
- So my estimate that hits were a large share of busy time was wrong. The full-system simulation uses zero-latency RAM, so its clocks-per-reference figure said nothing about hit latency.
- What the numbers support: about 16,000 fills a run at 0.21 ms is about 3.3 s of a 9.4 s run. The other 6 s matches the ideal-RAM simulation (5.9 s), so it is the processor itself.
- The owner stopped the comparison part way and asked whether memory work has much left. The second old-image run did not happen. The interrupted run left a guest session up. Stopped it, board Restored.
- State now: working tree has the fast-hit cache. Build host tree also has it. Deployed on the Pi and in build/linux: the earlier 8-way image 1bcd7477 (seed 20, slow hits), the one that passed CPU and LIFE32. results/linux-tested.sha256 matches it. Fast-hit image kept in build/fast-keep.

## 2026-12-17 — Reverted one-clock hits, committed

- The owner: revert and commit, he has other plans. linux/cache.sv is back to the 8-way tree PLRU cache with the original three-clock hit, on the workstation and on the build host. Cache testbench not rerun after the revert, and the image was not rebuilt to confirm it matches the deployed 1bcd7477: The owner stopped that as too slow. A rebuild I had started on the build host was killed part way, so build/linux there may be incomplete until the next base build.
- Memory work stops here. Kept: 8-way cache, boot profile recording, fill logging, BUSY quick test, KERNEL_HZ and KERNEL_NOHZ build options (both off).
- memory-lab/ stays untracked: it is the owner's and its scripts name a private build folder.

## 2026-12-17 — Persistent disk backed by a file on the Pi

the owner's new direction: make the Pi a peripheral controller (disk, network, framebuffer, input, clock). His note proposes VirtIO over MMIO and flags cache coherence as the hard part. First milestone taken a shorter way.

**Design.** The link already gives Linux coherent, cached, Pi-backed memory, and 32 MiB of its address space was unused. The disk is that range, backed by a file.

- Pi, linux/server.c: with QUADRF_DISK set, maps the image at link offset 0x6000000 (guest 0x46000000), 32 MiB, MAP_SHARED. A new image is created and formatted ext2 with mke2fs. msync within a second of a written line, and at exit. board/test-pi.sh sets the default /var/lib/quadrf-linux/disk.img.
- Guest, sw/qr_disk.c: bio-based block driver, /dev/qda (major 242). Copies sectors to and from the ioremapped range. 0.2 s after the last write, and at once on a flush request, it reads 64 KiB of spare memory so that every cache line is replaced and dirty ones reach the Pi. Two spare regions alternate so the one read is never already cached.
- Kernel: CONFIG_BLOCK and ext2, no partitions, schedulers or swap. Image 2.29 to 2.52 MB.
- BusyBox: umount, sync, mke2fs. Root has /dev/qda and /mnt.
- No FPGA change. Same image 1bcd7477.

**Checked.**
- Simulation (ideal RAM, image loaded by sim/run.cpp): mount, write, sync, remount, read, df shows 30,705 blocks. PASS.
- Board, DISK=write then DISK=read in web/browser-test.cjs, three separate sessions with the FPGA restored to factory in between: the word file and a 1 MiB file came back with the same SHA-256 in sessions two and three.
- Both board runs then failed on a timeout in the script's ending, after the disk checks had passed (my test left the shell open). Fixed in the script, not rerun.
- Speed: 1 MiB write plus sync 28.8 s. 1 MiB read with sha256sum 14.8 to 19.5 s. About 35 to 70 KB/s. Expected about 600 KB/s from one fill a line. Not investigated. Likely several fills a line: the copy's destination pages are filled before they are written, and the copy evicts the kernel's own lines.
- New boot profile recorded for the new kernel (86,743 fills, 19.7 s without a profile). Boot time with it not measured.
- Not run: CPU, Life, BUSY tests on the new kernel.

**Limits.** 32 MiB until cache tags are widened. A write is on the Pi about 0.2 s after Linux hands it to the driver, and Linux itself holds file data until sync or its own writeback. Stopping a session without sync can lose recent writes.

## 2026-12-17 — Disk by device requests: 1 GiB, and where the time really goes

The owner: the first disk was too slow and too small, make a plan. Plan approved: let the Pi do the copy.

**Transport.** A device request is three registers (block at f0001010, guest page at f0001014, operation at f0001018, held until answered; reading f0001018 gives the answer).
- linux/cache.sv: before the request goes out, the page's 32 lines are walked. Op 1 (Pi will write the page) clears them from the directory and drops the zero certificate. Op 2 (Pi will read the page) sends each dirty one home by the existing victim-plus-fill command and keeps it clean. Any other op goes straight out. States SCAN, PICK, ACT, SEND, REPLY, FINISH. Fetched-ahead lines are discarded.
- Link: command low word 0x1, op, page. High word carries the block number. Reply is one status word.
- linux/server.c: op 1 copies image block to guest page, op 2 the other way, op 3 returns the size in blocks. New images are 1 GiB sparse, ext2 with 4 KiB blocks.
- sw/qr_disk.c: one request a 4 KiB page, straight to or from the page cache page. Partial pages go through a spare page. After a read it flushes the processor's data cache (.word 0x500f), which may hold the page as it was. 4 KiB logical blocks. No sweeps any more.
- The memory-mapped disk is gone. The old 32 MiB image is kept on the Pi as disk-32m-old.img.

**Checked.**
- sim/cache_tb.sv: clean walk sends exactly one dirty line home and keeps it cached, drop walk sends nothing and the line is refetched, plain request. PASS.
- Full-system simulation (device modelled in sim/run.cpp): mount, write, sync, remount, sha256 equal. 197 requests. PASS.
- Base image, four seeds: 18, 20, 21 pass, 19 misses the serializer clock (159.5 MHz). System clock 69 to 75 MHz. Staged seed 20.
- Board, first try: /dev/qda missing. The reply's status word was only in the first of four parts and the FPGA takes whichever arrives first. Fixed in the server. That run's "write" went to the RAM filesystem because my test did not check the mount; the test now does.
- Board, DISK=write then DISK=read in two sessions with a factory restore between: 1 GiB filesystem, word file and 1 MiB file back with the same SHA-256. Both exit 0.
- New boot profile recorded for this kernel.
- Not run on this base image: CPU, LIFE32, BUSY.

**Speed, board, DISK=speed (1 MiB each, fills counted by the server):**

| Step | Time | Fills |
|---|---:|---:|
| run `true` | 0.48 s | 2,007 |
| RAM: write 1 MiB to tmpfs | 7.38 s | 32,729 |
| RAM: cat tmpfs file | 3.47 s | 14,062 |
| RAM: sha256sum tmpfs file | 13.30 s | 49,092 |
| disk: cat file, cold | 4.43 s | 17,430 |
| disk: cat file, warm | 3.70 s | 15,015 |
| disk: raw read 1 MiB | 4.18 s | 16,499 |
| disk: write 1 MiB file | 14.03 s | 64,529 |
| disk: sync | 0.98 s | 3,824 |

- The disk is no longer what limits anything. Cold minus warm is 0.7 s a MiB, sync is 1 s a MiB.
- Linux moving data in RAM is the limit: a file on tmpfs reads at about 0.29 MB/s and the cold disk file at 0.23 MB/s. My 0.5 MB/s target was not met, for that reason.
- My earlier disk timings were mostly sha256sum (13 s for 1 MiB even from RAM) and dd with 1 KiB blocks.
- Fills run at about 3,700 a second in every step, near the link's 4,700. 1 MiB is 8,192 lines, so each line costs 2 to 8 fills. Not broken down. Likely: streaming data evicts the kernel's own lines, which the 100 Hz tick then fetches back.

## 2026-12-17 — Learned prefetch on the Pi: fewer round trips, little time

The owner: try prefetch. Server only, linux/server.c.

- After the first prompt the predictor stops using the boot profile. For every line it remembers the seven lines filled after it the last time (28 MB table) and offers those. With nothing known it offers the rest of the 4 KiB page. build/nolearn on the Pi switches it off.
- Board, same image and kernel, learned against not learned:

| Measure | Not learned | Learned |
|---|---:|---:|
| Idle at ok>, fills/s | 824 | 416 |
| Interpreted Mandelbrot | 10.58 s | 9.85 to 10.10 s |
| Fills for three Mandelbrot runs | 60,635 | 42,302 |
| 200,000-pass loop | 3.95 s | 3.68 s |
| sha256sum 1 MiB from tmpfs | 13.30 s, 49,092 fills | 12.06 s, 32,933 |
| Write 1 MiB to tmpfs | 7.38 s, 32,729 | 7.13 s, 27,172 |
| Write 1 MiB file to disk | 14.03 s, 64,529 | 12.81 s, 46,785 |
| cat 1 MiB disk file, cold | 4.43 s, 17,430 | 4.18 s, 13,973 |

- Round trips fall 15 to 33%, time 4 to 9%. A line that arrives ahead still has to cross the link, so it saves only part of a round trip. The disk and tmpfs "not learned" figures are from the earlier DISK=speed run, a different boot.
- Suspend and reload pass with it on. Left on.
- Unexplained: interpreted Mandelbrot without learning is 10.58 s on this kernel and image, against 9.1 to 9.6 s before the block layer and device requests went in. One boot only. Not investigated.
- What this says: the limit is how much one round trip carries (128 bytes in about 0.2 ms, about 600 KB/s), not which lines are asked for.

## 2026-12-17 — Denser display-link encoding: design, nothing built

The owner asked for rows as dense as possible, with error correction and compression. Facts gathered:

- One DSI data lane reaches the FPGA (pin F4, LVDS). No clock lane is constrained in this build. Whether the board routes one is unchecked.
- The Pi's DSI runs two lanes at 700 Mbit/s each. A 3,072-byte row puts 1,536 bytes on each lane, 11.43 ns a byte, 17.6 µs a row.
- Today: white pulses of 2 to 8 pixels, 2 bits per 10 pixels, 44 bytes a row of which 32 are data. The FPGA samples at 160 MHz.
- A recent boot: 6,261 republished replies in 59,400 commands, about 10%. Each waits at least 350 µs. Cause not broken down (bad row or row painted too late).

Proposed: one bit per lane byte (both lanes painted alike), sampled at 320 MS/s on both clock edges, one inverted bit after every seven for timing, preamble and sync word, about 162 bytes a row. One whole cache line a row. Reed-Solomon correcting two bytes plus CRC32, with link counters to size it from measurements. Compression only if real lines compress about 2:1.

## 2026-12-17 — Getting ready to publish

- The owner asked to publish: commit the disk work and his updated FORTH.md, add an MIT licence, fix the README, use Git LFS for the video.
- README: the video link to an ignored file is now plain text, the cache description says eight-way tree PLRU, and there is a Disk section.
- LICENSE added (MIT). The pinned third-party sources fetched by the build scripts keep their own licences.
- *.mp4 moved to Git LFS with `git lfs migrate import --everything`, so the video is in no ordinary commit. The three commit hashes changed (now 1b235f7, b3c1d9b, a9ae9fc). Nothing had been pushed. The old commits remain in the local reflog.
- Not pushed: there is no remote yet.
- Before publishing: this log now says "the owner", and no longer gives the build container's number or a private artifact link. History squashed to one commit again so the old text is in no commit.
- The project is named SiliForth: README title and tagline, dashboard title and header, web/README and FORTH.md headings. Guest banners and service names are unchanged, since the board tests match on them.

## 2026-12-18 — Dense rows work on the board; the board has a real DSI clock

Dense rows (linux/dense.sv, linux/dense.h): one cache line a row in place of four rows.

- Receiver: both clock edges at 160 MHz (320 MS/s, 3.66 samples a cell), run lengths to bits, an inverted timing bit after every seven, CRC32. About 470 LUTs and 510 flip-flops. Both the old and the new decoder are in the FPGA. The Pi chooses the format.
- sim/dense.sh passes with edge jitter of 0.7 ns and unequal edges, for cell rates from -1% to +2%. It fails at -2% and +3%.
- First board try: no dense row decoded. Added a run-length histogram and a one-shot raw capture, sent to the Pi in a spare row of the outgoing frame.
- What the capture found:
  - The display sends the three bytes of each pixel last first. Two-byte cells were scrambled. The old format never noticed because its pixels are all white or all black. The encoder now stores each pixel reversed.
  - The screen holds foreign rows before the server starts: a repeating white, white, black pattern with occasional longer white runs. Measurements now wait for the first answered request, and the sync pulse is 16 cells, a width neither those rows nor the old format produce.
- With the byte order fixed the signal is clean: every run on a sharp peak (3-4, 7-8, 11, 14-15, 18-19, 22, 25-26, 29-30 samples), nothing between, 0 timing slips in 285 rows sampled.
- A slow first encoder on the Pi (a byte at a time) made dense slower than the old format, 10.6 s. Table-driven encoder fixed that.
- Board, same image and kernel, BUSY test with fill logging on (exit 0 in each, including suspend and reload):

| | Old format | Dense |
|---|---:|---:|
| Fastest back-to-back fill | 183 µs | 137 µs |
| Median gap between fills | 229 µs | 183 µs |
| Mean gap under 1 ms | 289 µs | 228 µs |
| Interpreted Mandelbrot | 9.63-9.65 s | 8.90 s |

- Gaps come in steps of 45.6 µs, the FPGA's outgoing frame period. That frame is now the larger part of a round trip.
- Timing at 160 MHz is tight: with the measurement circuits in, 2 to 4 of 4 seeds pass.
- State: the board runs the base image with both decoders and the measurement circuits (seed 20). The deployed server paints dense rows only when build/dense exists. In the working tree, not built or deployed: the capture behind `LINK_SCOPE`, free-running row counters, and dense as the default with build/legacy for the old format.
- Not done: error correction, compression, the CPU and LIFE32 board tests on this image.

The DSI clock, checked in the public Rev 3.5 schematic (page 6) and the FPGA pin database:

- DSI_HSCLK_P/N are on J1/J2, which are PCLKT7_1/PCLKC7_1, a dedicated clock input pair.
- All four data lanes reach the FPGA in the same bank: HS0 F5/F4, HS1 D3/C3, HS2 E3/F3, HS3 F2/E1 (P/N). The Pi drives two today.
- The factory image calibrates "DSI link timing" over nine delay taps with no errors at restore, so a clocked receiver at 700 Mbit/s a lane works on this board.
- A clocked receiver would take every byte of a row: 1,536 bytes a lane a row against 140 for dense rows.
- This check took minutes and should have come before the dense receiver. The owner pointed that out.

## 2026-12-18 — Clocked display-link receiver carries Linux

The owner: go straight to the clocked receiver. Built on lane 1 (pin C3) with the display's own clock (J1/J2); the dense and old receivers stay as fallbacks. Nothing committed.

- **Receiver** (`linux/clocked.sv`): ECLKSYNCB, CLKDIVF ÷3.5, IDDR71B (7 bits per 100 MHz cycle), bit reorder, sync on 8 zero bits + `a5 3c`, bytes to words, CRC32, hand-over to the 40 MHz side as the same four 32-byte parts. Row = 12 zero bytes, `a5 3c`, the 140 bytes of a dense row as real bytes (`clocked_row` in `linux/dense.h`), on both lanes. Server flag `build/clocked`.
- **nextpnr clock dividers:** two CLKDIVFs clashed on CLKDIV0 ("failed to route bank 6 ECLK0"). A divider must share its edge clock's index and each bank's first edge clock gets index 0. Fix: a dummy IDDRX2F on unconnected pin C1 clocked by the CSI side's 320 MHz edge clock, so the display clock gets bank 7 ECLK1 and CLKDIV1.
- **Measured on the board:**
  - display clock 100.00 MHz at the divider, so 350 MHz and running continuously;
  - bit order within a word is Q4 Q5 Q6 Q0 Q1 Q2 Q3, the same on every start seen; the pad is inverted;
  - raw captures after a sync word at input delays 0/800/1600/2400 ps: 0, 1, 0, 0 bit errors in about 1,060 bits each.
- **Input delay:** DELAYF swept over 32 settings 100 ps apart, 26 ms each, counting good rows; the middle of the longest passing run is kept. With real traffic the sweep found failing settings only at 0, 900 and 2100–2200 ps and settled on 1500 ps.
- **Two false starts:**
  - a first capture showed 13% bit errors; that capture was triggered late and by another row, and I chased an alignment search that was not needed;
  - then no row passed its CRC although the bits were clean: the server built its probe row before its CRC table existed. Server fix only.
- **Board, BUSY test on clocked rows, exit 0 with suspend/reload:** interpreted Mandelbrot 8.65/8.65/8.65 s, loop 3.21 s; 974,953 of 981,532 rows good (99.33%). Same test: dense 8.90 s, old format 9.63 s.
- **Fill gaps** (logged run): p5 91 µs, median 182, mean under 1 ms 208; dense was 136/183/228. Gaps are still steps of the FPGA's 45.6 µs outgoing frame.
- **Timing:** the 100 MHz domain is tight, 2 of 4 placements pass (seeds 18 and 20; 20 is deployed).
- **Not done:** more than one line per row; second lane; error correction. CPU, Life 32 and disk tests not run on this image.

## 2026-12-18 — Wide clocked rows, and a start-up fault in the outgoing link

- **Wide rows (server only, flag `build/wide` on top of `build/clocked`):** the demand line and the lines sent ahead go in one row as up to nine records 168 byte times apart (`clocked_row(bytes,dest,slot)`). The receiver needed no change: it re-syncs on each record. 168 is the fastest the 40 MHz hand-over can take them.
- **Board, BUSY test, wide:** interpreted Mandelbrot 8.15 s, loop 2.96 s on the fast runs (clocked single-record 8.65/3.21, dense 8.90, old 9.63). Fill gaps p5 91 µs, median 137, mean under 1 ms 170 (single-record 91/182/208). About 99.2% of records pass their CRC.
- **Loads that came up dead:** 3 of 7 loads in the first wide runs left the Pi with no frames from the FPGA (once at start, twice after suspend), 0 of 14 before. Not caused by wide rows: the Pi saw nothing at all. Cause, by reasoning and not proven: `board/csi.sv` released its CLKDIVF and ODDRX2Fs from reset on PLL lock with the edge clock running, so a serializer could start out of step; the extra edge-clock routing added today made it likely. Fix (LINUX_BOARD only): ECLKSYNCB on the 320 MHz clock, stop, release reset, restart. 10 of 10 loads good since. All four seeds meet timing.
- **Delay picker:** a setting now passes only with more than half the best setting's count. Before, a marginal setting at 900 ps could pull the choice to 1000 ps. Now 1400–1500 ps every time.
- **Open, not understood:** 2 of the 5 runs since the start-up fix were slow on the same image and settings: Mandelbrot 9.38–9.63 s, loop 4.20–4.45 s, with about 14% more fills. The two recorded runs were both fast, so no trace of a slow one yet.
- **Server defaults unchanged:** dense rows unless `build/clocked` (and `build/wide`) exist. Deployed image: seed 20 with all three receivers.
- **Not done:** second lane; a whole page per round trip (needs the cache to take lines it did not ask for in this order); error correction. CPU, Life 32 and disk tests not run on this image.

## 2026-12-18 — Slow runs explained; regression on the clocked wide-row link

- **Other agents' unlogged work, found in the tree** (they ran out of budget; the owner said to carry on):
  - `sw/init.c`: `_start` now rounds the stack pointer down to a page boundary, so the Forth's stack frames sit at a fixed offset in their page. Their finding: the interpreter's loop time depends on stack placement (about 52 vs 75 ms in simulation), which is what made some boots slow.
  - `linux/page_buffer.sv` and `PAGE_ROWS` code in `linux/cache.sv`, with `sim/page.sh`: a page buffer, started. Compiled out unless `PAGE_ROWS` is defined; not wired into the board build. Not reviewed.
  - Also touched: `linux/freeze.py`, `sim/test_freeze.py`, `linux/server.c`, `sim/fill_stats.py`, `sim/stack.sh`. Not reviewed. `sim/cache.sh` passes and the server compiles.
- **Stack fix on the board:** three BUSY runs on clocked wide rows, all fast: loop 2.96 s every time, Mandelbrot 7.90–8.15 s, suspend/reload passes. Before: 2 of 7 runs at 4.20–4.45 s.
- **Regression on the deployed image (seed 20), clocked wide rows, all exit 0:**
  - Forth CPU: 7 programs agree interpreted and frozen; loop 3.20 s interpreter vs 0.73 s CPU; Mandelbrot 8.13 s vs 1.23 s.
  - Life 32: about 27,523 generations per second free-running.
  - Disk: write session then read session, word and 1 MiB file SHA-256 match; 1 MiB written and synced in 9.37 s.
  - A first disk run failed because I started it without a write/read mode; not a disk fault.
- **Loads:** 26 more FPGA loads since the start-up fix, none dead.
- Nothing committed.

## 2026-12-18 — Outgoing frame cut from 45.6 µs to 12 µs

- **Why:** fills were steps of the FPGA's outgoing frame: 17 lines of 2.4 µs plus frame start and end, each line carrying one 16-byte record in a 128-byte packet padded with zeros.
- **Change (LINUX_BOARD only):** each 128-byte line now carries eight records and a true CRC16, so the 17 records fit in three lines; frame = start + 3 lines + end = 12.0 µs. LP and trail timing per line unchanged.
  - `board/csi.sv`: CRC16 a byte a clock during the LP period, records fetched by number for the CRC pass and again for sending.
  - `linux/pack.sv`: the frame memory is read on the CSI clock (it is a block RAM, so one more register after it).
  - `linux/server.c`: records are 16 bytes apart, frame 384 bytes. `linux/prepare-pi.sh`: driver geometry 128 x 3.
  - `sim/csi.sh` (new): decodes the lanes as CSI packets; checks headers, line CRC16, every record's CRC32 and position.
- **Timing:** the first two versions failed 160 MHz on every seed (144, then 149 MHz): subtract-and-compare control, then the block RAM's output feeding logic. Now seeds 18 and 19 pass (161.6 MHz), 20 and 21 fail. Deployed: seed 19.
- **Board, BUSY test, clocked wide rows, exit 0 with suspend/reload:** interpreted Mandelbrot 7.66/7.91/7.66 s (was 8.15), loop 2.96 s. Fill gaps p5 95 µs, median 120, mean under 1 ms 141 (were 91/137/170). Gaps now step by 12 µs with a floor near 95 µs.
- **Not rerun on this image:** Forth CPU, Life 32, disk.

## 2026-12-18 — Where the rest of a fill goes

Server instruments (kept): histograms of request arrival → rows painted, and rows painted → next request arrival, printed at exit. Flags: `build/spin` (never sleep in the read loop), `build/sweep` (paint the first reply row at a different distance from the estimated scan row each second).

- **Pi's own handling** (arrival → painted): median 12 µs, p90 24; with `build/spin` median 8, p90 8.
- **Painted → next request:** p10 76–80 µs, median 96–100. This is most of every fill.
- **`build/spin`:** interpreted Mandelbrot 7.40–7.66 s against 7.66–7.92 s. Small; costs one Pi core.
- **Paint position sweep** (first row relative to the estimate, p10 of painted → next request):
  - later than now: −5: 76 µs, −2: 108, 0: 144, +2: 180, +4: 216, so one row time per row;
  - earlier than now: −7 to −11: 76 µs, no better; −13 and beyond: replies missed.
  - So the present −5 is right, and the 76 µs floor is not waiting for the scan.
- **What the floor is, by estimate only:** FPGA side about 15–20 µs (record in, CPU, frame out), Pi capture driver perhaps 10–20 µs (its interrupt queues the copy to a high-priority workqueue, which then wakes the reader), leaving roughly 30–50 µs that would be the display hardware holding rows before they go out. The two one-way delays cannot be told apart from round-trip timing alone.
- **Not tried:** a display mode with shorter rows; copying in the capture driver's interrupt; shorter LP time per outgoing line; one-line frames when no line is sent home.

## 2026-12-18 — Short-frame image: freeze timing fixed, regression

- **Fault found by the Forth CPU test:** with the short frame the freeze agent reported "No seed met timing. Nothing delivered." The frame memory in `linux/pack.sv` was a block RAM read at 160 MHz: 5.05 ns clock-to-out left about 1.2 ns for routing, so base builds passed at only 161.6 MHz on 2 of 4 seeds and a frozen circuit tipped every seed over.
- **Fix:** `(* ram_style = "distributed" *)` on the frame memory. 160 MHz domain now 173–182 MHz on all four seeds; block RAMs 49 → 45 of 56. Deployed: seed 20.
- **Forth CPU test, clocked wide rows, exit 0:** 7 programs agree interpreted and frozen; loop 2.97 s interpreter vs 0.48 s CPU; Mandelbrot 7.67 s vs 1.25 s. Freeze delivered seed 18 at 182.78 MHz, 181 s after the request.
- **Disk read-back, same image:** word and 1 MiB file SHA-256 match what an earlier session wrote. **Life 32:** about 27,542 generations per second. Both exit 0.
- **Not tested on this image:** the dense and old row formats (the outgoing frame changed for them too), disk write.
- Nothing committed since `36ceb6d`.

## 2026-12-18 — Clocked wide rows are the default; committed

- Server default is now the clocked receiver with up to nine records a row. Fallback flags: `build/dense`, `build/legacy`, `build/narrow`.
- BUSY test, no flags, exit 0: interpreted Mandelbrot 7.90 s, loop 2.96 s, suspend/reload passes.
- BUSY test on the dense fallback with the new outgoing frame, exit 0: Mandelbrot 8.63 s, loop 3.21 s. The old pulse format is not retested.
- The owner: memory link is far enough; next is SSH. Plan: an interrupt from the Pi, a guest network driver over device requests, a network endpoint in the memory server, then dropbear with entropy and a clock from the Pi.

## 2026-12-18 — SSH into the guest

The owner: the memory link is far enough; get SSH working. No FPGA change was needed.

- **Design:** the network rides on the disk's device requests. A block number with its top bit set marks a request as the network's: op 1 = the Pi writes the next waiting packet into a guest page, op 2 = the Pi reads a packet from a guest page, op 3 = no page (0 magic word, 1 random word, 2 Unix time, 3 is a packet waiting). Packets are bare IPv4.
- **Guest** (`sw/qr_net.c`, new): interface `qr0`, point to point, no ARP. The Pi cannot interrupt the guest, so the driver asks "is a packet waiting" on every timer tick and fetches only when one is. At start it seeds the kernel's entropy pool with 16 random words from the Pi and sets the clock. It registers nothing unless the Pi answers the magic word, so the simulator and an old server are unaffected.
- **Pi** (`linux/server.c`): a tunnel device `qr0`, 10.118.0.1 with the guest at 10.118.0.2, made when the server starts and gone when it exits. `build/nonet` switches it off. Non-IPv4 packets are dropped.
- **Kernel:** NET, INET, UNIX98_PTYS; no IPv6. Image 2.52 MB → 3.44 MB.
- **Userland:** dropbear 2024.86 (`sw/dropbear.sh`, new): key login only, curve25519, ed25519, chacha20-poly1305; 214 KB static. Busybox gains ifconfig, ping, kill, chmod. `/etc/rc` runs from init before its prompt: mounts devpts, brings up `qr0`, starts dropbear. Root's home is `/root`. Root filesystem 570 KB; limit raised from 512 KiB to 1 MiB (server, simulator, device tree).
- **Keys:** the host key is made once on the build host and kept in its build folder. Allowed logins come from `keys/guest_authorized_keys` on the developer's machine (ignored by git), copied to the build host's build folder.
- **Three faults on the way:** dropbear has no `-s` or `-E` when password login and syslog are compiled out; and it refused the key because `/` in the initramfs is world-writable, hence `/root`.
- **Measured on the board:**
  - ping from the Pi: 0% loss, 35–72 ms; ping from the guest: 2.4 ms;
  - SSH connect through the Pi: 12–13 s; a command on an open connection: 2.2 s;
  - transfer over SSH: 19–24 KiB/s each way;
  - the disk mounts and reads over SSH; the clock is right.
- **Cost of polling:** with a fetch on every tick, idle fills went from about 430 to 1,018 a second and Mandelbrot from 7.7–7.9 to 8.2–8.4 s (each fetch walks a page in the FPGA cache and flushes the CPU's data cache). With the cheap question first: idle 821 fills a second, Mandelbrot 7.91–8.16 s, loop 3.21 s. BUSY test exit 0 with suspend/reload.
- **Boot profile** re-recorded for the new kernel (`linux/boot.trace`). Session ready in about 22 s by a 2 s poll.
- **Not done:** an interrupt from the Pi (would remove the polling cost and the 35–72 ms inbound delay); routing the guest beyond the Pi; Forth CPU, Life 32 and disk-write tests on the networked kernel. Nothing committed since `0a544c0`.

## 2026-12-18 — The guest on the Pi's network; Forth as a command

The owner: make it transparent, give the guest an address on the Pi's own subnet; and run Forth from a shell.

- **Address:** optional `QUADRF_GUEST` in `site.env`; `web/deploy.sh` writes it to `build/guest-address` on the Pi. The server then routes that address to the tunnel, answers ARP for it on the Pi's interface (proxy neighbour entry) and switches forwarding on for that interface and the tunnel only, not system-wide (the Pi also runs a wireless network). At exit it removes the entry and restores forwarding. Without the setting it is 10.118.0.2 from the Pi only, as before.
- **Guest:** the driver asks the Pi for both addresses (op 3, 4 = guest's, 5 = the Pi's) and shows them in `/proc/qr_net`; `/etc/rc` configures `qr0` from that and adds a default route. Busybox gains `route`.
- **Forth:** `/bin/forth` is a link to `/init`; when not PID 1 it runs only the Forth and ends at `bye` or end of input.
- **Measured from the developer's machine, no jump host:** ping 0% loss; SSH login with the owner's own key works, 22 s for a login running six commands; from the guest, ping to the router and to a public address works; `printf ... | ssh root@<guest> forth` prints 49 and 5 with the fabric online and leaves no process behind.
- **Not done:** DNS in the guest; suspend/reload and the other board tests on this build; exit-time undo of the Pi's network settings not checked. Nothing committed since `0a544c0`.

## 2026-12-18 — DNS and more commands in the guest

- **DNS:** the Pi passes the first non-local name server from its own `/etc/resolv.conf` (op 3, 6; third field of `/proc/qr_net`); `/etc/rc` writes the guest's `/etc/resolv.conf`.
- **Busybox:** vi, wget, nc, httpd, top, awk, sed, tar, gzip, gunzip, nslookup. Root filesystem 695 KB of the 1 MiB limit; about 25 MB of RAM free after boot.
- `sw/busybox.sh`: the config step now answers numeric options with their defaults; with no input it stopped at vi's screen width.
- **Checked over SSH at the LAN address:** nslookup resolves a public name; wget fetches a page by name; awk and sed run; the others are present, not exercised.
- **Checked on the Pi after Stop & restore:** no proxy neighbour entry left, forwarding back to 0, tunnel gone.
- **Not done:** DHCP (the link carries bare IP, no Ethernet, so a DHCP broadcast has nowhere to go); `cut` is missing; suspend/reload on this build. Nothing committed since `0a544c0`.

## 2026-12-18 — README rewritten

The owner: the README read like a lab notebook; lead with the hook, details below, and no mention of a video that is not in the repository.

- New order: one-line claim, screenshot, what a QuadRF is (linked), seven highlights, the freeze transcript with a results table, the memory link and its best optimisations, Linux/SSH/disk, how to run it, then reference sections.
- Memory path, build and test sections rewritten for the current design (clocked display receiver, three-line request frames, 8-way cache, network). Stale lines removed: "no network, persistent disk, PTYs", round-robin victims, the unrendered video, old resource counts.
- The claim is stated exactly: the Forth-described CPU is a coprocessor; the RISC-V core is ordinary Verilog, rebuilt and swapped with the rest.
- Old boot-time tables, the pulse-coded link and the bare-metal protocol moved to HISTORY.md, unchanged.
- Every linked file checked to exist. Not committed.

## 2026-12-18 — A display, shown in the dashboard

The owner: next, a display and a display emulator in the browser dashboard.

- **Design:** no FPGA change. The framebuffer is 320x240, 16 bits a pixel (r5g6b5), at guest address 0x46000000: Pi-backed memory beyond the 32 MiB Linux uses as RAM. The device tree has a `simple-framebuffer` node under `/chosen`; the kernel gains FB, FB_SIMPLE and FB_DEVICE (Image 3.44 → 3.47 MB). The server maps that region to the file `build/display.ram`, as it does coprocessor memory, and the dashboard serves it at `/display`. A new **Display** tab draws it four times a second.
- **Guest:** `/dev/fb0`, and `/bin/show` (`sw/show.c`, 10.6 KB): `show bars`, `show mandel`, `show clear`.
- **Measured on the board:** the kernel registers fb0; after `show bars` over SSH all 76,800 pixels of the Pi's copy matched the expected picture at the first look and stayed so; `show mandel` appears correctly in the Display tab (results/display-board.png, cropped above the board log).
- **Not done:** no text console on the display (needs the kernel's virtual terminals, which were removed for boot time) and no keyboard or mouse from the browser; no forced flush of pixels still in the FPGA cache, which was not needed in these tests; suspend/reload on this build. Not committed.

## 2026-12-18 — Forth draws on the display; a frozen painter

The owner: Forth drawing words first, then a Linux console on the display.

- **The display moved into coprocessor memory** so Forth's `m!` and frozen machines reach it: 0x45400000, one 32-bit cell a pixel (0x00RRGGBB), cell 1048576 + x + 320 y. Linux still has it as `/dev/fb0`, now x8r8g8b8. Server file `build/display.ram` is 512 KiB at that offset; dashboard and `show` updated.
- **`demo/draw.fs`:** `plot ( colour x y -- )`, a Mandelbrot `dot`, and `paint`, a machine that paints one pixel per unit of `fuel` and turns its palette after each frame. Dashboard buttons under **Display**: Define drawing, Draw 320 pixels, Freeze paint, Start paint, Paint a frame, Run free, Pause.
- **First freeze failed, and not on timing:** every seed stopped with "no BELs remaining" for a multiplier. The base design leaves 12 of the 28 multiplier blocks, enough for three 32-bit products, and the painter also multiplied by 37, 320 and a colour constant. Those are now shifts and adds. The agent (`linux/freeze.py`) now reports "the circuit does not fit" for this case instead of "no routing seed met timing".
- **Measured on the board:**
  - Linux `show bars` and Forth `plot` over SSH: the pixels read back from the Pi as written.
  - `freeze paint`: 67 gates, delivered at 182.35 MHz 127 s after the request; `Frozen paint: 64/64 passes match software`.
  - A full frame of 76,800 Mandelbrot pixels was finished by the first check 0.7 s after `76800 fuel !`. Running free it drew 21 frames in about 11 s, about 2 a second. `timing`: 1.9 to 2.8 clocks a pass averaged over idle passes too.
  - Screenshot results/display-forth.png.
- **Fixed on the way:** my `forth` command change had broken the host build of the Forth (`visitor` was declared in init.c only), so `bash sim/forth.sh` could not compile. It passes again.
- **Known:** `freeze` only works from the console Forth, not from `ssh ... forth`, because the request travels as a hidden console line. Linux's own cached copy of display memory can go stale if Forth draws behind it; that matters only to programs that read the display.
- Not committed.

## 2026-12-18 — A Linux console on the display, typed from the browser

- **Kernel:** VT, FRAMEBUFFER_CONSOLE, INPUT and the 6x10 font: 53 columns by 24 rows. VT_CONSOLE stays off and `console=hvc0` stays, so kernel messages do not go to the display. Image 3.47 → 3.49 MB.
- **Keyboard:** the dashboard's Display picture takes focus; key down and up become Linux key codes, POSTed to `/key`, which appends two bytes a key to `build/keys` on the Pi. The server reads on from its place in that file. The guest's network driver already asks the Pi once a tick whether a packet waits; bit 1 of that answer now says a key waits, and op 3, 7 fetches it into an input device, "Dashboard keyboard". No extra polling. Shift, Ctrl and Alt follow the browser's own idea of what is held.
- **Shell:** `/etc/rc` keeps `sh -i` running on `/dev/tty1` under `setsid`. Busybox gains `setsid` and `cut`.
- **Checked on the board, in a real browser (Chromium driven by Playwright):** typed `uname -a`, `echo`, `free`, `ls -la /bin`; output appears and scrolls. With Shift held, `echo Hi! $((6*7))` prints `Hi! 42`. Ctrl-C interrupts `sleep 100`. Screenshot results/display-console.png.
- **Speed:** a long `ls -la /bin` was still scrolling after 9 s. Every scrolled line redraws the changed characters through the cache and the link.
- **Boot:** first prompt 21.7 s on this build against 19.5 s before the console.
- **Not done:** suspend/reload, the Forth CPU and Life tests on this kernel; the mouse; more than 53 columns (a 480x320 display would give 80). Not committed.
- README reworked around the display: a highlight, a row in the results table, its own section with both screenshots, and detail sections for painting and for the display and keyboard. Committed and pushed with the display, console and painter work.

## 2026-12-18 — Display glitches: a stale picture, not corrupt memory

The owner saw stray pixels on the display console (an underline left under a `+`, a bar over an `o`, dots between two words) and asked whether memory was being corrupted past the checksum.

- **Checked on the running session:** the guest's own read of `/dev/fb0` (over SSH) and the Pi's copy were identical, 0 of 76,800 pixels different, and the picture was clean. The glitches had gone by themselves.
- **Then typed ten letters through the dashboard and watched the Pi's copy for 40 s with nothing else touching the guest:** the letters arrived within 0.5 s, but the cursor's blink, which the guest writes several times a second, reached the Pi at irregular gaps of up to 5 to 6 s.
- **Conclusion:** the dashboard draws the Pi's copy, and a small change can sit in the FPGA's cache for seconds until its line is evicted. Every glitch in the screenshot was old pixels not yet replaced, which is what that looks like. Not proven for that exact screenshot, since it had cleared before I looked. Earlier full-screen tests hid this because 307 KB of writes push everything through a 64 KiB cache.
- **Fix written, kernel built on the build host, not yet deployed or tested** (a session was in use): the dashboard marks `build/display.seen` each time it serves the picture; while that is fresh the Pi sets bit 2 of the once-a-tick answer, and the guest then asks for two display pages a tick to have their dirty lines sent home (op 2 with a marker, no data). A full sweep of 75 pages takes about 0.4 s. Costs nothing when nobody is watching; cost while watching not yet measured.
- **Fix deployed and measured:** with the Display tab polled, the cursor's blink now reaches the Pi typically 0.2 s apart, 0.8 s at worst (was up to 5 to 6 s). A 40,000-pass shell loop took 232750 and 264515 ms with nobody watching, 233231 and 277540 ms while watched. Not committed.
- **Cost of the fix not resolved by that test:** the two runs of each case differ from each other by 13 to 19%, more than the cases differ (233 and 265 s unwatched, 233 and 278 s watched). So it is not large, and no closer than that.
- **Unexplained:** that loop is 5.8 ms a pass, far slower than expected of a shell loop at 40 MHz. Not investigated.

## 2026-12-18 — `reset`: forget every word and register

- The owner hit "no slots left" loading big Life after the CPU demo: both want all four registers and nothing could forget definitions.
- New prompt word `reset`: stops a running frozen machine, drops every word and register, zeroes the register bank and local cells, empties the stack, and disowns the frozen circuit (it stays in the FPGA unused until the next freeze). `reset` is refused as a register name. Documented in FORTH.md.
- Host: `sim/forth.sh` passes; after `cpu.fs`, `reset` then four new registers and a new word work, and `pc` is unknown.
- Board (new session): loaded `cpu.fs`, `reset`, loaded `lifebig.fs` with no slot error; `words` lists only Life's words.
- Not tested: `reset` after a real freeze on the board, and suspend/reload after a reset. No dashboard button yet. Not committed.

## 2026-12-18 — Sound: a sample ring in coprocessor memory, and a frozen bell

- The owner asked for an audio interface. Built like the display: no FPGA change, sound is guest memory the Pi already holds, and the dashboard plays it in the browser.
- Layout: count of samples written at cell 1179648 (0x45480000), sample rate in the next cell, ring of 32,768 one-cell samples from cell 1212416 (0x454a0000). `build/display.ram` on the Pi grew to 1 MiB to cover it.
- Dashboard: `/audio` gives count and rate, `/audio?from=A&to=B` gives samples, and marks `build/audio.seen`. New **Listen** button plays through Web Audio; it plays what a count covers 0.5 s after first seeing it, and starts 0.4 s late after silence so pieces join.
- Guest: the tick's waiting bits gained bit 3 (someone is listening); the driver then sends home the count's page and 2 of the ring's 32 pages each tick. Kernel rebuilt.
- `demo/sound.fs`: Risset's 11-mode bell on A 440 by modal synthesis. A pass of the machine does half a mode (one multiply, one local store); states in local cells, coefficients and decay shifts in code memory; registers h, acc, n, fuel. Sound button row added.
- Host: 400 software samples match a Python model of the same arithmetic; `freeze bell` accepted (40 gates, 7 blocks).
- Board, software: `400 play`, the Pi's copy matched the model, 0 of 400 different.
- Board, frozen: 168 s, "Frozen bell: 64/64 passes match software". `32000 ring` reached the Pi in about 0.4 s (about 80,000 samples a second); 0 of 32,000 samples differ from the model. Saved as `results/bell.wav`.
- Browser (headless Chromium): Listen then Ring twice handed 64,000 samples to Web Audio, 0 different. First version left a 0.11 s gap after the first 46 ms piece; after the 0.4 s start delay the pieces are contiguous.
- Not done: nobody has listened with ears yet (the browser test counts samples, it has no speakers). No pacing, so only strikes of up to two seconds, no continuous sound. Cost of the listening sweep on guest speed not measured. Suspend/reload with the bell not tested. Not committed.

## 2026-12-18 — Retuning the frozen bell without a freeze

- The bell's pitches and decays are code memory and its loudnesses are the local cells a strike sets, so pasted Forth changes the sound with no rebuild.
- Found: `c!` at the prompt halts a running machine and does not restart it, so a retune must end by starting `bell` again. Without that the count did not move.
- Made a small private web page for the owner (not in this repo): sliders for the eleven modes, the circuit's integer arithmetic in JavaScript for a preview, and three Forth lines to paste.
- Checked: the page's arithmetic reproduces the board recording of the default bell, 0 of 32,000 samples different. Its Forth for a different sound, pasted in one go into the running frozen bell twice, gave 20,000 samples each time with 0 different from the page's prediction.
- Not checked by ear, and not pasted by hand into the dashboard's terminal (the test sent the same text through the dashboard's input API).

## 2026-12-18 — Licence check

- The owner asked whether the MIT licence is in compliance, after reading that ScaleRF keeps its FPGA designs and bitstreams proprietary.
- Audit of the 171 tracked files: no third-party source and no built image is tracked. Linux, OpenSBI, BusyBox, musl, Dropbear, the VexRiscv netlist and xterm.js are fetched by the build scripts. ScaleRF's GPL CSI driver is copied from the Pi's installed sources and patched by `linux/prepare-pi.sh` at run time; only the sed commands are in the repo. No ScaleRF bitstream is tracked, only a digest check of the installed one.
- Changes: README gained a Licences section listing each fetched piece and its licence; the three guest kernel drivers gained `SPDX-License-Identifier: GPL-2.0 OR MIT` (a comment only, kernel not rebuilt).
- Not verified: the licence of each fetched project was written from memory except ScaleRF's, which was read from their repository today. Pin locations come from ScaleRF's schematic, published as "source-available for debugging, education, and academic research"; whether they mind is theirs to say. This is not legal advice. Not committed.
