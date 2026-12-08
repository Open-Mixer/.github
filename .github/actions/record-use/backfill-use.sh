#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# backfill-use.sh <channel checkout> production
# backfill-use.sh <channel checkout> staging <evidence>     ("<name> <version>" lines on stdin)
#
# The one-time backfill of USE (docs/release-operations.md, "Republishing a version"), through
# record-use.sh, the one writer, as kind promote, who catch-up:
#   production: every version the channel root serves today is used (its fleet runs it): one line for every package and
#               version of <kind>/cells.tsv and for every <kind>/built/<name>/<version>.commit, both kinds, so the
#               binary names and the package-name keys both answer;
#   staging:    only the versions a done wave's promote-proof.txt names, given on stdin by the caller that read the proofs
#               (the operations tools), each with <evidence>, the proof's path;
#   devel:      nothing, ever (refused by name): devel is always republishable.
# A version with no line after the backfill is unused by construction. Running it again adds nothing (record-use.sh
# keeps one line per kind, who and exact). RECORD_WHEN is passed through.
set -euo pipefail
usage='usage: backfill-use.sh <channel checkout> production | staging <evidence>'
ch=${1:?$usage}; level=${2:?$usage}
here=$(dirname "$(readlink -f "$0")")
[ -d "$ch" ] || { echo "backfill-use: no channel checkout at $ch" >&2; exit 1; }
n=0
case $level in
    production)
        for kind in rpm deb; do
            [ -d "$ch/$kind" ] || continue
            while IFS=$'\t' read -r name ver; do
                "$here/record-use.sh" "$ch/$kind" "$name" "$ver" promote catch-up "$name-$ver ($kind, production)" \
                    "backfill: $kind served at production" > /dev/null
                n=$((n + 1))
            done < <({ [ ! -f "$ch/$kind/cells.tsv" ] || awk -F'\t' '!/^#/ && $1 != "" && $2 != "" { print $1 "\t" $2 }' "$ch/$kind/cells.tsv"
                       [ ! -d "$ch/$kind/built" ] || (cd "$ch/$kind/built" && find . -mindepth 2 -maxdepth 2 -name '*.commit' |
                           sed -E 's|^\./([^/]+)/(.*)\.commit$|\1\t\2|' | grep -Ev -- '-[0-9]+$' || true); } | LC_ALL=C sort -u)
        done ;;
    staging)
        ev=${3:?$usage}
        while read -r name ver kind; do
            [ -n "$name" ] || continue
            for k in ${kind:-rpm deb}; do
                [ -d "$ch/staging/$k" ] || continue
                "$here/record-use.sh" "$ch/staging/$k" "$name" "$ver" promote catch-up "$name-$ver ($k, staging)" "$ev" > /dev/null
                n=$((n + 1))
            done
        done ;;
    devel*) echo "backfill-use: refused: devel is always republishable, and no devel use is ever recorded as a freeze" >&2; exit 1 ;;
    *) echo "$usage" >&2; exit 2 ;;
esac
echo "backfill-use: $n use(s) of $level recorded or held already"
