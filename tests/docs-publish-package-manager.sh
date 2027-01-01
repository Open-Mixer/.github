#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# docs-publish.yml installs what a target needs with the IMAGE's package manager (owner 2026-12-21:
# devel builds the x86_64 rpms alone, so a reference that takes packages from the devel channel runs in fedora:45, not
# debian:trixie). The two install steps of its build job are run as written, under stand-ins for dnf, apt-get, doxygen and
# pandoc that log their arguments. Proves:
#   - an image with dnf: the tools, the `dnf` input and the channel packages go to dnf, apt-get is never called;
#   - an image without dnf: the tools, the `apt` input and the channel packages go to apt-get, dnf is never called;
#   - a list given for the other manager is refused by name, never dropped;
#   - with node-version, and only then, the libatomic its node links is installed too;
# then the dnf branch is taken out of a copy, and the first arm must go red.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
wf=${DOCS_PUBLISH_WF:-$here/.github/workflows/docs-publish.yml}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0
step() { # <workflow> <step name prefix> <out>: the step's run block, as a script
    python3 -I - "$1" "$2" > "$3" <<'EOF'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
for s in d['jobs']['build']['steps']:
    if (s.get('name') or '').startswith(sys.argv[2]):
        print(s['run']); break
else:
    sys.exit('no step ' + sys.argv[2])
EOF
}
# <workflow> <with dnf: 1|0> <APT> <DNF> <PACKAGES> [node-version]: runs both steps, the log of every stand-in call in $t/log, the exit in $t/rc
run() {
    rm -rf "${t:?}/bin" "${t:?}/log"; mkdir -p "$t/bin"; : > "$t/log"
    for c in apt-get doxygen pandoc; do printf '#!/bin/sh\necho "%s $*" >> "%s/log"\n' "$c" "$t" > "$t/bin/$c"; done
    [ "$2" = 0 ] || printf '#!/bin/sh\necho "dnf $*" >> "%s/log"\n' "$t" > "$t/bin/dnf"
    chmod +x "$t/bin"/*
    # a PATH of the stand-ins and the few tools the steps use, nothing else: the host's own dnf or apt-get is never reached
    for c in sh bash head cat; do ln -s "$(command -v "$c")" "$t/bin/$c"; done
    step "$1" 'doxygen, pandoc, make and git' "$t/s1"; step "$1" 'What the target takes from the channel' "$t/s2"
    set +e
    PATH="$t/bin" APT=$3 DNF=$4 NODE=${6:-} "$t/bin/bash" "$t/s1" > "$t/out" 2>&1 &&
        PATH="$t/bin" PACKAGES=$5 "$t/bin/bash" "$t/s2" >> "$t/out" 2>&1
    echo $? > "$t/rc"; set -e
}
expect() { # <arm name> <condition>
    if eval "$2"; then echo "ok   $1"; else echo "FAIL $1 ($2)"; sed 's/^/     /' "$t/log" "$t/out"; fail=1; fi
}
fedora_arm() { # <workflow>
    run "$1" 1 '' 'nodejs pkgconf' 'omx-panel omx-contract-devel'
    expect "fedora: tools by dnf" "[ \"\$(cat $t/rc)\" = 0 ] && grep -q '^dnf install .*doxygen pandoc make git-core .* nodejs pkgconf\$' $t/log"
    expect "fedora: channel packages by dnf" "grep -q '^dnf install .* omx-panel omx-contract-devel\$' $t/log"
    expect "fedora: apt-get never called" "! grep -q '^apt-get' $t/log"
}
fedora_arm "$wf"
run "$wf" 0 'nodejs pkgconf' '' 'omx-panel libomx-contract-dev'
expect "debian: tools by apt-get" "[ \"\$(cat $t/rc)\" = 0 ] && grep -q '^apt-get install .*doxygen pandoc make git ca-certificates curl nodejs pkgconf\$' $t/log"
expect "debian: channel packages by apt-get" "grep -q '^apt-get install .* omx-panel libomx-contract-dev\$' $t/log"
expect "debian: dnf never called" "! grep -q '^dnf' $t/log"
run "$wf" 1 'nodejs' '' ''
expect "fedora: an apt list is refused by name" "[ \"\$(cat $t/rc)\" != 0 ] && grep -q \"apt: 'nodejs' is given for an image with dnf\" $t/out"
run "$wf" 0 '' 'nodejs' ''
expect "debian: a dnf list is refused by name" "[ \"\$(cat $t/rc)\" != 0 ] && grep -q \"dnf: 'nodejs' is given for an image without dnf\" $t/out"
run "$wf" 0 '' '' '' 26
expect "debian: node-version brings libatomic1" "[ \"\$(cat $t/rc)\" = 0 ] && grep -q '^apt-get install .* libatomic1\( \|\$\)' $t/log"
run "$wf" 1 '' '' '' 26
expect "fedora: node-version brings libatomic" "[ \"\$(cat $t/rc)\" = 0 ] && grep -q '^dnf install .* libatomic\( \|\$\)' $t/log"
run "$wf" 0 '' '' ''
expect "debian: no libatomic without node-version" "[ \"\$(cat $t/rc)\" = 0 ] && ! grep -q libatomic $t/log"

# SABOTAGE: the workflow as it was before the dnf branch (apt-get alone) must fail the fedora arm
if [ -z "${DOCS_PUBLISH_WF:-}" ]; then
    python3 -I - "$wf" "$t/sab.yml" <<'EOF'
import re, sys
s = open(sys.argv[1]).read()
s2 = re.sub(r'if command -v dnf >/dev/null; then\n(.*?)\n(\s*)else\n(.*?)\n\s*fi\n', lambda m: re.sub(r'^\s*\[ -z "\$DNF" \].*\n', '', m.group(3) + '\n', flags=re.M), s, flags=re.S)
assert s2 != s, 'the sabotage found no dnf branch'
open(sys.argv[2], 'w').write(s2)
EOF
    if DOCS_PUBLISH_WF="$t/sab.yml" bash "$0" > "$t/sab.out" 2>&1; then
        echo "FAIL sabotage: docs-publish without its dnf branch still passed"; fail=1
    elif grep -q '^FAIL fedora: tools by dnf' "$t/sab.out"; then echo "ok   sabotage: without the dnf branch the fedora arm is red"
    else echo "FAIL sabotage: red, but not at the fedora arm"; sed 's/^/     /' "$t/sab.out"; fail=1; fi
fi
if [ "$fail" = 0 ]; then echo "docs-publish package manager: all arms green"; else echo "docs-publish package manager: RED"; exit 1; fi
