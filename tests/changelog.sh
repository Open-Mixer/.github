#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# changelog.sh against a throwaway git repository: the %changelog entry and debian/changelog it makes from commit
# subjects, and that it never reads a CHANGELOG.md for them; the release summary (#394) it reads from the top entry
# of the tag's spec, debian/changelog or CHANGELOG.md, and its refusals: no entry, no bullet, over the bound; the old
# notes (a commit list) refused. Sabotage: the bound's check removed from a copy prints an over-long summary.
#
#   tests/changelog.sh
set -euo pipefail

here=$(cd "$(dirname "$0")/.." && pwd)
tool=$here/.github/actions/changelog/changelog.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
git init -q -b main .
mkdir debian
printf 'demo (1.1.0) unstable; urgency=medium\n\n  * x\n\n -- t <t@t>  Mon, 01 Jan 2024 00:00:00 +0000\n' > debian/changelog
echo CHANGELOG-BAIT > CHANGELOG.md

commit() { echo "$1" >> f; git add f; GIT_COMMITTER_DATE="$2" git commit -q -m "$1" --date "$2"; }
commit "First version of the thing" "2026-09-01T12:00:00Z"
git tag v1.0.0
commit "Faster start, and the 100% CPU spike on a long session is gone, which was a long standing complaint of people" "2026-09-30T12:00:00Z"
commit "Fix the clip latch" "2026-10-01T12:00:00Z"
git checkout -q -b side; commit "side work" "2026-10-02T12:00:00Z"; git checkout -q main
GIT_COMMITTER_DATE="2026-10-03T12:00:00Z" git merge -q --no-ff side -m "Merge side"
git tag v1.1.0

ok() { echo "ok   $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

entries=$("$tool" rpm -C . v1.1.0 1.1.0-1 | tail -n +2)
[ "$(echo "$entries" | head -n1)" = "- side work" ] || fail "newest first, merge left out: $entries"
echo "$entries" | grep -q '^- Fix the clip latch$' || fail "subject missing"
echo "$entries" | grep -q 'First version' && fail "reached past the previous tag"
echo "$entries" | grep -q 'Merge side' && fail "merge commit listed"
echo "$entries" | grep -q 'CHANGELOG-BAIT' && fail "read CHANGELOG.md"
ok "rpm: subjects since v1.0.0, no merges"

first=$("$tool" rpm -C . v1.0.0 1.0.0-1 | tail -n +2)
[ "$first" = "- First version of the thing" ] || fail "first release: $first"
ok "rpm: the first release is its whole history"

rpm=$("$tool" rpm -C . v1.1.0 1.1.0-1)
[ "$(echo "$rpm" | head -n1)" = "* Sat Oct 03 2026 Pau Aliagas <linuxnow@gmail.com> - 1.1.0-1" ] || fail "rpm header: $rpm"
echo "$rpm" | grep -q '100%% CPU' || fail "percent not escaped: $rpm"
ok "rpm: one entry, % escaped"

"$tool" deb -C . v1.1.0
head -n1 debian/changelog | grep -qx 'demo (1.1.0) unstable; urgency=medium' || fail "deb header kept"
tail -n1 debian/changelog | grep -qx ' -- Pau Aliagas <linuxnow@gmail.com>  Sat, 03 Oct 2026 12:00:00 +0000' || fail "deb trailer"
! awk 'length($0) > 80' debian/changelog | grep -q . || fail "deb line too long"
grep -q '^  \* Fix the clip latch$' debian/changelog || fail "deb bullet"
[ "$(grep -c '^ -- ' debian/changelog)" = 1 ] || fail "deb has one entry"
! grep -q 'CHANGELOG-BAIT' debian/changelog || fail "deb read CHANGELOG.md"
ok "deb: top entry rewritten, folded under 80 columns"

"$tool" rpm -C . nonesuch 1-1 2>/dev/null && fail "unknown ref accepted"
"$tool" summary -C . nonesuch 2>/dev/null && fail "summary: unknown ref accepted"
ok "unknown ref refused"

# a subject the message patterns name never reaches the notes, the %changelog or debian/changelog
commit "Fix the meter ballast" "2026-10-04T12:00:00Z"
commit "Generated with Claude Code: reshuffle the lanes" "2026-10-05T12:00:00Z"
git tag v1.2.0
for kind in rpm deb; do
    case $kind in
        rpm)   out=$("$tool" rpm -C . v1.2.0 1.2.0-1 2>"$work/err") ;;
        deb)   cp debian/changelog "$work/dc"; "$tool" deb -C . v1.2.0 2>"$work/err"; out=$(cat debian/changelog); cp "$work/dc" debian/changelog ;;
    esac
    echo "$out" | grep -q 'Fix the meter ballast' || fail "$kind: clean subject lost"
    echo "$out" | grep -qi 'Generated with Claude' && fail "$kind: patterned subject reached the output"
    grep -qx 'release notes: 1 lines dropped by the message patterns' "$work/err" || fail "$kind: drop line not logged: $(cat "$work/err")"
