#!/bin/bash
# Typecheck the Worker, start a throwaway `wrangler dev`, run Server/test/*.mjs against it, stop it.
# test/setup-*.mjs (setup-code mode) get their own fresh instance with no Access vars and no DEV_AUTH.
# Usage: tools/server-test.sh [test/name.mjs …]   (default: every test file)
case "${1:-}" in -h|--help) sed -n '2,4p' "$0" | cut -c3-; exit 0;; esac
cd "$(dirname "$0")/../Server" || exit 1
[ -d node_modules ] || npm ci --silent || exit 1
[ -f .dev.vars ] || printf 'DEV_AUTH=1\nACCESS_TEAM_DOMAIN=\nACCESS_AUD=\n' > .dev.vars
npx tsc --noEmit || exit 1
SCRATCH=$(mktemp -d -t bit-server-test)
PIDS=()
trap 'for p in "${PIDS[@]}"; do kill $p 2>/dev/null; done; pkill -f "wrangler.*--persist-to $SCRATCH" 2>/dev/null; rm -rf "$SCRATCH"' EXIT
# start NAME [wrangler args…]: a wrangler dev on a free port; prints the port.
start() {
  local port=$((8800 + RANDOM % 100)) name=$1; shift
  npx wrangler dev --port $port "$@" > "$SCRATCH/$name.log" 2>&1 &
  PIDS+=($!)
  for _ in $(seq 60); do curl -s "http://127.0.0.1:$port/api/health" >/dev/null && break; sleep 0.5; done
  PORT=$port
}
files=("$@"); [ ${#files[@]} = 0 ] && files=(test/*.mjs)
fail=0
for f in "${files[@]}"; do
  case "$(basename "$f")" in
    setup-*)
      printf 'DEV_AUTH=\nACCESS_TEAM_DOMAIN=\nACCESS_AUD=\n' > "$SCRATCH/setup.env"
      start "setup-$(basename "$f")" --persist-to "$SCRATCH/$(basename "$f")" --env-file "$SCRATCH/setup.env"; port=$PORT;;
    *) [ -z "${DEV_PORT:-}" ] && { start dev --persist-to "$SCRATCH/dev"; DEV_PORT=$PORT; }; port=$DEV_PORT;;
  esac
  out=$(node "$f" "http://127.0.0.1:$port" 2>&1) || { echo "$out" | rg 'FAIL' ; echo "FAILED: node Server/$f"; fail=1; continue; }
  echo "$f: $(echo "$out" | tail -1)"; [ -n "${VERBOSE:-}" ] && echo "$out"
done
exit $fail
