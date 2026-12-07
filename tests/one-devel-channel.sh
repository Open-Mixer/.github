#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# ONE rolling devel channel (owner ruling 2026-12-07): every merge to a repository's devel publishes into the one devel
# channel, every pull request into devel reads it, and nothing chooses a per-wave channel or a base wave. Proves:
#   - channel-level.sh devel names it (devel/rolling) and its trees are devel/rolling/{rpm,deb}: the one declaration;
#   - build-rpm.yml and build-deb.yml resolve a merge to devel, or a pull request into devel, with no channel-level and
#     no repository variable to exactly that level (their literal is the declaration's, never a second spelling);
#   - add-openmixer reads it on a pull request into devel and on a push to devel when its caller names no devel
#     channel, keeps a channel its caller names, and reads none for a pull request into main or another channel's
#     release package (devel-level.sh);
#   - promote-wave folds a wave's channel into it (PROMOTE_TO) and refuses any other target by name, and the wave's own
#     tree as a target.
# Sabotage: a build-rpm.yml whose LEVEL falls back to '' again, or a devel-level.sh that ignores DEVEL_PR, goes red here.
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
    grep -qF "(vars.OMX_DEVEL_CHANNEL || '$one')" <<<"$line" \
        || fail "$wf: a run into devel with no variable does not resolve to $one: $line"
    lits=$(grep -oE "'devel/[a-z0-9-]+'" <<<"$line" | sort -u | tr -d "'")
    [ "$lits" = "$one" ] || fail "$wf: the LEVEL line spells another devel level ($lits), not the declaration's $one"
    ok "$wf: a merge to devel or a pull request into devel reads $one"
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
level devel/devel-wave-x-n1 WAVE=devel-wave-x-n1 RELEASE_PACKAGE=openmixer-release DEVEL_PR=true PUSH_DEVEL=false
level devel/devel-wave-x-n1 WAVE=devel/devel-wave-x-n1 RELEASE_PACKAGE=openmixer-release DEVEL_PR=false PUSH_DEVEL=false
ok "add-openmixer: a run into devel reads $one; a named channel is kept; a run into main and another channel read none"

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
for k in rpm deb; do
    got=$(sed -n "/- id: push-$k-devel\$/,/rebuild:/s/^ *what: //p" "$pa")
    [ "$got" = "$one/$k" ] || fail "promote-wave action: the devel push of $k writes '$got', not the declaration's $one/$k"
done
ok "promote-wave action: its devel pushes write $one/rpm and $one/deb, the declaration's trees"
echo "one-devel-channel: every check passed"
