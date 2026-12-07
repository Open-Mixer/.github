#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# record-built.sh <tree> <commit> <name> <package file>...
#
# A merge to devel stages the REAL package, whose name holds no commit (.github#289). This records which commit built it:
# <tree>/built/<name>/<version>.commit holds the full commit, one line, for every version among the packages (rpm
# %{VERSION}; deb Version without epoch or revision). <name> is the caller's package-name, the ONE key both kinds write
# and every reader reads (release-preflight, devel-bump-check, promote-staged): never the spec's Name or the deb Source,
# which differ (plugin-db-qualification: rpm Name plugin-qualification-records, deb Source plugin-db-qualification). The
# kind stays in the path through <tree> (staging/rpm, staging/deb): each kind publishes in a run of its own.
# publish-tree.sh of publish-rpms and publish-debs runs it with BUILT_COMMIT and BUILT_NAME set.
# A version is published as many build numbers as it is republished (
# docs/release-operations.md, "Republishing a version"): each is recorded in <tree>/built/<name>/<version>-<n>.commit,
# <n> the rpm Release's leading integer or the deb revision (a native deb is build 1), and <version>.commit stays the
# NEWEST build number's commit, which every reader that exists reads unchanged. A record that names another commit under
# the same build number is refused, naming it: a build number is built once. A <version>.commit written before the
# build numbers (no <version>-<n>.commit beside it) is build 1's.
set -euo pipefail
usage='usage: record-built.sh <tree> <commit> <name> <package file>...'
tree=${1:?$usage}; commit=${2:?$usage}; name=${3:?$usage}
shift 3
case $name in */* | . | .. | *[[:space:]]*) echo "refused: '$name' is not a package name" >&2; exit 1 ;; esac
[[ $commit =~ ^[0-9a-f]{40}$ ]] || { echo "refused: '$commit' is not a full 40-character commit: the real build's record names the commit itself" >&2; exit 1; }
declare -A seen=()
for f in "$@"; do
    case $f in
        *.rpm) IFS=' ' read -r ver n < <(rpm -qp --nosignature --qf '%{VERSION} %{RELEASE}\n' "$f" 2>/dev/null) || ver=
               n=${n%%[!0-9]*} ;;
        *.deb) ver=$(dpkg-deb -f "$f" Version); ver=${ver#*:}; n=1
               case $ver in *-*) n=${ver##*-}; n=${n%%[!0-9]*}; ver=${ver%-*} ;; esac ;;
        *) continue ;;
    esac
    [ -n "$ver" ] || { echo "refused: $f names no version" >&2; exit 1; }
    [ -n "$n" ] || { echo "refused: $f names no build number (its release does not start with one)" >&2; exit 1; }
    seen[$ver-$n]=1
done
for vn in "${!seen[@]}"; do
    ver=${vn%-*} n=${vn##*-}
    dir=$tree/built/$name rec=$tree/built/$name/$vn.commit newest=$tree/built/$name/$ver.commit
    held=
    if [ -f "$rec" ]; then held=$(cat "$rec")
    elif [ "$n" = 1 ] && [ -f "$newest" ] && ! compgen -G "$dir/$ver-[0-9]*.commit" > /dev/null; then held=$(cat "$newest")
    fi
    if [ -n "$held" ]; then
        [ "$held" = "$commit" ] || { echo "refused ${rec#"$tree"/}: build $n of $ver is recorded as built by $held, and this run is $commit: a build number is built once" >&2; exit 1; }
    else
        mkdir -p "$dir"
        printf '%s\n' "$commit" > "$rec"
        echo "recorded ${rec#"$tree"/}: built by $commit"
    fi
    # the newest build number's commit, read by every reader of <version>.commit
    top=$n
    for r in "$dir/$ver"-[0-9]*.commit; do
        [ -f "$r" ] || continue
        k=${r##*/"$ver"-}; k=${k%.commit}
        [[ $k =~ ^[0-9]+$ ]] && [ "$k" -gt "$top" ] && top=$k
    done
    if [ "$top" = "$n" ] && [ "$(cat "$newest" 2>/dev/null)" != "$commit" ]; then
        printf '%s\n' "$commit" > "$newest"
        echo "recorded ${newest#"$tree"/}: build $n, the newest, built by $commit"
    fi
done
