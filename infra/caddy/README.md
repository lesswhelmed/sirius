# Caddy for sirius

`sirius.caddy` is this app's site file on the shared Hetzner server: `lesswhelmed.com`
(→ `127.0.0.1:3003`, PM2 `sirius-web`) and `mcp.lesswhelmed.com` (→ `127.0.0.1:3005`,
PM2 `sirius-mcp`).

## How it reaches the server

The main `/etc/caddy/Caddyfile` belongs to copt-dev's provisioning (`deploy/Caddyfile` in
the copt-dev repo). It serves copt.dev and ends with `import /etc/caddy/sites/*.caddy`.
**Never edit the main Caddyfile on the server, and never put sirius blocks in it.**

`deploy.sh` installs `sirius.caddy` as `/etc/caddy/sites/sirius.caddy` on every deploy:

1. If the file is unchanged, it does nothing.
2. Otherwise it backs up the old file, installs the new one, and runs
   `caddy validate` on the whole config (main Caddyfile plus every site file).
3. If validation passes, it reloads Caddy. If it fails, it restores the backup and
   stops the deploy, so a broken site file never reaches Caddy.

So to change the proxy: edit `sirius.caddy`, commit, `bun run deploy`.

Snippet names are global across all site files, so ours are prefixed (`sirius_headers`).

## Media and private files

There is no `file_server`. `/sight/*` and `/social/*` are served by the Next route
handlers (`apps/web/app/{sight,social}/[...path]`) from `SIGHT_IMAGE_DIR` /
`SOCIAL_IMAGE_DIR` under `/home/deploy/data/sirius/`. Caddy gets no read access to
`/home/deploy` (don't add `caddy` to the `deploy` group). Private originals, archives and
quarantine are in the same data dir and are only reachable through owner- or token-gated
API routes.

## Checking it on the server

```sh
sudo bash -c 'set -a; . /etc/caddy/acme.env; caddy validate --adapter caddyfile --config /etc/caddy/Caddyfile'
journalctl -u caddy --since "-10m" --no-pager | tail -30
curl -sI https://lesswhelmed.com | head -1
curl -s https://mcp.lesswhelmed.com/health
```
