#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The console's builds take FreeREAC's channel beside ours (its driver, reac-pw, is a dependency): build-rpm.yml and build-deb.yml
# each hold the inputs also-release-package and also-base-url, a step that adds that channel only when one is named, and a step that
# refuses a second channel with no URL of its own (the first channel's would be read in its place). Their floors are the shared
# floors.sh and floors-deb.py (tests/build-rpm-floors.sh, tests/build-deb-floors.sh).
# Sabotage: the refusal step taken out of a copy, the test goes red.
#
#   tests/build-also-channel.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
check() { # <workflow file>: prints the first thing it lacks, else nothing
  python3 -I - "$1" <<'X'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
ins = d[True]['workflow_call']['inputs']
for k in ('also-release-package', 'also-base-url'):
    if k not in ins or ins[k].get('default') != '':
        sys.exit('no input %s with an empty default' % k)
steps = [s for j in d['jobs'].values() for s in j.get('steps', [])]
add = [s for s in steps if str(s.get('uses', '')).startswith('Open-Mixer/.github/.github/actions/add-openmixer@') and 'also-release-package' in str(s.get('if', ''))]
if len(add) != 1 or add[0]['with'].get('release-package') != '${{ inputs.also-release-package }}' or add[0]['with'].get('base-url') != '${{ inputs.also-base-url }}':
    sys.exit('no add-openmixer step for the second channel with its own release package and URL')
if not any('also-base-url == ' in str(s.get('if', '')) and 'exit 1' in str(s.get('run', '')) for s in steps):
    sys.exit('no refusal of a second channel without a URL')
X
}
for w in build-rpm build-deb; do
  r=$(check "$here/.github/workflows/$w.yml" 2>&1) || true
  [ -z "$r" ] || { echo "FAIL: $w.yml: $r" >&2; exit 1; }
  echo "ok   $w.yml adds a second channel with its own URL, and refuses one without"
done
python3 -I - "$here/.github/workflows/build-rpm.yml" "$work/sab.yml" <<'X'
import sys, re
s = open(sys.argv[1]).read()
s = re.sub(r"      - name: A second channel names its URL\n.*?\n\n", "", s, flags=re.S)
open(sys.argv[2], 'w').write(s)
X
cmp -s "$here/.github/workflows/build-rpm.yml" "$work/sab.yml" && { echo "FAIL: the sabotage did not apply" >&2; exit 1; }
[ -n "$(check "$work/sab.yml" 2>&1 || true)" ] || { echo "FAIL: without the refusal the check still passes" >&2; exit 1; }
echo "ok   sabotage: without the refusal step the check goes red"
