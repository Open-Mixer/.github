#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Prove the installed LinuxSampler loads an SFZ whose regions set loccN/hiccN on two controllers (LinuxSampler r3593).
#
#   check.sh
#
# Runs as root in a Debian container with the linuxsampler package under test installed, plus jackd2 and perl. Writes
# a one-second tone and an SFZ beside it with the shape of Zynthian's Accurate Salamander Grand: a keyed region, and a
# pedal-noise region that only CC 64 triggers and CC 22 gates (on_locc64, locc22). Starts jackd on the dummy backend
# without realtime, starts linuxsampler, and over LSCP creates a JACK output, an SFZ channel and loads the SFZ.
#
# Exit 0, LOADS: the load answers OK, the channel reports the instrument loaded (INSTRUMENT_STATUS: 100) and the
# sampler is still running. Exit 1, CRASH: the sampler died or the load did not answer OK. Exit 2: the check could
# not run (no linuxsampler, no jackd, the LSCP port never opened).
set -uo pipefail

command -v linuxsampler >/dev/null || { echo "check: no linuxsampler installed" >&2; exit 2; }
command -v jackd >/dev/null || { echo "check: no jackd installed" >&2; exit 2; }
work=$(mktemp -d)
# a port of its own: a sampler that died holding a connection leaves its port in TIME_WAIT, and LinuxSampler binds
# without SO_REUSEADDR, so the next run on the same port waits 180 s for it and gives up
port=${LSCP_PORT:-$((20000 + $$ % 10000))}

# a 1 s, 440 Hz, 16-bit mono tone at 48 kHz, -6 dBFS
perl -e '
    my ($rate, $n) = (48000, 48000);
    my $data = pack("s<*", map { int(16384 * sin(2 * 3.141592653589793 * 440 * $_ / $rate)) } 0 .. $n - 1);
    print "RIFF", pack("V", 36 + length $data), "WAVEfmt ", pack("VvvVVvv", 16, 1, 1, $rate, $rate * 2, 2, 16),
        "data", pack("V", length $data), $data;
' >"$work/tone.wav"
cat >"$work/two-cc.sfz" <<'EOF'
// the shape of AccurateSalamanderGrand-Z.sfz: a keyed region, and a pedal noise CC 64 triggers and CC 22 gates
<region> sample=tone.wav lokey=0 hikey=127 pitch_keycenter=69
<region> sample=tone.wav hikey=-1 locc22=64 hicc22=127 on_locc64=64 on_hicc64=127
EOF

dpkg-query -W -f='check: ${Package} ${Version}\n' linuxsampler 2>/dev/null
pkill -9 -x jackd 2>/dev/null
pkill -9 -x linuxsampler 2>/dev/null
rm -rf /dev/shm/jack*
jackd --no-realtime -d dummy -r 48000 -p 256 >"$work/jackd.log" 2>&1 &
jackd_pid=$!
linuxsampler --lscp-port "$port" >"$work/ls.log" 2>&1 &
ls_pid=$!
stop() { kill -9 "$ls_pid" "$jackd_pid" 2>/dev/null; wait "$ls_pid" "$jackd_pid" 2>/dev/null; }

up=
for _ in $(seq 1 300); do
    if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then up=1; break; fi
    kill -0 "$ls_pid" 2>/dev/null || break
    sleep 0.1
done
if [ -z "$up" ]; then
    echo "check: the LSCP port $port never opened" >&2
    tail -5 "$work/ls.log" >&2
    stop
    exit 2
fi

# lscp <command>...: one connection, each command's answer up to its terminator, in order
lscp() {
    exec 3<>"/dev/tcp/127.0.0.1/$port" || return 1
    local cmd line
    for cmd in "$@"; do
        printf '%s\r\n' "$cmd" >&3
        echo "> $cmd"
        while IFS= read -r -t 60 line <&3; do
            line=${line%$'\r'}
            echo "$line"
            case $line in OK*|ERR*|WRN*|.) break ;; esac
        done
    done
    exec 3>&-
}
# in a subshell: a sampler that dies mid-load resets the connection, and the next write's SIGPIPE ends only that
(lscp "CREATE AUDIO_OUTPUT_DEVICE JACK" "ADD CHANNEL" "LOAD ENGINE SFZ 0" "SET CHANNEL AUDIO_OUTPUT_DEVICE 0 0" \
    "LOAD INSTRUMENT '$work/two-cc.sfz' 0 0" "GET CHANNEL INFO 0") >"$work/lscp.out" 2>&1
sleep 1
alive=0
kill -0 "$ls_pid" 2>/dev/null && alive=1
sed 's/^/check: /' "$work/lscp.out"
stop

load=$(sed -n "/^> LOAD INSTRUMENT/{n;p}" "$work/lscp.out")
if [ "$alive" = 0 ]; then
    echo "check: CRASH, linuxsampler died loading an SFZ gated by two controllers"
    { tail -3 "$work/ls.log"; echo; } | sed 's/^/check: /'
    exit 1
fi
if [ "${load%%[[:space:]]*}" != OK ] || ! grep -q '^INSTRUMENT_STATUS: 100$' "$work/lscp.out"; then
    echo "check: CRASH, the load answered '$load', not OK with the instrument loaded"
    exit 1
fi
echo "check: LOADS, an SFZ gated by two controllers (locc22, on_locc64) loads and the sampler runs"
