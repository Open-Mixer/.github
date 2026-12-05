#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Git history is the changelog: no file is kept by hand. Everything a user sees is made from the commit
# subjects between the previous tag and the release.
#
#   changelog.sh summary [-C <tree>] [-s auto|spec|deb|md|<path>] [<ref>]  the release notes: <ref>'s top changelog entry
#   changelog.sh rpm   [-C <tree>] [<ref>] <version-release>  the body of the spec's %changelog (one entry)
#   changelog.sh deb   [-C <tree>] [<ref>]                   rewrite debian/changelog's top entry from git
#
# The release notes are a short human summary, never a commit list (owner ruling 2026-12-03, #394): summary prints each
# bullet of the top entry of the changelog the tree carries (the spec's %changelog, debian/changelog or CHANGELOG.md;
# -s auto takes the first the tree has, a spec only when its %changelog holds an entry) as one plain paragraph, and refuses an entry that holds no bullet or more than
# MAX_BULLETS, the same bound the version-raise tool holds a changelog entry to (owner ruling 2026-12-03).
#
# <ref> is a tag or HEAD (default HEAD). The range is <previous tag>..<ref>, merge commits left out; with no
# previous tag it is all of <ref>'s history. The tree needs its tags and history (fetch-depth: 0).
# The author of generated entries is $CHANGELOG_AUTHOR, Pau Aliagas by default.
set -euo pipefail

author=${CHANGELOG_AUTHOR:-Pau Aliagas <linuxnow@gmail.com>}
# the declared bound of a release summary, in bullets (the bound a version raise holds a changelog entry to)
MAX_BULLETS=10
die() { echo "changelog: $*" >&2; exit 1; }
command -v python3 >/dev/null || die "python3 is required (it drops the generated lines) and is not installed"

cmd=${1:-}
[ -n "$cmd" ] || die "usage: changelog.sh summary|rpm|deb [-C <tree>] [-s <source>] [<ref>] ..."
shift
tree=.
source=auto
while getopts C:s: opt; do
    case $opt in
        C) tree=$OPTARG ;;
        s) source=$OPTARG ;;
        *) exit 2 ;;
    esac
done
shift $((OPTIND - 1))
git() { command git -c safe.directory="$(readlink -f "$tree")" -C "$tree" "$@"; }

if [ "$cmd" = summary ]; then
    # read from the commit <ref> names (the tag), never the working tree: a build rewrites the changelog in place
    sref=${1:-HEAD}
    git rev-parse --verify -q "$sref^{commit}" >/dev/null || die "$sref is not a commit of $tree"
    exec python3 -I - "$(readlink -f "$tree")" "$source" "$MAX_BULLETS" "$sref" <<'PY'
import os, re, subprocess, sys

tree, source, bound, ref = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]


