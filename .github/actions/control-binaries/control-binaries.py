#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The binary packages a debian/control declares, per architecture (.github#421): every `Package:` stanza whose
# `Architecture:` covers the architecture (any, all, linux-any, any-<arch>, linux-<arch>, <arch>; a `!<arch>` entry
# excludes it). The source stanza has no Package: and is skipped. Nothing types the list by hand.
#
#   control-binaries.py <debian/control> <arch>...    prints  names=<union>  and  by-arch=<json arch -> "a b c">
import json
import sys


def stanzas(text):
    cur, last = {}, None
    for line in text.splitlines() + [""]:
        if not line.strip():
            if cur:
                yield cur
            cur, last = {}, None
        elif line.startswith("#"):
            continue
        elif line[0] in " \t":
            if last:
                cur[last] += " " + line.strip()
        elif ":" in line:
            last, _, v = line.partition(":")
            last = last.strip().lower()
            cur[last] = v.strip()


def covers(archs, arch):
    pos = False
    for a in archs.split():
        if a.startswith("!"):
            if a[1:] in (arch, "linux-" + arch):
                return False
        elif a in ("any", "all", "linux-any", arch, "any-" + arch, "linux-" + arch):
            pos = True
    return pos


def binaries(text, arch):
    return [s["package"] for s in stanzas(text) if "package" in s and covers(s.get("architecture", "any"), arch)]


def main(argv):
    if len(argv) < 3:
        sys.exit("usage: control-binaries.py <debian/control> <arch>...")
    text = open(argv[1]).read()
    by = {a: binaries(text, a) for a in argv[2:]}
    names = []
    for a in argv[2:]:
        names += [n for n in by[a] if n not in names]
    print("names=" + " ".join(names))
    print("by-arch=" + json.dumps({a: " ".join(v) for a, v in by.items()}))


if __name__ == "__main__":
    main(sys.argv)
