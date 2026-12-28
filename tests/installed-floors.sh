#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# installed-floors refuses a sibling installed below its floor in one line naming both versions, before a build runs
# (plugin-hostd#203: a fuzz job on a devel tag installed protocol 0.27.1 where 0.29.0 was needed and clang failed on a
# missing macro; plugin-qualification's pack job, omx-clap-contract 0.42.2 where 0.43.0 was needed). Offline: the
# installed version comes from INSTALLED_CMD, the floors from a deps.txt of this test.
# Proves:
#   - a package at its floor, above it, and above it with an epoch and a release, passes;
#   - a package below its floor fails with `needs <name> >= <floor>, found <version>` and exit 1, and a version compared
#     as numbers (0.9.0 is below 0.29.0, 0.100.0 is above 0.29.0), never as text;
#   - a package not installed fails with `found none`;
#   - a -devel package with no row of its own is held to the row of the package it is built from;
#   - a name with no row at all is refused by name;
#   - every failing name is reported in one run, and the passing one is not.
# Sabotage: a floors.sh whose comparison always passes goes red on the first FAIL below.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
script=${INSTALLED_FLOORS:-$here/.github/actions/installed-floors/floors.sh}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0
no() { echo "FAIL $*"; fail=1; }
yes() { echo "ok   $*"; }
mkdir -p "$t/root/packaging"
printf '%s\n' '# rpm deb floor' 'plugin-hostd-protocol libplugin-hostd-protocol0 0.29.0' 'omx-clap-contract omx-clap-contract 0.43.0' > "$t/root/packaging/deps.txt"
cat > "$t/installed" <<'SH'
#!/bin/bash
# the versions the test's container has installed
case $1 in
  plugin-hostd-protocol) echo "${PROTO:-}" ;;
  plugin-hostd-protocol-devel) echo "${PROTO:-}" ;;
  omx-clap-contract) echo "${CLAP:-}" ;;
esac
SH
chmod +x "$t/installed"
run() { ROOT="$t/root" INSTALLED_CMD="$t/installed" RENDER="$here/.github/actions/deps-render/render.sh" "$script" "$@" 2>&1; }

for v in 0.29.0 0.30.1 0.100.0 1:0.29.0-3.fc45; do
  out=$(PROTO=$v run plugin-hostd-protocol) && yes "$v holds the floor 0.29.0" || no "$v refused: $out"
done
for v in 0.27.1 0.9.0 0.28.9; do
  if out=$(PROTO=$v run plugin-hostd-protocol-devel); then no "$v passed the floor 0.29.0 of the -devel package"
  else [ "$out" = "::error::needs plugin-hostd-protocol-devel >= 0.29.0, found $v" ] && yes "$v: $out" || no "$v: wrong words: $out"; fi
done
if out=$(PROTO= run plugin-hostd-protocol); then no "a missing package passed"
else [ "$out" = "::error::needs plugin-hostd-protocol >= 0.29.0, found none" ] && yes "missing: $out" || no "missing: wrong words: $out"; fi
if out=$(run no-such-package); then no "a name with no row passed"
else grep -q "no row for no-such-package" <<<"$out" && yes "no row: refused by name" || no "no row: $out"; fi
out=$(PROTO=0.27.1 CLAP=0.42.2 run plugin-hostd-protocol omx-clap-contract) && no "two failures passed" ||
  { [ "$(grep -c '^::error::needs' <<<"$out")" = 2 ] && yes "both failures reported" || no "both failures: $out"; }
out=$(PROTO=0.29.0 CLAP=0.42.2 run plugin-hostd-protocol omx-clap-contract) && no "one failure passed" ||
  { [ "$(grep -c '^::error::needs' <<<"$out")" = 1 ] && grep -q '^plugin-hostd-protocol 0.29.0 holds' <<<"$out" && yes "only the failing one is reported" || no "one failure: $out"; }
exit $fail
