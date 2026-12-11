#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The devel channel is the cluster's package repository (pkg.0cs.lan, devel/rolling), never GitHub Pages (owner
# 2026-12-11: the Pages devel channel is retired; staging and the rest of the Pages route followed the same day, tests/pages-retired.sh).
# Proves, for build-rpm.yml and build-deb.yml:
#   - a merge to devel runs no job at all (the preflight is skipped, so nothing builds, publishes or waits for a Pages
#     deployment) and the `skipped` output says so;
#   - the level step REFUSES, by name, a staged run (a publish) into any devel tree, a candidate included;
#   - a pull request into devel still reads its level, and a staged run into staging is not touched.
# Sabotage: a preflight without the push-to-devel exclusion, or a level step that lets a staged devel run through, goes red.
#
#   devel-never-pages.sh
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
root=$here/..
gh=$root/.github
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok   $*"; }

for wf in build-rpm.yml build-deb.yml; do
    f=$gh/workflows/$wf
    # the preflight job's own `if` names the push to devel as a run that does not happen
    pf=$(sed -n '/^  preflight:$/,/^    runs-on:/p' "$f")
    grep -qF "!(github.event_name == 'push' && github.ref == 'refs/heads/devel')" <<<"$pf" \
        || fail "$wf: a merge to devel still runs the preflight (so a build, a publish and a Pages wait)"
    grep -E "^        value: .*preflight\.outputs\.skip" "$f" | grep -qF "'push' && github.ref == 'refs/heads/devel'" \
        || fail "$wf: the skipped output does not say a merge to devel built nothing"
    # the level step as written
    python3 -I "$here/run_step.py" "$root" "$f" preflight id=level "$work/level.sh" >/dev/null \
        || fail "$wf: the level step could not be extracted"
    lvl() { # <expected rc> <env...>
        local want=$1 rc=0; shift
        : > "$work/out"
        env -i PATH="$PATH" GITHUB_OUTPUT="$work/out" ONE=devel/rolling CANDIDATE= SHA=c0ffee "$@" bash "$work/level.sh" >"$work/msg" 2>&1 || rc=$?
        [ "$rc" = "$want" ] || fail "$wf: level $* exited $rc, not $want: $(cat "$work/msg")"
    }
    lvl 1 LEVEL=devel/rolling STAGED=true STAGING=false DEVEL_PR=false
    grep -qF 'pkg.0cs.lan' "$work/msg" || fail "$wf: a staged run into devel was refused without naming the cluster: $(cat "$work/msg")"
    lvl 1 LEVEL=devel/devel-wave-x-n1 STAGED=true STAGING=false DEVEL_PR=false
    lvl 0 LEVEL=devel/rolling STAGED=false STAGING=false DEVEL_PR=true
    lvl 0 LEVEL=staging STAGED=true STAGING=false DEVEL_PR=false
    lvl 0 LEVEL= STAGED=true STAGING=false DEVEL_PR=false
    ok "$wf: a merge to devel runs nothing; a staged run into a devel tree is refused naming pkg.0cs.lan; a pull request and staging read as before"
done
