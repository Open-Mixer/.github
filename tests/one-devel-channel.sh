#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# ONE rolling devel channel (owner ruling 2026-12-07): every merge to a repository's devel publishes into the one devel
# channel, every pull request into devel reads it, and nothing chooses a per-wave channel or a base wave. Proves:
#   - channel-level.sh devel names it (devel/rolling) and its trees are devel/rolling/{rpm,deb}: the one declaration;
#   - build-rpm.yml and build-deb.yml resolve a merge to devel, or a pull request into devel, to exactly that level
#     (their literal is the declaration's, never a second spelling), read no repository variable choosing a channel
#     (OMX_DEVEL_CHANNEL) or a base wave (OMX_DEVEL_BASE), and their level step turns a channel-level naming another
#     devel tree into the one channel, by name, with no base;
#   - add-openmixer reads it on a pull request into devel (or a dispatch of its head) and on a push to devel, reads it
#     too in place of any other devel channel its caller names (omx-plugins#243's CI, 2026-12-08, still read the wave
#     n36 and four base waves from the repository's variables, and omx-clap-core#262 built on another set), never
#     reads a base wave (devel-base is named and ignored), and reads none for a pull request into main or another
#     channel's release package (devel-level.sh);
#   - promote-wave folds a wave's channel into it (PROMOTE_TO) and refuses any other target by name, and the wave's own
#     tree as a target.
# Sabotage: a build-rpm.yml whose LEVEL falls back to '' again or reads vars.OMX_DEVEL_CHANNEL again, a devel-level.sh
# that ignores DEVEL_PR or keeps a named wave, and an add-openmixer that adds a base wave again, each go red here.
#
#   one-devel-channel.sh
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
root=$here/..
gh=$root/.github
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok   $*"; }
cl=$gh/actions/publish-rpms/channel-level.sh

one=$("$cl" devel) || fail "channel-level.sh devel answered nothing"
[ "$one" = devel/rolling ] || fail "channel-level.sh devel is '$one', not devel/rolling"
[ "$("$cl" tree rpm "$one")" = devel/rolling/rpm ] && [ "$("$cl" tree deb "$one")" = devel/rolling/deb ] \
    || fail "the one devel channel's trees are not devel/rolling/{rpm,deb}"
ok "channel-level.sh devel: $one, trees $one/rpm and $one/deb"

# the LEVEL of a staged run: a merge to devel or a pull request into devel with no channel-level and no variable
for wf in build-rpm.yml build-deb.yml; do
    line=$(grep -E '^ +LEVEL: \$\{\{ inputs\.channel-level' "$gh/workflows/$wf") || fail "$wf: no LEVEL line in the level step"
    grep -qF "&& '$one' ||" <<<"$line" || fail "$wf: a run into devel does not resolve to $one: $line"
    lits=$(grep -oE "'devel/[a-z0-9-]+'" <<<"$line" | sort -u | tr -d "'")
    [ "$lits" = "$one" ] || fail "$wf: the LEVEL line spells another devel level ($lits), not the declaration's $one"
    ! grep -nE 'vars\.OMX_DEVEL_(CHANNEL|BASE)' "$gh/workflows/$wf" \
        || fail "$wf: a repository variable still chooses a devel channel or a base wave (owner ruling 2026-12-07)"
    ! grep -nE 'outputs\.devel-base|outputs\.base\b' "$gh/workflows/$wf" || fail "$wf: a base wave is still handed on"
    # the level step itself, as written: a channel-level naming a wave's tree reads the one channel, by name, no base
    python3 -I "$here/run_step.py" "$root" "$gh/workflows/$wf" preflight id=level "$work/level.sh" >/dev/null \
        || fail "$wf: the level step could not be extracted"
    ones=$(grep -cxE " +ONE: $one" "$gh/workflows/$wf") || true
    [ "$ones" = 1 ] || fail "$wf: the level step's ONE is not the declaration's $one ($ones lines)"
    for named in devel/devel-wave-2026-12-07-n36 devel-wave-2026-12-07-n36 "$one"; do
        : > "$work/out"
        msg=$(env -i PATH="$PATH" GITHUB_OUTPUT="$work/out" ONE="$one" LEVEL="$named" STAGED=false STAGING=true DEVEL_PR=false \
            CANDIDATE= SHA=c0ffee BASE=devel/devel-wave-2026-12-05-n35 bash "$work/level.sh" 2>&1) \
            || fail "$wf: the level step refused channel-level $named: $msg"
        got=$(sed -n 's/^devel=//p' "$work/out") base=$(sed -n 's/^base=//p' "$work/out")
        [ "$got" = "$one" ] && [ -z "$base" ] || fail "$wf: channel-level $named reads devel='$got' base='$base', not $one alone"
        [ "$named" = "$one" ] || grep -qF "${named#devel/}" <<<"$msg" || fail "$wf: channel-level $named was replaced silently: $msg"
    done
    ok "$wf: a merge to devel or a pull request into devel reads $one; no variable, no base, a named wave reads $one by name"
