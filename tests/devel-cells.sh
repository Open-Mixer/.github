#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# A devel tag's declared cells (DEVEL-CELLS-MARK, owner 2026-12-21): our hosts' gh-release.sh --arm puts a
# CELLS asset ("deb trixie arm64") in the draft devel/<tag>-deps; devel-deps find hands it on as its cells output, and
# release-matrix builds exactly those cells of its kind, whatever OMX_RELEASE_MATRIX or the matrix input say: the deb kind
# builds trixie arm64 ALONE, the rpm kind builds nothing (the x86_64 rpms are our hosts' local build). A tag without the
# asset (a production tag, a whole-matrix devel tag) keeps the matrix it had. Proves, offline, with a fake gh:
#   - matrix.sh: a devel tag with DEVEL_CELLS builds deb trixie arm64 alone (never amd64) and no rpm, under full and under
#     quick; the same tag without it, and a production tag, keep the full matrix; a malformed line fails the job;
#   - deps-set.sh cells: the set's CELLS lines, nothing without the asset, a malformed line REFUSED;
#   - attach.sh: a deb-only set publishes its prerelease with the deb kind alone (its rpm kind never runs);
#   - the workflows: build-deb.yml and build-rpm.yml hand the deps step's cells to release-matrix, the action maps it to
#     DEVEL_CELLS, devel-deps find outputs it, and a report job never runs for a kind that built no cell.
#   devel-cells.sh
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
root=$here/..
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok   $*"; }
mx() { # <kind> <releases json> <arches json> <wave> [<devel cells>]: matrix.sh's output, as a tag push runs it
  env -i PATH="$PATH" KIND="$1" RELEASES="$2" ARCHES="$3" WAVE="$4" DEVEL_CELLS="${5:-}" EVENT=push REF_TYPE=tag REF_NAME=v1.2.3 \
    GITHUB_OUTPUT="$work/out" bash "${MATRIX_SH:-$root/.github/actions/release-matrix/matrix.sh}" > "$work/notice" 2>&1 || return $?
  cat "$work/out"; rm -f "$work/out"; }
out() { sed -n "s/^$1=//p" <<<"$2"; }

# --- matrix.sh ---
for w in full quick; do
  o=$(mx deb '["trixie"]' '["amd64", "arm64"]' "$w" 'deb trixie arm64') || fail "matrix.sh failed ($w): $(cat "$work/notice")"
  [ "$(out cells "$o")" = '[{"suite":"trixie","arch":"arm64"}]' ] || fail "a devel tag declared deb trixie arm64 builds $(out cells "$o") under OMX_RELEASE_MATRIX=$w"
  [ "$(out first-arch "$o")" = arm64 ] || fail "the all debs do not ship from arm64 ($(out first-arch "$o"))"
  o=$(mx rpm '["45"]' '["x86_64", "aarch64"]' "$w" 'deb trixie arm64') || fail "matrix.sh failed (rpm, $w): $(cat "$work/notice")"
  [ "$(out count "$o")" = 0 ] && [ "$(out cells "$o")" = '[]' ] || fail "a devel tag declared deb trixie arm64 builds rpm cells $(out cells "$o") under $w"
done
ok "matrix.sh: a devel tag that declares deb trixie arm64 builds that cell ALONE and no rpm, under full and quick (DEVEL-CELLS-MARK)"
o=$(mx deb '["trixie"]' '["arm64"]' full 'deb trixie arm64'); [ "$(out cells "$o")" = '[{"suite":"trixie","arch":"arm64"}]' ] || fail "an arm64-only caller"
o=$(mx deb '["trixie"]' '["amd64"]' full 'deb trixie arm64'); [ "$(out cells "$o")" = '[{"suite":"trixie","arch":"arm64"}]' ] && [ "$(out first-arch "$o")" = arm64 ] ||
  fail "an amd64-only caller's declared cell: $(out cells "$o") first $(out first-arch "$o")"
