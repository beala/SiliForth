# SiliForth browser console

From this workstation, run `./web/deploy.sh` after a Pi reboot. The launcher checks the tested artifact hashes, stages the project and xterm.js 6.0.0 in a private Pi directory under /tmp, builds the temporary CSI module and prints the dashboard address. Use QUADRF_KNOWN_HOSTS if your SSH host keys live in a separate file. Deployment needs npm for the first xterm.js download. All browser assets are served locally.

Open the address set as `QUADRF_DASH` in `site.env`, from the network set as `QUADRF_LAN`. There is no login. Anyone on that LAN can boot the board, type in the guest and stop the session. All clients share one guest, including keyboard input and output. The dashboard binds the Pi's wired address only. It uses plain HTTP, so use it only on a trusted LAN. Do not forward port 8088 or enter sensitive data.

1. Click **Boot Linux**. The normal board wrapper checks the factory image, disables TX, pauses the radio GUI and loads the FPGA SRAM image.
2. Click the terminal at `qr>`. Try `mem` to check 128 KiB of RAM, or `sh` to enter BusyBox. The uname and meminfo shortcuts work inside BusyBox. Type `exit` to return. Enter `forth` for the Forth prompt. The panel under the terminal then offers the sum-of-squares example as buttons and draws the last circuit from the guest's own `accelerate` report. `bye` returns to `qr>`. Redeploying refuses while a guest is running. If the dashboard service stops mid-session anyway, the board wrapper still restores factory operation on its own.
3. Refreshing the page reconnects to the session. Save log downloads the terminal scrollback. The board log is separate. Closing the tab leaves the guest running.
4. Click **Stop & restore** and wait for Restored. This discards the RAM filesystem. The controller queues Ctrl-] through the guest console transport. There is no interactive session time limit. The board wrapper runs factory restoration on exit. If you see Check log, review the board log before another run. A watchdog trip can produce a nonzero exit even when the factory checks pass.

The graph uses changes in Pi server command counts including console traffic. Prefetch use is the reported consumed stream lines divided by offered lines. Rejected records include frames spanning a buffer change. First prompt counts from memory server readiness. Session duration also includes programming and cleanup. The Pi CPU temperature and fan RPM update once per second while the server runs. After shutdown, the dashboard retains the last run until the next boot.

The dashboard is a transient service of the Pi login user. The fixed launcher uses the Pi's existing sudo configuration. To remove the service manually after restoring the board, run `sudo systemctl stop quadrf-dashboard.service` on the Pi. A reboot removes the dashboard and its temporary files. No boot service is installed.

For a real hardware browser test with exclusive access to the idle board, install Playwright via `npm install --prefix build/browser --ignore-scripts playwright@1.56.1`. Set QURL to the dashboard address and run `node web/browser-test.cjs` from the project root with Chromium installed. This boots the FPGA, runs commands, reloads the page, captures screenshots and requests restoration.


## Unattended operation

Web and SSH console sessions run until stopped or a fault occurs. Automated tests keep a separate time limit. The wrapper runs the Pi fan at full speed and maintains a two-minute cooldown. The watchdog checks Pi CPU temperature and fan RPM once per second. It initiates restoration at 80 °C on the Pi CPU or after three consecutive failed cooling readings (including zero fan speed). No direct FPGA temperature sensor was available. The Pi CPU reading cannot establish the FPGA temperature.

The server detects eight seconds without command progress. A separate process also checks for twelve seconds without CSI reads and terminates a stuck server. Idle console polling counts as progress. The 24-bit link sequence rolls over while the dashboard command count continues. A server exit returns control to the board wrapper. Losing power or rebooting discards all guest RAM.

## Memory & prediction

Switch between the terminal and **Memory & prediction** without interrupting the guest. **Recent** follows the most recent 151 samples. **First 30s** keeps the start of the session available. Pause or drag the timeline to freeze the view. Replay advances through the frozen window at five samples per second from the selected point, restarting at the beginning if already at the end. Resume returns to the live window. The Pi retains the last run while idle until the next boot or dashboard restart. These controls affect the display only.

