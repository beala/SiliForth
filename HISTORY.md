# SiliForth: earlier measurements and protocols

Kept for the record. None of this describes the current build; see the
[README](README.md) for that and [PROGRESS.md](PROGRESS.md) for the full log.

## Boot times with the pulse-coded display link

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

## The pulse-coded display link

Before the FPGA received the display link with its own clock, it sampled one
lane and the Pi drew fat pulses: white pulses and black gaps of 2, 4, 6 or 8
pixels carried two bits each, in 44-byte packets of a tag, a hint word, 32
bytes of data and a CRC32. A line took four packets. The request frame was 17
RAW8 lines of 128 bytes with one 16-byte record each, 45.6 microseconds a
frame. Both formats are still in the FPGA image and the server as fallbacks
(`build/legacy`, `build/dense`).

## Earlier bare-metal diagnostics

For the **earlier bare-metal tests only**, stage `board/`, `host/`, `build/smoke.bin` and `build/mipi/top.svf` with their relative paths in a private temporary directory on the Pi. From that directory run the wrapper as a transient systemd unit so its cleanup survives SSH loss.

```sh
sudo systemd-run --wait --pipe --collect --working-directory="$PWD" /bin/bash board/test-pi.sh mipi
```

For the diagnostic JTAG version stage build/top.svf and replace mipi with er1. ER1 is independent of both MIPI streams. The stock loader probes a 45F before the 25F. An initial mismatch for 0x41112043 is expected, but the actual TAP must report 0x41111043.

## Original bare-metal test protocol

- The bridge holds a single Wishbone transfer until a validated reply arrives. All records are 16 bytes, little endian. Word 0 contains a 19-bit sequence in bits 31–13, write bit 12, byte enables 11–8 and magic 0xd3 for a request or 0x5a for a response. Words 1–3 are physical address, data and IEEE CRC32 of the first 12 bytes. Sequence starts at 1 per SRAM load. The server only applies a new request once and caches its reply. Start with fresh streams each time. There is no persistent session protection across resets or sequence wrap.
- CSI sends RAW8 frames of 128 lines × 1024 bytes. Each line repeats the request, a little-endian CSI CRC16 over the request, then zeros. The appended remainder makes the final line CRC zero. The clock starts after a delay to let the Pi receiver initialize. The server ignores invalid records.
- DSI uses full RGB frames. Each four-line group transmits the four response words with a two-bit index, using a 56-pixel sync pulse and 8/16-pixel white pulses separated by eight black pixels. The FPGA samples one differential lane at 40 MHz. This uses very little of the available bandwidth. The transport relies on the installed 3072-byte by 1080-line geometry.
