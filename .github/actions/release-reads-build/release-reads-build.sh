#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# release-reads-build.sh <spec>: exit 0 when the spec's Release reads the build number the release workflow gives it,
# else 1 with one line naming the fix. The one Release form that reads it is a declared site, edited once per
# repository; the literal "<n>%{?dist}" form is the spec before that edit, and builds -1 again however high the build
# number goes. build-rpm.sh calls this at release time, the pull request check calls it before a merge.
set -euo pipefail
spec=${1:?usage: release-reads-build.sh <spec>}
macro='%{?omx_build}%{!?omx_build:1}%{?dist}'
grep -qxF "Release: $macro" <(sed 's/^Release: */Release: /' "$spec") && exit 0
echo "the spec's Release does not read the build number (Release: $macro, a one-time edit of $spec): a rebuild would be -1 again" >&2
exit 1
