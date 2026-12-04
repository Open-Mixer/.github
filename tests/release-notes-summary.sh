#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Every GitHub release the shared workflows make carries the short human summary of the tag's top changelog entry
# (owner ruling 2026-12-03, #394; docs/packaging-changelog.md), never a generated change list and no compare link:
#   - .github/actions/release-notes-check/check.py finds nothing in this repository's workflows and actions;
#   - the changelog action's notes mode runs `changelog.sh summary` on the tag, and the commit-list notes are gone;
#   - build-rpm.yml and build-deb.yml refuse a tag with no summary (or one over the bound) in preflight, before a
#     package is built or published; build-deb reads debian/changelog;
#   - the action end to end on a throwaway repository: the summary written, an over-long entry refused.
# Sabotage: each way back to a change list, laid into a copy of the workflows, is found and named by the check.
#
#   tests/release-notes-summary.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
check=$here/.github/actions/release-notes-check/check.py
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok   $*"; }

python3 "$check" "$here" > "$work/out" 2>&1 || fail "this repository's release notes do not conform: $(cat "$work/out")"
ok "check: every release step here takes the changelog summary"

act=$here/.github/actions/changelog/action.yml
grep -q 'changelog.sh" summary -C "$TREE" -s "$SOURCE" "${TAG:-HEAD}"' "$act" || fail "the notes mode does not run changelog.sh summary on the tag"
grep -q 'git log' "$act" && fail "the changelog action reads git log for the notes"
for wf in build-rpm build-deb; do
    f=$here/.github/workflows/$wf.yml
    grep -q "^      - name: The release summary the tag's changelog holds$" "$f" || fail "$wf: no preflight summary step"
    # the preflight step comes before the build job
    pre=$(grep -n "The release summary the tag's changelog holds" "$f" | cut -d: -f1)
    build=$(grep -n '^  build:$' "$f" | cut -d: -f1)
    [ "$pre" -lt "$build" ] || fail "$wf: the summary is checked after the build starts"
done
awk '/The release summary the tag.s changelog holds/{f=1} f&&/source: deb/{print; exit}' "$here/.github/workflows/build-deb.yml" | grep -q . \
    || fail "build-deb: the preflight summary does not read debian/changelog"
ok "the action runs the summary on the tag; build-rpm and build-deb check it in preflight"

# the action's run script end to end, as a runner runs it, on a throwaway repository
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
repo=$work/repo; mkdir -p "$repo/packaging"; git -C "$repo" init -q -b main
python3 -c '
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
open(sys.argv[2], "w").write(doc["runs"]["steps"][0]["run"])' "$act" "$work/run.sh"
entry() { printf 'Name: demo\nVersion: 1.0.0\n\n%%changelog\n* Mon Nov 30 2026 Pau Aliagas <linuxnow@gmail.com> - 1.0.0-1\n'; local i; for i in $(seq 1 "$1"); do printf -- '- Point %s\n' "$i"; done; }
entry 3 > "$repo/packaging/demo.spec"; git -C "$repo" add -A; git -C "$repo" commit -qm one; git -C "$repo" tag v1.0.0
entry 11 > "$repo/packaging/demo.spec"; git -C "$repo" commit -qam two; git -C "$repo" tag v1.0.1
runit() { MODE=notes TREE=$repo TAG=$1 SOURCE=auto NOTES=$work/notes.md GITHUB_ACTION_PATH=$here/.github/actions/changelog bash -e "$work/run.sh"; }
runit v1.0.0 > "$work/out" 2>&1 || fail "the action refused a three-bullet entry: $(cat "$work/out")"
[ "$(cat "$work/notes.md")" = "$(printf 'Point 1\n\nPoint 2\n\nPoint 3')" ] || fail "the notes file: $(cat "$work/notes.md")"
grep -qiE 'compare|/commits?/|\.\.\.' "$work/notes.md" && fail "the notes carry a link"
if runit v1.0.1 > "$work/out" 2>&1; then fail "the action wrote an eleven-bullet entry"; fi
grep -q 'over the bound of 10' "$work/out" || fail "the over-long refusal is unnamed: $(cat "$work/out")"
ok "the action end to end: the summary written for a short entry, an eleven-bullet one refused"

# sabotage: every way back to a change list, in a copy of the workflows, is found by name
sab() { # <label> <expected finding> <python edit of $work/s/.github/workflows/build-rpm.yml>
    rm -rf "$work/s"; mkdir -p "$work/s/.github"; cp -r "$here/.github/workflows" "$here/.github/actions" "$work/s/.github/"
    python3 -c "
import sys
p = sys.argv[1]; s = open(p).read(); t = $3
assert t != s, 'the sabotage did not land'
open(p, 'w').write(t)" "$work/s/.github/workflows/build-rpm.yml" || fail "sabotage '$1' did not land"
    if python3 "$check" "$work/s" > "$work/out" 2>&1; then fail "sabotage '$1' passed the check"; fi
    grep -q -- "$2" "$work/out" || fail "sabotage '$1' found, but not '$2': $(cat "$work/out")"
    ok "sabotage: $1 is found"
}
sab "--generate-notes" "generated notes (--generate-notes)" \
    "s.replace('--notes-file \"\$RUNNER_TEMP/release-notes.md\"', '--generate-notes', 1)"
sab "inline --notes" "sets its notes inline" \
    "s.replace('--notes-file \"\$RUNNER_TEMP/release-notes.md\"', '--notes \"\$(git log --oneline)\"', 1)"
sab "no changelog step before the release" "is not the changelog action's summary" \
    "s.replace('          mode: notes\n          tag: \${{ github.ref_name }}\n          notes-file: \${{ runner.temp }}/release-notes.md', '          mode: check\n          tag: \${{ github.ref_name }}\n          notes-file: \${{ runner.temp }}/release-notes.md', 1)"
sab "notes from git log" "writes notes from git log" \
    "s.replace('          ls -l signed\n', '          git log --format=\"- %s\" > \"\$RUNNER_TEMP/release-notes.md\"\n          ls -l signed\n', 1)"
sab "a release created with no notes" "sets no notes" \
    "s.replace(' --notes-file \"\$RUNNER_TEMP/release-notes.md\" --repo', ' --repo', 1)"
sab "a release action with no body file" "takes its body from the changelog action" \
    "s.replace('      - name: Attach the signed RPMs to the release\n', '      - uses: softprops/action-gh-release@v2\n        with:\n          generate_release_notes: false\n      - name: Attach the signed RPMs to the release\n', 1)"
echo "release-notes-summary tests: all passed"
