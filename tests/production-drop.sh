#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The production form of the drop (purge-staging/drop-staging.sh with DROP_TREE=production), on a fixture channel
# published by the real tree scripts with a throwaway key. Owner ruling 2026-12-02: a version of an older scheme that
# outranks a package's current 0.M.m line leaves the channels, production included, never an Epoch; the known case is
# production deb trixie arm64 serving plugin-qualification-records 2026110902 and 2026111001.
#
# The real tree (rpm/ or deb/) serves foo and foo-data at a date version 2026110902 and at 0.1.1, foo-extra (a name foo
# is a prefix of) at 2026110902, and bar in a release of its own (rpm fc44, deb bookworm); staging/<kind> serves foo
# 2026110902 too, and onlystaged 2026110902 that production does not hold. The drop is foo@2026110902,foo-data@2026110902.
# Proves:
#   - the check reads the production trees: it counts the entries, and refuses by name an entry only staging holds;
#   - exactly the files of those two versions leave <kind>/, each printed; every other file of the channel is
#     byte-identical, staging/ included and every untouched index with its signature; the only other paths that change
#     are the metadata of the directories (rpm) or the Debian release (deb) the files left, and cells.tsv;
#   - that metadata is signed again, verifies (deb: keeps its Label and Changelogs), lists the kept versions only;
#   - the guard: an entry of the current line (foo@0.1.1) is refused by name, in the check and in the drop, and nothing
#     is written; DROP_CURRENT_LINE=true lifts it (the check passes);
#   - the list of a drop-production-<n> tag is its annotated message (tools/production-drop-list.sh): entries and the
#     override read; a lightweight tag, a line of prose, a message with no entry refused;
#   - the wiring: the action takes tree (default staging) and drop-current-line, refuses a production purge with no drop,
#     and never pushes production (its pushes are the literal staging/<kind>); drop-production.yml plans on a dispatch
#     and a tag, and its drop job, under the exact tag condition, is the one that pushes rpm/ or deb/.
# Sabotage, each must turn this test red: the guard taken out; DROP_TREE ignored (staging written in its place).
#
#   production-drop.sh rpm|deb     rpm: rpm-build rpm-sign createrepo_c python3-rpm gnupg2 zstd diffutils; deb: apt-utils gnupg gpgv dpkg-dev
set -euo pipefail
kind=${1:?usage: production-drop.sh rpm|deb}
here=$(cd "$(dirname "$0")/.." && pwd)
actions=${PRODUCTION_DROP_ACTIONS:-$here/.github/actions}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok   $*"; }
export GNUPGHOME=$work/gnupg
mkdir -m 700 "$GNUPGHOME"
gpg --batch --quiet --passphrase '' --quick-gen-key 'Release <release@example.org>' ed25519 sign 1y
key=$(gpg --batch --with-colons --fingerprint release@example.org | awk -F: '/^fpr:/ {print $10; exit}')
printf '%s packages throwaway\n' "$key" > "$work/pinned.txt"
export PINNED_FINGERPRINTS=$work/pinned.txt
mkdir -p "$work/no-committed"
export SERVED_KEYS_DIR=$work/no-committed
ch=$work/channel
pr=$ch/$kind
D=2026110902
drop="foo@$D,foo-data@$D"

snapshot() { (cd "$ch" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum) > "$1"; }
changed() { { diff "$1" "$2" || true; } | sed -n 's/^[<>] [0-9a-f]*  \.\///p' | LC_ALL=C sort -u; }
drop_run() { DROP_TREE=production "$actions/purge-staging/drop-staging.sh" "$@"; }

