#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The size gate of the channel-push action. 2026-12-04: the site reached 2.94 GB and GitHub Pages refused the
# build at its 1 GB artifact limit (open-mixer.github.io build 47355133269), so nothing published went live and
# every publish's pages-live waited 1800 s for a deployment that could not come. The gate refuses, before the
# push, a commit that leaves the channel above SIZE_LIMIT_MIB and bigger than the commit it was made on; a commit
# that shrinks the channel (a prune, a purge) passes even above the limit, so the cut that fixes it can land.
# Arms, each through the action's own step script against a local remote:
#   under   a publish that stays under the limit is pushed (green)
#   over    a publish that crosses the limit is refused, naming the sizes, and nothing reaches the remote (red)
#   grow    a publish that grows a channel already above the limit is refused (red)
#   shrink  a commit that deletes from a channel above the limit is pushed (green)
#
#   channel-push-size.sh          needs git, gpg, python3 with PyYAML
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
action=$here/../.github/actions/channel-push/action.yml
work=$(mktemp -d)
trap '[ -n "${KEEP:-}" ] || rm -rf "$work"' EXIT; [ -z "${KEEP:-}" ] || echo "$work"
fail() { echo "FAIL: $*" >&2; exit 1; }

python3 -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))["runs"]["steps"][0]["run"])' "$action" > "$work/step.sh"
grep -q 'SIZE_LIMIT_MIB' "$work/step.sh" || fail "the channel-push step has no size gate (SIZE_LIMIT_MIB)"
python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); s = d["runs"]["steps"][0];
assert d["inputs"]["size-limit-mib"]["default"] == "2048", "size-limit-mib defaults to 2048 (the limit of the other publisher of the channel)"
assert s["env"]["SIZE_LIMIT_MIB"] == "${{ inputs.size-limit-mib }}", "the step reads the input"' "$action" \
    || fail "the size-limit-mib input is not declared and read"

export GIT_CONFIG_GLOBAL=/dev/null # the seed commits read no setting of whoever runs this (a signing default, a hook)
export GNUPGHOME=$work/gnupg; mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-gen-key "site <site@example.org>" ed25519 sign never 2>/dev/null
SITE_GPG_KEY=$(gpg --batch --armor --export-secret-keys)
unset GNUPGHOME

blob() { head -c "$(( $2 * 1024 * 1024 ))" /dev/zero | tr '\0' x > "$1"; } # blob <file> <MiB>

arm() { # arm <name> <base MiB> <change: add <MiB> | del>: the seed holds base.rpm and a 1 MiB old.rpm; limit 3 MiB
    local name=$1 seed=$2 change=$3 dir=$work/$1 rc=0
    mkdir -p "$dir/tmp"
    git init -q --bare -b main "$dir/remote.git"
    git clone -q "$dir/remote.git" "$dir/seed" 2>/dev/null
    mkdir -p "$dir/seed/rpm"; blob "$dir/seed/rpm/base.rpm" "$seed"; blob "$dir/seed/rpm/old.rpm" 1
    (cd "$dir/seed" && git add -A && git -c user.name=t -c user.email=t@example.org commit -q -m seed && git push -q origin HEAD:main)
    mkdir -p "$dir/run/build" && git clone -q --depth 1 "file://$dir/remote.git" "$dir/run/build/channel" 2>/dev/null
    case $change in
        del) rm "$dir/run/build/channel/rpm/old.rpm"; echo index > "$dir/run/build/channel/rpm/repomd.xml" ;;
        *) blob "$dir/run/build/channel/rpm/new.rpm" "${change#add }" ;;
    esac
    (cd "$dir/run" && env RUNNER_TEMP="$dir/tmp" GITHUB_OUTPUT="$dir/gh-output" GITHUB_REPOSITORY=Open-Mixer/t \
        PUBLISH_TOKEN=x SITE_GPG_KEY="$SITE_GPG_KEY" BRANCH=main CHANNEL="$dir/remote.git" TAG=v1 WHAT=rpm \
        REBUILD= ATTEMPTS=1 SIZE_LIMIT_MIB=3 bash "$work/step.sh" > "$dir/out.log" 2>&1) || rc=$?
    echo "$rc" > "$dir/rc"
    git -C "$dir/remote.git" log --format=%s main > "$dir/remote.log"
}
pushed() { grep -q '^rpm: publish' "$work/$1/remote.log"; }

arm under 0 'add 1'
[ "$(cat "$work/under/rc")" = 0 ] && pushed under || { cat "$work/under/out.log"; fail "under: a publish under the limit was not pushed"; }

arm over 1 'add 2'
[ "$(cat "$work/over/rc")" != 0 ] || fail "over: a publish that crosses the limit passed"
pushed over && fail "over: the refused publish reached the remote"
grep -q 'above the 3 MiB limit' "$work/over/out.log" || { cat "$work/over/out.log"; fail "over: the refusal does not name the limit"; }

arm grow 4 'add 1'
[ "$(cat "$work/grow/rc")" != 0 ] && ! pushed grow || fail "grow: a publish that grows a channel above the limit passed"

arm shrink 4 del
[ "$(cat "$work/shrink/rc")" = 0 ] && pushed shrink || { cat "$work/shrink/out.log"; fail "shrink: a commit that shrinks a channel above the limit was refused"; }
echo "ok   channel-push-size: 4 arms"
