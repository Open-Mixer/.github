#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
"""check.py <root> [<root> ...]

The notes of every GitHub release a workflow makes are the short human summary the changelog action writes from the
tag's top changelog entry (owner ruling 2026-12-03, Open-Mixer/.github#394; docs/packaging-changelog.md), never a
generated change list. Read from every .github/workflows/*.yml and .github/actions/*/action.yml under each root:

  - no `--generate-notes`, `generate_release_notes` or `generateReleaseNotes` anywhere;
  - a step that writes notes from `git log` (a run that pipes `git log` into a file named *notes*) is refused;
  - a `gh release create` or `gh release edit` that sets notes does it with --notes-file, never --notes/-n TEXT,
    and a `gh release create` always sets them; a softprops/ncipollo release step reads body_path/bodyFile;
  - such a step's job runs the changelog action (`uses: .../actions/changelog@...`, mode notes) before it.

Prints `release-notes: <file>: job <job>: <what>` per finding; exit 0 conforms, 1 a finding, 2 usage or unreadable.
"""
import glob
import os
import re
import sys

try:
    import yaml
except ImportError:
    sys.exit("release-notes: PyYAML is required (python3-yaml) and is not installed")

GENERATED = re.compile(r"--generate-notes|generate_release_notes|generateReleaseNotes")
CREATE = re.compile(r"\bgh\s+release\s+(create|edit)\b")
INLINE = re.compile(r"(?:^|\s)(--notes|-n)(?:\s|=)")
NOTES_FILE = re.compile(r"(?:^|\s)(--notes-file|-F)(?:\s|=)")
LOG_TO_NOTES = re.compile(r"git\s+log\b[^\n]*(?:\n[^\n]*){0,3}?>>?\s*\S*notes", re.I)
ACTION_RELEASE = re.compile(r"^(softprops/action-gh-release|ncipollo/release-action)@")
CHANGELOG = re.compile(r"(^|/)\.github/actions/changelog(@|$)")


def commands(run):
    """The gh release create/edit commands of a run, each with its continuation lines joined."""
    text = re.sub(r"\\\n\s*", " ", run)
    return [line[m.start():] for line in text.splitlines() for m in [CREATE.search(line)] if m]


def check_file(path):
    found = []
    try:
        raw = open(path, encoding="utf-8").read()
        doc = yaml.safe_load(raw) or {}
    except (OSError, yaml.YAMLError) as e:
        print("release-notes: %s: unreadable: %s" % (path, e), file=sys.stderr)
        sys.exit(2)
    for n, line in enumerate(raw.splitlines(), 1):
        if GENERATED.search(line) and not line.lstrip().startswith("#"):
            found.append("line %d: GitHub's generated notes (%s): the notes are the changelog summary" % (
                n, GENERATED.search(line).group(0)))
    if not isinstance(doc, dict):
        return found
    if "runs" in doc:  # a composite action: one job of its steps
        jobs = {"(action)": (doc.get("runs") or {})}
    else:
        jobs = doc.get("jobs") or {}
    for name, job in jobs.items():
        if not isinstance(job, dict):
            continue
        summary = False
        for step in job.get("steps") or []:
            if not isinstance(step, dict):
                continue
            uses = str(step.get("uses") or "")
            with_ = step.get("with") or {}
            if CHANGELOG.search(uses.split("@")[0] + "@") and str(with_.get("mode", "notes")) == "notes":
                summary = True
                continue
            run = str(step.get("run") or "")
            label = step.get("name") or uses or run.strip().splitlines()[0][:60] if (run.strip() or uses) else "?"
            if LOG_TO_NOTES.search(run):
                found.append("job %s: step '%s' writes notes from git log: the notes are the changelog summary" % (
                    name, label))
            for cmd in commands(run):
                if INLINE.search(cmd):
                    found.append("job %s: step '%s': gh release %s sets its notes inline: use --notes-file from the "
                                 "changelog action" % (name, label, cmd.split()[2]))
                elif NOTES_FILE.search(cmd):
                    if not summary:
                        found.append("job %s: step '%s': its notes file is not the changelog action's summary (no "
                                     "changelog step, mode notes, before it)" % (name, label))
                elif cmd.split()[2] == "create" and not GENERATED.search(cmd):
                    found.append("job %s: step '%s': gh release create sets no notes: give it --notes-file from the "
                                 "changelog action" % (name, label))
            if ACTION_RELEASE.match(uses):
                if not (with_.get("body_path") or with_.get("bodyFile")) or not summary:
                    found.append("job %s: step '%s': %s takes its body from the changelog action's notes file "
                                 "(body_path/bodyFile after a changelog step)" % (name, label, uses.split("@")[0]))
    return found


def main():
    if len(sys.argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    bad = 0
    for root in sys.argv[1:]:
        if not os.path.isdir(root):
            print("release-notes: %s is not a directory" % root, file=sys.stderr)
            return 2
        files = sorted(glob.glob(os.path.join(root, ".github/workflows/*.y*ml"))
                       + glob.glob(os.path.join(root, ".github/actions/*/action.y*ml")))
        for f in files:
            for msg in check_file(f):
                bad += 1
                print("release-notes: %s: %s" % (os.path.join(os.path.basename(os.path.abspath(root)), os.path.relpath(f, root)), msg))
        print("release-notes: %s: %d workflow and action files read" % (root, len(files)), file=sys.stderr)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
