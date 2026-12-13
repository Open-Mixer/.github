# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Sourced by the tests that serve a throwaway apt tree over HTTP. serve_tree <dir> <file under dir>: serves <dir> on
# 127.0.0.1 at a port the kernel picks (never a fixed one: a job sharing the host's network found another service on
# 8080, and apt read that service's 404 as the tree's), then fetches <file> and compares it with the one on disk, so the
# server that answers is proved to be this one. Sets SERVE_PORT and SERVE_PID; the caller kills SERVE_PID.
# Returns 1, naming why, when the server does not start or another one answers.
serve_tree() {
  local dir=$1 probe=$2 log
  log=$(mktemp)
  (cd "$dir" && exec python3 -u -m http.server 0 --bind 127.0.0.1 > "$log" 2>&1) &
  SERVE_PID=$! SERVE_PORT=
  for _ in $(seq 1 50); do
    SERVE_PORT=$(sed -n 's/^Serving HTTP on .* port \([0-9][0-9]*\) .*/\1/p' "$log" | head -1)
    [ -n "$SERVE_PORT" ] && break
    kill -0 "$SERVE_PID" 2>/dev/null || break
    sleep 0.1
  done
  [ -n "$SERVE_PORT" ] || { echo "serve_tree: the HTTP server for $dir did not start: $(cat "$log")" >&2; rm -f "$log"; return 1; }
  rm -f "$log"
  python3 -I -c 'import sys, urllib.request
got = urllib.request.urlopen(sys.argv[1], timeout=10).read()
sys.exit(0 if got == open(sys.argv[2], "rb").read() else 1)' "http://127.0.0.1:$SERVE_PORT/$probe" "$dir/$probe" \
    || { echo "serve_tree: 127.0.0.1:$SERVE_PORT does not answer $probe as $dir holds it: another server answers there" >&2; return 1; }
}
