#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Lay out Debian testing's jackd2, rebuilt for this Debian release as a backport, with the jack2 metadata fix as one
# more quilt patch (packaging/backport/make-source.sh; adjust.sh keeps the metadata store Debian's 1.9.22~dfsg-6
# dropped).
#
#   make-source.sh <dir>
#
# JACKD2_WITHOUT_PATCH=1 lays out the same source and version without the patch: the sabotage arm of
# tests/jackd2-backport.sh, which must reproduce the leak again (README.md, "Proof").
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ "${JACKD2_WITHOUT_PATCH:-}" = 1 ] && export OMX_BACKPORT_WITHOUT_PATCHES=1
exec "$here/../backport/make-source.sh" jackd2 "${1:?usage: make-source.sh <dir>}"
