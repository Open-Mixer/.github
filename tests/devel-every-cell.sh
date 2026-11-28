#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# A wave line's one release build covers every cell of full.txt (owner 2026-11-28: every line that moves devel -> staging
# is built in the full matrix, so staging and production get all four cells from that build; build once). A merge to
# devel is that build, so build-rpm.yml and build-deb.yml hand release-matrix every-cell on a push to devel, and
# matrix.sh then builds the full.txt cells of the kind whatever releases and architectures the caller declared
# (plugin-qualify's release-matrix.json declared fc45 x86_64 and trixie arm64 alone, so its line of devel wave
# 2026-11-27-n3 built and install-checked two cells of four, run 46136711541). Proves:
#   - matrix.sh with EVERY_CELL=true and the full set: a caller of x86_64 rpm / arm64 deb alone builds both cells of
#     each kind, and says what it added; without it the caller's own cells, as before; the quick set is not widened;
#   - both workflows pass every-cell true exactly on a push to devel (a pull request, a tag, a dispatch: false), and the
#     action hands it to matrix.sh;
#   - sabotage: matrix.sh without the every-cell arm builds the caller's cells alone (the first arm would go red).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
act=$here/.github/actions/release-matrix
fails=0
ok() { echo "ok   $*"; }
no() { echo "FAIL $*"; fails=$((fails + 1)); }
cells() { # <matrix.sh> <kind> <releases> <arches> <matrix> <every-cell>: the cells it prints, one "rel arch" a line
  env -i PATH="$PATH" KIND="$2" RELEASES="$3" ARCHES="$4" MATRIX="$5" EVERY_CELL="$6" EVENT=push REF_TYPE=branch \
    bash "$1" 2>/dev/null | sed -n 's/^cells=//p' | python3 -I -c 'import json,sys; [print(c.get("fedora") or c.get("suite"), c["arch"]) for c in json.loads(sys.stdin.read() or "[]")]'
}
judge() { # <matrix.sh> <label>
  local m=$1 l=$2 got
  got=$(cells "$m" rpm '["45"]' '["x86_64"]' full true | sort | paste -sd, -)
  [ "$got" = "45 aarch64,45 x86_64" ] && ok "$l: every-cell, an x86_64-only rpm caller builds both fc45 cells" || no "$l: every-cell rpm cells are '$got', want '45 aarch64,45 x86_64'"
  got=$(cells "$m" deb '["trixie"]' '["arm64"]' full true | sort | paste -sd, -)
  [ "$got" = "trixie amd64,trixie arm64" ] && ok "$l: every-cell, an arm64-only deb caller builds both trixie cells" || no "$l: every-cell deb cells are '$got', want 'trixie amd64,trixie arm64'"
}
judge "$act/matrix.sh" matrix.sh
got=$(cells "$act/matrix.sh" rpm '["45"]' '["x86_64"]' full false | paste -sd, -)
[ "$got" = "45 x86_64" ] && ok "without every-cell the caller's own cells" || no "without every-cell: '$got', want '45 x86_64'"
got=$(cells "$act/matrix.sh" rpm '["45"]' '["x86_64", "aarch64"]' quick true | paste -sd, -)
[ "$got" = "45 x86_64" ] && ok "every-cell never widens the quick set" || no "every-cell with quick: '$got', want '45 x86_64'"
out=$(env -i PATH="$PATH" KIND=rpm RELEASES='["45"]' ARCHES='["x86_64"]' MATRIX=full EVERY_CELL=true EVENT=push REF_TYPE=branch bash "$act/matrix.sh" 2>&1)
grep -q 'every cell of full.txt.*45 aarch64' <<<"$out" && ok "the run says which cells every-cell added" || no "no notice naming the added cell: $out"

# the workflows: every-cell on a push to devel alone, handed to matrix.sh by the action
python3 -I - "$here" <<'PY' || fails=$((fails + 1))
import re, sys, yaml
here = sys.argv[1]
want = "${{ github.event_name == 'push' && github.ref == 'refs/heads/devel' }}"
bad = []
for wf in ("build-rpm", "build-deb"):
    y = yaml.safe_load(open(f"{here}/.github/workflows/{wf}.yml"))
    steps = [s for j in y["jobs"].values() for s in j.get("steps", []) if "release-matrix@" in str(s.get("uses", ""))]
    if len(steps) != 1:
        bad.append(f"{wf}.yml: {len(steps)} release-matrix steps, want 1"); continue
    got = steps[0].get("with", {}).get("every-cell")
    if got != want:
        bad.append(f"{wf}.yml: release-matrix every-cell is {got!r}, want {want!r}")
a = yaml.safe_load(open(f"{here}/.github/actions/release-matrix/action.yml"))
if a["inputs"].get("every-cell", {}).get("default") != "false":
    bad.append("release-matrix: no every-cell input defaulting to 'false'")
env = a["runs"]["steps"][0].get("env", {})
if env.get("EVERY_CELL") != "${{ inputs.every-cell }}":
    bad.append(f"release-matrix: EVERY_CELL is {env.get('EVERY_CELL')!r}, not the input")
print("\n".join("FAIL " + b for b in bad) if bad else "ok   build-rpm.yml and build-deb.yml ask every cell on a push to devel alone; the action hands it on")
sys.exit(1 if bad else 0)
PY

# sabotage: the every-cell arm gone, the caller's cells come back
grep -v 'EVERY-CELL-MARK' "$act/matrix.sh" > "$t/matrix.sh"
cp "$act/full.txt" "$act/quick.txt" "$t/"
[ "$(wc -l < "$t/matrix.sh")" -lt "$(wc -l < "$act/matrix.sh")" ] || no "sabotage: nothing dropped"
got=$(cells "$t/matrix.sh" rpm '["45"]' '["x86_64"]' full true | paste -sd, -)
[ "$got" = "45 x86_64" ] && ok "sabotage: without the every-cell arm an x86_64-only caller builds one cell (the first arm would go red)" || no "sabotage: got '$got'"
[ "$fails" = 0 ] || { echo "devel-every-cell: $fails failure(s)"; exit 1; }
echo "devel-every-cell: ok"