done

# add-openmixer: which devel channel a run reads
dl=$gh/actions/add-openmixer/devel-level.sh
grep -qF 'devel-level.sh' "$gh/actions/add-openmixer/action.yml" || fail "add-openmixer does not call devel-level.sh"
! grep -qE "^ +WAVE: \\$\\{\\{ inputs\\.devel-channel \\}\\}" <(sed -n '/devel-level\.sh"'"'"'$/,$p' "$gh/actions/add-openmixer/action.yml" | tail -n +2) \
    || fail "add-openmixer: a step after devel-level.sh still reads inputs.devel-channel, not the resolved channel"
level() { # <expected> <env...>
    local want=$1 got; shift
    : > "$work/out"
    env -i PATH="$PATH" GITHUB_OUTPUT="$work/out" "$@" "$dl" >/dev/null || fail "devel-level.sh $* failed"
    got=$(sed -n 's/^channel=//p' "$work/out")
    [ "$got" = "$want" ] || fail "devel-level.sh $*: '$got', not '$want'"
}
level "$one" RELEASE_PACKAGE=openmixer-release DEVEL_PR=true PUSH_DEVEL=false
level "$one" RELEASE_PACKAGE=openmixer-release DEVEL_PR=false PUSH_DEVEL=true
level ''     RELEASE_PACKAGE=openmixer-release DEVEL_PR=false PUSH_DEVEL=false
level ''     RELEASE_PACKAGE=freereac-release DEVEL_PR=true PUSH_DEVEL=false
level "$one" WAVE=devel-wave-x-n1 RELEASE_PACKAGE=openmixer-release DEVEL_PR=true PUSH_DEVEL=false
level "$one" WAVE=devel/devel-wave-x-n1 RELEASE_PACKAGE=openmixer-release DEVEL_PR=false PUSH_DEVEL=false
level "$one" WAVE=devel/devel-wave-x-n1 BASES='devel/devel-wave-x-n0 devel-wave-x-n9' RELEASE_PACKAGE=openmixer-release DEVEL_PR=true PUSH_DEVEL=false
level "$one" WAVE="$one" RELEASE_PACKAGE=openmixer-release DEVEL_PR=true PUSH_DEVEL=false
# a named wave and named bases are said, never dropped silently (refuse or report)
msg=$(env -i PATH="$PATH" GITHUB_OUTPUT="$work/out" WAVE=devel/devel-wave-x-n1 BASES='devel/devel-wave-x-n0 devel-wave-x-n9' \
    RELEASE_PACKAGE=openmixer-release DEVEL_PR=true PUSH_DEVEL=false "$dl")
