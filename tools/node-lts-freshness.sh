#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# node-lts-freshness.sh <SHA256SUMS> <index.json>: is the Node that openmixer-node packages the newest of its LTS line?
# <SHA256SUMS> is openmixer's packaging/node/SHA256SUMS (the linux-x64 pin names the packaged version), <index.json> is
# https://nodejs.org/dist/index.json. Prints "fresh <v>" (exit 0) or "stale <packaged> <newest>" (exit 1); exit 2 when the
# measurement could not be taken (no pin, no release of that major in the index), never a pass.
set -euo pipefail
sums=${1:?SHA256SUMS}; index=${2:?index.json}
packaged=$(sed -nE 's/^[0-9a-f]{64}  node-v([0-9.]+)-linux-x64\.tar\.xz$/\1/p' "$sums" | head -1)
[ -n "$packaged" ] || { echo "no linux-x64 pin in $sums" >&2; exit 2; }
major=${packaged%%.*}
newest=$(python3 -I - "$index" "$major" <<'PY'
import json, sys
rel = [r["version"][1:] for r in json.load(open(sys.argv[1]))
       if r.get("lts") and r["version"][1:].split(".")[0] == sys.argv[2]]
key = lambda v: tuple(int(x) for x in v.split("."))
print(max(rel, key=key) if rel else "")
PY
)
[ -n "$newest" ] || { echo "no LTS release of major $major in $index" >&2; exit 2; }
if [ "$packaged" = "$newest" ]; then echo "fresh $packaged"; exit 0; fi
echo "stale $packaged $newest"; exit 1
