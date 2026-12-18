#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -f site.env ]]; then set -a; . ./site.env; set +a; fi
target=${QUADRF_HOST:?Set QUADRF_HOST in site.env. See site.env.example}
dash=${QUADRF_DASH:?Set QUADRF_DASH in site.env}
lan=${QUADRF_LAN:?Set QUADRF_LAN in site.env}
[[ $dash =~ ^[0-9.]+:[0-9]+$ && $lan =~ ^[0-9.]+/[0-9]+$ ]]
guest=${QUADRF_GUEST:-}
[[ -z $guest || $guest =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]
sha256sum -c results/linux-tested.sha256
dep=build/browser/node_modules/@xterm/xterm
if [[ ! -f $dep/lib/xterm.js ]]; then
    npm install --prefix build/browser --ignore-scripts --no-audit --no-fund @xterm/xterm@6.0.0
fi
sock=$(mktemp -d)
opts=(-F /dev/null -o "ControlPath=$sock/master")
if [[ -n ${QUADRF_KNOWN_HOSTS:-} ]]; then opts+=(-o "UserKnownHostsFile=$QUADRF_KNOWN_HOSTS"); fi
if [[ -f keys/pi_ed25519 ]]; then opts+=(-i keys/pi_ed25519 -o IdentitiesOnly=yes); fi
remote(){ ssh "${opts[@]}" "$target" "$@"; }
cleanup(){ ssh "${opts[@]}" -O exit "$target" >/dev/null 2>&1 || true; rmdir "$sock" || true; }
trap cleanup EXIT
ssh "${opts[@]}" -MNf "$target"
# Replacing the dashboard cuts a running guest off from its controller.
if remote 'pgrep -f "[b]oard/test-pi.sh linux" >/dev/null'; then
    echo 'A guest session is running. Use Stop & restore first.' >&2
    exit 1
fi
remote 'sudo -n systemctl stop quadrf-dashboard.service 2>/dev/null || true'
dir=$(remote 'mktemp -d /tmp/quad-console.XXXXXXXX')
[[ $dir =~ ^/tmp/quad-console\.[[:alnum:]]{8}$ ]]
tar cf - demo/{mandelbrot,life,life32,lifebig,cpu,draw,sound}.fs web/{dashboard.py,index.html,style.css,app.js} board/test-pi.sh linux/{boot.trace,server.c,dense.h,guard.py,prepare-pi.sh,load.tcl,load-next.tcl} \
    build/{Image,fw_jump.bin,quad.dtb,root.cpio,linux/top.svf,linux/SHA256SUMS} | remote "tar xf - -C $dir"
tar cf - -C "$dep/lib" xterm.js -C "$PWD/$dep/css" xterm.css -C "$PWD/$dep" LICENSE | remote "tar xf - -C $dir/web"
if [[ -n $guest ]]; then remote "echo $guest >$dir/build/guest-address"; fi
remote "cd $dir && bash linux/prepare-pi.sh &&
    sudo -n systemd-run --quiet --collect --unit=quadrf-dashboard --uid=\$(id -u) --setenv=QUADRF_DASH=$dash --setenv=QUADRF_LAN=$lan --working-directory=$dir /usr/bin/python3 web/dashboard.py &&
    sleep 1 && systemctl is-active --quiet quadrf-dashboard && echo http://$dash/"