grep -q '::warning::.*devel-wave-x-n1' <<<"$msg" || fail "devel-level.sh dropped the caller's devel-channel without a warning: $msg"
grep -q '::warning::.*devel-wave-x-n0.*devel-wave-x-n9' <<<"$msg" || fail "devel-level.sh dropped the caller's devel-base without a warning: $msg"
# a merge-train dispatch (wave/<W>/mtrain/<repo>/<n>) is a run into devel with no pull request: devel-pr.sh says so by name
pr=$gh/actions/add-openmixer/devel-pr.sh
trainpr() { : > "$work/out"; env -i PATH="$PATH" GITHUB_OUTPUT="$work/out" EVENT=workflow_dispatch RELEASE_PACKAGE=openmixer-release \
    REF_TYPE=branch REF_NAME="$1" API=http://127.0.0.1:9 REPO=o/r OWNER=o TOKEN= "$pr" >/dev/null 2>&1; sed -n s/^devel-pr=//p "$work/out"; }
[ "$(trainpr wave/n1/mtrain/omx-clap-core/3)" = true ] || fail "devel-pr.sh: a merge-train dispatch is not a run into devel"
[ "$(trainpr lane/x)" = false ] || fail "devel-pr.sh: a lane branch with no pull request read devel"
ok "devel-pr.sh: a merge-train dispatch reads devel/rolling and staging; a lane branch without a pull request does not"
# add-openmixer adds no base wave: no step reads devel-base but devel-level.sh (which names it), none adds a base tree
act=$gh/actions/add-openmixer/action.yml
n=$(grep -cF 'inputs.devel-base' "$act") || true
[ "$n" = 1 ] && sed -n '/- id: devel$/,/devel-level\.sh/p' "$act" | grep -qF 'inputs.devel-base' \
    || fail "add-openmixer: inputs.devel-base is read outside devel-level.sh ($n readers): a base wave is still added"
! grep -nE 'BASE=true|openmixer-base-' "$act" || fail "add-openmixer: a step still adds a base wave's tree"
ok "add-openmixer: a run into devel reads $one, also in place of a named wave; no base wave; a run into main and another channel read none"

# promote-wave: the target is staging or the one devel channel, never another tree
pw=$gh/actions/promote-wave/promote-wave.sh
mkdir -p "$work/channel"
for bad in devel/devel-wave-x-n2 rpm "../x"; do
    if out=$(PROMOTE_TO=$bad "$pw" rpm "$work/channel" devel-wave-x-n1 2>&1); then fail "promote-wave PROMOTE_TO=$bad was not refused: $out"; fi
    grep -qF "PROMOTE_TO is staging or the one devel channel $one" <<<"$out" || fail "promote-wave PROMOTE_TO=$bad: refused without naming the targets: $out"
done
if out=$(PROMOTE_TO=$one "$pw" rpm "$work/channel" rolling 2>&1); then fail "promote-wave of the one channel into itself was not refused: $out"; fi
grep -qF "is the wave's own tree" <<<"$out" || fail "promote-wave into its own tree: $out"
out=$(PROMOTE_TO=$one "$pw" rpm "$work/channel" devel-wave-x-n1 2>&1) || fail "promote-wave PROMOTE_TO=$one refused: $out"
grep -qF 'nothing to promote' <<<"$out" || fail "promote-wave PROMOTE_TO=$one of an absent wave: $out"
ok "promote-wave: PROMOTE_TO is staging or $one, anything else and the wave's own tree refused by name"
pa=$gh/actions/promote-wave/action.yml
# the seed into the one devel channel is a drift REPORT (owner 2026-12-08): the action has no push into it, so nothing it
# finds is ever written there; a merge's build publishes there itself (tests/publish-on-build.sh)
grep -q "what: $one/" "$pa" && fail "promote-wave action: a push still writes into $one: $(grep -n "what: $one/" "$pa")"
while IFS= read -r w; do
    case $w in staging/rpm | staging/deb) ;; *) fail "promote-wave action: a push writes '$w', not staging/<kind>" ;; esac
done < <(sed -n 's/^ *what: //p' "$pa")
ok "promote-wave action: it pushes into staging/<kind> alone; into $one it only reports"
echo "one-devel-channel: every check passed"
