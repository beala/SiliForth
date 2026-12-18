#!/bin/bash
# Run as root from the staged directory on DietPi. Only use our freshly built SVF.
set -euo pipefail
# Keep guest output on a separate descriptor for the browser terminal.
web_mode=${2:-}
if [[ $web_mode == web ]]; then exec 3>&1 1>&2; fi
cd "$(dirname "$0")/.."
. /usr/share/quadrf/functions.sh
case ${1:-er1} in
    er1) test -s build/top.svf ;;
    mipi) test -s build/mipi/top.svf ;;
    linux)
        test -s build/linux/top.svf
        test -s build/short-csi/fpga-csi.ko
        test -x build/server
        sha256sum -c build/linux/SHA256SUMS
        rm -f build/linux/next.svf build/linux/current.svf
        ;;
    *) exit 2 ;;
esac
exec 9>/run/lock/slot-quadrf.lock
flock -n 9
ocd=$(quadrf_openocd)
dir=/usr/share/quadrf/openocd
factory=fc514129aa5adf88cdb7c8acb9d356020626601e405e05caba5cc65a068cd3f9
check_factory() {
    echo "$factory  /usr/share/quadrf/fpga/quadrf-25.svf" | sha256sum -c -
}
standby() {
    quadrf-jtag --tx off || return 1
    local status
    status=$(quadrf-jtag --status tx) || return 1
    echo "$status"
    grep -q 'Tx is OFF' <<<"$status" && grep -q 'Antennas enabled: None' <<<"$status"
}
restore() {
    check_factory && /usr/sbin/quadrf-load && test -d /sys/module/fpga_csi &&
        test -c /dev/csi_stream0 && standby && check_factory
}
boost_fan() {
    local zone=/sys/class/thermal/thermal_zone0 fan unit=slot-quadrf-fan.service
    local trip=$zone/trip_point_4_temp old
    # Only adjust the Pi 5 active cooling trip. Leave critical trips alone.
    test "$(<"$zone/type")" = cpu-thermal
    test "$(<"$zone/trip_point_4_type")" = active
    test "$(<"$zone/cdev4/type")" = pwm-fan
    test "$(<"$zone/cdev4_trip_point")" = 4
    for fan in /sys/class/hwmon/hwmon*; do
        if [[ $(<"$fan/name") == pwmfan ]]; then break; fi
    done
    test "$(<"$fan/name")" = pwmfan
    # A new run during cooldown replaces the old timer. Stop waits for
    # ExecStopPost to restore the original threshold before we read it.
    if systemctl is-active --quiet "$unit"; then systemctl stop "$unit"; fi
    old=$(<"$trip")
    [[ $old =~ ^[0-9]+$ && $old -gt 10000 ]]
    # PID 1 owns the cleanup even if SSH dies. FD 9 stays locked through
    # factory restoration, so cooldown starts only after the run exits.
    systemd-run --quiet --collect --unit="$unit" \
        -p "ExecStopPost=/bin/sh -c 'echo $old > $trip'" \
        /bin/sh -ec 'echo 10000 > "$1"; echo 255 > "$2/pwm1"
            flock -s /run/lock/slot-quadrf.lock true
            sleep 120' fan "$trip" "$fan"
    for _ in {1..20}; do
        sleep 0.2
        if [[ $(<"$trip") == 10000 && $(<"$fan/pwm1") == 255 && $(<"$fan/fan1_input") -gt 0 ]]; then
            echo "QuadRF fan at full PWM, 120 s cooldown after release" >&2
            return 0
        fi
    done
    echo 'QuadRF fan failed to start' >&2
    return 1
}
check_factory
test -x "$ocd"
test -d /sys/module/fpga_csi
systemctl is-active --quiet load-quadrf.service
gui=0
systemctl is-active --quiet quadrf-gui.service && gui=1
released=0
cleanup() {
    rc=$?
    trap - EXIT
    # The caller's pipes may already be closed, for example when the
    # dashboard is stopped mid-session. Restoration must not depend on
    # being able to print, so run it against a file and report afterwards.
    set +e
    if (( released )); then
        if [[ $web_mode == web ]]; then echo "@restore" >&2; fi
        restore >restore.log 2>&1
        ok=$?
        cat restore.log >&2
        if (( ok )); then echo 'Factory restore failed, leaving GUI stopped' >&2; exit 1; fi
    fi
    if (( gui )); then systemctl start quadrf-gui.service; fi
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
if (( gui )); then systemctl stop quadrf-gui.service; fi
if fuser /dev/csi_stream0 /dev/dsi_stream0; then echo 'Stream busy' >&2; exit 1; fi
standby
boost_fan
rmmod fpga_csi
released=1
test ! -d /sys/module/fpga_csi
test "$(/usr/sbin/quadrf-load --detect)" = 25
test ! -d /sys/module/fpga_csi
args=(-c 'tcl port disabled; telnet port disabled; gdb port disabled'
      -s "$dir" -f "$dir/board/rpi5_lfe5u25f.cfg")
if [[ ${1:-er1} == linux ]]; then
    # The memory server runs this when a suspended guest asks for a new
    # FPGA image. It repeats the boot sequence below. TX stays in the
    # standby state set above because nothing here touches the radio.
    {
        echo 'set -euo pipefail'
        # An image delivered during the session replaces the current one
        # if its hash checks. A damaged delivery is dropped, not loaded.
        echo 'if [[ -s build/linux/next.svf ]]; then'
        echo '    if sha256sum -c build/linux/next.sha256; then mv build/linux/next.svf build/linux/current.svf'
        echo '    else rm -f build/linux/next.svf; fi'
        echo 'fi'
        echo 'tcl=linux/load.tcl'
        echo 'if [[ -s build/linux/current.svf ]]; then tcl=linux/load-next.tcl; fi'
        echo 'rmmod fpga_csi'
        printf 'timeout 30'; printf ' %q' "$ocd" "${args[@]}"; echo ' -f "$tcl"'
        echo 'insmod build/short-csi/fpga-csi.ko'
    } >build/reload.sh
    timeout 30 "$ocd" "${args[@]}" -f linux/load.tcl
    insmod build/short-csi/fpga-csi.ko
    # The guest's disk outlives sessions and deployments.
    export QUADRF_DISK=${QUADRF_DISK:-/var/lib/quadrf-linux/disk.img}
    mkdir -p "$(dirname "$QUADRF_DISK")"
    if [[ ${2:-} == web ]]; then
        echo "@guest" >&2
        python3 linux/guard.py web >&3
    elif [[ ${2:-} == console ]]; then
        python3 linux/guard.py console
    else
        # Bound unattended diagnostic runs only.
        timeout --foreground -k 10 900 build/server "${2:-test}"
    fi
elif [[ ${1:-er1} == mipi ]]; then
    timeout 30 "$ocd" "${args[@]}" -f board/load.tcl
    modprobe fpga-csi
    timeout 25 python3 -u host/mipi.py
else
    timeout 30 python3 host/probe.py "$ocd" "${args[@]}" -f board/probe.tcl
fi
