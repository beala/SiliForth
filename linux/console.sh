#!/bin/bash
# On the Pi, in the staged directory. Exit with Ctrl-].
set -euo pipefail
cd "$(dirname "$0")/.."
test -t 0
exec sudo -n systemd-run --quiet --wait --collect --pty --working-directory="$PWD" \
    /bin/bash board/test-pi.sh linux console