done
ok "rpm, deb: patterned subject dropped, one log line"

# sabotage: an empty pattern list lets it through, an unreadable one stops the run
echo '{"markers": []}' > "$work/none.json"
unfiltered=$(COMMIT_MESSAGE_PATTERNS=$work/none.json "$tool" rpm -C . v1.2.0 1.2.0-1 2>/dev/null)
echo "$unfiltered" | grep -q 'Generated with Claude' || fail "sabotage: filter is decoration"
if COMMIT_MESSAGE_PATTERNS=$work/missing.json "$tool" rpm -C . v1.2.0 1.2.0-1 >/dev/null 2>&1; then fail "unreadable pattern list passed"; fi
ok "sabotage: no patterns lets it through, unreadable list refuses"

# a staged prerelease tag (staged-v<version>, left in some repositories by the earlier prerelease staging) on an
# earlier commit is not a release: the entry of the real tag still reaches back to the previous v<version>
commit "Stage the meter colours" "2026-10-06T12:00:00Z"
git tag staged-v1.3.0
commit "Meter colours from the contract" "2026-10-07T12:00:00Z"
git tag v1.3.0
staged=$("$tool" rpm -C . v1.3.0 1.3.0-1)
echo "$staged" | grep -q '^- Stage the meter colours$' || fail "a staged-v tag was taken for the previous release: $staged"
echo "$staged" | grep -q 'Fix the meter ballast' && fail "reached past v1.2.0: $staged"
ok "rpm: a staged-v tag is not the previous release"

"$tool" notes -C . v1.3.0 >/dev/null 2>"$work/err" && fail "notes (a commit list) still answers"
grep -q 'the release notes are the summary' "$work/err" || fail "notes refusal unnamed: $(cat "$work/err")"
ok "notes: the commit list is refused, naming the summary"

# --- the release summary (#394): the top entry of the tag's changelog, never the working tree's
spec_entry() { # <n bullets>: a spec whose top entry holds n bullets, one folded, above an older entry
    printf 'Name: demo\nVersion: 1.4.0\n\n%%changelog\n* Mon Nov 30 2026 Pau Aliagas <linuxnow@gmail.com> - 1.4.0-1\n'
    local i; for i in $(seq 1 "$1"); do printf -- '- Point %s of what a user notices\n' "$i"; done
    [ "$1" -eq 0 ] || printf -- '  and the folded line of the last point\n'
    printf '\n* Sun Nov 01 2026 T <t@t> - 1.3.0-1\n- older entry\n'
}
mkdir -p packaging
spec_entry 2 > packaging/demo.spec
printf 'demo (1.4.0) unstable; urgency=medium\n\n  * Deb point one\n  * Deb point two, folded\n    over two lines\n\n -- t <t@t>  Mon, 30 Nov 2026 00:00:00 +0000\n\ndemo (1.3.0) unstable; urgency=medium\n\n  * older\n\n -- t <t@t>  Mon, 01 Nov 2026 00:00:00 +0000\n' > debian/changelog
printf '# Changes\n\n## 1.4.0\n\n- Md point one\n* Md point two\n\n## 1.3.0\n\n- older\n' > CHANGELOG.md
git add packaging/demo.spec debian/changelog CHANGELOG.md; GIT_COMMITTER_DATE="2026-11-30T12:00:00Z" git commit -q -m "release 1.4.0"
git tag v1.4.0
want=$(printf 'Point 1 of what a user notices\n\nPoint 2 of what a user notices and the folded line of the last point')
sum=$("$tool" summary -C . v1.4.0 2>"$work/err")
[ "$sum" = "$want" ] || fail "summary from the spec: <$sum>"
grep -q 'release summary: 2 bullets from the top entry of packaging/demo.spec at v1.4.0' "$work/err" || fail "summary log: $(cat "$work/err")"
echo "$sum" | grep -q 'older' && fail "summary reached the older entry"
echo "$sum" | grep -qE 'compare|/commits?/|\.\.\.' && fail "summary carries a commit list or a compare link"
ok "summary: the spec's top entry, one paragraph per bullet, folds joined, no link"
[ "$("$tool" summary -C . -s deb v1.4.0 2>/dev/null)" = "$(printf 'Deb point one\n\nDeb point two, folded over two lines')" ] || fail "summary -s deb"
[ "$("$tool" summary -C . -s md v1.4.0 2>/dev/null)" = "$(printf 'Md point one\n\nMd point two')" ] || fail "summary -s md"
ok "summary: -s deb and -s md read their top entries"
spec_entry 0 > packaging/demo.spec   # the working tree changed, as a build rewrites it: the tag's tree is read
[ "$("$tool" summary -C . v1.4.0 2>/dev/null)" = "$want" ] || fail "summary read the working tree"
git checkout -q -- packaging/demo.spec
ok "summary: read from the tag, never the working tree"

