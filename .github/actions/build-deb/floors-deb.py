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
                                           Recommends is floored as Depends is, and each floor there brings a Breaks
                                           on "<name> (<< <the same version>)": apt installs a package beside an older
                                           one it only recommends, whatever the floor says, and the Breaks is what moves
                                           the old one up. A version typed in ./debian/control that is older than the
                                           generated floor is raised to it, and said; a newer one stays
    floors-deb.py restamp <changes>        the sizes and md5/sha1/sha256 sums of every file a .changes lists, and of the
                                           .debs its .buildinfo lists, rewritten from the files beside it (a repacked .deb
                                           changed them; both files are unsigned at this point, -uc -us)
    floors-deb.py apply <debian/control>   the same on a control file (the tests' entry; build-deb.sh uses apply-deb)
    floors-deb.py check <deb>...           fails, naming each, a built package depending on an OpenMixer package
                                           (installed or served) with no version, or recommending one with a floor and
                                           no Breaks on what is below it

An OpenMixer package is one whose installed version apt took from an openmixer.org source, or that was installed from a
local file (the contract-bootstrap siblings: no source but /var/lib/dpkg/status). The floor is the upstream version: a
staged sibling's +git/~git suffix and a Debian revision are dropped, so the floor still holds once the real version is
the channel's. An alternative (a | b), a versioned name, a substvar (${...}) and an architecture-qualified name are left
as they are. The source stanza (Build-Depends) is never touched. A recommended package built beside it gets that build's
version. RELEASE-SET-MARK: one released in the same set as this package, that no source serves for this architecture yet,
has its version in the release set's list, read as build-rpm/floors.sh reads it ("<package> <version>" a line; the file
FLOORS_RELEASE_SET names, else /var/local/openmixer.org-deps/RELEASE-SET), and last: installed or served wins.
One of ours (its name says so) that no openmixer.org or freereac.github.io source serves and that list does not name has no
version to write: apply REFUSES it by name, and a bare FreeREAC one (libreac*, reac-*, freereac-*) in Depends as well; one with a typed version passes. ../floors-bare.txt names those recommended bare on purpose. Any other name nobody serves is left bare, and said.
Exit 0 done, 1 a check found one or apply could not find a version, 2 usage or a release set that cannot be read.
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
SET = os.environ.get('FLOORS_RELEASE_SET') or '/var/local/openmixer.org-deps/RELEASE-SET'
PLAIN = re.compile(r'^[a-z0-9][a-z0-9.+-]+$')
FIELDS = ('Depends', 'Pre-Depends')
VERSIONED = re.compile(r'^([a-z0-9][a-z0-9.+-]+) \(>= ([^)$]+)\)$')
# a name only this project gives a package: nobody serving it is an unread index or a release not made yet
HOUSE = re.compile(r'^(lib|node-|python3-)?(openmixer|omx|plugin-hostd|plugin-qualification|plugin-qualify|plugin-db)([0-9-]|$)')
# REAC-MARK: a name only FreeREAC gives a package. Its channel is a second one a build has to add, so a build without it met the
# bare name as a stranger's and wrote no floor at all: refused in Depends too
REAC = re.compile(r'^(libreac([0-9-]|$)|reac-|freereac(-|$))')
BARE = {line.split()[0] for line in open(os.path.join(os.path.dirname(os.path.realpath(__file__)), '..', 'floors-bare.txt'),
                                         encoding='utf-8') if line.strip() and not line.startswith('#')}


# a source under a version in apt-cache policy's table: the priority is right-aligned, so a pin at 1001 stands one column to the left
SOURCE = re.compile(r'(?m)^ {6,10}-?\d+ (.*\S)')
# the channels of the house: ours and FreeREAC's (add-openmixer, release-package freereac-release, adds the second beside the first)
CHANNEL_HOSTS = ('openmixer.org', 'freereac.github.io')


def ours_source(src):
    return any(h in src for h in CHANNEL_HOSTS)


class Unresolved(Exception):
    """A dependency of ours whose floor cannot be written; the text names it."""


def read_set():
    """The release set's list as {package: version}. POST: every line of it is "<package> <version>", each package once, and
    a file FLOORS_RELEASE_SET names is there; else exit 2 with the line. No list at the default place is an empty one."""
    if not os.path.isfile(SET):
        if os.environ.get('FLOORS_RELEASE_SET'):
            sys.exit(_unread(f'the release set {SET} (FLOORS_RELEASE_SET) is not there'))
        return {}
    out = {}
    for line in open(SET, encoding='utf-8').read().splitlines():
        if not line.strip() or line.strip().startswith('#'):
            continue
        if not (m := re.fullmatch(r'\s*([A-Za-z0-9][A-Za-z0-9._+-]*)\s+([0-9][A-Za-z0-9.~^+]*)\s*', line)):
            sys.exit(_unread(f'not "<package> <version>" in the release set: {line}'))
        if m.group(1) in out:
            sys.exit(_unread(f'the release set lists {m.group(1)} twice'))
        out[m.group(1)] = m.group(2)
    return out


