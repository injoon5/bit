# bit server without Cloudflare: the same Worker (src/, wrangler.jsonc) in workerd, through
# wrangler's local runtime (Miniflare). The Vault Durable Object's SQLite database and the
# BLOBS bucket (attachments, shared pages, backups) persist under /data.
#
#   docker build -t bit-server Server
#   docker run -d --name bit -p 8787:8787 -v bit-data:/data bit-server
#
# Published as ghcr.io/injoon5/bit-server by .github/workflows/server-image.yml.
FROM node:22-bookworm-slim

# workerd verifies TLS with the system store (outbound fetches, e.g. Access keys).
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY package.json package-lock.json ./
# Typecheck-only packages aren't needed to run.
RUN npm ci --no-audit --no-fund && npm cache clean --force \
 && rm -rf node_modules/typescript node_modules/@typescript node_modules/@cloudflare/workers-types
COPY tsconfig.json wrangler.jsonc ./
COPY src ./src
COPY public ./public
COPY docker/start.sh ./docker/start.sh

ENV PORT=8787 \
    WRANGLER_SEND_METRICS=false \
    CI=true \
    NODE_ENV=production
VOLUME /data
EXPOSE 8787
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s \
  CMD node -e "fetch('http://127.0.0.1:'+process.env.PORT+'/api/health').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"
CMD ["/app/docker/start.sh"]