printf 'Name: demo\nVersion: 1.4.0\n\n%%changelog\n' > packaging/demo.spec; git commit -qam "bare heading"; git tag v1.4.1
[ "$("$tool" summary -C . v1.4.1 2>/dev/null)" = "$(printf 'Deb point one\n\nDeb point two, folded over two lines')" ] || fail "auto did not pass a bare %changelog heading to debian/changelog"
"$tool" summary -C . -s spec v1.4.1 >/dev/null 2>&1 && fail "-s spec passed a bare heading"
ok "summary: auto skips a spec whose %changelog is the bare heading the build fills; -s spec refuses it"
spec_entry 0 > packaging/demo.spec; git commit -qam "empty entry"; git tag v1.5.0
"$tool" summary -C . v1.5.0 >/dev/null 2>"$work/err" && fail "an entry with no bullet passed"
grep -q 'holds no bullet' "$work/err" || fail "empty refusal unnamed: $(cat "$work/err")"
spec_entry 10 > packaging/demo.spec; git commit -qam "ten"; git tag v1.6.0
[ "$("$tool" summary -C . v1.6.0 2>/dev/null | grep -c .)" = 10 ] || fail "an entry at the bound (10) refused"
spec_entry 11 > packaging/demo.spec; git commit -qam "eleven"; git tag v1.7.0
"$tool" summary -C . v1.7.0 >/dev/null 2>"$work/err" && fail "an entry over the bound passed"
grep -q 'holds 11 bullets, over the bound of 10' "$work/err" || fail "bound refusal unnamed: $(cat "$work/err")"
git rm -q packaging/demo.spec debian/changelog CHANGELOG.md; git commit -qm "no changelog"; git tag v1.8.0
"$tool" summary -C . v1.8.0 >/dev/null 2>"$work/err" && fail "a tree with no changelog passed"
grep -q 'no changelog to take the release summary from' "$work/err" || fail "no-changelog refusal unnamed"
ok "summary: refused with no bullet, over 10 bullets, no changelog; 10 bullets pass"

# sabotage: the bound's check removed from a copy, the eleven-bullet entry is printed
sed 's/^if len(paras) > bound:/if False:/' "$tool" > "$work/sab.sh"; chmod +x "$work/sab.sh"
grep -q '^if False:' "$work/sab.sh" || fail "sabotage did not land"
mkdir -p "$work/commit-message-check"; cp "$here/.github/actions/commit-message-check/commit-message-patterns.json" "$work/commit-message-check/"
[ "$("$work/sab.sh" summary -C . v1.7.0 2>/dev/null | grep -c .)" = 11 ] || fail "sabotage: the bound arm cannot see an over-long summary"
ok "sabotage: without the bound check eleven bullets are printed, and the arm sees it"

echo "changelog tests: all passed"
