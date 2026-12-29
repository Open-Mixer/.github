#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Is this run a pull request into devel? Writes devel-pr=true or devel-pr=false to $GITHUB_OUTPUT, and nothing else.
#
#   EVENT RELEASE_PACKAGE BASE_REF REF_TYPE REF_NAME API REPO OWNER TOKEN GITHUB_OUTPUT  devel-pr.sh
#
# A pull request into devel builds and installs against the staging channel (devel -> staging -> prod, .github#270),
# and add-openmixer adds it for one. Two runs are that pull request:
#   - a pull_request (or pull_request_target) event whose base is devel, or integration/<name>: a
#     line cut from devel that is merged back into it, so its code already needs what devel serves;
#   - a workflow_dispatch of a branch that is the head of an OPEN pull request of this repository into devel. ci.yml is
#     dispatch-only (no heavy Action on a push or a pull request): green-merge and devel-chain dispatch it on the pull
#     request's head branch, where github.base_ref is empty, so the base is asked of the API (pulls?head=<owner>:<branch>
#     &base=devel&state=open, the lookup langpacks-fill.yml makes). Without it such a dry run installed from the real
#     channel alone and a devel pull request needing what devel staged went red until that reached production
#     (plugin-qualify#242, run 46883229444).
#   - a workflow_dispatch of a wave merge-train branch (wave/<W>/mtrain/<repo>/<n>, made by wave-trains.sh push-github):
#     a train is a pull request into devel in all but the open request, so it reads devel/rolling and staging too; the
#     branch name says so, with no lookup (a train installed omx-contract 0.25.1 from staging while devel served 0.27.0).
# Anything else is not: a pull request into main (a production pull request reads the real channel alone), a dispatch of
# a branch with no open pull request into devel, a tag, a push, and every channel but OpenMixer's (RELEASE_PACKAGE
# openmixer-release). A lookup that fails is a warning, named, and the run keeps the real channel alone, as before.
set -euo pipefail
: "${GITHUB_OUTPUT:?devel-pr.sh writes its answer to GITHUB_OUTPUT}"
answer() { echo "devel-pr=$1" >> "$GITHUB_OUTPUT"; echo "add-openmixer: $2"; exit 0; }
[ "${RELEASE_PACKAGE:-}" = openmixer-release ] || answer false "the $RELEASE_PACKAGE channel has no staging level here"
case ${EVENT:-} in
  pull_request|pull_request_target)
    [ "${BASE_REF:-}" = devel ] && answer true "a pull request into devel: the staging channel is read"
    case ${BASE_REF:-} in integration/?*) answer true "a pull request into $BASE_REF, a line cut from devel: the staging channel is read" ;; esac
    answer false "a pull request into ${BASE_REF:-?}: the real channel" ;;
  workflow_dispatch) ;;
  *) answer false "a $EVENT run: no pull request" ;;
esac
[ "${REF_TYPE:-}" = branch ] || answer false "a dispatch of the ${REF_TYPE:-?} ${REF_NAME:-?}: no pull request"
case ${REF_NAME:-} in wave/*/mtrain/*) answer true "a dispatch of the merge-train branch $REF_NAME: a run into devel, the devel channel and staging are read" ;; esac
[ -n "${REF_NAME:-}" ] && [ -n "${REPO:-}" ] && [ -n "${OWNER:-}" ] && [ -n "${API:-}" ] \
  || answer false "a dispatch without its branch, repository or API named: no pull request asked for"
body=$(curl -fsS --retry 3 --retry-delay 2 --connect-timeout 20 -G \
  -H "Authorization: Bearer ${TOKEN:-}" -H "Accept: application/vnd.github+json" \
  --data-urlencode "head=$OWNER:$REF_NAME" --data-urlencode base=devel --data-urlencode state=open \
  --data-urlencode per_page=1 "$API/repos/$REPO/pulls" 2>&1) || {
  echo "::warning::add-openmixer: the open pull requests of $REF_NAME could not be read ($(tail -1 <<<"$body")): this run reads the real channel alone, as a run that is no pull request into devel does"
  answer false "lookup failed"
}
compact=$(tr -d '[:space:]' <<<"$body")
case $compact in
  '[]') answer false "a dispatch of $REF_NAME, which heads no open pull request into devel: the real channel" ;;
  '['*) answer true "a dispatch of $REF_NAME, the head of an open pull request into devel: the staging channel is read" ;;
  *) echo "::warning::add-openmixer: the pull request lookup of $REF_NAME answered no list (${compact:0:120}): this run reads the real channel alone"
     answer false "lookup unreadable" ;;
esac
