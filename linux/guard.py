"""Monitor a foreground RAM server independently of its event loop."""
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

LIMIT = 80000
ZONE = Path('/sys/class/thermal/thermal_zone0')


def sensors():
    if (ZONE/'type').read_text().strip() != 'cpu-thermal':
        raise RuntimeError('Missing Pi CPU temperature sensor')
    fan = next((p for p in Path('/sys/class/hwmon').glob('hwmon*')
                if (p/'name').read_text().strip() == 'pwmfan'), None)
    if fan is None:
        raise RuntimeError('Missing Pi fan tachometer')
    return ZONE/'temp', fan/'fan1_input'


def check(temp, rpm, failures):
    if temp >= LIMIT:
        return f'Pi CPU reached {temp/1000:.1f} C'
    if failures >= 3:
        return 'Cooling telemetry unavailable' if rpm is None else 'Cooling fan stalled'


def supervise(pid, alive, paths, web):
    last = time.monotonic()
    previous = None
    failures = 0
    while alive():
        try:
            temp, rpm = (int(p.read_text()) for p in paths)
            if temp < -40000 or rpm < 0:
                raise ValueError()
        except (OSError, ValueError):
            temp, rpm = 0, None
        failures = 0 if rpm else failures+1
        reason = check(temp, rpm, failures)
        if reason:
            return reason
        if web and rpm is not None:
            print('@cooling',temp,rpm,file=sys.stderr,flush=True)
        # A healthy CSI reader consumes frames even at an idle shell.
        # server.c separately checks progress of acknowledged commands.
        try:
            counter = (Path('/proc')/str(pid)/'io').read_text().splitlines()[0]
        except (FileNotFoundError, ProcessLookupError):
            if not alive():
                return
            raise
        if counter != previous:
            previous, last = counter, time.monotonic()
        elif time.monotonic()-last >= 12:
            return 'Memory server stopped reading CSI'
        time.sleep(1)


def run(mode):
    paths = sensors()
    if int(paths[0].read_text()) >= LIMIT:
        print('Pi CPU too hot to start',file=sys.stderr)
        return 1
    with subprocess.Popen(['build/server',mode]) as child:
        try:
            reason = supervise(child.pid,lambda: child.poll() is None,paths,mode=='web')
            if reason:
                print('@fault',reason,file=sys.stderr,flush=True)
                return 1
            return child.wait()
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    child.kill()
                    child.wait()


if __name__ == '__main__':
    sys.exit(run(sys.argv[1]))
