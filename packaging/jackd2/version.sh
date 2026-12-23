#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# jackd2_version <Debian version> <N>: the version of our jackd2 rebuild of that Debian version for Debian <N>.
#
# Every Debian rebuild of ours is <Debian version>+deb<N>u0omx1 (packaging/backport/make-source.sh writes the same form):
# above the build it replaces and below Debian's first stable update of the same version (<Debian version>+deb<N>u1), so
# a Debian security update is never hidden. jackd2 shipped once as <Debian version>+omx1, which sorts above this form: that
# build is withdrawn, and a machine that has it moves by one explicit downgrade (apt install jackd2=<version>), never by
# an epoch or a higher Debian revision.
# PRE: dpkg is installed (dpkg --compare-versions). POST: prints the version, exit 0; exit 1, named, when it does not sort
# above Debian's own build or not below Debian's first stable update of it.

jackd2_version() {
    local debian=${1:?jackd2_version <Debian version> <N>} n=${2:?jackd2_version <Debian version> <N>}
    [[ $debian == *-* ]] || { echo "jackd2_version: $debian has no Debian revision" >&2; return 1; }
    [[ $n =~ ^[0-9]+$ ]] || { echo "jackd2_version: Debian release number $n is not a number" >&2; return 1; }
    local ours=$debian${JACKD2_MARK:-+deb${n}u0omx1} update=$debian+deb${n}u1
    dpkg --compare-versions "$ours" gt "$debian" ||
        { echo "jackd2_version: $ours does not sort above Debian's $debian" >&2; return 1; }
    dpkg --compare-versions "$ours" lt "$update" ||
        { echo "jackd2_version: $ours does not sort below Debian's first stable update $update" >&2; return 1; }
    echo "$ours"
}
