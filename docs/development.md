# Development guide

This is the runbook for local Lesswhelmed setup, commands, and troubleshooting. For system design, see the [architecture guide](./architecture.md).

When a startup script or default changes, check the task graph and launch path against the code, update this runbook, then have a reviewer follow the steps without relying on prior context. Keep other guides pointed here instead of copying the setup steps.

## Getting started

Requirements:

- [bun](https://bun.sh) `1.3.14` (the repo pins it via `packageManager`)
- PostgreSQL
- A Gemini API key
- macOS with Xcode and an installed iOS Simulator runtime, if you want the full `bun run dev` stack
- [portless](https://www.npmjs.com/package/portless): the web app installs it as a dev dependency. The root proxy wrappers also need `portless` on `PATH` (`bun add -g portless` if needed).

First-time setup:

```sh
bun install
cp .env.example .env                        # fill in DATABASE_URL, secrets, GEMINI_API_KEY, ...
cp apps/mobile/.env.example apps/mobile/.env
bun run db:generate                         # REQUIRED: the generated Prisma client is gitignored
bun run db:migrate:dev                      # create the schema
bun run worker:setup                        # preflight: checks env, generates INGEST_TOKEN, makes staging/sight dirs
```

`bun run db:generate` is not optional. The client lands in `packages/db/generated/prisma`, which
is gitignored, so typechecking and builds fail until you run it. Run it again after every schema
change.

## Run locally

### Full stack with iOS

On Xcode 27.3, [select an iOS 26.5 simulator first](#ios-273-launch-crash). Then run the stack from the repo root in a terminal that can accept a `sudo` prompt:

```sh
bun run dev
```

[`scripts/dev.sh`](../scripts/dev.sh) boots the selected simulator, starts portless in LAN mode if nothing answers on `127.0.0.1:443`, and attempts to add the portless certificate authority (CA) to the simulator’s keychain. It then runs Turbo’s dev tasks, including web, worker, and mobile. If the wrapper starts the proxy but port 443 remains unreachable, it exits before starting Turbo.

The web app runs at **`https://sirius.local`**. The mobile task checks whether it needs a clean Expo prebuild, verifies the native AI module, then builds for a generic iOS Simulator destination. [`dev-ios.sh`](../apps/mobile/scripts/dev-ios.sh) installs the app, starts Metro on port 8081 (or reuses Metro for this checkout), and sends a launch link to the selected simulator.

Tap **Open** if iOS asks for confirmation. If the link doesn’t open the app, launch **Lesswhelmed** from the simulator’s Home Screen. In the Expo launcher, select `http://127.0.0.1:8081` or enter it manually. To verify the app loaded, sign in with a verified local account, finish setup if prompted, and tap **Catalog**.

**Do not press `i` in Turbo.** When the mobile wrapper starts a new Metro process, it redirects standard input from `/dev/null`. Expo prints its keyboard shortcuts, but they are disabled even in Turbo’s interactive view. Use the simulator window to interact with the app. With Xcode 27.3, open DeviceHub if the window is not visible:

```sh
open -a "$(xcode-select -p)/../Applications/DeviceHub.app"
```

The mobile app reads `apps/mobile/.env`, not the repo-root `.env`. Set `EXPO_PUBLIC_AUTH_BASE_URL=https://sirius.local`.

### iOS 27.3 launch crash

With Xcode 27.3 (build `27C47`), the native build installed on iOS 27.3, but UIKit refused to launch it: `UIScene life cycle is required for apps built with this SDK`. The same build loaded the Lesswhelmed Catalog on **Sirius 6.5 Plus (iOS 26.5)**. This is a native launch failure, not a Metro, portless, or backend issue. Restarting the stack won’t fix it.

Until the app adopts the scene lifecycle, use iOS 26.5 for local mobile work:

1. Stop the current `bun run dev` with **Ctrl+C** if it already targeted another simulator.
2. Use `xcrun simctl list devices available` to find an iPhone under **iOS 26.5**. If the runtime is missing, install it through Xcode.
3. Boot that device and make it the only booted iOS simulator before rerunning `bun run dev`. The wrapper picks the first booted iOS simulator; it does not prefer a runtime or accept a device argument. Shut down only other simulators you can safely interrupt. Use the device window or run `xcrun simctl bootstatus ios_26_5_device_uuid -b` with the UUID from step 2. Confirm the selection with `xcrun simctl list devices booted`.

This is a local simulator workaround, not validation of an App Store build. See the [scene migration plan](./ios-scene-migration-plan.md) for the proposed native fix and release test gates.

### Web and worker without mobile

Stop any existing dev stack first to avoid competing for port 3000 or running a second worker. If you don’t already have the [LAN proxy](#local-dev-urls-portless) on port 443, set it up with `bun run dev:proxy` from an interactive terminal. That command restarts the proxy but does not boot a simulator.

```sh
bun run dev:stack --filter=web --filter=worker
```

This starts only web and worker. Once the web server is ready, open `https://sirius.local` before testing sign-in. If portless reports a fallback port such as 1355, stop the dev tasks and rerun `bun run dev:proxy`, accepting the `sudo` prompt. If port 443 belongs to another service, resolve the conflict before retrying.

The unfiltered `bun run dev:stack` still runs the mobile task, which can boot a simulator; it skips only the root wrapper’s setup.

Other task-specific commands:

| Command | What it runs |
| --- | --- |
| `bun run worker:dev` | Worker with file watching |
| `bun run dev:stack --filter=web` | Web through portless; prepare the proxy as above |
| `bun --cwd apps/mobile dev` | Mobile simulator build with native checks; prepare the backend and simulator CA trust separately |
| `bun --cwd apps/mobile ios` | Raw Expo iOS build with Expo’s own device detection; skips the repo’s native preflight |
| `bun --cwd apps/mobile android` | Expo Android build |
| `PORTLESS=0 bun --cwd=apps/web run dev:app` | Web directly on `http://localhost:3000`; auth settings must match the URL you use |

## Local dev URLs (portless)

The web dev server runs behind [portless](https://www.npmjs.com/package/portless), a reverse proxy
that gives it a stable HTTPS name instead of a raw port:

```
https://sirius.local  ──►  portless proxy (:443, LAN mode)  ──►  next dev (:3000)
```

A stable name means the mobile app's auth base URL doesn't go stale when your network changes.
LAN mode publishes the name over mDNS, so it is reachable from this Mac, the iOS Simulator, and
phones on the same Wi-Fi.

**LAN mode serves only `sirius.local`.** `https://sirius.localhost` returns 404 while LAN mode is
active. It is the non-LAN-mode name; both names stay whitelisted so switching modes is just an env
change.

### How it's wired

| Piece | Detail |
| --- | --- |
| Dev hostnames | `packages/auth/dev-hosts.js` (`DEV_HOSTS`) is the single source of truth. Add or change a host there. |
| Next origin allow-list | `apps/web/next.config.js` derives `allowedDevOrigins` from `DEV_HOSTS` |
| Auth trusted origins | `packages/auth/src/index.ts` derives `devTrustedOrigins` (`https://<host>`) from `DEV_HOSTS` |
| Proxy config | the `"portless"` key in `apps/web/package.json` (`name: sirius`, `appPort: 3000`) |
| Web dev script | `dev: portless` wraps `dev:app: next dev` |
| Pinned port | `appPort: 3000` keeps the worker's `WEB_REVALIDATE_URL=http://localhost:3000/...` working; the worker is not a portless child |
| Env URLs | `BETTER_AUTH_URL` / `NEXT_PUBLIC_BETTER_AUTH_URL` (root `.env`) and `EXPO_PUBLIC_AUTH_BASE_URL` (`apps/mobile/.env`) must all point at the host the current proxy mode serves: `https://sirius.local` |

### Resetting the proxy and trust

`bun run dev` never restarts a proxy that is already running. When you need the heavier path, run:

```sh
bun run dev:proxy   # scripts/setup-dev-proxy.sh
```

It stops any running proxy (with `sudo` if needed), restarts it in LAN mode, trusts the portless CA
in the macOS system store (`portless trust`), adds the CA to the booted iOS Simulator, and prints
the one-time steps for trusting the CA on an iPhone. Use it after switching proxy modes, when
certificates aren't trusted, or when setting up a new physical device.

The Simulator does not inherit the macOS trust store, which is why the CA has to be added to it
separately (`xcrun simctl keychain booted add-root-cert ~/.portless/ca.pem`).

### Physical devices

Physical devices are supported over LAN mode. One-time per device: send `~/.portless/ca.pem` to
the phone, install the profile, then enable full trust for it under Settings → General → About →
Certificate Trust Settings. The phone must be on the same Wi-Fi as the Mac, with mDNS not blocked.
Point `BETTER_AUTH_URL`, `NEXT_PUBLIC_BETTER_AUTH_URL`, and `EXPO_PUBLIC_AUTH_BASE_URL` at `https://sirius.local`, then run the dev build on the device.

## Command reference

Run from the repo root unless noted.

**Build and quality**

| Command | What it does |
| --- | --- |
| Dev commands | See [Run locally](#run-locally) for the full stack, web and worker, or individual apps |
| `bun run dev:proxy` | Restart portless in LAN mode, re-trust the CA, print the iPhone trust steps |
| `bun run build` | turbo build, all packages |
| `bun run lint` | ESLint per package, `--max-warnings 0` (mobile uses `expo lint`) |
| `bun run check-types` | `tsc --noEmit` per package (web runs `next typegen` first) |
| `bun run format` | Prettier on `**/*.{ts,tsx,md}` |

ESLint does the real linting. `biome.json` only configures the CSS-modules/Tailwind parser.

**Database** (filtered to `@repo/db`)

| Command | What it does |
| --- | --- |
| `bun run db:generate` | `prisma generate`. Required before typechecking or building |
| `bun run db:migrate:dev` | `prisma migrate dev` (local) |
| `bun run db:migrate:deploy` | `prisma migrate deploy` (production) |
| `bun run db:migrate:reset` | `prisma migrate reset` |
| `bun run db:push` | `prisma db push`, no migration |
| `bun run db:studio` | Prisma Studio, for inspecting `IngestSubmission` / `Post` rows |

**Worker**

| Command | What it does |
| --- | --- |
| `bun run worker:setup` | Preflight: checks env, generates `INGEST_TOKEN`, makes staging/sight dirs |
| `bun run worker:dev` | Run the ingest daemon with `--watch` |
| `bun run gen:try` | Try a generation against the configured models (use after bumping a model id) |

**Tests**

| Command | What it does |
| --- | --- |
| `bun run test` | `turbo run test`: runs `bun test` in each package that has a `test` script |
| `bun run test:security` | Security regression suite in `scripts/testing/security/` |
| `bun run test:security:db` | DB-backed security integration tests in `packages/db` |
| `bun run db:test:setup` | One-time: create and migrate a test database, write `TEST_DATABASE_URL` to `.env` (`-- --reset` to recreate) |
| `bun --cwd packages/db run test:search` | Deterministic search-ranking harness (needs `db:test:setup` first; see [`search-ranking.md`](./search-ranking.md)) |
| `bun --cwd apps/mobile test` | Mobile unit tests |

Coverage is not repo-wide; not every package has a suite. When you report test results, name the
suites you actually ran.

### Mobile builds (EAS)

Release builds go through EAS Build in the cloud; config is `apps/mobile/eas.json`. The `ios/` and
`android/` directories are generated by `expo prebuild` and gitignored. Never commit them.

| Command | What it does |
| --- | --- |
| `bun --cwd apps/mobile build:preview` | `eas build --profile preview` (internal distribution) |
| `bun --cwd apps/mobile build:prod` | `eas build --profile production` (store) |
| `bun --cwd apps/mobile update:prod` | `eas update --branch production` (over-the-air JS update) |

Root shortcuts (`bun run mobile:build:ios`, `mobile:build:android`, `mobile:submit:ios`, and so on)
delegate to these. Notes:

- EAS uses `requireCommit: true`: build from a clean, committed tree.
- Cloud builds take env only from the profile's `env` block in `eas.json`. `apps/mobile/.env` is gitignored and never reaches them.
- Every `build:*` script first runs `bun run verify:native-ai`, which fails the build early if the on-device AI native bridge (`llama.rn`, pinned) is missing.
- OTA updates only reach builds with a matching native fingerprint (`runtimeVersion.policy: "fingerprint"`).
- Physical-device dev clients use the `development-device` profile in `eas.json`.
- iOS release: bump `expo.version` in `apps/mobile/app.json` before each build after a release (EAS owns the build number, not the marketing version), then `bun run mobile:build:ios` and `bun run mobile:submit:ios`. The full flow is the `ios-app-store-deploy` skill in `.claude/skills/`.
- Android build and Play submit: [`../apps/mobile/docs/ANDROID-BUILD.md`](../apps/mobile/docs/ANDROID-BUILD.md).
- Deep links use the `siriusapp://` scheme. Tab labels differ from route names. The route map is [`../apps/mobile/docs/ROUTES.md`](../apps/mobile/docs/ROUTES.md).

## Configuration

All server-side apps read the repo-root `.env`. [`../.env.example`](../.env.example) is the
reference: every variable, its default, and an explanation. Defaults (model ids especially) change,
so check that file rather than copying values from here. `turbo.json`'s `globalEnv` is the
authoritative list of variables that invalidate the build cache; add new ones there.

**Required for the full pipeline**

| Variable | Purpose |
| --- | --- |
| `DATABASE_URL` | PostgreSQL connection string |
| `BETTER_AUTH_SECRET` | Better Auth signing secret (`openssl rand -base64 32`) |
| `BETTER_AUTH_URL` / `NEXT_PUBLIC_BETTER_AUTH_URL` | Auth base URL; `https://sirius.local` in dev |
| `INGEST_TOKEN` | Bearer token for `/api/ingest*` (iOS Shortcuts, scripts); `bun run worker:setup` generates one |
| `GEMINI_API_KEY` | Gemini key (`GOOGLE_API_KEY` / `GOOGLE_GENAI_API_KEY` also accepted) |
| `RESEND_API_KEY` | Resend key for verification and reset emails |
| `NEXT_SERVER_ACTIONS_ENCRYPTION_KEY` | Production only (`deploy.sh` enforces it). Keep it constant across deploys |

**Optional, per feature**

| Variable | Purpose |
| --- | --- |
| `AUTH_TRUSTED_ORIGINS` | Extra comma-separated origins. Production must include `siriusapp://` (dev trusts it automatically) |
| `REVALIDATE_TOKEN` + `WEB_REVALIDATE_URL` | Worker-to-web cache invalidation. In dev keep the URL on `http://localhost:3000/api/internal/revalidate`, not the portless URL |
| `INGEST_STAGING_DIR` | Where uploaded bytes are staged before the worker picks them up |
| `INGEST_POLL_INTERVAL_MS` / `INGEST_WORKER_CONCURRENCY` / `INGEST_SHUTDOWN_DRAIN_MS` | Worker poll cadence, parallelism (capped at 8), shutdown drain |
| `INGEST_BATCH_ASSEMBLY_MS` | How long an image batch may wait for all its uploads before it is marked failed (default 30 min) |
| `SIGHT_IMAGE_DIR` / `SOCIAL_IMAGE_DIR` | Where the worker writes served images. Use absolute paths under PM2 |
| `ORIGINALS_DIR` / `ARCHIVES_DIR` | Private retained originals and data-export zips. Must be outside `apps/web/public` and never served by Caddy |
| `ARCHIVE_TTL_HOURS` / `ARCHIVE_LINK_BASE_URL` | Lifetime and base URL of emailed archive download links |
| `QUARANTINE_DIR` | Private root for originals flagged by the content-safety gate |
| `SAFETY_SCAN_ENABLED` (+ other `SAFETY_*`) | Content-safety gate kill switch and tuning; see [`safety-guardrails.md`](./safety-guardrails.md) |
| `AI_MODEL` / `AI_MODEL_HEAVY` / `YOUTUBE_AI_MODEL` | Drafting model overrides (standard tier, heavy tier, YouTube) |
| `EMBEDDING_MODEL` / `EMBEDDING_DIMENSIONALITY` | Embedding model and vector size |
| `IMAGE_GEN_ENABLED` (+ other `IMAGE_GEN_*`) | Auto-generated cover images. Keep `IMAGE_GEN_SIZE=1K` (2K currently renders blank) |
| `CLASSIFY_ENABLED` (+ `CLASSIFY_*` thresholds) | Auto-filing ingests under a project |
| `REFLECTION_ENABLED` | Kill switch for the post-draft reflection-question stage; set `false` to disable |
| `AI_WEEKLY_LIMIT` | Free-tier server AI generations per week. `0` is valid, for testing the degraded-bookmark path |
| `REVENUECAT_ENTITLEMENT_ID` / `REVENUECAT_WEBHOOK_SECRET` | Pro entitlement name and webhook secret |
| `APIFY_TOKEN` | Paid Apify plan; required for Instagram and X/Twitter ingest |
| `YOUTUBE_DATA_API_KEY` | Optional YouTube enrichment; transcript-only extraction works without it |
| `FFMPEG_PATH` | Override the `ffmpeg` binary used for video thumbnails |

`REFLECTION_ENABLED` is read by the worker but is not listed in `.env.example`; it defaults to on.

**Mobile (`apps/mobile/.env`, see `apps/mobile/.env.example`)**

| Variable | Purpose |
| --- | --- |
| `EXPO_PUBLIC_AUTH_BASE_URL` | Server the app talks to; `https://sirius.local` in dev. Release builds set it per profile in `eas.json` |
| `EXPO_PUBLIC_ON_DEVICE_AI` | Master switch for all on-device LLM features. Off unless exactly `"true"`. Inlined at build time |
| `EXPO_PUBLIC_REVENUECAT_IOS_KEY` | RevenueCat public SDK key. Unset hides the subscription UI |

## Deployment

Production runs on a shared Hetzner server. From a clean `main`:

```sh
bun run deploy
```

This (`scripts/deploy-remote.sh`, reading `.env.production`) pushes `main`, runs `deploy.sh` on
the server over SSH, and then checks that the public site and the MCP health endpoint return 200.
`deploy.sh` is idempotent: it pulls, installs with `--frozen-lockfile`, runs `db:generate` and
`db:migrate:deploy`, builds the web app into a versioned build directory, reloads PM2, installs
the Caddy site config, and prunes old builds.

PM2 runs three processes, all loading the repo-root `.env`:

| Process | App | Port |
| --- | --- | --- |
| `sirius-web` | `apps/web` | 3003 |
| `sirius-worker` | `apps/worker` | none (queue consumer only) |
| `sirius-mcp` | `apps/mcp` | 3005 |

`bun run env:production` generates a local `.env.production` (it never overwrites an existing
one). Server setup, Caddy, and the full runbook are in [`../DEPLOY.md`](../DEPLOY.md).

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `@repo/db` types won't resolve, Prisma types missing | Run `bun run db:generate`. The client is gitignored and must be regenerated after a clone or schema change |
| `https://sirius.localhost` returns 404 | Expected in LAN mode. Use `https://sirius.local` |
| Simulator shows a TLS/certificate error | Run `bun run dev:proxy` with the Simulator booted. The Simulator doesn't inherit the macOS trust store |
| Sign-in fails or is rejected by origin | Make sure `BETTER_AUTH_URL`, `NEXT_PUBLIC_BETTER_AUTH_URL`, and `EXPO_PUBLIC_AUTH_BASE_URL` all use the host the proxy is serving (`https://sirius.local`), and that the proxy is on :443 (run `bun run dev` interactively so it can `sudo`) |
| Physical device can't reach the dev server | Same Wi-Fi as the Mac, mDNS not blocked, portless CA installed with full trust. See [Physical devices](#physical-devices) |
| Worker can't revalidate the web app | `WEB_REVALIDATE_URL` must be `http://localhost:3000/...`, and both it and `REVALIDATE_TOKEN` must be set |
| `401` from `/api/ingest` or `/api/ingest-images` | The bearer token doesn't match `INGEST_TOKEN` in `.env` |
| Sign-in fails with "email not verified" | Verification is required. Without `RESEND_API_KEY`, dev logs the email (with the link) to the web server console |
| An image submission never becomes a post | Image batches wait until all `totalCount` uploads for the `batchId` arrive. If an upload is missing, the batch is marked failed once `INGEST_BATCH_ASSEMBLY_MS` passes (default 30 min) |
| Worker isn't picking up jobs | Check `DATABASE_URL` is reachable, the worker is running (`bun run worker:dev`), and `INGEST_POLL_INTERVAL_MS` |
| Instagram or X ingest fails | Needs a paid `APIFY_TOKEN`. Both paths fall back to `url_context` |
| Mobile build throws "JSI bindings not installed" | The native app is stale (often after a `llama.rn` bump). Rebuild natively; a Metro reload or OTA update cannot fix it |

## Limitations

- **Test coverage is partial.** There are suites (see [Tests](#command-reference)), but not every package has one.
- **No publish history.** The worker writes posts straight to Postgres, so there is no PR review or git audit trail. This is by design.
- **Instagram and X ingest need a paid Apify plan.** Other URL ingest works without it.
- **The full dev stack requires macOS.** To skip the iOS build, use [Web and worker without mobile](#web-and-worker-without-mobile).
- **The post type is forced by the worker.** Routing is by input kind; the model can't choose the type.
- **Auth rate limiting is production-only.** Dev has no auth rate limits.
- **`apps/docs` is a vestigial Turborepo stub.** It isn't part of the product.

## FAQ

**What's the minimum I need to draft a post locally?**
`DATABASE_URL`, `BETTER_AUTH_SECRET`, `GEMINI_API_KEY`, and a migrated database. `RESEND_API_KEY`
is only needed to actually send emails; without it, dev logs them to the console.

**What's the difference between the two ingest API paths?**
`/api/ingest`, `/api/ingest-images`, and `/api/ingest-file` use a bearer token (`INGEST_TOKEN`) and carry no user
attribution; they're for iOS Shortcuts and scripts. `/api/app/ingest`, `/api/app/ingest-images`,
and `/api/app/ingest-file` use a Better Auth session and attach `submittedById`; the web composer and mobile app use them.

**How do I submit without the UI?**
`POST` to `/api/ingest` with `Authorization: Bearer <INGEST_TOKEN>` and a URL/note payload, or to
`/api/ingest-images` for image bytes, or `/api/ingest-file` for video, audio, and documents.

**How do I reprocess something that was already submitted?**
Submit it again with `force=true`. That salts the dedup `contentHash` so the duplicate check
doesn't skip it.

**Where do submitted images end up?**
Image batches are copied to `apps/web/public/sight/<batchId>/` (override with `SIGHT_IMAGE_DIR`)
and served by the `/sight/*` route handler. Uploaded originals are kept privately under
`ORIGINALS_DIR` until the owner deletes the post.

**Why `https://sirius.local` instead of `localhost:3000`?**
So the mobile app's auth URL stays stable across network changes, and so phones on the same Wi-Fi
can reach the dev server. portless forwards the name to `next dev` on the pinned port 3000.
