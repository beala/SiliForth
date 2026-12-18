#!/usr/bin/env bash
# Run from the repository root inside the build container.
set -euo pipefail
export PATH="$PATH:/opt/oss-cad-suite/bin"
bash rtl/fetch.sh
bash sim/test.sh
bash sim/cache.sh
bash linux/build.sh
bash sw/build.sh
bash sw/busybox.sh
bash sw/root.sh
bash linux/stage.sh "${SEED:-18}"
