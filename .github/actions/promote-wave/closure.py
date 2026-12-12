#!/usr/bin/python3 -I
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
"""The dependency CLOSURE of a promotion, and the check that the level promoted into RESOLVES (owner 2026-12-04: package
sets are derived from package dependencies, never hand lists; 2026-12-09: omx-panel 0.18.0 was promoted to staging by a
hand list, without the omx-dsp-wasm >= 0.35.1 it Requires, and staging served an uninstallable set).

  closure.py closure rpm|deb <src tree> <dst tree> <seed>...
      prints the expanded set of names, one per line (the seeds first, then every package the seeds need that the
      target does not already satisfy, at the source's version), and says on stderr what each added name is needed by.
      A seed names a package or its source package, as PROMOTE_PACKAGES does. Only OUR packages join: a Requires that no
      package of the source provides is the distribution's and is not followed.
  closure.py check rpm|deb <dst tree> [<src tree>]
      exit 1, naming each package and each missing dependency, when a package of the target Requires (Depends) a name
      that a package of ours provides (in the target or the source) and the target's own packages do not satisfy it.
      A Requires on a name no package of ours provides is the distribution's and is not judged. Read from the metadata
      the tree scripts wrote: rpm repodata/primary.xml (a view is fedora/<release>/<arch> with fedora/<release>/noarch,
      as dnf reads it), deb Packages (one index a suite).
"""
import gzip
import lzma
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

OPS = {'EQ': '=', 'LT': '<', 'GT': '>', 'LE': '<=', 'GE': '>='}


def _rpm_seg(s):
    return re.findall(r'~|\^|[0-9]+|[A-Za-z]+', s)


def rpmvercmp(a, b):
    """rpm's version comparison (~ sorts before everything, ^ after the end but before anything else)."""
    x, y = _rpm_seg(a), _rpm_seg(b)
    i = 0
    while i < len(x) or i < len(y):
        p = x[i] if i < len(x) else None
        q = y[i] if i < len(y) else None
        if p == '~' or q == '~':
            if p != '~':
                return 1
            if q != '~':
                return -1
        elif p == '^' or q == '^':
            if p is None:
                return -1
            if q is None:
                return 1
            if p != '^':
                return 1
            if q != '^':
                return -1
        elif p is None:
            return -1
        elif q is None:
            return 1
        else:
            pn, qn = p.isdigit(), q.isdigit()
            if pn != qn:
                return 1 if pn else -1
            if pn:
                p, q = int(p), int(q)
            if p != q:
                return 1 if p > q else -1
        i += 1
    return 0


def _deb_order(c):
    if c == '~':
        return -1
    if c.isdigit():
        return 0
    if c.isalpha():
        return ord(c)
    return ord(c) + 256


def debverrev(a, b):
    """dpkg's verrevcmp."""
    ia = ib = 0
    while ia < len(a) or ib < len(b):
        first = 0
        while (ia < len(a) and not a[ia].isdigit()) or (ib < len(b) and not b[ib].isdigit()):
            ac = _deb_order(a[ia]) if ia < len(a) else 0
            bc = _deb_order(b[ib]) if ib < len(b) else 0
            if ac != bc:
                return ac - bc
            ia += 1
            ib += 1
        while ia < len(a) and a[ia] == '0':
            ia += 1
        while ib < len(b) and b[ib] == '0':
            ib += 1
        while ia < len(a) and a[ia].isdigit() and ib < len(b) and b[ib].isdigit():
            if not first:
                first = ord(a[ia]) - ord(b[ib])
            ia += 1
            ib += 1
        if ia < len(a) and a[ia].isdigit():
            return 1
        if ib < len(b) and b[ib].isdigit():
            return -1
        if first:
            return first
    return 0


def cmp_evr(kind, x, y):
    """-1/0/1 of two (epoch, version, release) tuples; a release absent on either side is not compared (rpm)."""
    xe, ye = int(x[0] or 0), int(y[0] or 0)
    if xe != ye:
        return 1 if xe > ye else -1
    if kind == 'rpm':
        c = rpmvercmp(x[1], y[1])
        if c == 0 and x[2] and y[2]:
            c = rpmvercmp(x[2], y[2])
    else:
        c = debverrev(x[1], y[1])
        if c == 0:
            c = debverrev(x[2] or '', y[2] or '')
    return (c > 0) - (c < 0)


