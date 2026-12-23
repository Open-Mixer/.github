#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Lay out the release's own invada-studio-plugins-lv2, rebuilt with the libmvec link fix as one more quilt patch
# (packaging/backport/make-source.sh; README.md says why).
#
#   make-source.sh <dir>
#
# INVADA_WITHOUT_PATCH=1 lays out the same source and version without the patch: the sabotage arm of
# tests/invada-studio-plugins-lv2-backport.sh, whose check must fail again (README.md, "Proof").
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ "${INVADA_WITHOUT_PATCH:-}" = 1 ] && export OMX_BACKPORT_WITHOUT_PATCHES=1
exec "$here/../backport/make-source.sh" invada-studio-plugins-lv2 "${1:?usage: make-source.sh <dir>}"
