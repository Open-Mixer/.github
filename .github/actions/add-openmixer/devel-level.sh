#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Which devel channel does this run read? Writes channel=<devel/...> or channel= (none) to $GITHUB_OUTPUT.
#
#   WAVE BASES RELEASE_PACKAGE DEVEL_PR PUSH_DEVEL GITHUB_OUTPUT  devel-level.sh
#
# Pre:  WAVE is the caller's devel-channel input (empty, <name> or devel/<name>); BASES its devel-base input (empty, or
#       space-separated waves); DEVEL_PR is devel-pr.sh's answer; PUSH_DEVEL is 'true' on a push to devel.
# Post: there is ONE devel channel (`channel-level.sh devel`, devel/rolling; owner ruling 2026-12-07: no per-wave
#       channel, no base wave, no variable choosing a channel). A run of the OpenMixer channel that is a pull request
#       into devel (or a dispatch of its head), a push to devel, or one whose caller names a devel channel reads it;
#       every other run reads none. A caller naming another devel tree (a repository variable a wave tool left,
#       OMX_DEVEL_CHANNEL) reads the one channel in its place, and any devel-base is read by nobody: each is named in a
#       ::warning::, never dropped silently (omx-plugins#243, 2026-12-08: the wave n36 and four bases from the variables
#       while omx-clap-core#262 read devel/rolling). Nothing else is written.
set -euo pipefail
: "${GITHUB_OUTPUT:?devel-level.sh writes its answer to GITHUB_OUTPUT}"
here=$(dirname "$(readlink -f "$0")")
one=$("$here/../publish-rpms/channel-level.sh" devel)
read -ra bases <<<"${BASES:-}"
if [ ${#bases[@]} -gt 0 ]; then
    echo "::warning::add-openmixer: devel-base '${bases[*]}' is not read: there is one devel channel, $one, and no base wave (owner ruling 2026-12-07); drop devel-base, and clear the repository's OMX_DEVEL_BASE"
fi
if [ -n "${WAVE:-}" ]; then
    ch=$one
    [ "devel/${WAVE#devel/}" = "$one" ] \
        || echo "::warning::add-openmixer: devel-channel '$WAVE' is not read: there is one devel channel, $one, read in its place (owner ruling 2026-12-07); drop devel-channel, and clear the repository's OMX_DEVEL_CHANNEL"
elif [ "${RELEASE_PACKAGE:-}" = openmixer-release ] && { [ "${DEVEL_PR:-}" = true ] || [ "${PUSH_DEVEL:-}" = true ]; }; then
    ch=$one
    echo "add-openmixer: no devel-channel named, a run into devel: the one devel channel $ch is read"
else
    ch=
fi
echo "channel=$ch" >> "$GITHUB_OUTPUT"
