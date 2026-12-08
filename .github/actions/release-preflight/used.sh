#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# used.sh <tree> <name> <version>
#
# THE ONE READER of USE (docs/release-operations.md, "Republishing a version"): has anyone used
# <version> of <name> at the level whose kind tree is <tree> (a channel checkout's rpm, staging/rpm, devel/rolling/deb, ...)?
# A use is a line of <tree>/used/<name>/<version>.tsv, written only by record-use.sh: kind, when, who, exact, evidence, tab
# separated (kind: build, promote or install). LEVEL (default the tree's path) names the level in what is printed.
#   exit 0  used: one line per use, "v<version> is used at <level>: <kind> <who> <when> <exact> (<evidence>)"
#   exit 1  unused: no record of <name> <version> (a tree with no used/ at all is unused: nothing recorded a use)
#   exit 2  NOT MEASURED, never a pass: <tree> is no directory, the record cannot be read, or a line of it is not five
#           fields of a known kind (a record that cannot name its user cannot answer for it)
# Every refusal over a used version (release-preflight, promote-wave, promote-staged, the merge door's raise check) quotes
# these lines; nothing else reads used/.
set -uo pipefail
usage='usage: used.sh <tree> <name> <version>'
tree=${1:?$usage}; name=${2:?$usage}; version=${3:?$usage}
level=${LEVEL:-$tree}
case $name/$version in */*/* | *..* | *[[:space:]]*) echo "used.sh: '$name' '$version' is no package name and version" >&2; exit 2 ;; esac
[ -d "$tree" ] || { echo "used.sh: NOT MEASURED: $tree cannot be read, so no one can say whether v$version of $name is used at $level" >&2; exit 2; }
rec=$tree/used/$name/$version.tsv
[ -e "$rec" ] || exit 1
[ -r "$rec" ] && [ -f "$rec" ] || { echo "used.sh: NOT MEASURED: $rec cannot be read" >&2; exit 2; }
out=$(awk -F'\t' -v v="$version" -v l="$level" -v r="$rec" '
    /^$/ { next }
    NF != 5 || $1 !~ /^(build|promote|install)$/ || $2 == "" || $3 == "" || $4 == "" || $5 == "" {
        printf "used.sh: NOT MEASURED: %s line %d is not <kind> <when> <who> <exact> <evidence>: %s\n", r, NR, $0 > "/dev/stderr"; bad = 1; next }
    { n++; printf "v%s is used at %s: %s %s %s %s (%s)\n", v, l, $1, $3, $2, $4, $5 }
    END { exit bad ? 2 : (n ? 0 : 1) }' "$rec")
rc=$?
[ -z "$out" ] || printf '%s\n' "$out"
exit "$rc"
