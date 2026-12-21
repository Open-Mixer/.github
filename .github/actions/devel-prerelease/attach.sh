#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# attach.sh <rpm|deb> <dir> <tag>: the signed packages of a devel tag, built on GitHub-hosted runners, attached to the
# prerelease devel/<tag> of the same repository, which the hosts that write the devel channel import (their GitHub
# intake reads every non-draft devel/* release and refuses an rpm not signed by the key the channel serves).
# Why: a public repository's devel tag builds on GitHub-hosted runners in minutes; the channel (pkg.0cs.lan) is
# written by our hosts alone, so the run hands its files over as a release and never pushes into a channel.
#
# Pre:  <dir>/*.rpm (rpm) or <dir>/<suite>/*.deb (deb), the packages of every cell of the run, already signed (rpm);
#       gh with GH_TOKEN (contents: write), GH_REPO (owner/repo), GITHUB_SHA (the tagged commit).
# Steps: (1) every package carries the tag's version, or nothing is attached (VERSION-MARK); (2) every rpm reads signed
#        by SIGN_KEYID (default 8a27655323badda6, the packages key), or nothing is attached (SIGNED-MARK); (3) the release
#        devel/<tag> is created as a DRAFT prerelease when absent, so the intake never sees half a set, and the files
#        are uploaded (a deb as <name>_<version>_<suite>_<arch>.deb, the name the intake lays out by suite); (4) once
#        the release holds every kind the commit packages (rpm when it carries a .spec, deb when debian/control), the
#        draft is published as a prerelease, and only then the intake takes it (WHOLE-MARK).
# Post: exit 0 attached (published or waiting for the other kind); 1 REFUSED (named), nothing attached; 2 not run.
# Env:  SIGN_KEYID, EXPECT (space separated kinds; empty reads the commit's tree).
set -euo pipefail
kind=${1:?usage: attach.sh <rpm|deb> <dir> <tag>} dir=${2:?} tag=${3:?}
keyid=${SIGN_KEYID:-8a27655323badda6}
: "${GH_REPO:?GH_REPO names the repository}" "${GITHUB_SHA:?GITHUB_SHA names the tagged commit}"
want=${tag#v}
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "::error::attach: $tag is not v<major>.<minor>.<patch>"; exit 1; }
rel=devel/$tag
shopt -s nullglob
up=$(mktemp -d); trap 'rm -rf "$up"' EXIT
case $kind in
  rpm)
    files=("$dir"/*.rpm)
    [ "${#files[@]}" -gt 0 ] || { echo "::error::attach: no rpm in $dir"; exit 1; }
    for f in "${files[@]}"; do
      v=$(rpm -qp --qf '%{VERSION}' "$f" 2>/dev/null) || { echo "::error::attach: $(basename "$f") is not a readable rpm"; exit 1; }
      [ "$v" = "$want" ] || { echo "::error::REFUSED attach: $(basename "$f") is version $v, the tag is $tag; nothing attached"; exit 1; }  # VERSION-MARK
      rpm -qp --qf '%{OPENPGP:pgpsig}|%{RSAHEADER:pgpsig}|%{SIGPGP:pgpsig}\n' "$f" 2>/dev/null | grep -qi "Key ID $keyid" ||
        { echo "::error::REFUSED attach: $(basename "$f") is not signed by $keyid; nothing attached"; exit 1; }  # SIGNED-MARK
      cp "$f" "$up/"
    done ;;
  deb)
    files=("$dir"/*/*.deb)
    [ "${#files[@]}" -gt 0 ] || { echo "::error::attach: no deb in $dir/<suite>"; exit 1; }
    for f in "${files[@]}"; do
      suite=$(basename "$(dirname "$f")")
      n=$(dpkg-deb -f "$f" Package) v=$(dpkg-deb -f "$f" Version) a=$(dpkg-deb -f "$f" Architecture) ||
        { echo "::error::attach: $(basename "$f") is not a readable deb"; exit 1; }
      up_v=${v#*:}; up_v=${up_v%-*}; up_v=${up_v%%[~+]*}
      [ "$up_v" = "$want" ] || { echo "::error::REFUSED attach: $(basename "$f") is version $v, the tag is $tag; nothing attached"; exit 1; }  # VERSION-MARK
      cp "$f" "$up/${n}_${v#*:}_${suite}_${a}.deb"
    done ;;
  *) echo "::error::attach: the kind is rpm or deb, not '$kind'"; exit 2 ;;
esac

# (3) the draft, created once; a sibling run of the other kind may create it first
if ! gh release view "$rel" >/dev/null 2>&1; then
  gh release create "$rel" --draft --prerelease --target "$GITHUB_SHA" --title "$rel" \
    --notes "The packages of $tag built on GitHub-hosted runners and signed with the packages key, for the devel channel." >/dev/null 2>&1 ||
    gh release view "$rel" >/dev/null 2>&1 || { echo "::error::attach: the release $rel was not created"; exit 2; }
fi
gh release upload "$rel" "$up"/* --clobber || { echo "::error::attach: the files were not uploaded to $rel"; exit 2; }
echo "attach: ${#files[@]} $kind file(s) of $tag on $rel"

# (4) published once every kind the commit packages is there (WHOLE-MARK)
expect=${EXPECT:-}
# DEVEL-CELLS-MARK: a set that declares its cells (gh-release.sh --arm: deb trixie arm64) expects the kinds it declares alone; the
# other kind never runs, so waiting for it would keep the prerelease a draft for ever
if [ -z "$expect" ] && gh release view "$rel-deps" >/dev/null 2>&1; then
  declared=$("$(dirname "$(readlink -f "$0")")/../devel-deps/deps-set.sh" cells "$rel-deps") || { echo "::error::attach: the declared cells of $rel-deps were not read"; exit 2; }
  [ -z "$declared" ] || expect=$(awk '{ print $1 }' <<<"$declared" | sort -u | tr '\n' ' ')
fi
if [ -z "$expect" ]; then
  paths=$(gh api "repos/$GH_REPO/git/trees/$GITHUB_SHA?recursive=1" --jq '.tree[].path') ||
    { echo "::error::attach: the tree of $GITHUB_SHA was not read"; exit 2; }
  ! grep -qE '\.spec$' <<<"$paths" || expect+=" rpm"
  ! grep -qx 'debian/control' <<<"$paths" || expect+=" deb"
fi
assets=$(gh release view "$rel" --json assets --jq '.assets[].name') || { echo "::error::attach: $rel was not read back"; exit 2; }
for k in $expect; do
  grep -q "\.$k\$" <<<"$assets" || { echo "attach: $rel waits for its $k files (draft)"; exit 0; }  # WHOLE-MARK
done
gh release edit "$rel" --draft=false --prerelease >/dev/null || { echo "::error::attach: $rel was not published"; exit 2; }
echo "attach: $rel published (${expect# }), for the devel channel's intake"