def _unread(why):
    print(f'floors: {why}', file=sys.stderr)
    return 2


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
        elif on and (m := SOURCE.match(line)):
            out.append(m.group(1))
    return out


def upstream(version):
    """The floor's form of a version: the staged +git/~git suffix and the Debian revision dropped."""
    up = re.split(r'[+~]git', version)[0]
    return up.rsplit('-', 1)[0] if '-' in up else up


def served_versions(policy):
    """Every version apt-cache policy's version table lists with an openmixer.org or freereac.github.io source."""
    out, cur = [], None
    for line in policy.splitlines():
        m = re.match(r'^ (?:\*\*\*| {3}) (\S+) -?\d+$', line)
        if m:
            cur = m.group(1)
        elif cur and SOURCE.match(line) and ours_source(line) and cur not in out:
            out.append(cur)
    return out


def newest(versions):
    """The highest by dpkg's own order (dpkg --compare-versions: the one comparator, never a string sort)."""
    best = None
    for v in versions:
        if best is None or subprocess.run([DPKG, '--compare-versions', v, 'gt', best]).returncode == 0:
            best = v
    return best


LISTED = {}      # the release set's list, read by main
FROM_SET = set()  # the names whose floor came from it


def ours(name, cache={}):
    """The upstream version of an installed OpenMixer package; for a name not installed at all, of the newest version
    an openmixer.org source serves, or, when no source at all serves it, the release set lists; else None."""
    if name in cache:
        return cache[name]
    v = run(DPKG_QUERY, '-W', '-f=${Status} ${Version}\n', name).strip()
    got = None
    if v.startswith('install ok installed '):
        inst = v.split()[-1]
        sources = installed_sources(run(APT_CACHE, 'policy', name))
        if any(ours_source(src) for src in sources) or sources == ['/var/lib/dpkg/status']:
            got = upstream(inst)
    elif not v:
        top = newest(served_versions(run(APT_CACHE, 'policy', name)))
        got = upstream(top) if top else None
        if not got and name in LISTED and not served_by_others(name):
            got = LISTED[name]
            FROM_SET.add(name)
    cache[name] = got
    return got


def older(a, b):
    return subprocess.run([DPKG, '--compare-versions', b, 'gt', a]).returncode == 0


def floor_field(value, sep=',\n ', field='Depends', own=None, typed=()):
    """<value> with its floors, how many were written, and for Recommends the Breaks that belong to them.
    <own> maps the packages built beside this one to their versions; <typed> holds the (name, version) pairs the tree's
    own debian/control types: only those are compared, never a version dpkg-shlibdeps found."""
    out, n, breaks, weak = [], 0, [], field == 'Recommends'
    own = own or {}
    for dep in value.split(','):
        d = dep.strip()
        if not d:
            continue
        m = VERSIONED.match(d)
        if m and m.group(1) not in own and (weak or (m.group(1), m.group(2)) in typed):
            name, was = m.groups()
            v = ours(name)
            if v and older(was, v):
                print(f'floor: {field} {name} (>= {v}) (typed as {was}, older than the set this is built against: raised)')
                d, n = f'{name} (>= {v})', n + 1
            elif v:
                v = was
            if v and weak:
                breaks.append(f'{name} (<< {v})')
        elif '|' not in d and '(' not in d and '$' not in d and ':' not in d and PLAIN.match(d):
            if weak and d in BARE:
                print(f'floor: none for {field} {d}: bare on purpose (floors-bare.txt)')
                out.append(d)
                continue
            v = own.get(d) if weak else None
            v = v or ours(d)
            if v:
                why = 'from the release set: not served for this architecture yet' if d in FROM_SET and d not in own else \
                    'installed in the build root, else the newest its openmixer sources serve'
                print(f'floor: {d} (>= {v}) ({why})')
                out.append(f'{d} (>= {v})')
                if weak:
                    breaks.append(f'{d} (<< {v})')
                n += 1
                continue
            if (weak or REAC.match(d) and d not in own) and not run(DPKG_QUERY, '-W', '-f=${Status} ${Version}\n', d).startswith('install ok installed '):
                if (HOUSE.match(d) or REAC.match(d)) and not served_by_others(d):
                    raise Unresolved(f'{field} {d}: no openmixer.org or freereac.github.io source of this build serves it and the release set does not list it, so its floor cannot be written')
                print(f'floor: none for {field} {d}: not a package of ours')
        out.append(d)
    return sep.join(out), n, breaks


def served_by_others(name):
    """whether any source at all serves <name>: Debian's own package of that name"""
    return any(src != '/var/lib/dpkg/status' for src in SOURCE.findall(run(APT_CACHE, 'policy', name)))


