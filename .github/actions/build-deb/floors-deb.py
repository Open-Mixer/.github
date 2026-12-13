#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
"""Generated lower-layer floors for debs (owner ruling 2026-11-26, .github#312), the twin of build-rpm/floors.sh.

    floors-deb.py apply-deb <deb>...       every bare name in a BUILT package's Depends/Pre-Depends (DEBIAN/control) that
                                           is an OpenMixer package becomes "<name> (>= <its upstream version>)": the
                                           installed version, or, for a runtime-only dependency the build root does
                                           not install, the newest an openmixer.org source serves (dpkg's order; owner
                                           ruling 2026-12-03, .github#399);
                                           each .deb is unpacked, floored and packed again in place. The source tree's
                                           debian/control is never touched, so a repository's own no-typed-floors test,
                                           which runs inside the build, still reads its bare names
                                           A package with nothing to floor is left as dpkg-buildpackage wrote it.
    floors-deb.py restamp <changes>        the sizes and md5/sha1/sha256 sums of every file a .changes lists, and of the
                                           .debs its .buildinfo lists, rewritten from the files beside it (a repacked .deb
                                           changed them; both files are unsigned at this point, -uc -us)
    floors-deb.py apply <debian/control>   the same on a control file (the tests' entry; build-deb.sh uses apply-deb)
    floors-deb.py check <deb>...           fails, naming each, a built package depending on an OpenMixer package
                                           (installed or served) with no version

An OpenMixer package is one whose installed version apt took from an openmixer.org source, or that was installed from a
local file (the contract-bootstrap siblings: no source but /var/lib/dpkg/status). The floor is the upstream version: a
staged sibling's +git/~git suffix and a Debian revision are dropped, so the floor still holds once the real version is
the channel's. An alternative (a | b), a versioned name, a substvar (${...}) and an architecture-qualified name are left
as they are. The source stanza (Build-Depends) is never touched. Exit 0 done, 1 a check found one, 2 usage.
A name not installed at all is ours when an openmixer.org source serves it; a name installed from Debian is not, whatever
our channel also serves. FLOORS_DPKG_QUERY, FLOORS_APT_CACHE, FLOORS_DPKG_DEB, FLOORS_DPKG name the tools (tests).
"""
import os
import re
import subprocess
import sys

DPKG_QUERY = os.environ.get('FLOORS_DPKG_QUERY', 'dpkg-query')
APT_CACHE = os.environ.get('FLOORS_APT_CACHE', 'apt-cache')
DPKG_DEB = os.environ.get('FLOORS_DPKG_DEB', 'dpkg-deb')
DPKG = os.environ.get('FLOORS_DPKG', 'dpkg')
PLAIN = re.compile(r'^[a-z0-9][a-z0-9.+-]+$')
FIELDS = ('Depends', 'Pre-Depends')


