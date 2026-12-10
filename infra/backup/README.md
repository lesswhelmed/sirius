# Production backups (on-box)

Nightly backup of the Lesswhelmed (`sirius`) database and user media, kept on the
server and pulled to the operator's computer on demand. Off-site storage is not set
up yet. Until it is, `scripts/ops/pull-prod-backups.sh` is the only copy that lives
off the server.

| File | Installed as |
|---|---|
| `sirius-backup.sh` | `/usr/local/sbin/sirius-backup` (root:root 0755) |
| `sirius-restore-test.sh` | `/usr/local/sbin/sirius-restore-test` (root:root 0755) |
| `sirius-backup.{service,timer}` | `/etc/systemd/system/` (root:root 0644): daily at 03:30 UTC |
| `sirius-restore-test.{service,timer}` | `/etc/systemd/system/` (root:root 0644): 1st of each month at 04:30 UTC |

The restore test treats the dump as **untrusted**. The `sirius` role owns every object
in it, so a compromised app could plant functions that would run as superuser if
`postgres` replayed the dump. The test therefore restores into a throwaway PostgreSQL
instance owned by the unprivileged system user `sirius-restore`. That instance listens
only on a unix socket in a private temp dir and is deleted afterwards. The live DB is
read only through `pg_catalog` statistics.

Output goes to `/var/backups/sirius/` (`root:deploy`: directories 0750, files 0640):

- `db/`: `pg_dump` custom-format files, checked with `pg_restore --list`
- `files/`: `tar.zst` of `originals`, `sight` and `social`, checked with `zstd -t`
- `weekly/`: Sunday hardlinks

Every artifact has a `.sha256` file next to it. Retention: 7 daily copies and 4 weekly ones. Not backed up: `ingest-staging` (transient), `archives`
(regenerable export zips) and `quarantine` (flagged material, which must not leave the
box). Only the `sirius` DB is backed up; other tenants on the server are untouched.

## Install / update (on the server, as deploy)

```sh
cd ~/apps/sirius
sudo install -m 0755 -o root -g root infra/backup/sirius-backup.sh /usr/local/sbin/sirius-backup
sudo install -m 0755 -o root -g root infra/backup/sirius-restore-test.sh /usr/local/sbin/sirius-restore-test
sudo install -m 0644 -o root -g root infra/backup/sirius-{backup,restore-test}.{service,timer} /etc/systemd/system/
sudo install -d -m 0750 -o root -g deploy /var/backups/sirius
# unprivileged owner of the restore test's throwaway Postgres instance (once)
getent passwd sirius-restore >/dev/null || sudo useradd --system --user-group --no-create-home \
  --home-dir /nonexistent --shell /usr/sbin/nologin sirius-restore
sudo systemctl daemon-reload
sudo systemctl start sirius-backup.service && sudo systemctl start sirius-restore-test.service
sudo systemctl enable --now sirius-backup.timer sirius-restore-test.timer
```

## Check

```sh
systemctl list-timers 'sirius-*'
journalctl -u sirius-backup -u sirius-restore-test -n 50 --no-pager
ls -la /var/backups/sirius/db /var/backups/sirius/files
```

## Pull to your computer

```sh
bash scripts/ops/pull-prod-backups.sh   # → ~/Backups/lesswhelmed-prod (override: SIRIUS_BACKUP_LOCAL)
```

This never deletes local files, so your copy keeps history beyond what the server
retains. It verifies every `.sha256` after the pull.

## Restore (disaster)

On a fresh cluster, as postgres:

```sh
createuser sirius && psql -c "\password sirius"   # same password as DATABASE_URL in .env
createdb -O sirius sirius
pg_restore --no-owner --role=sirius --exit-on-error -d sirius db/sirius-<UTC>.dump
```

Then, as root (the target directory must exist):

```sh
install -d -m 0700 -o deploy -g deploy /home/deploy/data/sirius
tar --zstd -xf files/sirius-files-<UTC>.tar.zst -C /home/deploy/data/sirius
chown -R deploy:deploy /home/deploy/data/sirius
```

**Not in these backups:** the root `.env` secrets (`BETTER_AUTH_SECRET`,
`NEXT_SERVER_ACTIONS_ENCRYPTION_KEY`, API keys). Keep a copy in your password manager.
Without `BETTER_AUTH_SECRET` a restored DB still works, but every session is invalidated.

**Failure alerts:** none yet. A failed run shows as a failed unit
(`systemctl --failed`). The monthly restore test and the pull script both flag a newest
dump older than 48h.