- Blue bars count 128-byte demand fills. Green bars count lines the FPGA reported consuming from the speculative stream. The large percentage is hits divided by demand plus hits in the selected map interval. The sidebar reports hits divided by offers across the session, a different measure of prediction efficiency.
- The map covers guest physical addresses 0x40000000 through 0x41FFFFFF, increasing left to right, then down. Each row spans 2 MiB. Select a tile by pointer or arrow keys to see its 64 KiB range and counts. The activity view splits tiles between demand, hits and dirty writebacks (orange). Brighter tiles have more events on a logarithmic scale. Offered (purple) shows the addresses the Pi prepared ahead of demand. The whole-window setting totals the entire displayed history while the chain and timeline cursor refer to a single sample.
- The example starts with a demand address and shows up to seven predictions. Green marks the consumed prefix reported on the next RAM request. Gray means unconfirmed. The display picks the longest resolved chain per sample, breaking ties in favor of more hits. Use the chain count below it to judge how representative it is.
- The Pi sees external transactions only. Local cache hits and local zero reconstruction are invisible. UART traffic can interrupt reporting. Offers and confirmations may arrive in different samples. Events outside the guest window count toward totals but have no tile. No RAM contents are included in the map.

The browser test also verifies replay, tab switching, the mobile layout and the agreement of map totals with server counters for a short hardware session.

## Game of Life

At the Forth prompt use **Define Life**, wait for the definitions, then **Freeze life** and **Start life**. **Watch 4**, **Run free**, **Peek** and **Pause** drive the running machine. The buttons use [demo/life.fs](../demo/life.fs).

Set `LIFE=1` when running `web/browser-test.cjs` for the exclusive board regression. It needs the build agent. It checks the software rule, the 256-state verification, an exact 32-generation lap of the glider, a 10 s free run, pause, halt, a second suspend and FPGA reload, restart, the software fallback, the RAM test and factory restoration. Every grid is compared with a cell-by-cell rule in the test.

**Define Life 32** loads [demo/life32.fs](../demo/life32.fs), a 32x32 grid in coprocessor memory, and uses the same buttons. Set `LIFE32=1` for its board regression, which also checks the memory window, that the 256-state check puts memory back, and that the grid survives an FPGA reload.

**Define big Life** loads [demo/lifebig.fs](../demo/lifebig.fs), 1024 columns by up to 1024 rows. **Freeze life** checks it on a four-row strip, **Fill 1024 rows** fills the full grid with noise, and the **Life grid** tab draws what the Pi holds. Set `LIFEBIG=1` for its board regression. It compares all 1,048,576 cells with a plain rule in the test at generation 0, at 5 and where the free run is paused, and saves one frame per generation in build/lifebig-frames. `LIFEBIG_MS` sets how long the free run lasts.

**Define CPU** loads [demo/cpu.fs](../demo/cpu.fs), a Forth CPU written in Forth, and **Freeze cpu** builds it. `run NAME` then runs a word on it. Set `CPU=1` for its board regression: seven programs run directly, on the interpreted `step` and on the frozen CPU must agree, then Mandelbrot, a timing comparison, a second FPGA reload and the software fallback. **timing** prints what the frozen machine has cost: passes, clocks each and clocks each spent waiting for memory.

Macro buttons type their lines one at a time and wait for each `ok>`, so the echo stays readable. A large frozen circuit is drawn on a sheet as big as it needs. Click the strip or **Open circuit** for the viewer: drag to move, wheel to zoom, **Readable** for full-size labels, click a gate to light only its own wires.

## Mandelbrot

At the Forth prompt use **Define Mandelbrot**, **Freeze mandel**, then **Draw Mandelbrot**. Wait for the definitions to finish before freezing and the 1,650-byte check to pass before drawing. **Freeze pixel** builds just the inner loop and checks 256 inputs. **Draw Mandelbrot** also works in software before freezing. The buttons use the same source as [the serial demo](../demo/mandelbrot.fs).

To include the freeze and rendering checks in the exclusive board test, first run `bash sim/forth.sh >build/mandel-host.log` and set `MANDELBROT=full` when running `web/browser-test.cjs`. The test requires the build agent and checks the entire picture against that host log. Set `MANDELBROT=1` for the pixel-only regression.
