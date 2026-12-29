#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# deps-set.sh: the build-dependency set of a devel tag. GitHub-hosted runners cannot reach the devel channel the tag
# builds against (pkg.0cs.lan, devel/rolling), so our hosts pack the tag's build-dependency closure from it into the
# DRAFT release devel/<tag>-deps of the same repository before they push the tag, and the build installs it from there:
# a devel tag never reads www.openmixer.org (production) for its dependencies. A draft is never imported by the devel
# channel's intake, which takes published devel/* releases only.
#
#   deps-set.sh find <tag>                       prints devel/<tag>-deps when that release exists, nothing when it does not
#   deps-set.sh cells <release>                  prints the cells the set declares (its CELLS asset: "<rpm|deb> <release> <arch>"
#                                                lines), nothing when it holds none (DEVEL-CELLS-MARK)
#   deps-set.sh rpm <release> <fedora> <arch>    the set's rpms of fc<fedora>/<arch> (and noarch) as a local dnf repository
#   deps-set.sh deb <release> <suite> <arch>     the set's debs of <suite>/<arch> (and all) as a local apt source
#
# Pre:  gh with GH_TOKEN (a draft is read with contents: write), GH_REPO. The set is deps.tar (the files, flat) and
#       SHA256SUMS (one line per file in it). One file in it may be RELEASE-SET (RELEASE-SET-MARK): "<package> <version>"
#       lines, the packages of ours the tag recommends that are released with it and have no build for a cell yet.
# Post: find: exit 0. rpm/deb: every file of the cell matches SHA256SUMS (SUMS-MARK) and, for rpm, is signed by a key of
#       KEYS_DIR (the packages keys this repository pins, import-gpg-key/served-keys) (SIGNED-MARK); the repository is
#       configured above every other (priority 1 / pin 1001), under a name the floor steps take for our channel's
#       (openmixer-deps, a path with openmixer.org: build-rpm/floors.sh, build-deb/floors-deb.py). RELEASE-SET is judged by
#       SHA256SUMS like every file and stays in DEPS_DIR, where those two read it. A set that holds it and no package for
#       the cell configures no repository, says so and exits 0. Exit 1 REFUSED (named, nothing configured), 2 not run.
# Env:  KEYS_DIR, DEPS_DIR (/var/local/openmixer.org-deps), ETC (/etc, where the repository is configured), RPMDB (the rpm
#       database the keys are imported into; empty the system one).
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
cmd=${1:?usage: deps-set.sh find|rpm|deb ...}
: "${GH_REPO:?GH_REPO names the repository}"
case $cmd in
  find)
    tag=${2:?usage: deps-set.sh find <tag>}
    if gh release view "devel/$tag-deps" -R "$GH_REPO" >/dev/null 2>&1; then echo "devel/$tag-deps"; fi
    exit 0 ;;
  cells)
    rel=${2:?usage: deps-set.sh cells <release>}
    assets=$(gh release view "$rel" -R "$GH_REPO" --json assets --jq '.assets[].name') || { echo "::error::deps-set: $rel was not read"; exit 2; }
    grep -qx CELLS <<<"$assets" || exit 0
    cd_=$(mktemp -d); trap 'rm -rf "$cd_"' EXIT
    gh release download "$rel" -R "$GH_REPO" -D "$cd_" -p CELLS || { echo "::error::deps-set: the CELLS of $rel was not downloaded"; exit 2; }
    while IFS= read -r l; do
      case $l in '' | '#'*) continue ;; esac
      [[ $l =~ ^(rpm|deb)\ [A-Za-z0-9._-]+\ [A-Za-z0-9_]+$ ]] || { echo "::error::REFUSED deps-set: '$l' in the CELLS of $rel is not '<rpm|deb> <release> <arch>'"; exit 1; }
      echo "$l"
    done < "$cd_/CELLS"
    exit 0 ;;
  rpm|deb) rel=${2:?} rel_a=${3:?} arch=${4:?} ;;
  *) echo "::error::deps-set: find, cells, rpm or deb, not '$cmd'"; exit 2 ;;
esac
d=${DEPS_DIR:-/var/local/openmixer.org-deps}
keys=${KEYS_DIR:-$here/../import-gpg-key/served-keys}
etc=${ETC:-/etc}
rk() { rpmkeys ${RPMDB:+--dbpath "$RPMDB"} "$@"; }
rm -rf "$d"; mkdir -p "$d"
# the set is two assets (deps.tar, SHA256SUMS), so packing it costs our hosts three GitHub writes, not one per file
gh release download "$rel" -R "$GH_REPO" -D "$d" -p deps.tar -p SHA256SUMS ||
  { echo "::error::deps-set: the set $rel was not downloaded"; exit 2; }
