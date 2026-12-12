#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# wait.sh <url> <level> <kind> <version> <package>... | --self-test
#
# Exit 0 once <url>/[<level>/]<kind>/cells.tsv (header `# package	version	set	cells`) holds a row whose package matches one
# of <package> (a glob) at <version>; 1 after LIVE_TIMEOUT seconds (default 1800) without one, naming the file and the
# versions it serves of those packages; 2 for a usage error. A file that does not answer 200 is read again, never taken
# for an answer. LIVE_INTERVAL (default 30) is the pause between reads.
set -uo pipefail
usage='usage: wait.sh <url> <level> <kind> <version> <package>... | --self-test'

served() { # <cells.tsv> <version> <package>...: exit 0 when a row names one of the packages at the version
  local f=$1 v=$2; shift 2
  local p ver _ name
  while IFS=$'\t' read -r p ver _; do
    [ "${p#\#}" = "$p" ] || continue
    [ "$ver" = "$v" ] || continue
    for name in "$@"; do
      # shellcheck disable=SC2254 # a package name may be a glob
      case $p in $name) return 0 ;; esac
    done
  done < "$f"
  return 1
}

if [ "${1:-}" = --self-test ]; then
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT; fail=0
  printf '# package\tversion\tset\tcells\nlibplugin-qualification-db\t0.1.11\tfull\tfc45/x86_64\nplugin-qualify\t0.25.0\tquick\tfc45/x86_64\n' > "$t/cells.tsv"
  chk() { # <want rc> <name> <version> <package>...
    local want=$1 name=$2 rc=0; shift 2
    served "$t/cells.tsv" "$@" || rc=$?
    if [ "$rc" = "$want" ]; then echo "ok   $name"; else echo "FAIL $name (rc $rc)"; fail=1; fi
  }
  chk 0 "a served version is live" 0.25.0 plugin-qualify
  chk 1 "another version is not" 0.25.1 plugin-qualify
  chk 0 "a glob names a binary package" 0.1.11 'libplugin-*'
  chk 1 "the header is never a row" version package
  chk 1 "a package of another name is not" 0.25.0 plugin-hostd
  # the whole loop against a file:// channel: a served row answers at once, a missing one times out naming the file
  mkdir -p "$t/ch/staging/rpm"; cp "$t/cells.tsv" "$t/ch/staging/rpm/cells.tsv"
  if LIVE_TIMEOUT=5 LIVE_INTERVAL=1 bash "$0" "file://$t/ch" staging rpm 0.25.0 plugin-qualify >/dev/null 2>&1; then echo "ok   the loop returns once served"; else echo "FAIL the loop did not see a served row"; fail=1; fi
  if out=$(LIVE_TIMEOUT=2 LIVE_INTERVAL=1 bash "$0" "file://$t/ch" staging rpm 9.9.9 plugin-qualify 2>&1); then
    echo "FAIL a missing version passed"; fail=1
  elif grep -q 'staging/rpm/cells.tsv' <<<"$out" && grep -q '0.25.0' <<<"$out"; then
    echo "ok   a timeout names the file and what it serves"
  else
    echo "FAIL the timeout said: $out"; fail=1
  fi
  if LIVE_TIMEOUT=2 LIVE_INTERVAL=1 bash "$0" "file://$t/none" '' rpm 0.25.0 plugin-qualify >/dev/null 2>&1; then
    echo "FAIL an unreadable channel passed"; fail=1
  else
    echo "ok   an unreadable channel is not live"
  fi
  exit "$fail"
fi

[ "$#" -ge 5 ] || { echo "$usage" >&2; exit 2; }
url=${1%/} level=${2%/} kind=$3 version=${4#v}; shift 4
case $kind in rpm|deb) ;; *) echo "::error::kind is rpm or deb, not '$kind'" >&2; exit 2 ;; esac
file=$url/${level:+$level/}$kind/cells.tsv
deadline=$(( $(date +%s) + ${LIVE_TIMEOUT:-1800} ))
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
while :; do
  if curl -fsS --retry 3 --retry-delay 2 --connect-timeout 20 -o "$tmp" "$file" 2>/dev/null && head -1 "$tmp" | grep -q $'^# package\tversion'; then
    if served "$tmp" "$version" "$@"; then
      echo "$file serves $* at $version"
      exit 0
    fi
  fi
  [ "$(date +%s)" -lt "$deadline" ] || break
  sleep "${LIVE_INTERVAL:-30}"
done
# shellcheck disable=SC2254 # a package name may be a glob
have=$(awk -F'\t' 'NR > 1 { print $1 " " $2 }' "$tmp" 2>/dev/null | while read -r p v; do for n in "$@"; do case $p in $n) echo "$p $v"; break ;; esac; done; done | paste -sd, -)
echo "::error::after ${LIVE_TIMEOUT:-1800}s $file does not serve $* at $version (it serves: ${have:-none of them}); the channel is written by our hosts (pkg.0cs.lan)"
exit 1
