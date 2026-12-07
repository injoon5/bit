#!/bin/sh
# The container's server: `wrangler dev` in local mode only (nothing reaches Cloudflare), with
# persistence in /data, no file watching UI, no reload script. Same code as the Cloudflare Worker.
# ACCESS_TEAM_DOMAIN and ACCESS_AUD pass through when set (Cloudflare Access in front);
# leave them unset and the server signs devices in with setup codes.
# DEV_AUTH=1 is for tests only: anyone who can reach the server can then sign in.
set -eu
set -- --ip 0.0.0.0 --port "${PORT:-8787}" --persist-to /data \
  --show-interactive-dev-session=false --live-reload=false --log-level "${LOG_LEVEL:-info}"
for name in ACCESS_TEAM_DOMAIN ACCESS_AUD DEV_AUTH; do
  value=$(printenv "$name" || true)
  [ -n "$value" ] && set -- "$@" --var "$name:$value"
done
exec /app/node_modules/.bin/wrangler dev "$@"