class Pkg:
    __slots__ = ('name', 'evr', 'source', 'provides', 'requires', 'home')

    def __init__(self, name, evr, source, home):
        self.name, self.evr, self.source, self.home = name, evr, source, home
        self.provides = [(name, '=', evr)]
        self.requires = []  # each: a list of alternatives (name, op, evr)

    def label(self):
        e, v, r = self.evr
        return '%s-%s%s%s' % (self.name, (e + ':') if e and e != '0' else '', v, ('-' + r) if r else '')


def dep_text(alt):
    n, op, evr = alt
    if not op:
        return n
    e, v, r = evr
    return '%s %s %s%s%s' % (n, op, (e + ':') if e and e != '0' else '', v, ('-' + r) if r else '')


def satisfies(kind, prov, alt):
    pn, pop, pevr = prov
    n, op, evr = alt
    if pn != n:
        return False
    if not op:
        return True
    if pop != '=':
        return False
    c = cmp_evr(kind, pevr, evr)
    return {'=': c == 0, '<': c < 0, '>': c > 0, '<=': c <= 0, '>=': c >= 0, '<<': c < 0, '>>': c > 0}[op]


def provided_by(kind, pkgs, alt):
    return [p for p in pkgs if any(satisfies(kind, pr, alt) for pr in p.provides)]


def _open(path):
    if path.endswith('.gz'):
        return gzip.open(path, 'rb')
    if path.endswith('.xz'):
        return lzma.open(path, 'rb')
    if path.endswith('.zst'):
        import io
        return io.BytesIO(subprocess.run(['zstd', '-dcq', path], check=True, stdout=subprocess.PIPE).stdout)
    return open(path, 'rb')


# ---- rpm: repodata/primary.xml, a view = fedora/<release>/<arch> + fedora/<release>/noarch -------------------------

def _rpm_dir(d, home):
    ns = {'r': 'http://linux.duke.edu/metadata/repo'}
    repomd = ET.parse(os.path.join(d, 'repodata', 'repomd.xml')).getroot()
    href = None
    for data in repomd.findall('r:data', ns):
        if data.get('type') == 'primary':
            href = data.find('r:location', ns).get('href')
    if not href:
        return []
    c = '{http://linux.duke.edu/metadata/common}'
    rp = '{http://linux.duke.edu/metadata/rpm}'
    out = []
    with _open(os.path.join(d, href)) as f:
        for _, el in ET.iterparse(f):
            if el.tag != c + 'package':
                continue
            v = el.find(c + 'version')
            evr = (v.get('epoch') or '0', v.get('ver'), v.get('rel'))
            fmt = el.find(c + 'format')
            src = fmt.findtext(rp + 'sourcerpm') or ''
            src = re.sub(r'-[^-]+-[^-]+\.src\.rpm$', '', src)
            p = Pkg(el.findtext(c + 'name'), evr, src, home)

            def entries(tag):
                node = fmt.find(rp + tag)
                for e in (node if node is not None else []):
                    n, fl = e.get('name'), e.get('flags')
                    ev = (e.get('epoch') or '0', e.get('ver') or '', e.get('rel'))
                    yield (n, OPS.get(fl), ev if fl else None)
            p.provides += [e for e in entries('provides') if e[0] != p.name or e[1] != '=']
            for e in entries('requires'):
                if e[0].startswith('(') or e[0].startswith('rpmlib(') or e[0].startswith('/'):
                    continue
                p.requires.append([e])
            out.append(p)
            el.clear()
    return out


def views_rpm(tree):
    dirs = {}
    for root, subs, files in os.walk(tree):
        if os.path.isfile(os.path.join(root, 'repodata', 'repomd.xml')):
            rel = os.path.relpath(root, tree)
            if os.path.basename(rel) != 'SRPMS':
                dirs[rel] = _rpm_dir(root, rel)
            subs[:] = [s for s in subs if s != 'repodata']
    groups = {}
    for rel in dirs:
        groups.setdefault(os.path.dirname(rel), {})[os.path.basename(rel)] = rel
    views = {}
    for parent, arches in groups.items():
        noarch = dirs.get(arches.get('noarch'), [])
        archs = [a for a in arches if a != 'noarch'] or ['noarch']
        for a in archs:
            views[os.path.join(parent, a)] = list(dirs[arches[a]]) + ([] if a == 'noarch' else list(noarch))
    return views


# ---- deb: Packages, one index a suite --------------------------------------------------------------------------------

def _deb_evr(s):
    s = s.strip()
    e = '0'
    if ':' in s:
        e, s = s.split(':', 1)
    r = None
    if '-' in s:
        s, r = s.rsplit('-', 1)
    return (e, s, r)


