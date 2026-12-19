#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# A spec whose Release does not read omx_build builds -1 again at every rebuild (plugin-hostd-protocol, 2026-12-09).
# release-reads-build.sh passes the one form that reads it (aligned or not) and refuses "1%{?dist}", a fixed number
# and a missing Release; build-rpm.sh and the pull request step of build-rpm.yml both call it.
# Sabotage: a judge that always exits 0 turns every refusing arm red; the wired-in checks fail if either caller drops it.
#
#   tests/release-reads-build.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
J=$here/.github/actions/release-reads-build/release-reads-build.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
spec() { printf 'Name: x\nVersion: 1\n%s\nSummary: x\n' "$1" > "$work/x.spec"; }
for ok in 'Release: %{?omx_build}%{!?omx_build:1}%{?dist}' 'Release:        %{?omx_build}%{!?omx_build:1}%{?dist}'; do
  spec "$ok"; bash "$J" "$work/x.spec" 2>/dev/null || fail "refused the reading form: $ok"
done
for bad in 'Release: 1%{?dist}' 'Release:        1%{?dist}' 'Release: 2026112803%{?dist}' 'Summary2: y'; do
  spec "$bad"; ! bash "$J" "$work/x.spec" 2>/dev/null || fail "passed: $bad"
done
grep -q 'release-reads-build' "$here/.github/workflows/build-rpm.yml" || fail "build-rpm.yml does not run the pull request check"
grep -q 'release-reads-build' "$here/.github/actions/build-rpm/build-rpm.sh" || fail "build-rpm.sh does not ask the judge"
echo "release-reads-build.sh: all arms ok"
