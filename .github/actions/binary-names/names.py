#!/usr/bin/python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The binary DEBs a build must produce, read from debian/control (.github#421): every Package: stanza, per architecture
# of the run's cells, kept where its Architecture: covers that architecture. An explicit list (binary-names) wins on
# every architecture and needs no control file (a bootstrap-only release builds no tree of the caller's).
#
#   names.py --control debian/control --arches '["amd64", "arm64"]' [--names 'a b*']
#
# prints, for $GITHUB_OUTPUT:
#   all=<every binary once, in control order>
#   by-arch=<JSON object: architecture -> the space-separated binaries of that architecture>
import argparse, json, sys


def stanzas(text):
    """Each paragraph of a deb822 file as {lower-case field: value}; comment lines and continuation lines are no field."""
    out, cur, last = [], {}, None
    for line in text.splitlines():
        if line.startswith("#"):
            continue
        if not line.strip():
            if cur:
                out.append(cur)
            cur, last = {}, None
            continue
        if line[0] in " \t":
            if last:
                cur[last] += "\n" + line.strip()
            continue
        key, sep, value = line.partition(":")
        if not sep:
            continue
        last = key.strip().lower()
        cur[last] = value.strip()
    if cur:
        out.append(cur)
    return out


def arch_ok(field, arch):
    """Debian architecture wildcards a binary stanza uses: any, all, linux-any, any-<cpu>, linux-<cpu>, <arch>."""
    return any(w in ("any", "all", "linux-any", arch, f"any-{arch}", f"linux-{arch}") for w in field.split())


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--control", default="debian/control")
    p.add_argument("--arches", required=True, help="a JSON array of Debian architectures; repeats are dropped")
    p.add_argument("--names", default="")
    a = p.parse_args()
    arches = json.loads(a.arches)
    if not isinstance(arches, list) or not arches or not all(isinstance(x, str) and x for x in arches):
        sys.exit(f"names.py: --arches is no non-empty JSON array of architectures: {a.arches}")
    arches = list(dict.fromkeys(arches))
    explicit = a.names.split()
    if explicit:
        by = {arch: " ".join(explicit) for arch in arches}
        every = explicit
    else:
        try:
            text = open(a.control, encoding="utf-8").read()
        except OSError as e:
            sys.exit(f"names.py: no binary-names and no {a.control} to read them from: {e.strerror}")
        bins = [(s["package"], s.get("architecture", "")) for s in stanzas(text) if "package" in s]
        if not bins:
            sys.exit(f"names.py: {a.control} declares no binary package (no Package: stanza)")
        by = {arch: " ".join(n for n, f in bins if arch_ok(f, arch)) for arch in arches}
        every = [n for n, f in bins if any(arch_ok(f, arch) for arch in arches)]
        for arch, names in by.items():
            if not names:
                sys.exit(f"names.py: {a.control} declares no binary for {arch}")
    print(f"all={' '.join(every)}")
    print(f"by-arch={json.dumps(by, separators=(',', ':'))}")


if __name__ == "__main__":
    main()
