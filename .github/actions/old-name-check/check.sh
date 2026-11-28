#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# old-name-check check.sh [ROOT [PATHSPEC...]] | --added BASE ROOT [PATHSPEC...] | --caller ROOT [PATHSPEC...] | --self-test
#
# The organisation is Open-Mixer and the product OpenMixer. A document a user or a developer reads names neither by
# the organisation's former name, and links to neither the former organisation on GitHub nor its former Pages site.
# Three patterns, read from every line of every document:
#
#   - the former name as a word, spelled as the name is spelled (capital F, capital M);
#   - a GitHub address under the former organisation (github.com/<former>/..., github.com:<former>/...), any case;
#   - the former Pages host (<former>.github.io), any case.
#
# A document is a README, a markdown, reStructuredText or AsciiDoc file, any file under a docs/, doc/ or man/ folder,
# a man page (name.N, name.N.in), debian/control, and an RPM spec above its %changelog; PATHSPEC adds more (a site's
# pages and catalogs), and an exclude pathspec (:!path) takes a path out, for a tree that holds copies of another
# repository's documents which that repository's own run reads. A changelog (CHANGELOG*, NEWS*, debian/changelog, a spec's %changelog) is history and is not
# read. The former name in lower case inside an identifier (a package scope, a plugin id, a runner label, a key file)
# is code, not prose, and passes: renaming an identifier is a code change of its own, never this check's.
#
# An issue cited under the former organisation is never rewritten to the same number under Open-Mixer: the Open-Mixer
# repositories are new repositories, not the former ones renamed, and the same number names another issue there
# (omx-dsp#41 is the bandwidth-to-Q law in the former repository and a curve family in the new one). A document states
# the fact instead of the citation.
#
# WHOLE OR ADDED. ROOT reads every document of the tree. --added BASE ROOT reads only the lines HEAD adds to BASE (a
# diff with renames found, so a record moved whole adds no line; a line rewritten is added text), with the same
# documents, history and pathspecs. --caller ROOT is the action's run: it asks private-refs-check's own lookup (one live
# GET with the run's token) whether the repository is private and carries the topic stays-private. Such a repository
# keeps the record of how work went, which names the former organisation as it was then and is never rewritten, so
# there only the added lines are read, against OLD_NAME_PR_BASE (a pull request's base), else OLD_NAME_PUSH_BEFORE (the
# tip a push replaced), else HEAD's parent, else the empty tree (a first commit: every line is new); a shallow checkout
# fetches the base from origin. Every other repository, public ones above all, is read whole. A lookup it cannot read, a
# base that is not a commit name or that origin does not give, is refused (exit 2), never a pass.
set -euo pipefail

OLD=Free
OLD="${OLD}Mixer"
NAME="(^|[^A-Za-z0-9_])${OLD}([^A-Za-z0-9_]|$)"
ADDRESS="github\.com[:/]${OLD,,}/|${OLD,,}\.github\.io"
DOCUMENT='(^|/)README[^/]*$|\.(md|markdown|rst|adoc|asciidoc)$|(^|/)(docs|doc|man)/|\.[1-8](\.in)?$|(^|/)debian/control$|\.spec$'
HISTORY='(^|/)(CHANGELOG|NEWS|HISTORY)[^/]*$|(^|/)debian/changelog$'

