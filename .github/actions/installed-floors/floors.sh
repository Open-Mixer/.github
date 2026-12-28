#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# floors.sh <package>...: for each rpm name, the floor packaging/deps.txt of ROOT declares against the version installed.
#
#   ROOT          the repository (default: the current directory)
#   RENDER        deps-render's render.sh (default: the one beside this action)
#   INSTALLED_CMD a command that prints the installed version of the name it is given, or nothing when it is not
#                 installed (default: rpm, else dpkg-query; the tests set it)
#
# The floor is the row of the name, else the row of the name without -devel (a development package is built from the
# package its row names, at the same version). A name with neither is refused: a check no floor stands behind is none.
# Versions compare as upstream versions: an epoch before ':' and a release after '-' or '~' are dropped, then sort -V.
# Exit 0 when every package holds its floor; 1 after one `needs <name> >= <floor>, found <version>` line per failure.
set -uo pipefail
here=$(dirname "$(readlink -f "$0")")
root=${ROOT:-.}
render=${RENDER:-$here/../deps-render/render.sh}
[ $# -gt 0 ] || { echo "installed-floors: no package named" >&2; exit 2; }

installed() { # <name>: the installed version, empty when none
  if [ -n "${INSTALLED_CMD:-}" ]; then "$INSTALLED_CMD" "$1"; return; fi
  if command -v rpm >/dev/null 2>&1; then rpm -q --qf '%{VERSION}\n' "$1" 2>/dev/null | grep -v 'not installed' | sort -V | tail -n 1
  else dpkg-query -W -f '${Version}\n' "$1" 2>/dev/null | tail -n 1; fi
}
upstream() { local v=${1#*:}; v=${v%%[-~]*}; printf '%s\n' "$v"; }

bad=0
for name in "$@"; do
  floor=$("$render" --floor "$name" "$root" 2>/dev/null) || floor=$("$render" --floor "${name%-devel}" "$root" 2>/dev/null) || {
    echo "::error::installed-floors: $root/packaging/deps.txt has no row for $name, so no floor to hold it to" >&2; bad=1; continue; }
  have=$(installed "$name")
  if [ -z "$have" ]; then echo "::error::needs $name >= $floor, found none"; bad=1; continue; fi
  up=$(upstream "$have")
  if [ "$(printf '%s\n%s\n' "$floor" "$up" | sort -V | head -n 1)" != "$floor" ]; then
    echo "::error::needs $name >= $floor, found $up"; bad=1
  else echo "$name $up holds its floor $floor"; fi
done
exit $bad