def typed_versions(control):
    """the (name, version) pairs of every "name (>= version)" a debian/control types, none when there is no such file"""
    if not os.path.exists(control):
        return set()
    text = '\n'.join(line for line in open(control, encoding='utf-8').read().split('\n') if not line.startswith('#'))
    return set(re.findall(r'([a-z0-9][a-z0-9.+-]+)(?::\w+)? \(>= ([^)$]+)\)', text))


def apply(path, sep=',\n ', say=print, own=None, typed=()):
    text = open(path, encoding='utf-8').read()
    stanzas = re.split(r'\n\s*\n', text.strip('\n'))
    total = 0
    for i, st in enumerate(stanzas):
        if not re.search(r'(?m)^Package:', st):
            continue   # the source stanza
        lines, out, j, breaks, at = st.split('\n'), [], 0, [], None
        while j < len(lines):
            m = re.match(r'^(' + '|'.join(FIELDS + ('Recommends', 'Breaks')) + r'):(.*)$', lines[j])
            if not m:
                out.append(lines[j]); j += 1; continue
            first, value, j = j, m.group(2), j + 1
            while j < len(lines) and lines[j][:1] in (' ', '\t'):
                value += ' ' + lines[j].strip(); j += 1
            if m.group(1) == 'Breaks':   # written again only when a floor adds to it
                at = (len(out), value, j - first)
                out += lines[first:j]
                continue
            new, n, more = floor_field(value, sep, m.group(1), own, typed)
            total += n
            breaks += more
            out.append(f'{m.group(1)}: {new}')
            if more and at is None:
                at = (len(out), '', 0)
        if breaks:
            have = [d.strip() for d in at[1].split(',') if d.strip()]
            out[at[0]:at[0] + at[2]] = ['Breaks: ' + sep.join(have + [b for b in breaks if b not in have])]
        stanzas[i] = '\n'.join(out)
    open(path, 'w', encoding='utf-8').write('\n\n'.join(stanzas) + '\n')
    say(f'floors: {total} generated in {path}')
    return total


def apply_deb(debs):
    import shutil
    import tempfile
    own = dict(run(DPKG_DEB, '-W', '--showformat=${Package} ${Version}\n', deb).split() for deb in debs)
    typed = typed_versions('debian/control')
    for deb in debs:
        work = tempfile.mkdtemp()
        try:
            root = os.path.join(work, 'root')
            subprocess.run([DPKG_DEB, '-R', deb, root], check=True)
            n = apply(os.path.join(root, 'DEBIAN', 'control'), sep=', ',
                      say=lambda m: print(f'{os.path.basename(deb)}: {m}'), own=own, typed=typed)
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
    own = {run(DPKG_DEB, '-f', deb, 'Package').strip() for deb in debs}
    for deb in debs:
        for field in FIELDS:
            value = run(DPKG_DEB, '-f', deb, field)
            for dep in value.replace('\n', ' ').split(','):
                d = dep.strip()
                if d and PLAIN.match(d) and ours(d):
                    print(f'{os.path.basename(deb)} {field} {d} with no version: an OpenMixer package of a lower layer '
                          f'needs its generated floor (.github#312)')
                    bad = 1
        breaks = {d.strip() for d in run(DPKG_DEB, '-f', deb, 'Breaks').replace('\n', ' ').split(',')}
        for dep in run(DPKG_DEB, '-f', deb, 'Recommends').replace('\n', ' ').split(','):
            d = dep.strip()
            m = VERSIONED.match(d)
            if PLAIN.match(d) and d not in BARE and ours(d):
                print(f'{os.path.basename(deb)} Recommends {d} with no version: an OpenMixer package of a lower layer '
                      f'needs its generated floor (.github#312)')
                bad = 1
            elif m and m.group(1) not in own and ours(m.group(1)) and f'{m.group(1)} (<< {m.group(2)})' not in breaks:
                print(f'{os.path.basename(deb)} recommends {d} and does not break an older one: apt would leave the old '
                      f'package beside it')
                bad = 1
    return bad


if __name__ == '__main__':
    if len(sys.argv) >= 3 and sys.argv[1] in ('apply', 'apply-deb', 'check'):
        LISTED.update(read_set())
    if len(sys.argv) == 3 and sys.argv[1] == 'apply':
        try:
            apply(sys.argv[2])
        except Unresolved as e:
            sys.exit(f'floors: {e}')
        sys.exit(0)
    if len(sys.argv) >= 3 and sys.argv[1] == 'apply-deb':
        try:
            sys.exit(apply_deb(sys.argv[2:]))
        except Unresolved as e:
            sys.exit(f'floors: {e}')
    if len(sys.argv) >= 3 and sys.argv[1] == 'restamp':
        sys.exit(restamp(sys.argv[2:]))
    if len(sys.argv) >= 3 and sys.argv[1] == 'check':
        sys.exit(check(sys.argv[2:]))
    print('usage: floors-deb.py apply-deb <deb>... | restamp <changes> | apply <debian/control> | check <deb>...',
          file=sys.stderr)
    sys.exit(2)
