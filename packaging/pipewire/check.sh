#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Prove the installed pipewire serves JACK clients through pw-jack.
#
#   check.sh [version]       the pipewire version the server must report (default: the installed pipewire-bin's)
#
# Runs as root in a Debian container with the pipewire packages under test installed, plus jack-example-tools. Starts
# the pipewire daemon with its own config (no session manager, no systemd) in a private XDG_RUNTIME_DIR, then:
#   - pw-jack makes jack_lsp load pipewire-jack's libjack, not jack2's;
#   - the daemon reports the installed version;
#   - a JACK client (jack_metro) registers its port, jack_lsp lists it, and it is gone after the client closes.
# Exit 0 PASS, 1 FAIL naming the first step that failed, 2 the check could not run.
set -uo pipefail

want=${1:-$(dpkg-query -W -f='${Version}' pipewire-bin 2>/dev/null)}
for c in pipewire pw-jack pw-cli jack_lsp jack_metro; do
    command -v "$c" >/dev/null || { echo "check: no $c installed" >&2; exit 2; }
done
work=$(mktemp -d)
export XDG_RUNTIME_DIR=$work/run
mkdir -m 700 "$XDG_RUNTIME_DIR"
pw_pid='' metro_pid=''
cleanup() { kill "$metro_pid" "$pw_pid" 2>/dev/null; wait 2>/dev/null; rm -rf "$work"; }
trap cleanup EXIT
fail() { echo "check: FAIL, $*"; tail -5 "$work/pipewire.log" 2>/dev/null; exit 1; }

dpkg-query -W -f='check: ${Package} ${Version}\n' pipewire-bin pipewire-jack libpipewire-0.3-0t64 libspa-0.2-modules
pipewire >"$work/pipewire.log" 2>&1 &
pw_pid=$!
for _ in $(seq 1 100); do [ -S "$XDG_RUNTIME_DIR/pipewire-0" ] && break; sleep 0.1; done
[ -S "$XDG_RUNTIME_DIR/pipewire-0" ] || fail "pipewire did not open its socket"

lib=$(pw-jack sh -c 'ldd "$(command -v jack_lsp)"' | awk '/libjack\.so\.0/ {print $3; exit}')
case $lib in */pipewire-0.3/jack/*) ;; *) fail "pw-jack jack_lsp loads libjack from '${lib:-nowhere}', not pipewire-jack's" ;; esac
echo "check: pw-jack jack_lsp loads $lib"

served=$(pw-cli info 0 2>/dev/null | sed -n 's/^[[:space:]]*\*\?[[:space:]]*version: "\(.*\)"$/\1/p' | head -1)
case $want in "$served"-*|"$served") ;; *) fail "the server reports version '${served:-none}', the package is $want" ;; esac
echo "check: the server reports $served"

pw-jack jack_lsp >"$work/before" 2>&1 || fail "pw-jack jack_lsp exits $?: $(tr '\n' ' ' <"$work/before")"
pw-jack jack_metro -b 120 -n omxcheck >"$work/metro.log" 2>&1 &
metro_pid=$!
for _ in $(seq 1 100); do pw-jack jack_lsp 2>/dev/null | grep -q '^omxcheck:' && break; sleep 0.1; done
pw-jack jack_lsp >"$work/with" 2>&1 || fail "pw-jack jack_lsp exits $? with a client open"
grep -q '^omxcheck:' "$work/with" || fail "jack_lsp does not list jack_metro's port: $(tr '\n' ' ' <"$work/with")"
echo "check: jack_lsp lists $(grep '^omxcheck:' "$work/with" | tr '\n' ' ')"
kill "$metro_pid"; wait "$metro_pid" 2>/dev/null; metro_pid=
for _ in $(seq 1 50); do pw-jack jack_lsp 2>/dev/null | grep -q '^omxcheck:' || break; sleep 0.1; done
pw-jack jack_lsp 2>/dev/null | grep -q '^omxcheck:' && fail "jack_metro's port is still listed after it closed"
echo "check: PASS, pipewire $served serves JACK clients through pw-jack"
