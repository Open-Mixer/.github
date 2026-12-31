#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# build-rpm.yml, step "Refuse an empty build": what it stages comes from the names of the BUILT files, not from the spec's
# list, so a language pack the spec does not list is released. Runs the step's own script on fake rpm and rpmspec, in a
# directory of empty files. Proves: the base, a subpackage and a language pack are staged; debuginfo, debugsource and a
# BuildRequires package built beside (mod-host) are not; the source package is staged on the first architecture.
#
#   tests/built-names.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
awk '/- name: Refuse an empty build/ {f=1; next} f && /run: \|/ {r=1; next} r && /^          / {sub(/^          /, ""); print; next} r {exit}' \
    "$here/.github/workflows/build-rpm.yml" > "$work/step.sh"
test -s "$work/step.sh"
mkdir "$work/bin" "$work/w"
printf '#!/bin/bash\nprintf "demo\\ndemo-devel\\n"\n' > "$work/bin/rpmspec"
printf '#!/bin/bash\nb=${4##*/}\nb=${b%%.rpm}\nprintf "%%s\\n" "$(sed "s/-[0-9].*//" <<< "$b")"\n' > "$work/bin/rpm"
chmod +x "$work/bin/"*
cd "$work/w"
mkdir rpms packaging
for f in demo-1.0-1.fc45.x86_64 demo-devel-1.0-1.fc45.x86_64 demo-langpack-ca-1.0-1.fc45.noarch demo-debuginfo-1.0-1.fc45.x86_64 \
    demo-debugsource-1.0-1.fc45.x86_64 mod-host-0.1-1.fc45.x86_64 demo-1.0-1.fc45.src; do : > rpms/$f.rpm; done
run() { PATH=$work/bin:$PATH ARCH=x86_64 FIRST_ARCH=x86_64 NAME=demo BINARIES= bash -e "$work/step.sh" > "$work/out" 2>&1; }
failures=0
check() { if "$@"; then echo "ok   $desc"; else echo "FAIL $desc"; failures=$((failures + 1)); fi; }
staged() { find release -name '*.rpm' -printf '%f\n' | sort | tr '\n' ' '; }
desc="a language pack the spec does not list is staged, with the base, a subpackage and the source package"
run || cat "$work/out"
want="demo-1.0-1.fc45.src.rpm demo-1.0-1.fc45.x86_64.rpm demo-devel-1.0-1.fc45.x86_64.rpm demo-langpack-ca-1.0-1.fc45.noarch.rpm "
check test "$(staged)" = "$want"
desc="debuginfo, debugsource and a package built beside are not staged"
check bash -c '! find release -name "*debug*" -o -name "mod-host*" | grep -q .'
echo "$failures failures"
[ "$failures" -eq 0 ]