case $kind in
rpm)
    mkrpm() { # <name> <version> <arch> <fedora release> <out dir>
        local spec=$work/$1-$2-$3-$4.spec
        printf '%s\n' "Name: $1" "Version: $2" "Release: 1.fc$4" 'Summary: t' 'License: MIT' \
            "$([ "$3" = noarch ] && echo 'BuildArch: noarch')" '%description' "$1 $2" '%files' > "$spec"
        rpmbuild -ba --quiet --define "_topdir $work/rb-$1-$2-$3-$4" --define 'dist %{nil}' --define 'debug_package %{nil}' \
            $([ "$3" = noarch ] || echo "--target $3") "$spec" >/dev/null 2>&1 || fail "rpmbuild $1 $2 $3 fc$4"
        mkdir -p "$5"
        find "$work/rb-$1-$2-$3-$4" -name '*.rpm' -exec cp -n {} "$5/" \;
    }
    publish() { "$actions/publish-rpms/publish-tree.sh" "$1" "$2" "$key"; }
    stage() { REPO_FILE=$here/packaging/staging/openmixer-staging.repo publish "$@"; }
    for a in x86_64 aarch64; do mkrpm foo $D $a 45 "$work/p"; mkrpm foo 0.1.1 $a 45 "$work/p"; done
    mkrpm foo-data $D noarch 45 "$work/p"
    mkrpm foo-data 0.1.1 noarch 45 "$work/p"
    mkrpm foo-extra $D x86_64 45 "$work/p"
    mkrpm bar 1 x86_64 44 "$work/p"
    mkrpm foo $D x86_64 45 "$work/s"
    mkrpm onlystaged $D x86_64 45 "$work/s"
    gone=$(printf '%s\n' "fedora/45/x86_64/foo-$D-1.fc45.x86_64.rpm" "fedora/45/aarch64/foo-$D-1.fc45.aarch64.rpm" \
        "fedora/45/noarch/foo-data-$D-1.fc45.noarch.rpm" "fedora/45/SRPMS/foo-$D-1.fc45.src.rpm" \
        "fedora/45/SRPMS/foo-data-$D-1.fc45.src.rpm")
    kept="fedora/45/x86_64/foo-0.1.1-1.fc45.x86_64.rpm fedora/45/x86_64/foo-extra-$D-1.fc45.x86_64.rpm fedora/45/noarch/foo-data-0.1.1-1.fc45.noarch.rpm"
    index='fedora/45/(x86_64|aarch64|noarch|SRPMS)/repodata/.*'
    untouched=fedora/44/x86_64/repodata/repomd.xml.asc
    index_dirs='fedora/45/x86_64 fedora/45/aarch64 fedora/45/noarch fedora/45/SRPMS'
    listing() { # <dir>: the file names its primary metadata lists
        local f
        for f in "$pr/$1"/repodata/*primary.xml*; do
            case $f in *.zst) zstd -dcq "$f" ;; *.xz) xz -dc "$f" ;; *.gz) gzip -dc "$f" ;; *) cat "$f" ;; esac
        done | sed -n 's/.*<location href="\([^"]*\)".*/\1/p'
    }
    verify_index() { # <dir>
        gpg --batch --quiet --verify "$pr/$1/repodata/repomd.xml.asc" "$pr/$1/repodata/repomd.xml" 2>/dev/null ||
            fail "the metadata of $kind/$1 does not verify"
    }
    in_index() { listing "${1%/*}" | grep -qxF "${1##*/}"; }
    ;;
