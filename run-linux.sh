#!/usr/bin/env bash
# From the workstation. Requires prebuilt artifacts in build/ and SSH.
set -euo pipefail
cd "$(dirname "$0")"
if [[ -f site.env ]]; then set -a; . ./site.env; set +a; fi
target=${QUADRF_HOST:?Set QUADRF_HOST in site.env. See site.env.example}
mode=${1:-console}
case "$mode" in console|test|shell-test|reload-test|freeze-test) ;; *) echo "usage: $0 [console|test|shell-test|reload-test|freeze-test]" >&2; exit 2;; esac
sha256sum -c build/linux/SHA256SUMS
sock=$(mktemp -d)
ssh_opts=(-F /dev/null -o "ControlPath=$sock/master")
if [[ -n ${QUADRF_KNOWN_HOSTS:-} ]]; then ssh_opts+=(-o "UserKnownHostsFile=$QUADRF_KNOWN_HOSTS"); fi
if [[ -f keys/pi_ed25519 ]]; then ssh_opts+=(-i keys/pi_ed25519 -o IdentitiesOnly=yes); fi
cleanup() {
    ssh "${ssh_opts[@]}" -O exit "$target" >/dev/null 2>&1 || :
    rmdir "$sock" || :
}
trap cleanup EXIT
ssh "${ssh_opts[@]}" -MNf "$target"
remote=$(ssh "${ssh_opts[@]}" "$target" 'mktemp -d /tmp/quad-linux.XXXXXXXX')
[[ $remote =~ ^/tmp/quad-linux\.[[:alnum:]]{8}$ ]]
profile=(linux/boot.trace)
if [[ ${QUADRF_PREFETCH:-1} == 0 || ${QUADRF_RECORD:-0} == 1 ]]; then profile=(); fi
tar cf - board/test-pi.sh "${profile[@]}" linux/{server.c,dense.h,guard.py,prepare-pi.sh,load.tcl,load-next.tcl,console.sh} \
    build/{Image,fw_jump.bin,quad.dtb,root.cpio,linux/top.svf,linux/SHA256SUMS} |
    ssh "${ssh_opts[@]}" "$target" "tar xf - -C $remote"
ssh "${ssh_opts[@]}" "$target" "cd $remote && bash linux/prepare-pi.sh"
# QUADRF_RECORD=1 boots without a profile and brings back a new one, as
# build/boot.trace.new. Copy it to linux/boot.trace to use it.
if [[ ${QUADRF_RECORD:-0} == 1 ]]; then ssh "${ssh_opts[@]}" "$target" "touch $remote/build/record"; fi
echo "Temporary session directory $remote"
if [[ $mode == console ]]; then
    echo 'At qr> type sh for BusyBox. Press Ctrl-] to restore the radio.'
    ssh "${ssh_opts[@]}" -tt "$target" "cd $remote && bash linux/console.sh"
else
    status=0
    ssh "${ssh_opts[@]}" "$target" "cd $remote && sudo -n systemd-run --quiet --wait --pipe --collect --working-directory=$remote /bin/bash board/test-pi.sh linux $mode" || status=$?
    if [[ ${QUADRF_RECORD:-0} == 1 ]]; then
        ssh "${ssh_opts[@]}" "$target" "cat $remote/build/boot.trace.new" >build/boot.trace.new
    fi
    exit $status
fi
