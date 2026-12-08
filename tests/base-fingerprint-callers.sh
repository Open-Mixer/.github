#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Both build workflows record the base their build job ran on (a devel wave developed on ONE base, section 5; #395):
# the `build` job of build-rpm.yml and of build-deb.yml calls actions/base-fingerprint AFTER the step that installed its
# packages (the build action: the build dependencies are installed there), with the channel the job read (the
# preflight's devel channel, else staging when the job added staging) and no base wave (one rolling devel channel, owner
# ruling 2026-12-07: there is none to read).
# Found 2026-12-03 on wave n28: #397 landed the action and the reader, and no workflow called it, so plugin-qualify's
# dispatched ci.yml (run 47106116406) ended green with no base-fingerprint artifact and the merge door waited on it.
# Sabotage: a copy of build-rpm.yml without the step must fail the first arm.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0
check() { # <workflow file> <build action name>: 0 when the build job fingerprints after its build step
  python3 -I - "$1" "$2" <<'P'
import sys, yaml
wf, build = sys.argv[1], sys.argv[2]
steps = yaml.safe_load(open(wf))['jobs']['build']['steps']
uses = [s.get('uses', '') for s in steps]
fp = [i for i, u in enumerate(uses) if u.startswith('Open-Mixer/.github/.github/actions/base-fingerprint@')]
bd = [i for i, u in enumerate(uses) if u.startswith('Open-Mixer/.github/.github/actions/%s@' % build)]
if len(fp) != 1:
    sys.exit('%s: the build job calls base-fingerprint %d times, not once' % (wf, len(fp)))
if not bd or fp[0] < bd[0]:
    sys.exit('%s: base-fingerprint does not come after the %s step (the packages are installed there)' % (wf, build))
w = steps[fp[0]].get('with', {})
if 'needs.preflight.outputs.devel-channel' not in str(w.get('channel', '')) or "'staging'" not in str(w.get('channel', '')):
    sys.exit('%s: base-fingerprint channel is not the devel channel, else staging: %r' % (wf, w.get('channel')))
if str(w.get('container', '')).replace(' ', '') != '${{job.container.id}}':
    sys.exit('%s: base-fingerprint is not handed the job container (container: job.container.id): %r' % (wf, w.get('container')))
if str(w.get('bases', '')).strip():
    sys.exit('%s: base-fingerprint is handed base waves (%r): the one devel channel has none' % (wf, w.get('bases')))
P
}
for pair in build-rpm.yml:build-rpm build-deb.yml:build-deb; do
  f=${pair%%:*}
  if check "$here/.github/workflows/$f" "${pair#*:}"; then echo "ok   $f: the build job records its base fingerprint after the build"
  else echo "FAIL $f"; fail=1; fi
done
# SABOTAGE: the step removed from build-rpm.yml
python3 -I - "$here/.github/workflows/build-rpm.yml" "$t/sab.yml" <<'P'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
d['jobs']['build']['steps'] = [s for s in d['jobs']['build']['steps'] if 'base-fingerprint' not in s.get('uses', '')]
yaml.safe_dump(d, open(sys.argv[2], 'w'))
P
if check "$t/sab.yml" build-rpm 2>/dev/null; then echo "FAIL SABOTAGE: a build job without the step passed"; fail=1
else echo "ok   SABOTAGE: a build job without the step is caught"; fi
exit $fail
