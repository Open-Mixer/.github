#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# served-change.sh <version> <record> <built commit> <change base> <change label>   (run in the checkout, at HEAD)
#
# Judges a change to a tree whose <version> the channel already serves (.github#289), for a merge to devel
# (release-preflight) and a pull request into devel (devel-bump-check) alike:
#   - with a record of the build (<built commit>, read from <record>): the paths from that commit to HEAD;
#   - without one (a version published before the records): the change itself, <change base>..HEAD (a pull request:
#     the merge base of its base and head; a push: github.event.before).
# A served version is republished as its next build number (
# docs/release-operations.md, "Republishing a version"), never refused for want of a raise: every path that can
# change a package (package-paths.sh, EXEMPT as set) is named in a ::notice::, and the exit is 4, BUILD: the next build
# number publishes the change. A change that cannot be judged (an empty, all-zero or unreachable base and no record) is
# BUILT too, by name: an extra build number costs a copy, a silent skip cost a day (2026-12-04). Exempt paths alone exit
# 0: the bytes would be the build's, nothing to publish (named in a notice). Exit 1 is an error of the check itself.
set -euo pipefail
usage='usage: served-change.sh <version> <record> <built commit> <change base> <change label>'
version=${1:?$usage}; rec=${2:?$usage}; built=${3-}; base=${4-}; label=${5:?$usage}
here=$(dirname "$(readlink -f "$0")")
reach() { [ -n "$1" ] && [[ ! $1 =~ ^0+$ ]] && { git cat-file -e "$1^{commit}" 2>/dev/null || git fetch -q origin "$1" 2>/dev/null; }; }
if [ -n "$built" ]; then
    reach "$built" || { echo "::notice::this checkout has no commit $built, which built the served v$version, and cannot fetch it: the next build number publishes this tree"; exit 4; }
    from=$built since="since $built, the build of the served v$version"
else
    reach "$base" ||
        { echo "::notice::v$version is served, $rec does not record the commit that built it, and $label cannot be read (its base is '${base:-none}'): the next build number publishes this tree"; exit 4; }
    from=$base since="in $label, and the served v$version has no build record ($rec)"
fi
"$here/package-paths.sh" --check
changed=$(git diff --name-only "$from" HEAD | "$here/package-paths.sh")
if [ -n "$changed" ]; then
    while IFS= read -r p; do echo "::notice::$p changes the package $since: the next build number publishes it"; done <<< "$changed"
    exit 4
fi
if [ -n "$built" ]; then
    echo "::notice::v$version is served, built by $built, and nothing since changes a package"
else
    echo "::notice::v$version is served and $rec does not record the commit that built it; $label changes no package (exempt paths alone)"
fi