check() { # <root> [pathspec...]
  local root=$1 bad=0 path n
  shift
  local files extra='' spec include=() exclude=()
  for spec in "$@"; do case $spec in ':!'* | ':(exclude)'*) exclude+=("$spec") ;; *) include+=("$spec") ;; esac; done
  files=$(git -c safe.directory="$root" -C "$root" ls-files -- . "${exclude[@]}") || { echo "old-name-check: git lists no file" >&2; return 1; }
  [ -n "$files" ] || { echo "old-name-check: git lists no file" >&2; return 1; }
  if [ "${#include[@]}" -gt 0 ]; then extra=$(git -c safe.directory="$root" -C "$root" ls-files -- "${include[@]}" "${exclude[@]}"); fi
  n=0
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    [[ $path =~ $HISTORY ]] && continue
    [ -f "$root/$path" ] && [ ! -L "$root/$path" ] || continue
    grep -I -q . "$root/$path" 2>/dev/null || continue # binary or empty: no prose
    n=$((n + 1))
    if [[ $path == *.spec ]]; then
      hits=$(NAME="$NAME" ADDRESS="$ADDRESS" awk '/^%changelog/ {exit} { if ($0 ~ ENVIRON["NAME"] || tolower($0) ~ ENVIRON["ADDRESS"]) printf "%d:%s\n", NR, $0 }' "$root/$path")
    else
      hits=$( { grep -n -E -- "$NAME" "$root/$path" || true; grep -n -i -E -- "$ADDRESS" "$root/$path" || true; } | sort -t: -k1,1n -u)
    fi
    if [ -n "$hits" ]; then
      while IFS= read -r h; do echo "old-name-check: $path:$h" >&2; done <<<"$hits"
      bad=1
    fi
  done < <({ grep -E -- "$DOCUMENT" <<<"$files" || true; [ -z "$extra" ] || printf '%s\n' "$extra"; } | sort -u)
  [ "$n" -gt 0 ] || { echo "old-name-check: no document to read" >&2; return 1; }
  [ "$bad" = 0 ] || { echo "old-name-check: a document names the former organisation; write Open-Mixer (the organisation) or OpenMixer (the product), and link github.com/Open-Mixer" >&2; return 1; }
  echo "old-name-check: $n documents, none names the former organisation"
}

EMPTY=4b825dc642cb6eb9a060e54bf8d69288fbee4904 # the empty tree: against it every line of HEAD is added
refused() { echo "old-name-check: REFUSED: $*" >&2; return 2; }

added() { # <base> <root> [pathspec...]: the lines of documents that HEAD adds to <base>
  [ "$#" -ge 2 ] && [ -n "$1" ] || { refused "--added needs a base commit and a root"; return; }
  local tmp rc=0; tmp=$(mktemp -d)
  added_in "$tmp" "$@" || rc=$?
  rm -rf "$tmp"; return "$rc"
}

