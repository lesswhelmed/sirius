# Deploying sirius to production (lesswhelmed.com)

Production runs on the shared Hetzner server, next to copt.dev. The general rules for
apps on that box (ports, directories, what not to touch) are in copt-dev's
`docs/deployment/shared-server-app.md`. This file covers sirius only.

Request path: internet → Caddy (80/443, automatic HTTPS) → `127.0.0.1:3003` (web) or
`127.0.0.1:3005` (MCP) under PM2 → PostgreSQL on localhost.

## Production identity

| Property    | Value                                                                    |
| ----------- | ------------------------------------------------------------------------ |
| Domains     | `lesswhelmed.com`, `mcp.lesswhelmed.com`                                 |
| Server      | `<SERVER_IP>` (user `deploy`, key `<SSH_KEY>`); real values in `.env.production` as `DEPLOY_HOST` / `DEPLOY_SSH_KEY` |
| App dir     | `/home/deploy/apps/sirius` (git checkout, HTTPS clone of the public repo) |
| Data dir    | `/home/deploy/data/sirius` (staging, sight, social, originals, archives, quarantine) |
| Logs        | `/home/deploy/logs/sirius-{web,worker,mcp}-{out,error}.log`              |
| Ports       | `3003` web, `3005` MCP, both bound to `127.0.0.1` (3000 = copt.dev)       |
| PM2 procs   | `sirius-web`, `sirius-worker`, `sirius-mcp`                              |
| Database    | Postgres role + database `sirius`                                        |
| Caddy       | `infra/caddy/sirius.caddy` → `/etc/caddy/sites/sirius.caddy` (installed by `deploy.sh`) |

The server address and SSH key path are not stored in the repo. They live in the gitignored
`.env.production` as `DEPLOY_HOST` and `DEPLOY_SSH_KEY` (plus optional `DEPLOY_USER`, default
`deploy`); `scripts/deploy-remote.sh` exits with an error if `DEPLOY_HOST` or `DEPLOY_SSH_KEY`
is missing. In the commands below, `<SERVER_IP>` and `<SSH_KEY>` stand for those values.

The SSH key has a passphrase. Load it once per login session:
`ssh-add --apple-use-keychain <SSH_KEY>`.

## Routine deploys

From your local checkout, with `main` committed:

```sh
bun run deploy
```

`scripts/deploy-remote.sh` reads `.env.production`, pushes `main`, runs `./deploy.sh` on
the server, then checks that `https://lesswhelmed.com` and
`https://mcp.lesswhelmed.com/health` both return 200. It retries for up to ~30s, because on a
first deploy (or a new domain) Caddy needs a few seconds to obtain the TLS certificate.