def _deb_rel(text):
    alts = []
    for a in text.split('|'):
        m = re.match(r'\s*([^\s(:]+)(?::\w+)?\s*(?:\(\s*(<<|<=|>=|>>|=|<|>)\s*([^)\s]+)\s*\))?', a)
        if m:
            alts.append((m.group(1), m.group(2), _deb_evr(m.group(3)) if m.group(2) else None))
    return alts


def views_deb(tree):
    views = {}
    for root, _, files in os.walk(tree):
        name = 'Packages' if 'Packages' in files else ('Packages.gz' if 'Packages.gz' in files else None)
        if not name:
            continue
        rel = os.path.relpath(root, tree)
        pkgs = []
        with _open(os.path.join(root, name)) as f:
            text = f.read().decode('utf-8', 'replace')
        for stanza in re.split(r'\n\s*\n', text):
            fld = {}
            for m in re.finditer(r'^([A-Za-z0-9-]+):[ \t]*(.*(?:\n[ \t].*)*)', stanza, re.M):
                fld[m.group(1)] = m.group(2)
            if 'Package' not in fld:
                continue
            src = fld.get('Source', fld['Package']).split()[0]
            p = Pkg(fld['Package'], _deb_evr(fld.get('Version', '0')), src, rel)
            for pr in filter(None, (x.strip() for x in fld.get('Provides', '').split(','))):
                for a in _deb_rel(pr):
                    p.provides.append((a[0], '=' if a[1] == '=' else None, a[2] if a[1] == '=' else None))
            for key in ('Depends', 'Pre-Depends'):
                for d in filter(None, (x.strip() for x in fld.get(key, '').split(','))):
                    alts = _deb_rel(d)
                    if alts:
                        p.requires.append(alts)
            pkgs.append(p)
        views[rel] = pkgs
    return views


def views(kind, tree):
    return (views_rpm if kind == 'rpm' else views_deb)(tree) if tree and os.path.isdir(tree) else {}


# ---- the closure and the check ---------------------------------------------------------------------------------------

def provided_names(vs):
    return {pr[0] for pkgs in vs.values() for p in pkgs for pr in p.provides}


def closure(kind, src, dst, seeds):
    sv, dv = views(kind, src), views(kind, dst)
    names = list(seeds)
    changed = True
    while changed:
        changed = False
        for view, pkgs in sv.items():
            chosen = [p for p in pkgs if p.name in names or p.source in names]
            have = chosen + dv.get(view, [])
            for p in list(chosen):
                for alts in p.requires:
                    if any(provided_by(kind, have, a) for a in alts):
                        continue
                    for a in alts:
                        cand = provided_by(kind, pkgs, a)
                        if not cand:
                            continue
                        best = cand[0]
                        for c in cand[1:]:
                            if cmp_evr(kind, c.evr, best.evr) > 0:
                                best = c
                        names.append(best.name)
                        print('closure: + %s (%s needs %s, %s)' % (best.name, p.label(), dep_text(a), best.label()), file=sys.stderr)
                        changed = True
                        break
                    if changed:
                        break
                if changed:
                    break
            if changed:
                break
    return names


def check(kind, dst, src=None):
    dv, sv = views(kind, dst), views(kind, src)
    ours = provided_names(dv) | provided_names(sv)
    src_all = [p for pkgs in sv.values() for p in pkgs]
    bad = []
    for view, pkgs in sorted(dv.items()):
        for p in pkgs:
            for alts in p.requires:
                if any(a[0] not in ours for a in alts):
                    continue  # one alternative is the distribution's: not judged
                if any(provided_by(kind, pkgs, a) for a in alts):
                    continue
                held = ''
                for a in alts:
                    c = provided_by(kind, src_all, a)
                    if c:
                        held = ' (the source holds %s, not in the target)' % c[0].label()
                        break
                bad.append('unsatisfied: %s: %s requires %s%s' % (view, p.label(), ' | '.join(dep_text(a) for a in alts), held))
    for line in sorted(set(bad)):
        print(line)
    return 1 if bad else 0


def main(argv):
    if len(argv) >= 5 and argv[1] == 'closure' and argv[2] in ('rpm', 'deb'):
        for n in dict.fromkeys(closure(argv[2], argv[3], argv[4], argv[5:])):
            print(n)
        return 0
    if len(argv) >= 4 and argv[1] == 'check' and argv[2] in ('rpm', 'deb'):
        return check(argv[2], argv[3], argv[4] if len(argv) > 4 else None)
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == '__main__':
    sys.exit(main(sys.argv))