[ -f "$d/SHA256SUMS" ] && [ -s "$d/deps.tar" ] || { echo "::error::REFUSED deps-set: $rel lacks deps.tar or SHA256SUMS; nothing configured"; exit 1; }
# EMPTY-SET-MARK (owner 2026-12-19): a tag with no package of our channel among its build dependencies (a bottom layer,
# omx-contract) still gets its set, so the devel hand-off and the report run for it: SHA256SUMS holds no checksum line
# and deps.tar no file. That set configures nothing and exits 0; a checksum line or a file in either is a set and is judged.
if ! grep -qvE '^[[:space:]]*(#|$)' "$d/SHA256SUMS" && [ -z "$(tar -tf "$d/deps.tar" 2>/dev/null)" ]; then
  echo "deps-set: $rel is the empty set: no package of our channel is a build dependency; nothing to configure for $cmd $rel_a/$arch"
  rm -rf "$d"; exit 0
fi
[ -s "$d/SHA256SUMS" ] || { echo "::error::REFUSED deps-set: $rel has no checksum line but deps.tar holds files; nothing configured"; exit 1; }
if [ "$cmd" = rpm ]; then pats=("*.fc$rel_a.$arch.rpm" "*.fc$rel_a.noarch.rpm" RELEASE-SET); else pats=("*_${rel_a}_$arch.deb" "*_${rel_a}_all.deb" RELEASE-SET); fi
tar -xf "$d/deps.tar" -C "$d" --no-same-owner --no-wildcards-match-slash --wildcards "${pats[@]}" 2>/dev/null || true
rm -f "$d/deps.tar"
shopt -s nullglob
files=("$d"/*.rpm "$d"/*.deb)
list=("$d"/RELEASE-SET*)  # RELEASE-SET-MARK
[ $((${#files[@]} + ${#list[@]})) -gt 0 ] || { echo "::error::REFUSED deps-set: $rel holds nothing for $cmd $rel_a/$arch; nothing configured"; exit 1; }
for f in "${files[@]}" "${list[@]}"; do  # SUMS-MARK
  b=$(basename "$f") s=$(sha256sum "$f" | cut -d' ' -f1)
  awk -v b="$b" -v s="$s" '$2 == b || $2 == "*" b { found = 1; ok = ($1 == s) } END { exit !(found && ok) }' "$d/SHA256SUMS" ||
    { echo "::error::REFUSED deps-set: $b does not match the SHA256SUMS of $rel; nothing configured"; rm -rf "$d"; exit 1; }
done
if [ "${#files[@]}" = 0 ]; then
  rm -f "$d/SHA256SUMS"
  echo "deps-set: $rel holds no package for $cmd $rel_a/$arch, only the versions released with it (RELEASE-SET); no repository configured"
  exit 0
fi
if [ "$cmd" = rpm ]; then
  for k in "$keys"/*.asc; do rk --import "$k"; done
  for f in "${files[@]}"; do  # SIGNED-MARK
    out=$(rk --checksig "$f" 2>&1) || true
    grep -q 'signatures OK' <<<"$out" ||
      { echo "::error::REFUSED deps-set: $(basename "$f") is not signed by a pinned packages key ($out); nothing configured"; rm -rf "$d"; exit 1; }
  done
  rm -f "$d/SHA256SUMS"
  createrepo_c -q "$d" >/dev/null
  printf '[openmixer-deps]\nname=The build dependencies of this devel tag (%s)\nbaseurl=file://%s\nenabled=1\ngpgcheck=1\npriority=1\n' "$rel" "$d" > "$etc/yum.repos.d/omx-deps.repo"
  for k in "$keys"/*.asc; do echo "gpgkey=file://$(readlink -f "$k")"; done >> "$etc/yum.repos.d/omx-deps.repo"
else
  rm -f "$d/SHA256SUMS"
  for f in "${files[@]}"; do  # the set names a deb <name>_<version>_<suite>_<arch>.deb; apt reads its own fields
    mv "$f" "$d/$(basename "$f" | awk -F_ -v OFS=_ '{ print $1, $2, $4 }')"
  done
  (cd "$d" && dpkg-scanpackages --multiversion . /dev/null > Packages 2>/dev/null)
  echo "deb [trusted=yes] file:$d ./" > "$etc/apt/sources.list.d/omx-deps.list"
  printf 'Package: *\nPin: origin ""\nPin-Priority: 1001\n' > "$etc/apt/preferences.d/omx-deps"
  [ -n "${ETC:-}" ] || apt-get update -qq
fi
echo "deps-set: ${#files[@]} file(s) of $rel configured for $cmd $rel_a/$arch"
