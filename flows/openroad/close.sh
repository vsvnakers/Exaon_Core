#!/usr/bin/env bash
# Run the same timing repair on saved CTS databases. Preserve raw CTS results.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
dir="$(cd "${1:?Provide the measurement directory}" && pwd)"
cd "$dir"
test -s cts.odb
read -r image rest <config.txt
cp "$src/close.tcl" .
docker run --rm --platform linux/amd64 --ulimit core=0 \
    -e KMP_AFFINITY=disabled -e KMP_TOPOLOGY_METHOD=flat \
    -v "$dir:/work" -w /work \
    --entrypoint /OpenROAD-flow-scripts/tools/install/OpenROAD/bin/openroad \
    "$image" -threads 5 -no_init -exit close.tcl >close.log 2>&1 || { tail -25 close.log; exit 1; }
grep -A5 '^STAGE closed' close.log