added_in() { # <scratch> <base> <root> [pathspec...]
  local tmp=$1 base=$2 root=$3 spec include=() exclude=() names extra='' path n=0 cl hits diffbase
  shift 3
  local G=(git -c safe.directory="$root" -c core.quotePath=false -C "$root")
  for spec in "$@"; do case $spec in ':!'* | ':(exclude)'*) exclude+=("$spec") ;; *) include+=("$spec") ;; esac; done
  if [ "$base" != "$EMPTY" ] && ! "${G[@]}" cat-file -e "$base^{commit}" 2>/dev/null; then
    refused "the base $base is not a commit of $root, so what the change adds cannot be read"; return
  fi
  diffbase=$base # the base the change is read against
  names=$("${G[@]}" diff --no-ext-diff -M --name-only --diff-filter=d "$diffbase" HEAD -- . "${exclude[@]}") || { refused "git cannot diff $base and HEAD"; return; }
  if [ "${#include[@]}" -gt 0 ]; then
    extra=$("${G[@]}" diff --no-ext-diff -M --name-only --diff-filter=d "$diffbase" HEAD -- "${include[@]}" "${exclude[@]}") || { refused "git cannot diff $base and HEAD"; return; }
  fi
  : > "$tmp/docs"; : > "$tmp/specs"
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    [[ $path =~ $HISTORY ]] && continue
    printf '%s\n' "$path" >> "$tmp/docs"; n=$((n + 1))
    if [[ $path == *.spec ]]; then
      cl=$("${G[@]}" show "HEAD:$path" | grep -n -m1 '^%changelog' | cut -d: -f1 || true)
      [ -z "$cl" ] || printf '%s\t%s\n' "$path" "$cl" >> "$tmp/specs"
    fi
  done < <({ grep -E -- "$DOCUMENT" <<<"$names" || true; [ -z "$extra" ] || printf '%s\n' "$extra"; } | sort -u)
  if [ "$n" = 0 ]; then echo "old-name-check: the change since ${base:0:12} touches no document"; return 0; fi
  "${G[@]}" diff --no-ext-diff --no-textconv --no-color -M --unified=0 "$diffbase" HEAD -- . "${exclude[@]}" > "$tmp/diff" || { refused "git cannot diff $base and HEAD"; return; }
  # every added line of a document, with its line number in HEAD; a spec's lines from its %changelog on are history
  hits=$(NAME="$NAME" ADDRESS="$ADDRESS" awk -v docs="$tmp/docs" -v specs="$tmp/specs" '
    BEGIN { while ((getline l < docs) > 0) doc[l] = 1; while ((getline l < specs) > 0) { split(l, a, "\t"); cl[a[1]] = a[2] + 0 } }
    /^diff --git / { hdr = 1; path = ""; next }
    hdr && /^\+\+\+ / { p = substr($0, 5); if (p == "/dev/null") path = ""; else { sub(/^b\//, "", p); path = p }; next }
    hdr && !/^@@/ { next }
    /^@@/ { hdr = 0; split($0, h, " "); s = h[3]; sub(/^\+/, "", s); split(s, c, ","); ln = c[1] + 0; next }
    /^\+/ {
      if ((path in doc) && !((path in cl) && ln >= cl[path])) {
        t = substr($0, 2); if (t ~ ENVIRON["NAME"] || tolower(t) ~ ENVIRON["ADDRESS"]) printf "%s:%d:%s\n", path, ln, t
      }
      ln++
    }' "$tmp/diff")
  if [ -n "$hits" ]; then
    while IFS= read -r h; do echo "old-name-check: $h" >&2; done <<<"$hits"
    echo "old-name-check: a line this change adds names the former organisation; write Open-Mixer (the organisation) or OpenMixer (the product), and link github.com/Open-Mixer" >&2
    return 1
  fi
  echo "old-name-check: $n documents changed since ${base:0:12}, no line added to them names the former organisation"
}

event_base() { # <root>: the commit a private record's change is read against, fetched when a shallow checkout lacks it:
  # a pull request's base, else the tip a push replaced, else HEAD's parent, else (a first commit) the empty tree
  local root=$1 b=${OLD_NAME_PR_BASE:-} head shallow
  local G=(git -c safe.directory="$root" -C "$root")
  if [ -z "$b" ] && [ -n "${OLD_NAME_PUSH_BEFORE:-}" ] && ! [[ $OLD_NAME_PUSH_BEFORE =~ ^0+$ ]]; then b=$OLD_NAME_PUSH_BEFORE; fi
  shallow=$("${G[@]}" rev-parse --is-shallow-repository) || { refused "git cannot read $root"; return; }
  if [ -n "$b" ]; then
    [[ $b =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] || { refused "the base '$b' is not a commit name"; return; }
    if ! "${G[@]}" cat-file -e "$b^{commit}" 2>/dev/null && [ "$shallow" = true ]; then
      "${G[@]}" fetch -q --no-tags --depth=1 origin "$b" >&2 || true
    fi
    "${G[@]}" cat-file -e "$b^{commit}" 2>/dev/null || { refused "the base $b is not in $root and origin gave none"; return; }
    echo "$b"; return 0
  fi
  head=$("${G[@]}" rev-parse HEAD) || { refused "git reads no HEAD in $root"; return; }
  if ! "${G[@]}" rev-parse -q --verify "HEAD^1^{commit}" >/dev/null && [ "$shallow" = true ]; then
    "${G[@]}" fetch -q --no-tags --depth=2 origin "$head" >&2 || true
  fi
  if "${G[@]}" rev-parse -q --verify "HEAD^1^{commit}"; then return 0; fi
  # no parent: a first commit, unless HEAD is the shallow edge, whose parent is only not here
  if grep -qx "$head" "$root/$("${G[@]}" rev-parse --git-path shallow)" 2>/dev/null; then
    refused "the parent of $head is not in $root and origin gave none"; return
  fi
  echo "$EMPTY"
}

caller() { # <root> [pathspec...]: the caller's run; which rule applies is read live, as private-refs-check reads it
  local root=$1 out rc=0 verdict base; shift
  out=$(bash "$(dirname "${BASH_SOURCE[0]}")/../private-refs-check/check.sh" --applies "$root") || rc=$?
  [ -z "$out" ] || printf '%s\n' "$out"
  if [ "$rc" != 0 ]; then refused "whether $root is a private record of history is not known (the lookup above), so nothing was read"; return; fi
  verdict=${out##*$'\n'}
  if [ "$verdict" != 'applies: no' ]; then # the route
    check "$root" "$@"; return
  fi
  base=$(event_base "$root") || return 2
  echo "old-name-check: a private repository with the topic stays-private keeps its record of history: only the lines added since ${base:0:12} are read"
  added "$base" "$root" "$@"
}

if [ "${1:-}" = --self-test ]; then
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT; fail=0
  tree() { # a clean tree, plus each <path>=<line> given
    rm -rf "$t/r"; git init -q "$t/r"; mkdir -p "$t/r/docs" "$t/r/src"
    printf '# Guide\n\nOpenMixer, from Open-Mixer: https://github.com/Open-Mixer/omx-dsp\n' > "$t/r/README.md"
    echo 'int main(void) { return 0; }' > "$t/r/src/main.c"
    local a p; for a in "$@"; do p=${a%%=*}; mkdir -p "$t/r/$(dirname "$p")"; printf '%s\n' "${a#*=}" >> "$t/r/$p"; done
    git -C "$t/r" add -A
  }
  run() { local what=$1 want=$2; shift 2; local spec=(); while [ "$#" -gt 0 ] && [ "$1" != -- ]; do spec+=("$1"); shift; done; [ "${1:-}" = -- ] && shift
    tree "${spec[@]}"
    if check "$t/r" "$@" >/dev/null 2>&1; then got=green; else got=red; fi
    if [ "$got" = "$want" ]; then echo "ok   $what"; else echo "FAIL $what (wanted $want, got $got)"; fail=1; fi
  }
  run "a tree that names Open-Mixer and OpenMixer is green" green
  run "the former name in a README is red" red "README.md=the ${OLD} console"
  run "the former name in a guide is red" red "docs/guide.md=from ${OLD}/omx-dsp#41"
  run "a link to the former organisation is red, any case" red "docs/a.md=see https://github.com/${OLD,,}/omx-dsp"
  run "the former Pages host is red" red "doc/install.txt=https://${OLD,,}.github.io/rpm"
  run "a man page is read" red "man/omx.1=.SH ${OLD}"
  run "debian/control is read" red "debian/control=Description: the ${OLD} library"
  run "a spec above its %changelog is read" red "pkg/x.spec=%description" "pkg/x.spec=the ${OLD} library"
  run "a spec's %changelog is history" green "pkg/x.spec=%changelog" "pkg/x.spec=- ${OLD}/.github checks"
  run "a CHANGELOG is history" green "CHANGELOG.md=- the ${OLD} name"
  run "debian/changelog is history" green "debian/changelog=  * ${OLD}/.github workflow"
  run "an identifier in lower case passes" green "docs/b.md=\`@${OLD,,}/core\`, org.${OLD,,}.comp, arc-${OLD,,}, RPM-GPG-KEY-${OLD,,}"
  run "a word that only contains the name passes" green "docs/c.md=${OLD}s and Un${OLD}"
  run "code is not a document" green "src/x.c=/* ${OLD} */"
  run "a pathspec adds a site's pages" red "app/pages/index.v""ue=<p>${OLD}</p>" -- app/pages
  run "without the pathspec a site page is not read" green "app/pages/index.v""ue=<p>${OLD}</p>"
  run "an exclude pathspec takes a copied tree out" green "content/projects/x/README.md=the ${OLD} name" -- ':!content/projects'
  run "an exclude takes out only what it names" red "content/projects/x/README.md=ok" "docs/d.md=${OLD}" -- ':!content/projects'
  # A PRIVATE RECORD OF HISTORY. A repository that is private and carries the topic stays-private keeps the record of
  # how work went, and that record names the former organisation as it was then; it is never rewritten. There only the
  # lines a change ADDS are read: no new old-name text enters, the history stays. Every other repository is read whole.
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid \
    GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
  me=${BASH_SOURCE[0]}
  hist() { # the tree a private repository keeps, its record naming the former organisation, committed; then one change
    tree "records/first-audit.md=the ${OLD} console, see github.com/${OLD,,}/x" \
      "pkg/x.spec=%description" "pkg/x.spec=the OpenMixer library" "pkg/x.spec=%changelog" "pkg/x.spec=- the ${OLD} era"
    git -C "$t/r" commit -q -m base; base=$(git -C "$t/r" rev-parse HEAD)
    local a p; for a in "$@"; do p=${a%%=*}; mkdir -p "$t/r/$(dirname "$p")"; printf '%s\n' "${a#*=}" >> "$t/r/$p"; done
    git -C "$t/r" add -A; git -C "$t/r" commit -q --allow-empty -m change
  }
  verdict() { # <what> <want green|red|refused> <command...>
    local what=$1 want=$2 rc=0 got; shift 2
    "$@" >/dev/null 2>&1 || rc=$?
    case $rc in 0) got=green ;; 1) got=red ;; 2) got=refused ;; *) got="exit $rc" ;; esac
    if [ "$got" = "$want" ]; then echo "ok   $what"; else echo "FAIL $what (wanted $want, got $got)"; fail=1; fi
  }
  hist "docs/new.md=OpenMixer, from Open-Mixer"
  verdict "public: the whole tree is read, the record's former name is red" red bash "$me" "$t/r"
  verdict "added lines: a record of history and a clean change is green" green bash "$me" --added "$base" "$t/r"
  hist "docs/new.md=the ${OLD} console"
  verdict "added lines: a change that adds the former name is red" red bash "$me" --added "$base" "$t/r"
  hist "notes/plan.md=see https://${OLD,,}.github.io/rpm"
  verdict "added lines: a change that adds the former Pages host is red" red bash "$me" --added "$base" "$t/r"
  hist "records/second-audit.md=moved from github.com/${OLD}/omx-dsp"
  verdict "added lines: a new record that names the former organisation is red" red bash "$me" --added "$base" "$t/r"
  hist
  sed -i "s/the ${OLD} console/the ${OLD} console, read again/" "$t/r/records/first-audit.md"; git -C "$t/r" commit -q -am rewrite
  verdict "added lines: a history line the change rewrites is added text, red" red bash "$me" --added "$base" "$t/r"
  hist "pkg/x.spec=- another ${OLD} entry"
  verdict "added lines: a line added under a spec's %changelog is history" green bash "$me" --added "$base" "$t/r"
  hist "pkg/y.spec=%description" "pkg/y.spec=the ${OLD} library"
  verdict "added lines: a line added above a spec's %changelog is red" red bash "$me" --added "$base" "$t/r"
  hist "CHANGELOG.md=- the ${OLD} name"
  verdict "added lines: a CHANGELOG is history" green bash "$me" --added "$base" "$t/r"
  hist "src/x.c=/* ${OLD} */"
  verdict "added lines: code is not a document" green bash "$me" --added "$base" "$t/r"
  hist
  git -C "$t/r" mv records/first-audit.md records/kept.md; git -C "$t/r" commit -q -m move
  verdict "added lines: a record moved whole adds no line" green bash "$me" --added "$base" "$t/r"
  hist "app/pages/index.v""ue=<p>${OLD}</p>"
  verdict "added lines: a pathspec adds a site's pages" red bash "$me" --added "$base" "$t/r" app/pages
  hist "records/second-audit.md=the ${OLD} name"
  verdict "added lines: an exclude pathspec takes a tree out" green bash "$me" --added "$base" "$t/r" ':!records'
  hist
  verdict "added lines: a change that adds nothing is green" green bash "$me" --added "$base" "$t/r"
  verdict "added lines: a base the repository does not hold is refused" refused bash "$me" --added 0123456789abcdef0123456789abcdef01234567 "$t/r"
  verdict "added lines: no base is refused" refused bash "$me" --added
  # the caller's mode: which rule applies is read live, the way private-refs-check reads it (one lookup, with the run's
  # token; an answer it cannot read is refused), and a pull request is read against its base, a push against the tip
  # it replaced, anything else against HEAD's parent, and a first commit against nothing (every line of it is new)
  api() { mkdir -p "$t/api/repos/Open-Mixer"; rm -f "$t/api/repos/Open-Mixer/fixture"; [ "$1" = ABSENT ] || printf '%s\n' "$1" > "$t/api/repos/Open-Mixer/fixture"; }
  PUB='{"visibility":"public","topics":[]}'
  STAYS='{"visibility":"private","topics":["audio","stays-private"]}'
  as_caller() { # <answer> <env...> -- <args...>: the caller's mode against a file:// stand-in for GitHub
    local envs=(); api "$1"; shift; while [ "$1" != -- ]; do envs+=("$1"); shift; done; shift
    env -u GITHUB_ACTIONS -u GITHUB_REPOSITORY -u GITHUB_TOKEN -u OLD_NAME_PR_BASE -u OLD_NAME_PUSH_BEFORE GH_TOKEN=self-test \
      GITHUB_API_URL="file://$t/api" "${envs[@]}" bash "$me" --caller "$@"
  }
  Z=0000000000000000000000000000000000000000
  hist "docs/new.md=OpenMixer"; git -C "$t/r" remote add origin https://github.com/Open-Mixer/fixture.git
  verdict "caller: public, the whole tree is read: red" red as_caller "$PUB" -- "$t/r"
  verdict "caller: private without the topic is read whole: red" red as_caller '{"visibility":"private","topics":["audio"]}' -- "$t/r"
  verdict "caller: public with the topic stays-private is read whole: red" red as_caller '{"visibility":"public","topics":["stays-private"]}' -- "$t/r"
  verdict "caller: stays-private, a pull request's clean change: green" green as_caller "$STAYS" OLD_NAME_PR_BASE="$base" -- "$t/r"
  verdict "caller: stays-private, a push's clean change against the tip it replaced: green" green as_caller "$STAYS" OLD_NAME_PUSH_BEFORE="$base" -- "$t/r"
  verdict "caller: stays-private, a new branch's push is read against HEAD's parent: green" green as_caller "$STAYS" OLD_NAME_PUSH_BEFORE="$Z" -- "$t/r"
  verdict "caller: stays-private, a run with no event base is read against HEAD's parent: green" green as_caller "$STAYS" -- "$t/r"
  verdict "caller: the lookup fails: refused" refused as_caller ABSENT OLD_NAME_PR_BASE="$base" -- "$t/r"
  verdict "caller: no token: refused" refused as_caller "$STAYS" GH_TOKEN= OLD_NAME_PR_BASE="$base" -- "$t/r"
  verdict "caller: a base that is not a commit name: refused" refused as_caller "$STAYS" OLD_NAME_PR_BASE='HEAD~1; true' -- "$t/r"
  hist "docs/new.md=the ${OLD} console"; git -C "$t/r" remote add origin https://github.com/Open-Mixer/fixture.git
  verdict "caller: stays-private, a pull request that adds the former name: red" red as_caller "$STAYS" OLD_NAME_PR_BASE="$base" -- "$t/r"
  verdict "caller: stays-private, a push that adds it: red" red as_caller "$STAYS" OLD_NAME_PUSH_BEFORE="$base" -- "$t/r"
  verdict "caller: stays-private, HEAD's parent: red" red as_caller "$STAYS" -- "$t/r"
  # the checkout a runner makes is shallow: the base, or HEAD's parent, is fetched from origin before it is read
  hist "docs/new.md=OpenMixer"; git -C "$t/r" config uploadpack.allowAnySHA1InWant true
  rm -rf "$t/s"; git clone -q --depth 1 "file://$t/r" "$t/s"
  verdict "caller: a shallow checkout fetches the pull request's base: green" green as_caller "$STAYS" GITHUB_REPOSITORY=Open-Mixer/fixture OLD_NAME_PR_BASE="$base" -- "$t/s"
  rm -rf "$t/s"; git clone -q --depth 1 "file://$t/r" "$t/s"
  verdict "caller: a shallow checkout fetches HEAD's parent: green" green as_caller "$STAYS" GITHUB_REPOSITORY=Open-Mixer/fixture -- "$t/s"
  rm -rf "$t/s"; git clone -q --depth 1 "file://$t/r" "$t/s"
  verdict "caller: a base origin does not hold: refused" refused as_caller "$STAYS" GITHUB_REPOSITORY=Open-Mixer/fixture OLD_NAME_PR_BASE=0123456789abcdef0123456789abcdef01234567 -- "$t/s"
  # a first commit has no parent: every line of it is new, so its whole tree is read
  tree "records/a.md=the ${OLD} console"; git -C "$t/r" commit -q -m first; git -C "$t/r" remote add origin https://github.com/Open-Mixer/fixture.git
  verdict "caller: stays-private, a first commit is read whole: red" red as_caller "$STAYS" OLD_NAME_PUSH_BEFORE="$Z" -- "$t/r"
  # sabotage, one per rule: each break turns an arm the other way, so the rule is what decides it
  hist "docs/new.md=OpenMixer"; git -C "$t/r" remote add origin https://github.com/Open-Mixer/fixture.git
  sed -e 's/^  diffbase=\$base # the base the change is read against$/  diffbase=$EMPTY/' "$me" > "$t/sab-base.sh"
  if ! grep -q '^  diffbase=\$EMPTY$' "$t/sab-base.sh"; then echo "FAIL sabotage: the base line is not where the sabotage looks"; fail=1
  elif bash "$t/sab-base.sh" --added "$base" "$t/r" >/dev/null 2>&1; then echo "FAIL sabotage: reading from the empty tree still passes the record, so the base is not what keeps history out"; fail=1
  else echo "ok   sabotage: read from the empty tree, the record of history is red, so the base is what keeps it out"; fi
  # (the sabotaged copy sits beside the real lookup, as the action's own copy does)
  mkdir -p "$t/x/old-name-check"; ln -sfn "$(cd "$(dirname "$me")/../private-refs-check" && pwd)" "$t/x/private-refs-check"
  sed -e 's/^  if \[ "\$verdict" != .applies: no. \]; then # the route$/  if false; then/' "$me" > "$t/x/old-name-check/check.sh"
  if ! grep -q '^  if false; then$' "$t/x/old-name-check/check.sh"; then echo "FAIL sabotage: the route line is not where the sabotage looks"; fail=1
  elif api "$PUB"; env -u GITHUB_ACTIONS -u GITHUB_REPOSITORY GH_TOKEN=self-test GITHUB_API_URL="file://$t/api" OLD_NAME_PR_BASE="$base" bash "$t/x/old-name-check/check.sh" --caller "$t/r" >/dev/null 2>&1
  then echo "ok   sabotage: every caller read as stays-private, a public tree's record passes, so the lookup is what keeps a public tree whole"
  else echo "FAIL sabotage: the route is not what keeps a public tree whole"; fail=1; fi
  hist "docs/new.md=the ${OLD} console"
  sed -e "s/^NAME=.*/NAME='^\$NEVER'/" "$me" > "$t/sab-added.sh"
  if bash "$t/sab-added.sh" --added "$base" "$t/r" >/dev/null 2>&1; then echo "ok   sabotage: without its name pattern the added mode passes an added former name"
  else echo "FAIL sabotage: the pattern is not what catches an added line"; fail=1; fi
  # sabotage: with the patterns gone, every planted line passes, so the patterns are what catch it
  sed -e "s/^NAME=.*/NAME='^\$NEVER'/" -e "s/^ADDRESS=.*/ADDRESS='^\$NEVER'/" "${BASH_SOURCE[0]}" > "$t/sab.sh"
  tree "README.md=the ${OLD} console" "docs/a.md=https://github.com/${OLD}/x" "doc/i.txt=${OLD,,}.github.io"
  if bash "$t/sab.sh" "$t/r" >/dev/null 2>&1; then echo "ok   sabotage: without its patterns the check passes every planted line"; else echo "FAIL sabotage: the patterns are not what catches a line"; fail=1; fi
  [ "$fail" = 0 ] && echo "old-name-check self-test: every case as wanted"
  exit "$fail"
fi
case "${1:-}" in
  --added) shift; added "$@"; exit ;;
  --caller) shift; caller "${1:-.}" "${@:2}"; exit ;;
  -*) echo "usage: check.sh [ROOT [PATHSPEC...]] | --added BASE ROOT [PATHSPEC...] | --caller ROOT [PATHSPEC...] | --self-test" >&2; exit 2 ;;
esac
root=${1:-.}
[ "$#" -gt 0 ] && shift
check "$root" "$@"
