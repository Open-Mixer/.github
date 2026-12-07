#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The version-sites check: sites that agree print the version; a three-macro header joins; a site at another version, a
# site with no version and a missing list are each refused by name. Sabotage: the comparison removed from a copy accepts
# the disagreeing tree, red.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
chk=$here/.github/actions/version-sites/check.sh
t=$(mktemp -d)
mkdir -p "$t/p" "$t/s"
printf 'Version: 1.2.3\n' > "$t/p/a.spec"
printf '#define X_MAJOR 1\n#define X_MINOR 2\n#define X_PATCH 3\n' > "$t/p/x.h"
printf '1.2.3\n' > "$t/p/VERSION"
printf 'a.spec\t^Version:[ \\t]*([0-9.]+)$\nx.h\t^#define X_MAJOR ([0-9]+)$\t^#define X_MINOR ([0-9]+)$\t^#define X_PATCH ([0-9]+)$\nVERSION\t^([0-9.]+)$\n' > "$t/p/version-sites.txt"
[ "$(sh "$chk" "$t/p")" = 1.2.3 ] || { echo "FAIL: agreeing sites"; exit 1; }
cp -r "$t/p" "$t/q"; sed -i 's/PATCH 3/PATCH 4/' "$t/q/x.h"
if sh "$chk" "$t/q" 2>"$t/err"; then echo "FAIL: a header at 1.2.4 was accepted"; exit 1; fi
grep -q 'x.h names 1.2.4' "$t/err" || { echo "FAIL: the refusal does not name the site"; cat "$t/err"; exit 1; }
cp -r "$t/p" "$t/r"; echo none > "$t/r/VERSION"
if sh "$chk" "$t/r" 2>"$t/err"; then echo "FAIL: a site with no version was accepted"; exit 1; fi
if sh "$chk" "$t/s" 2>"$t/err"; then echo "FAIL: no list was accepted"; exit 1; fi
sed 's/\[ "\$v" != "\$want" \]/false/' "$chk" > "$t/sab.sh"
sh "$t/sab.sh" "$t/q" >/dev/null 2>&1 || true
if ! sh "$t/sab.sh" "$t/q" >/dev/null 2>&1; then echo "FAIL: the sabotaged copy still refused (the comparison is not what refuses)"; exit 1; fi
echo "version-sites: ok"
