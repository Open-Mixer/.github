#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# build-deb takes its binary packages from the caller's debian/control, never a hand-typed list (.github#421): the parser
# returns every Package: stanza whose Architecture covers the cell, the source stanza excluded; and build-deb.yml reads that
# value (control-binaries) where binary-names is empty, the build check and the install checks per architecture.
# Sabotage: a parser that stops after the first Package: stanza, or a workflow back on `binary-names || package-name`, is red.
#
#   tests/build-deb-control-binaries.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
P=${CONTROL_BINARIES:-$here/.github/actions/control-binaries/control-binaries.py}
wf=${BUILD_DEB_WORKFLOW:-$here/.github/workflows/build-deb.yml}
fx=$here/tests/fixtures/control-binaries/control
fail() { echo "FAIL: $*" >&2; exit 1; }
out=$(python3 -I "$P" "$fx" amd64 arm64)
by=$(sed -n 's/^by-arch=//p' <<< "$out")
names=$(sed -n 's/^names=//p' <<< "$out")
want_amd="omx-demo omx-demo-dev omx-demo-data omx-demo-x86 omx-demo-noarm"
want_arm="omx-demo omx-demo-dev omx-demo-data omx-demo-arm"
got_amd=$(python3 -I -c 'import json,sys; print(json.loads(sys.argv[1])["amd64"])' "$by")
got_arm=$(python3 -I -c 'import json,sys; print(json.loads(sys.argv[1])["arm64"])' "$by")
[ "$got_amd" = "$want_amd" ] || fail "amd64 is '$got_amd', not '$want_amd'"
[ "$got_arm" = "$want_arm" ] || fail "arm64 is '$got_arm', not '$want_arm'"
[ "$names" = "omx-demo omx-demo-dev omx-demo-data omx-demo-x86 omx-demo-noarm omx-demo-arm" ] || fail "union is '$names'"
echo "ok   debian/control stanzas resolved per architecture"
# the workflow reads it: no consumer falls back to the source package name while debian/control is there
# shellcheck disable=SC2016
if grep -q 'inputs.binary-names || inputs.package-name' "$wf" || grep -q 'BINARIES: ${{ inputs.binary-names }}$' "$wf"; then
  fail "build-deb.yml still reads binary-names alone or binary-names || package-name"
fi
grep -q 'actions/control-binaries@' "$wf" || fail "build-deb.yml does not call control-binaries"
n=$(grep -c "steps.control.outputs.names" "$wf"); [ "$n" -ge 3 ] || fail "preflight consumers do not read the derived names ($n)"
n=$(grep -c "needs.preflight.outputs.binaries" "$wf"); [ "$n" -ge 3 ] || fail "build/verify checks do not read the derived binaries ($n)"
echo "ok   build-deb.yml reads the derived binaries"
if [ -z "${INNER:-}" ]; then
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
  sed 's/^    pos = False$/    return False/' "$P" > "$t/p.py"
  if INNER=1 CONTROL_BINARIES=$t/p.py bash "$0" >/dev/null 2>&1; then fail "sabotage: a parser matching nothing passes"; fi
  echo "ok   sabotage: a broken parser is red"
fi