deb)
    mkdeb() { # <package> <version> <arch> <suite> <out dir>
        local d=$work/b-$1-$2-$3-$4
        mkdir -p "$d/DEBIAN" "$5/$4"
        printf '%s\n' "Package: $1" "Version: $2" "Architecture: $3" 'Maintainer: t <t@example.org>' "Description: $1 $2" > "$d/DEBIAN/control"
        dpkg-deb -b "$d" "$5/$4/${1}_${2}_$3.deb" >/dev/null
    }
    publish() { CHANGELOGS_URL=https://example.org/deb/changelogs "$actions/publish-debs/publish-tree.sh" "$1" "$2" "$key"; }
    stage() { LABEL=OpenMixer-Staging CHANGELOGS_URL=https://example.org/staging/deb/changelogs "$actions/publish-debs/publish-tree.sh" "$1" "$2" "$key"; }
    for a in amd64 arm64; do mkdeb foo $D-1 $a trixie "$work/p"; mkdeb foo 0.1.1-1 $a trixie "$work/p"; done
    mkdeb foo-data $D-1 all trixie "$work/p"
    mkdeb foo-data 0.1.1-1 all trixie "$work/p"
    mkdeb foo-extra $D-1 arm64 trixie "$work/p"
    mkdeb bar 1-1 amd64 bookworm "$work/p"
    mkdeb foo $D-1 arm64 trixie "$work/s"
    mkdeb onlystaged $D-1 arm64 trixie "$work/s"
    gone=$(printf '%s\n' "debian/trixie/amd64/foo_$D-1_amd64.deb" "debian/trixie/arm64/foo_$D-1_arm64.deb" \
        "debian/trixie/all/foo-data_$D-1_all.deb")
    kept="debian/trixie/amd64/foo_0.1.1-1_amd64.deb debian/trixie/arm64/foo-extra_$D-1_arm64.deb debian/trixie/all/foo-data_0.1.1-1_all.deb"
    index='debian/trixie/(Packages|Packages\.gz|Release|InRelease|Release\.gpg)'
    untouched=debian/bookworm/InRelease
    index_dirs=debian/trixie
    verify_index() { # <suite dir>
        gpg --batch --export "$key" > "$work/keyring.gpg"
        gpgv --keyring "$work/keyring.gpg" "$pr/$1/InRelease" 2>/dev/null || fail "the index of $kind/$1 does not verify"
        grep -qx 'Label: OpenMixer' "$pr/$1/InRelease" || fail "the index of $kind/$1 lost its label"
        grep -qx 'Changelogs: https://example.org/deb/changelogs/@CHANGEPATH@_changelog' "$pr/$1/Release" ||
            fail "the index of $kind/$1 lost its Changelogs field"
    }
    in_index() { local s; s=${1#debian/}; s=${s%%/*}; grep -qx "Filename: ./${1#debian/"$s"/}" "$pr/debian/$s/Packages"; }
    ;;
*) fail "usage: production-drop.sh rpm|deb" ;;
esac
mkdir -p "$pr" "$ch/staging/$kind"
publish "$pr" "$work/p" > "$work/log" 2>&1 || { cat "$work/log"; fail "the fixture's production publish failed"; }
stage "$ch/staging/$kind" "$work/s" > "$work/log" 2>&1 || { cat "$work/log"; fail "the fixture's staged publish failed"; }
for f in $gone $kept; do [ -f "$pr/$f" ] || fail "the fixture has no $kind/$f"; in_index "$f" || fail "the fixture's index does not list $f"; done
[ -f "$pr/$untouched" ] || fail "the fixture has no $kind/$untouched"
[ -f "$pr/cells.tsv" ] && cp "$pr/cells.tsv" "$work/cells.before"

# ---- the guard: an entry of the current line is refused by name, in the check and in the drop; nothing is written
sleep 1 # an index made again carries another date and signature: a rewrite shows in the bytes
snapshot "$work/before"
for m in check "$kind"; do
    if drop_run "$m" "$ch" "$drop,foo@0.1.1" ${key:+"$key"} > "$work/log" 2>&1; then cat "$work/log"; fail "the production $m passed foo@0.1.1, a version of the current line"; fi
    grep -qF "refused 'foo@0.1.1': 0.1.1 is in the package's current line" "$work/log" || { cat "$work/log"; fail "the production $m does not name foo@0.1.1 as the current line"; }
    grep -q 'nothing was removed' "$work/log" || { cat "$work/log"; fail "the refused $m does not say nothing was removed"; }
done
snapshot "$work/after"
cmp -s "$work/before" "$work/after" || fail "the refused production drop changed the tree: $(changed "$work/before" "$work/after")"
DROP_CURRENT_LINE=true drop_run check "$ch" "foo@0.1.1" > "$work/log" 2>&1 || { cat "$work/log"; fail "DROP_CURRENT_LINE=true did not lift the guard"; }
ok "$kind: production refuses foo@0.1.1 (the current line) by name, in the check and the drop, writing nothing; DROP_CURRENT_LINE=true lifts it"

# ---- the check reads production, not staging
drop_run check "$ch" "$drop" > "$work/check.log" 2>&1 || { cat "$work/check.log"; fail "the check refused a drop production holds"; }
grep -qx "foo@$D: [0-9]* file(s)" "$work/check.log" || { cat "$work/check.log"; fail "the check does not count foo@$D"; }
if drop_run check "$ch" "onlystaged@$D" > "$work/log" 2>&1; then cat "$work/log"; fail "the production check passed an entry only staging holds"; fi
grep -qF "refused onlystaged@$D: no file of rpm or deb" "$work/log" || { cat "$work/log"; fail "the production check does not name onlystaged@$D"; }
ok "$kind: the production check counts what rpm/ and deb/ hold and refuses by name an entry only staging holds"

# ---- the drop: exactly the named versions leave <kind>/, only their metadata is made again
drop_run "$kind" "$ch" "$drop" "$key" > "$work/drop.log" 2>&1 || { cat "$work/drop.log"; fail "the production drop failed"; }
snapshot "$work/after"
for f in $gone; do
    [ ! -e "$pr/$f" ] || fail "the drop left $kind/$f"
    grep -qxF "removed $kind/$f" "$work/drop.log" || { cat "$work/drop.log"; fail "the drop did not print $kind/$f"; }
done
[ "$(grep -c '^removed ' "$work/drop.log")" = "$(wc -l <<< "$gone")" ] || { cat "$work/drop.log"; fail "the drop removed other files than the named versions"; }
ch_paths=$(changed "$work/before" "$work/after")
unexpected=$(grep -vxE "$(sed "s|^|$kind/|" <<< "$gone" | paste -sd'|')|$kind/cells\.tsv|$kind/$index" <<< "$ch_paths" || true)
[ -z "$unexpected" ] || { cat "$work/drop.log"; fail "the drop changed other files: $unexpected"; }
grep -qE "^$kind/$index$" <<< "$ch_paths" || fail "the drop did not make the touched metadata again"
! grep -qxF "$kind/$untouched" <<< "$ch_paths" || fail "the drop made $kind/$untouched again, where nothing left"
for f in $kept; do [ -f "$pr/$f" ] || fail "the drop removed the kept $kind/$f"; done
ok "$kind: exactly the files of foo@$D and foo-data@$D left $kind/, each printed; every other file byte-identical, staging/ and every untouched signature included"

for d in $index_dirs; do verify_index "$d"; done
for f in $gone; do ! in_index "$f" || fail "the index still lists the dropped $f"; done
for f in $kept; do in_index "$f" || fail "the index lost the kept $f"; done
ok "$kind: the metadata of what the files left is signed again, verifies, and lists the kept versions only"

if [ -f "$work/cells.before" ]; then
    diff <(grep -vP "^(foo|foo-data)\t$D\t" "$work/cells.before") "$pr/cells.tsv" > /dev/null ||
        fail "cells.tsv changed other lines than the dropped rows: $(diff "$work/cells.before" "$pr/cells.tsv")"
    ok "$kind: cells.tsv loses the dropped rows only"
fi

# ---- the tag's list: the annotated message of drop-production-<n> is the list (tools/production-drop-list.sh)
lt=$work/tags
git init -q "$lt" && git -C "$lt" -c user.name=t -c user.email=t@example.org commit -q --allow-empty -m base
tagit() { git -C "$lt" -c user.name=t -c user.email=t@example.org tag "$@"; }
tagit -a drop-production-1 -m 'the date records' -m "foo@$D, foo-data@$D"$'\n'"bar@2026111001"
out=$("$here/tools/production-drop-list.sh" "$lt" drop-production-1) || fail "the list of an annotated tag was refused"
[ "$out" = "drop=foo@$D,foo-data@$D,bar@2026111001"$'\n'"drop-current-line=false" ] || fail "the tag's list reads: $out"
tagit -a drop-production-2 -m 'a 0.x by decision' -m 'foo@0.1.1' -m 'drop-current-line: true'
out=$("$here/tools/production-drop-list.sh" "$lt" drop-production-2) || fail "the list with the override was refused"
[ "$out" = $'drop=foo@0.1.1\ndrop-current-line=true' ] || fail "the tag's override reads: $out"
tagit drop-production-3
! "$here/tools/production-drop-list.sh" "$lt" drop-production-3 2> "$work/log" > /dev/null && grep -q 'not an annotated tag' "$work/log" ||
    fail "a lightweight tag (the commit's message) was read as a list"
tagit -a drop-production-4 -m 'prose' -m "foo@$D and also this"
! "$here/tools/production-drop-list.sh" "$lt" drop-production-4 2> "$work/log" > /dev/null && grep -q "refused line" "$work/log" ||
    fail "a line of prose was read as entries"
tagit -a drop-production-5 -m 'subject only'
! "$here/tools/production-drop-list.sh" "$lt" drop-production-5 2> "$work/log" > /dev/null && grep -q 'names no name@version' "$work/log" ||
    fail "a message with no entry passed"
ok "$kind: a drop-production tag's annotated message is the list (and its override); a lightweight tag, prose, no entry refused"

# ---- the wiring: the action never pushes production; drop-production.yml pushes it from its tag job alone
if [ -z "${PRODUCTION_DROP_ACTIONS:-}" ]; then
    python3 -I - "$here" <<'PY2' || fail "the wiring of the production drop is not as this test proves it"
import sys, yaml
root = sys.argv[1]
TAG = "${{ github.event_name == 'push' && startsWith(github.ref, 'refs/tags/') }}"
act = yaml.safe_load(open(f"{root}/.github/actions/purge-staging/action.yml"))
assert act["inputs"]["tree"]["default"] == "staging" and act["inputs"]["drop-current-line"]["default"] == "false"
steps = act["runs"]["steps"]
purge = [s for s in steps if s.get("name") == "Purge the staging tree"][0]
guard = [s for s in steps if s.get("name", "").startswith("Refuse a production purge")][0]
assert guard["if"] == "inputs.drop == '' && inputs.tree != 'staging'" and "exit 1" in guard["run"], "a production purge is not refused"
assert steps.index(guard) < steps.index(purge), "the production purge is refused after the purge"
drop = [s for s in steps if s.get("name", "").startswith("Drop the named")][0]
assert drop["env"]["DROP_TREE"] == "${{ inputs.tree }}" and drop["env"]["DROP_CURRENT_LINE"] == "${{ inputs.drop-current-line }}", "the drop step does not hand tree and drop-current-line to drop-staging.sh"
for s in steps:
    if "channel-push" in s.get("uses", ""):
        k = s["id"][5:]
        assert s["with"]["what"] == f"staging/{k}", f"{s['id']} pushes {s['with']['what']!r}, not the literal staging/{k}"
        assert s["if"].endswith("&& inputs.tree == 'staging'"), f"{s['id']} runs for production"
wf = yaml.safe_load(open(f"{root}/.github/workflows/drop-production.yml"))
on = wf.get("on", wf.get(True))
assert on["push"]["tags"] == ["drop-production-*"], "drop-production is not started by its tag"
assert on["workflow_dispatch"]["inputs"]["drop-current-line"]["default"] is False
jobs = wf["jobs"]
pushers = [j for j, b in jobs.items() if any("channel-push" in s.get("uses", "") for s in b["steps"])]
assert pushers == ["drop"], f"jobs that push: {pushers}"
assert jobs["drop"]["if"] == TAG, "the drop job is not under the exact tag condition"
assert "if" not in jobs["plan"], "the plan does not run on both events"
for j, sign, check in (("plan", "false", "true"), ("drop", "true", "false")):
    w = [s for s in jobs[j]["steps"] if "purge-staging" in s.get("uses", "")][0]["with"]
    assert (w["tree"], w["sign"], w["drop-check"]) == ("production", sign, check), f"{j}: {w}"
    assert w["drop"] == "${{ needs.list.outputs.drop }}" and w["drop-current-line"] == "${{ needs.list.outputs.drop-current-line }}", f"{j} does not take the list"
cp = [s for s in jobs["drop"]["steps"] if "channel-push" in s.get("uses", "")][0]["with"]
assert cp["what"] == "${{ matrix.kind }}" and "drop-staging.sh" in cp["rebuild"], "the drop job does not push rpm/ or deb/, repeating the drop on a lost race"
PY2
    ok "$kind: the action pushes staging/<kind> only; drop-production.yml plans on both events and pushes $kind from its tag job alone"
fi

# ---- sabotage, each must turn this test red:
#   guard   the current-line refusal taken out
#   tree    DROP_TREE ignored: staging is written in production's place
if [ -z "${PRODUCTION_DROP_ACTIONS:-}" ]; then
    for what in guard tree; do
        sab=$work/sab-$what
        mkdir -p "$sab"
        cp -a "$here/.github" "$here/packaging" "$sab/"
        script=$sab/.github/actions/purge-staging/drop-staging.sh
        case $what in
        guard) sed -i 's/^    if \[ "\$what" = production \] && \[ "\${DROP_CURRENT_LINE:-}" != true \] &&$/    if false \&\&/' "$script"
            want="FAIL: the production (check|$kind) passed foo@0.1.1" ;;
        tree) sed -i 's/^production) where= ;;$/production) where=staging\/ ;;/' "$script"
            want='FAIL: (DROP_CURRENT_LINE=true did not lift the guard|the check refused a drop production holds|the production check passed an entry only staging holds|the production check does not name)' ;;
        esac
        ! cmp -s "$script" "$here/.github/actions/purge-staging/drop-staging.sh" || fail "the $what sabotage did not change drop-staging.sh"
        if PRODUCTION_DROP_ACTIONS=$sab/.github/actions bash "$0" "$kind" > "$work/sab.log" 2>&1; then
            cat "$work/sab.log"; fail "with the $what sabotage this test stayed green"
        fi
        grep -qE "$want" "$work/sab.log" || { cat "$work/sab.log"; fail "the $what sabotage went red for another reason"; }
        ok "$kind: sabotage ($what) goes red: $(grep -m1 -oE "$want" "$work/sab.log")"
    done
fi
echo "production-drop $kind: the named older-scheme versions only, the touched metadata only, signed; the current line refused"
