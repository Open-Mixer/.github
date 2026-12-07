#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The one change to Debian's jackd2 packaging: Build-Depends on libdb-dev again.
#
#   adjust.sh <source dir>       prints the changelog line for it
#
# Debian's 1.9.22~dfsg-6 dropped libdb-dev (#1119202: Berkeley DB is leaving Debian), and jack2's build then has no
# metadata store at all: jack_set_property and jack_get_property fail. Zynthian reads and watches JACK metadata
# (zynautoconnect: UMPEndpointName, the property-change callback), and the metadata fix this package carries exists
# for that store. The stable release still has libdb5.3, so the backport keeps it.
set -euo pipefail
control=${1:?usage: adjust.sh <source dir>}/debian/control
grep -q '^ libdb-dev,' "$control" && { echo "Build-Depends on libdb-dev (Debian's own control has it)"; exit 0; }
sed -i 's/^ libasound2-dev \[linux-any\],$/&\n libdb-dev,/' "$control"
grep -q '^ libdb-dev,' "$control" || { echo "adjust.sh: no ' libasound2-dev [linux-any],' line to add libdb-dev after" >&2; exit 1; }
echo "debian/control: Build-Depends on libdb-dev again, for the JACK metadata store (dropped in 1.9.22~dfsg-6, #1119202)"