def git(*args):
    r = subprocess.run(["git", "-c", "safe.directory=" + tree, "-C", tree] + list(args), capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None


files = set((git("ls-tree", "-r", "--name-only", "-z", ref) or "").split("\0")) - {""}


def die(msg):
    sys.exit("changelog: summary: " + msg)


def spec_in():
    specs = sorted(f for f in files if f.startswith("packaging/") and f.count("/") == 1 and f.endswith(".spec"))
    return specs[0] if len(specs) == 1 else None


def kind_of(path):
    if path.endswith(".spec"):
        return "spec"
    if path.endswith(".md"):
        return "md"
    return "deb" if os.path.basename(path) == "changelog" else None


named = {"spec": spec_in(), "deb": "debian/changelog", "md": "CHANGELOG.md"}
def has_entry(p):
    """a spec counts only when its %changelog holds an entry: one kept as the bare heading the build fills is skipped"""
    if not p.endswith(".spec"):
        return True
    text = git("show", "%s:%s" % (ref, p)) or ""
    return re.search(r"(?ms)^%changelog\s*$.*?^\* ", text) is not None


if source == "auto":
    path = next((p for p in (named["spec"], named["deb"], named["md"]) if p and p in files and has_entry(p)), None)
    if not path:
        die("%s at %s has no changelog to take the release summary from: no packaging/<name>.spec, debian/changelog "
            "or CHANGELOG.md" % (tree, ref))
elif source in named:
    path = named[source]
    if not path or path not in files:
        die("%s at %s has no %s changelog" % (tree, ref, source))
else:
    path = source
    if path not in files:
        die("%s is not a file of %s at %s" % (path, tree, ref))
kind = kind_of(path)
if not kind:
    die("%s is neither a spec, a debian/changelog nor a .md" % path)
lines = (git("show", "%s:%s" % (ref, path)) or "").splitlines()

# the top entry's lines
entry = []
if kind == "spec":
    at = next((i for i, l in enumerate(lines) if re.match(r"%changelog\s*$", l)), None)
    if at is None:
        die("%s has no %%changelog section" % path)
    rest = lines[at + 1:]
    start = next((i for i, l in enumerate(rest) if l.startswith("* ")), None)
    if start is not None:
        for l in rest[start + 1:]:
            if l.startswith("* "):
                break
            entry.append(l)
    bullet, cont = re.compile(r"- (.*)"), re.compile(r"\s+(\S.*)")
elif kind == "deb":
    for l in lines[1:]:
        if l.startswith(" -- ") or (l and not l[0].isspace()):
            break
        entry.append(l)
    bullet, cont = re.compile(r"  \* (.*)"), re.compile(r"    \s*(\S.*)")
else:
    start = next((i for i, l in enumerate(lines) if l.startswith("## ")), None)
    if start is not None:
        for l in lines[start + 1:]:
            if l.startswith("## ") or l.startswith("# "):
                break
            entry.append(l)
    bullet, cont = re.compile(r"[-*] (.*)"), re.compile(r"\s+(\S.*)")

paras = []
for l in entry:
    m = bullet.match(l)
    if m:
        paras.append(m.group(1).strip())
        continue
    m = cont.match(l)
    if m and paras and l.strip():
        paras[-1] += " " + m.group(1).strip()
paras = [p for p in paras if p]
if not paras:
    die("the top entry of %s holds no bullet: a release says in a few plain sentences what it is for "
        "(write the entry as a few bullets with the version raise)" % path)
if len(paras) > bound:
    die("the top entry of %s holds %d bullets, over the bound of %d: release notes are a short summary of what the "
        "release is for and what a user notices, never the change list (rewrite the entry as at most %d --note "
        "bullets)" % (path, len(paras), bound, bound))
print("\n\n".join(paras))
print("release summary: %d bullets from the top entry of %s at %s" % (len(paras), path, ref), file=sys.stderr)
PY
fi

ref=${1:-HEAD}
git rev-parse --verify -q "$ref^{commit}" >/dev/null || die "$ref is not a commit of $tree"

subjects() {
    local prev
    prev=$(git describe --tags --abbrev=0 --match 'v[0-9]*' "$ref^" 2>/dev/null || true)
    git log --no-merges --format='%s' "${prev:+$prev..}$ref" | drop_by_patterns
}

# Defence in depth: a generated line the message patterns name never reaches the notes or a changelog. The patterns
# are read as data from ../commit-message-check/commit-message-patterns.json (COMMIT_MESSAGE_PATTERNS names another).
# An unreadable list stops the release: a filter that cannot judge is never a pass.
patterns=${COMMIT_MESSAGE_PATTERNS:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../commit-message-check/commit-message-patterns.json}
drop_by_patterns() {
    python3 -I -c '
import json, re, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        rx = [re.compile(m["pattern"], re.I | re.M) for m in json.load(f)["markers"]]
except Exception as e:
    sys.exit("changelog: cannot read the message patterns %s: %s" % (sys.argv[1], e))
dropped = 0
for line in sys.stdin.read().splitlines():
    if any(r.search(line) for r in rx):
        dropped += 1
    else:
        print(line)
print("release notes: %d lines dropped by the message patterns" % dropped, file=sys.stderr)
' "$patterns"
}

case $cmd in
    notes) die "notes (a list of commit subjects) is gone: the release notes are the summary (#394)" ;;
    rpm)
        vr=${2:?usage: changelog.sh rpm [-C <tree>] <ref> <version-release>}
        date=$(LC_ALL=C TZ=UTC git log -1 --format=%cd --date=format-local:'%a %b %d %Y' "$ref")
        printf '* %s %s - %s\n' "$date" "$author" "$vr"
        # a macro in a subject would be expanded by rpm
        subjects | sed -e 's/%/%%/g' -e 's/^/- /'
        printf '\n'
        ;;
    deb)
        file=$tree/debian/changelog
        [ -f "$file" ] || die "$tree has no debian/changelog"
        head=$(head -n 1 "$file")
        case $head in *' ('*') '*';'*) ;; *) die "debian/changelog does not open with an entry" ;; esac
        date=$(LC_ALL=C TZ=UTC git log -1 --format=%cd --date=format-local:'%a, %d %b %Y %H:%M:%S +0000' "$ref")
        # one bullet per subject; a folded subject continues under it
        body=$(subjects | while IFS= read -r s; do
            printf '%s\n' "$s" | fold -s -w 74 | sed -e 's/[[:space:]]*$//' -e '1s/^/  * /' -e '2,$s/^/    /'
        done)
        [ -n "$body" ] || body="  * $(git log -1 --format=%s "$ref")"
        { printf '%s\n\n%s\n\n -- %s  %s\n' "$head" "$body" "$author" "$date"; } > "$file"
        ;;
    *) die "unknown command $cmd" ;;
esac
