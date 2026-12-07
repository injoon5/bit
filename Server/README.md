# bit server

The sync server: one Cloudflare Worker in front of one Durable Object (`Vault`, SQLite), an R2 bucket (`bit-blobs`)
for attachments, shared pages and backups, and the share pages' icons in `public/`. One server is one person's vault.

## Deploy to your Cloudflare account

[![Deploy to Cloudflare](https://deploy.workers.cloudflare.com/button)](https://deploy.workers.cloudflare.com/?url=https://github.com/injoon5/bit/tree/main/Server)

The button copies this folder into a new repository in your GitHub account, creates the Worker `bit-server` (on
`bit-server.<you>.workers.dev`), the Durable Object and the R2 bucket `bit-blobs`, and deploys with Workers Builds.
It reads `wrangler.jsonc`, which has no custom domain and no Cloudflare Access vars, so the server signs devices in
with setup codes: open its address once to see the code.

**Updating.** Your copy is a new repository, not a fork, so GitHub shows no Sync fork button. Run
Actions › **Update bit server** › Run workflow (`.github/workflows/update-server.yml`, which came with the copy). It
copies the latest `Server` folder from this repository, keeps your `wrangler.jsonc`, and pushes; Workers Builds
redeploys on every push to your main branch.

## Run with Docker

```sh
docker run -d --name bit -p 8787:8787 -v bit-data:/data ghcr.io/injoon5/bit-server
```

The image (`Dockerfile`) runs the same Worker code in workerd through wrangler's local runtime: no Cloudflare
account, nothing sent to Cloudflare. `/data` holds the Vault's SQLite database (`v3/do`) and the bucket's files
(`v3/r2`); back it up. Build it yourself with `docker build -t bit-server Server`. `ACCESS_TEAM_DOMAIN` and
`ACCESS_AUD` pass through as env vars when set; leave them unset for setup codes. `.github/workflows/server-image.yml`
(repository root) publishes the image for amd64 and arm64.

## Your own config: wrangler.local.jsonc

Deploying from this checkout with a custom domain or Cloudflare Access: copy `wrangler.jsonc` to
`wrangler.local.jsonc` (git-ignored, never committed, like `Config/Local.xcconfig`), then add the domain and the
Access application's vars to the copy:

```jsonc
  "routes": [{ "pattern": "bit.example.com", "custom_domain": true }],
  "workers_dev": false,
  "vars": { "ACCESS_TEAM_DOMAIN": "https://<team>.cloudflareaccess.com", "ACCESS_AUD": "<audience tag>" },
```

```sh
npx wrangler deploy -c wrangler.local.jsonc
```

A plain `npx wrangler deploy` reads the template `wrangler.jsonc`; never run that against an account set up this way
(it would drop the Access vars and the custom domain from the live Worker). Keep the two configs' bindings in step.

## Development

`npx wrangler dev` with `.dev.vars` = `DEV_AUTH=1` signs in without a code. `tools/server-test.sh` typechecks and
runs `test/*.mjs` against a throwaway `wrangler dev`. `test/sign-in-modes.mjs` starts its own instances: it restarts one vault
under each auth mode, and sets `DEV_CLOCK=1` so an `X-Bit-Now` header can move the clock codes expire by. Never set
`DEV_AUTH` or `DEV_CLOCK` on a deployed server. Set both Access vars or neither: with only one, sign-in answers 503.