def run(*args):
    r = subprocess.run(args, capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else ''


def installed_sources(policy):
    """The sources apt-cache policy lists under the installed version (the line marked ***)."""
    out, on = [], False
    for line in policy.splitlines():
        if line.startswith(' *** '):
            on = True
        elif re.match(r'^ {5}\S', line):
            on = False
        elif on and re.match(r'^ {8}-?\d+ ', line):
            out.append(line.split(None, 1)[1].strip())
    return out


def upstream(version):
    """The floor's form of a version: the staged +git/~git suffix and the Debian revision dropped."""
    up = re.split(r'[+~]git', version)[0]
    return up.rsplit('-', 1)[0] if '-' in up else up


def served_versions(policy):
    """Every version apt-cache policy's version table lists with an openmixer.org source."""
    out, cur = [], None
    for line in policy.splitlines():
        m = re.match(r'^ (?:\*\*\*| {3}) (\S+) -?\d+$', line)
        if m:
            cur = m.group(1)
        elif cur and re.match(r'^ {8}-?\d+ ', line) and 'openmixer.org' in line and cur not in out:
            out.append(cur)
    return out


def newest(versions):
    """The highest by dpkg's own order (dpkg --compare-versions: the one comparator, never a string sort)."""
    best = None
    for v in versions:
        if best is None or subprocess.run([DPKG, '--compare-versions', v, 'gt', best]).returncode == 0:
            best = v
    return best


def ours(name, cache={}):
    """The upstream version of an installed OpenMixer package; for a name not installed at all, of the newest version
    an openmixer.org source serves; else None."""
    if name in cache:
        return cache[name]
    v = run(DPKG_QUERY, '-W', '-f=${Status} ${Version}\n', name).strip()
    got = None
    if v.startswith('install ok installed '):
        inst = v.split()[-1]
        sources = installed_sources(run(APT_CACHE, 'policy', name))
        if any('openmixer.org' in src for src in sources) or sources == ['/var/lib/dpkg/status']:
            got = upstream(inst)
    elif not v:
        top = newest(served_versions(run(APT_CACHE, 'policy', name)))
        got = upstream(top) if top else None
    cache[name] = got
    return got


def floor_field(value, sep=',\n '):
    out, n = [], 0
    for dep in value.split(','):
        d = dep.strip()
        if not d:
            continue
        if '|' not in d and '(' not in d and '$' not in d and ':' not in d and PLAIN.match(d):
            v = ours(d)
            if v:
                print(f'floor: {d} (>= {v}) (installed in the build root, else the newest its openmixer sources serve)')
                out.append(f'{d} (>= {v})')
                n += 1
                continue
        out.append(d)
    return sep.join(out), n


def apply(path, sep=',\n ', say=print):
    text = open(path, encoding='utf-8').read()
    stanzas = re.split(r'\n\s*\n', text.strip('\n'))
    total = 0
    for i, st in enumerate(stanzas):
        if not re.search(r'(?m)^Package:', st):
            continue   # the source stanza
        lines, out, j = st.split('\n'), [], 0
        while j < len(lines):
            m = re.match(r'^(' + '|'.join(FIELDS) + r'):(.*)$', lines[j])
            if not m:
                out.append(lines[j]); j += 1; continue
            value, j = m.group(2), j + 1
            while j < len(lines) and lines[j][:1] in (' ', '\t'):
                value += ' ' + lines[j].strip(); j += 1
            new, n = floor_field(value, sep)
            total += n
            out.append(f'{m.group(1)}: {new}')
        stanzas[i] = '\n'.join(out)
    open(path, 'w', encoding='utf-8').write('\n\n'.join(stanzas) + '\n')
    say(f'floors: {total} generated in {path}')
    return total


def apply_deb(debs):
    import shutil
    import tempfile
    for deb in debs:
        work = tempfile.mkdtemp()
        try:
            root = os.path.join(work, 'root')
            subprocess.run([DPKG_DEB, '-R', deb, root], check=True)
            n = apply(os.path.join(root, 'DEBIAN', 'control'), sep=', ', say=lambda m: print(f'{os.path.basename(deb)}: {m}'))
            if n:
                subprocess.run([DPKG_DEB, '--root-owner-group', '-b', root, deb], check=True, stdout=subprocess.DEVNULL)
        finally:
            shutil.rmtree(work, ignore_errors=True)
    return 0


def _sums(path):
    import hashlib
    data = open(path, 'rb').read()
    return {'md5': hashlib.md5(data).hexdigest(), 'sha1': hashlib.sha1(data).hexdigest(),
            'sha256': hashlib.sha256(data).hexdigest(), 'size': str(len(data))}


SUM_FIELDS = {'Files': 'md5', 'Checksums-Md5': 'md5', 'Checksums-Sha1': 'sha1', 'Checksums-Sha256': 'sha256'}


def _restamp_file(path):
    """Rewrite the checksum lines of a .changes or .buildinfo from the files beside it; returns the names it touched."""
    d = os.path.dirname(os.path.abspath(path))
    lines, out, field, touched = open(path, encoding='utf-8').read().split('\n'), [], None, set()
    for line in lines:
        m = re.match(r'^([A-Za-z0-9-]+):', line)
        if m:
            field = m.group(1)
        elif field in SUM_FIELDS and line.startswith(' ') and line.strip():
            parts = line.split()
            name = parts[-1]
            f = os.path.join(d, name)
            if os.path.exists(f):
                s = _sums(f)
                parts[0], parts[1] = s[SUM_FIELDS[field]], s['size']
                line = ' ' + ' '.join(parts)
                touched.add(name)
        out.append(line)
    open(path, 'w', encoding='utf-8').write('\n'.join(out))
    return touched


def restamp(paths):
    """each of <paths> is one .changes: a parent directory holds one per architecture built there"""
    for changes in paths:
        d = os.path.dirname(os.path.abspath(changes))
        text = open(changes, encoding='utf-8').read()
        for name in sorted(set(re.findall(r'(\S+\.buildinfo)\s*$', text, re.M))):
            b = os.path.join(d, name)
            if os.path.exists(b):
                print(f'restamped {name}: {len(_restamp_file(b))} file(s)')
        print(f'restamped {os.path.basename(changes)}: {len(_restamp_file(changes))} file(s)')
    return 0


def check(debs):
    bad = 0
    for deb in debs:
        for field in FIELDS:
            value = run(DPKG_DEB, '-f', deb, field)
            for dep in value.replace('\n', ' ').split(','):
                d = dep.strip()
                if d and PLAIN.match(d) and ours(d):
                    print(f'{os.path.basename(deb)} {field} {d} with no version: an OpenMixer package of a lower layer '
                          f'needs its generated floor (.github#312)')
                    bad = 1
    return bad


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == 'apply':
        apply(sys.argv[2])
        sys.exit(0)
    if len(sys.argv) >= 3 and sys.argv[1] == 'apply-deb':
        sys.exit(apply_deb(sys.argv[2:]))
    if len(sys.argv) >= 3 and sys.argv[1] == 'restamp':
        sys.exit(restamp(sys.argv[2:]))
    if len(sys.argv) >= 3 and sys.argv[1] == 'check':
        sys.exit(check(sys.argv[2:]))
    print('usage: floors-deb.py apply-deb <deb>... | restamp <changes> | apply <debian/control> | check <deb>...',
          file=sys.stderr)
    sys.exit(2)
