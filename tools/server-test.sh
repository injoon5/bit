#!/bin/bash
# Typecheck the Worker, start a throwaway `wrangler dev`, run Server/test/*.mjs against it, stop it.
# Usage: tools/server-test.sh [test/name.mjs …]   (default: every test file)
case "${1:-}" in -h|--help) sed -n '2,3p' "$0" | cut -c3-; exit 0;; esac
cd "$(dirname "$0")/../Server" || exit 1
[ -d node_modules ] || npm ci --silent || exit 1
[ -f .dev.vars ] || printf 'DEV_AUTH=1\nACCESS_TEAM_DOMAIN=\nACCESS_AUD=\n' > .dev.vars
npx tsc --noEmit || exit 1
PORT=$((8800 + RANDOM % 100))
npx wrangler dev --port $PORT > /tmp/bit-wrangler-$PORT.log 2>&1 &
WR=$!
trap 'kill $WR 2>/dev/null; pkill -f "wrangler.*--port $PORT" 2>/dev/null' EXIT
for _ in $(seq 60); do curl -s "http://127.0.0.1:$PORT/api/health" >/dev/null && break; sleep 0.5; done
files=("$@"); [ ${#files[@]} = 0 ] && files=(test/*.mjs)
fail=0
for f in "${files[@]}"; do
  out=$(node "$f" "http://127.0.0.1:$PORT" 2>&1) || { echo "$out" | rg 'FAIL' ; echo "FAILED: node Server/$f"; fail=1; continue; }
  echo "$f: $(echo "$out" | tail -1)"
done
exit $fail
