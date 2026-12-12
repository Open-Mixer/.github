#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The drop list of a drop-production-<n> tag, read from the tag's own annotated message (drop-production.yml): the tag is
# the removal (publish only by tagging), so what it removes is signed with it, never an input of a run.
#
#   production-drop-list.sh <git dir> <tag>     prints  drop=<name@version,...>  and  drop-current-line=true|false,
#                                               the lines drop-production.yml appends to its job outputs
#
# The message: a subject line of free text, then lines each of which is blank, name@version entries (commas or white space
# between them), or exactly  drop-current-line: true  (purge-staging/drop-staging.sh DROP_CURRENT_LINE). Any other line,
# a lightweight tag (no message of its own: it would read the commit's), or a message naming no entry refuses the run,
# named. Whether each entry is well formed, and served, is drop-staging.sh's to judge: this only reads the message.
#
#   git tag -s drop-production-1 -m 'drop the date-scheme records' -m 'plugin-qualification-records@2026110902 plugin-qualification-records@2026111001' origin/main
set -euo pipefail
usage='usage: production-drop-list.sh <git dir> <tag>'
dir=${1:?$usage}
tag=${2:?$usage}
[ "$(git -C "$dir" cat-file -t "refs/tags/$tag" 2>/dev/null)" = tag ] ||
    { echo "refused $tag: not an annotated tag; the drop list is the tag's own message" >&2; exit 1; }
# the message without its signature
body=$(git -C "$dir" tag -l --format='%(contents:body)' "$tag")
entries=()
current=false
bad=0
while IFS= read -r line; do
    t=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<< "$line")
    [ -n "$t" ] || continue
    if [ "$t" = 'drop-current-line: true' ]; then current=true; continue; fi
    read -r -a ws <<< "${t//,/ }"
    ok=1
    for w in "${ws[@]}"; do [[ $w == ?*@?* ]] || ok=0; done
    if [ "$ok" = 1 ]; then entries+=("${ws[@]}"); else echo "refused line of $tag: '$t' is neither name@version entries nor 'drop-current-line: true'" >&2; bad=1; fi
done <<< "$body"
[ "$bad" = 0 ] || { echo "the message of $tag is not a drop list: nothing was removed" >&2; exit 1; }
[ "${#entries[@]}" -gt 0 ] || { echo "refused $tag: its message names no name@version entry" >&2; exit 1; }
echo "drop=$(IFS=,; echo "${entries[*]}")"
echo "drop-current-line=$current"