`deploy.sh` (idempotent) loads nvm + bun → ensures ffmpeg → `git pull --ff-only` (if the pull changed `deploy.sh`, it re-runs
the new version once, so script changes apply on the same deploy) →
creates the data dirs from `.env` (mode 700) → checks each app sees its env →
`bun install --frozen-lockfile` → prisma generate + migrate deploy → builds into
`apps/web/.next-builds/<id>` (`--cache=local:r`: the build reads but never writes the turbo
cache, so ~250 MB builds don't pile up in `.turbo`) and points `current` at it → `pm2 startOrReload` → verifies the expected deployment ID in the HTML served on port 3003 → installs/validates/reloads the Caddy site file → scene backfills → `pm2 save` → keeps the last 3 builds.

### Next.js release skew

Each web build uses its build directory name as its [Next.js deployment ID](https://nextjs.org/docs/app/api-reference/config/next-config-js/deploymentId). At startup, Next pins the target of `current` and reads the ID from that artifact. Changing the symlink alone does not reload an existing process. The deploy stops before saving or pruning builds if a loopback request still serves the old release.

A [missing Server Action](https://nextjs.org/docs/messages/failed-to-find-server-action) can also come from a tab left open across deploys. Keep `NEXT_SERVER_ACTIONS_ENCRYPTION_KEY` stable; it does not preserve actions removed from a build. The deployment ID helps Next detect skew during navigation, but it does not route old requests to the old build or retry a stale mutation. Reload the tab and retry the intended action. If a fresh tab still fails, check the served deployment before restarting anything:

```sh
expected=$(readlink apps/web/.next-builds/current)
bash scripts/verify-web-release.sh http://127.0.0.1:3003/ "$expected" 1
bash scripts/verify-web-release.sh https://lesswhelmed.com/ "$expected" 1
```

Run these commands on the server from the repo root. Builds made before deployment IDs were enabled do not have the HTML marker.

## Environment

`.env.production` (gitignored, local) is the source of truth for the server's
`/home/deploy/apps/sirius/.env`. `bun run env:production` creates a template if it is
missing (never overwrites). After changing it, push it to the server and redeploy:

```sh
scp -i <SSH_KEY> .env.production deploy@<SERVER_IP>:/home/deploy/apps/sirius/.env.new
ssh -i <SSH_KEY> deploy@<SERVER_IP> \
  'cd ~/apps/sirius && install -m 600 .env.new .env && rm .env.new'
bun run deploy
```

All runtime paths in it (`INGEST_STAGING_DIR`, `SIGHT_IMAGE_DIR`, `SOCIAL_IMAGE_DIR`,
`ORIGINALS_DIR`, `ARCHIVES_DIR`, `QUARANTINE_DIR`) must point under
`/home/deploy/data/sirius`; `deploy.sh` refuses to run if any is unset.

## First-time setup (done 2026-12-08; kept for rebuilds)

sirius moved here from the old Linode server (now unreachable) on 2026-12-08
with a **fresh, empty database**: no users, posts or media were carried over.

Run as `deploy` on the server, after `source ~/.nvm/nvm.sh; export PATH="$HOME/.bun/bin:$PATH"`.

1. **Caddy import:** the main Caddyfile must end with `import /etc/caddy/sites/*.caddy`.
   From the copt-dev repo: `bun run server:caddy`.
2. **Database:**

   ```sh
   sudo -u postgres psql -c "CREATE ROLE sirius LOGIN PASSWORD '<password>';"
   sudo -u postgres createdb -O sirius sirius
   ```

   Put the same password in `DATABASE_URL` in `.env.production`.
3. **Code:** `git clone https://github.com/lesswhelmed/sirius.git ~/apps/sirius`
4. **Env:** copy `.env.production` to `~/apps/sirius/.env`, mode 600 (see above).
5. **Deploy:** `bun run deploy` from your laptop.
6. **Check:** `pm2 status`, then `curl -sI https://lesswhelmed.com`.

## Verification (server)

```sh
pm2 status                                    # sirius-* online, restart count not climbing
pm2 logs sirius-web --lines 100
pm2 logs sirius-worker --lines 100
curl -s -o /dev/null -w '%{http_code}\n' 127.0.0.1:3003
curl -s 127.0.0.1:3005/health
```

End to end: submit a URL or note (web composer or mobile), confirm the
`IngestSubmission` row moves `pending → processing → completed` and a post appears.

## Rollback

```sh
cd /home/deploy/apps/sirius/apps/web/.next-builds
ls -1dt */                       # builds, newest first
ln -sfn <previous-build-id> current
pm2 reload sirius-web
```

To roll back code: check out the previous commit on `main`, push, `bun run deploy`.

## Shared-server etiquette

Don't touch copt.dev's PM2 processes, port 3000, the `coptdev` database or
`/home/deploy/apps/copt-dev`. Never run `pm2 delete all` / `pm2 kill`, or `pm2 save` while
someone else's app is stopped. Don't restart Postgres or Caddy, or reboot, without telling
the other app owners (`systemctl reload caddy` is fine and is what `deploy.sh` does).

## Backups

Every night at 03:30 UTC a systemd timer runs `pg_dump` on the `sirius` database and tars
`originals`, `sight` and `social`. The results go to `/var/backups/sirius/`, with 7 daily
and 4 weekly copies kept. On the 1st of each month a second timer restores the newest
dump into a throwaway database and checks it. To pull copies to your computer, run
`bash scripts/ops/pull-prod-backups.sh`. Install, check and disaster-restore steps are in
`infra/backup/README.md`. The backups stay on the server and on your computer only;
nothing is stored off-site yet. They also don't include the root `.env`, so keep its
secrets in a password manager.

## Server hardening (applied 2026-12-09/10)

The repo is public and its git history contains the server address, so the server must be
safe even when an attacker knows where it is. These rules are now in force:

- **SSH:** only key logins as `deploy` are allowed. Our settings live in
  `/etc/ssh/sshd_config.d/10-sirius-hardening.conf`: `AllowUsers deploy`,
  `MaxAuthTries 3`, `LoginGraceTime 30`, X11/agent forwarding off, `authorized_keys` only.
  Copt-dev owns `00-copt-hardening.conf`, which turns off root and password login. If your
  ssh-agent holds several keys, connect with `-o IdentitiesOnly=yes -i <key>`, or the 3-try
  limit can reject you. ssh is socket-activated: after editing a drop-in, run
  `sudo sshd -t && sudo systemctl reload ssh.service`. Never restart `ssh.socket`. Before
  any SSH, sudo or firewall change, keep a second session open and test a fresh login.
- **fail2ban:** `/etc/fail2ban/jail.local` sets the sshd jail to 4 retries and a 1h ban
  that doubles on repeat offences, up to 1 week. The `recidive` jail bans repeat offenders
  on all ports for 1 week. If you lock yourself out, run `sudo fail2ban-client unban --all`
  from the Hetzner console.
- **Caddy admin API:** it listens only on the unix socket `/run/caddy/admin.sock` (mode
  0600, owned by `caddy`). Copt-dev's Caddyfile sets this. `systemctl reload caddy` still
  works; `127.0.0.1:2019` is gone.
- **Postgres:** each app's role can connect only to its own database
  (`REVOKE CONNECT, TEMP … FROM PUBLIC`).
- **Files:** deploy's shells use `umask 027` (set in `~/.bashrc` and `~/.profile`).
  `~/.pm2/dump.pm2` is 600 and `/home/deploy/data/sirius` is 700. The server `.env` holds
  runtime keys only; the `DEPLOY_*` keys stay in your local `.env.production`.
- **Host:** 2 GB swapfile with `vm.swappiness=10`, plus sysctls in
  `/etc/sysctl.d/60-net-hardening.conf` (no ICMP redirects, log martians).
- **Patching:** unattended-upgrades installs security updates nightly, and `needrestart`
  may restart services on its own (PM2, Postgres, ssh), causing a short blip for both apps.
  Kernel updates need a reboot. Agree a time with the copt.dev owner, then check
  `/var/run/reboot-required`.
- **Still open:** `deploy` has passwordless sudo for everything, and every app runs as
  `deploy`. Scoping that is a staged change shared with copt.dev, and copt-dev's
  `provision.sh` rewrites the sudoers rule. Don't remove `NOPASSWD` until `deploy` has a
  password and both deploy flows are updated.

## Mobile release (Expo / EAS)

`apps/mobile/eas.json` already points `preview` and `production` at
`https://lesswhelmed.com`. The server `.env` **must** include
`AUTH_TRUSTED_ORIGINS=siriusapp://` or Better Auth rejects the Expo deep-link callback.

```sh
bun --cwd apps/mobile build:preview   # internal build to verify prod connectivity
bun --cwd apps/mobile build:prod      # store build (clean committed tree required)
bun --cwd apps/mobile update:prod     # OTA JS push after a native release
```