ok "matrix.sh: the declared cell is built whatever architectures the caller lists, its all debs from it"
o=$(mx deb '["trixie"]' '["amd64", "arm64"]' full) || fail "matrix.sh failed (no cells)"
[ "$(out cells "$o")" = '[{"suite":"trixie","arch":"amd64"},{"suite":"trixie","arch":"arm64"}]' ] || fail "a tag without declared cells lost the full matrix: $(out cells "$o")"
o=$(mx rpm '["45"]' '["x86_64", "aarch64"]' full); [ "$(out count "$o")" = 2 ] || fail "a production rpm tag lost cells: $(out cells "$o")"
ok "matrix.sh: a tag that declares nothing (production, a whole-matrix devel tag) keeps the full matrix"
for bad in 'deb trixie' 'tar trixie arm64' 'deb trixie arm64 x'; do
  mx deb '["trixie"]' '["arm64"]' full "$bad" >/dev/null && fail "a malformed declared cell '$bad' was taken"
done
ok "matrix.sh: a malformed declared cell fails the job, never a guess"

# --- deps-set.sh cells and attach.sh, over a fake gh: releases are directories, a draft carries .draft ---
mkdir -p "$work/bin" "$work/gh"
cat > "$work/bin/gh" <<'X'
#!/bin/bash
if [ "$1" = api ]; then cat "$GHTREE"; exit 0; fi
[ "$1" = release ] || exit 9
op=$2 rel=$3; shift 3; d=$GHSTATE/${rel//\//%}
args=() json=; while [ $# -gt 0 ]; do case $1 in -R|--target|--title|--notes|--jq) shift 2 ;; --json) json=1; shift 2 ;; -D) dl=$2; shift 2 ;; -p) pats+=("$2"); shift 2 ;; --*) shift ;; *) args+=("$1"); shift ;; esac; done
case $op in
  view) [ -d "$d" ] || exit 1; [ -z "$json" ] || ls "$d" ;;
  create) mkdir -p "$d"; touch "$d/.draft" ;;
  upload) cp "${args[@]}" "$d/" ;;
  edit) rm -f "$d/.draft" ;;
  download) [ -d "$d" ] || exit 1; shopt -s nullglob; n=0; for f in "$d"/*; do b=$(basename "$f"); for p in "${pats[@]}"; do [[ $b == $p ]] && cp "$f" "$dl/" && n=1; done; done; [ "$n" = 1 ] ;;
esac
X
cat > "$work/bin/dpkg-deb" <<'X'
#!/bin/bash
[ "$1" = -f ] && sed -n "s/^$3: //p" "$2"
X
chmod +x "$work/bin/"*
export PATH=$work/bin:$PATH GHSTATE=$work/gh GH_REPO=Open-Mixer/example GITHUB_SHA=c0ffee GHTREE=$work/tree
ds=$root/.github/actions/devel-deps/deps-set.sh
mkdir -p "$GHSTATE/devel%v1.2.3-deps"; touch "$GHSTATE/devel%v1.2.3-deps/.draft" "$GHSTATE/devel%v1.2.3-deps/deps.tar" "$GHSTATE/devel%v1.2.3-deps/SHA256SUMS"
[ -z "$(bash "$ds" cells devel/v1.2.3-deps)" ] || fail "cells named cells for a set without a CELLS asset"
printf '# the cells our hosts left to GitHub\ndeb trixie arm64\n' > "$GHSTATE/devel%v1.2.3-deps/CELLS"
[ "$(bash "$ds" cells devel/v1.2.3-deps)" = 'deb trixie arm64' ] || fail "cells did not read the CELLS asset: $(bash "$ds" cells devel/v1.2.3-deps 2>&1)"
echo 'deb trixie' > "$GHSTATE/devel%v1.2.3-deps/CELLS"
bash "$ds" cells devel/v1.2.3-deps > "$work/msg" 2>&1 && fail "a malformed CELLS line was taken"
grep -q REFUSED "$work/msg" || fail "a malformed CELLS line was not REFUSED by name: $(cat "$work/msg")"
ok "deps-set.sh cells: the set's declared cells, nothing without the asset, a malformed line REFUSED"
echo 'deb trixie arm64' > "$GHSTATE/devel%v1.2.3-deps/CELLS"
mkdir -p "$work/d/trixie"; printf 'Package: omx-t\nVersion: 1.2.3-1\nArchitecture: arm64\n' > "$work/d/trixie/omx-t_1.2.3-1_arm64.deb"
printf 'packaging/omx-t.spec\ndebian/control\n' > "$work/tree"
bash "${ATTACH:-$root/.github/actions/devel-prerelease/attach.sh}" deb "$work/d" v1.2.3 > "$work/msg" 2>&1 || fail "the deb attach failed: $(cat "$work/msg")"
[ ! -e "$GHSTATE/devel%v1.2.3/.draft" ] || fail "a deb-only devel tag's prerelease stayed a draft waiting for an rpm kind that never runs: $(cat "$work/msg")"
ok "attach.sh: a devel tag declared deb-only publishes its prerelease with the deb kind alone"

# --- the workflows and the actions ---
python3 -I - "$root" <<'PY' || fail "the workflow wiring (above)"
import sys, yaml
root = sys.argv[1]
bad = []
for kind in ("deb", "rpm"):
    wf = yaml.safe_load(open(f"{root}/.github/workflows/build-{kind}.yml"))
    steps = wf["jobs"]["preflight"]["steps"]
    m = [s for s in steps if s.get("id") == "matrix"][0]
    if m.get("with", {}).get("devel-cells") != "${{ steps.deps.outputs.cells }}":
        bad.append(f"build-{kind}.yml: the matrix step does not take the deps step's cells ({m.get('with', {}).get('devel-cells')})")
    if "needs.preflight.outputs.count != '0'" not in wf["jobs"]["report"]["if"]:
        bad.append(f"build-{kind}.yml: the report job runs for a kind that built no cell")
act = yaml.safe_load(open(f"{root}/.github/actions/release-matrix/action.yml"))
if "devel-cells" not in act["inputs"] or act["runs"]["steps"][0]["env"].get("DEVEL_CELLS") != "${{ inputs.devel-cells }}":
    bad.append("release-matrix: devel-cells is not handed to matrix.sh as DEVEL_CELLS")
dd = yaml.safe_load(open(f"{root}/.github/actions/devel-deps/action.yml"))
if "cells" not in dd["outputs"] or "cells=" not in dd["runs"]["steps"][-1]["run"]:
    bad.append("devel-deps: find does not output cells")
for b in bad: print(b)
sys.exit(1 if bad else 0)
PY
ok "the workflows: the deps step's cells reach release-matrix as DEVEL_CELLS; no report for a kind that built nothing"

# --- sabotage: DEVEL-CELLS-MARK gone, the devel tag builds the full matrix again ---
sed 's/^devel=\${DEVEL_CELLS:-}$/devel=/' "$root/.github/actions/release-matrix/matrix.sh" > "$work/matrix-sab.sh"
cmp -s "$root/.github/actions/release-matrix/matrix.sh" "$work/matrix-sab.sh" && fail "the DEVEL-CELLS-MARK sabotage did not apply"
o=$(MATRIX_SH=$work/matrix-sab.sh mx deb '["trixie"]' '["amd64", "arm64"]' full 'deb trixie arm64')
[ "$(out cells "$o")" != '[{"suite":"trixie","arch":"arm64"}]' ] || fail "the DEVEL-CELLS-MARK sabotage was not seen"
ok "sabotage: without DEVEL-CELLS-MARK the devel tag builds the amd64 cell again"
# --- sabotage: attach.sh ignores the declared cells: the deb-only prerelease waits for an rpm kind that never runs ---
sed 's/^if \[ -z "\$expect" \] \&\& gh release view "\$rel-deps" >\/dev\/null 2>&1; then$/if false; then/' "$root/.github/actions/devel-prerelease/attach.sh" > "$work/attach-sab.sh"
cmp -s "$root/.github/actions/devel-prerelease/attach.sh" "$work/attach-sab.sh" && fail "the attach sabotage did not apply"
mkdir -p "$work/sabact/devel-prerelease"; cp "$work/attach-sab.sh" "$work/sabact/devel-prerelease/attach.sh"; ln -sfn "$root/.github/actions/devel-deps" "$work/sabact/devel-deps"
rm -rf "$GHSTATE/devel%v1.2.3"; bash "$work/sabact/devel-prerelease/attach.sh" deb "$work/d" v1.2.3 > "$work/msg" 2>&1 || true
[ -e "$GHSTATE/devel%v1.2.3/.draft" ] || fail "the attach sabotage was not seen"
ok "sabotage: without the declared kinds the deb-only prerelease stays a draft"
echo "devel-cells.sh: all ok"
