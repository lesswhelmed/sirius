# Plan 019: Replace Apify with free, credential-free fetchers for Instagram + X

> **Executor instructions**: Follow this plan step by step. Run every verification
> command and confirm the expected result before moving on. If anything in "STOP
> conditions" occurs, stop and report — do not improvise. When done, update the
> status row for this plan in `plans/README.md`.
>
> **Drift check (run first)**: `git diff --stat 569f6d3..HEAD -- apps/worker/src/pipeline/instagram apps/worker/src/pipeline/twitter apps/worker/src/pipeline/gemini-runner.ts apps/worker/src/pipeline/post-writer.ts`
> If any changed, re-verify the "Current state" section against live code; on a mismatch, STOP.

## Status

- **Priority**: P1 (removes a paid dependency AND the open `form-data` CVE — closes plan 005's R3 item)
- **Effort**: M (≈ 400–500 LOC incl. tests; no schema change, no new npm deps)
- **Risk**: MEDIUM — third-party/undocumented endpoints; mitigated by multi-tier chains + the existing Gemini `url_context` fallback
- **Depends on**: Step 0 (VPS probe) decides Instagram tier order. Independent of all other plans.
- **Category**: dependencies / cost / security
- **Planned at**: commit `569f6d3`, 2026-12-06

## How this was produced

Coordinator + three parallel subagents (codebase cartographer, X research lead, Instagram
research lead). Requirements discovered by the cartographer were relayed to both research
leads mid-flight; the X lead's FxEmbed discovery was relayed to the Instagram lead, which
converged both paths on one HTTP-client pattern. **All endpoints below were live-probed on
2026-12-06 — but from a residential Mac, NOT the production VPS** (see Step 0).

## Why this matters

- Apify is paid (`APIFY_TOKEN`) and is the only reason the worker depends on `apify-client`,
  whose `axios → form-data@4.0.5` is the open HIGH CVE tracked in `plans/005` and
  `docs/releases/1.1.0.md` R3. Nothing else in `apps/` or `packages/` pulls in axios.
- Free, maintained, credential-free alternatives now cover every field we consume —
  including full X Article bodies and full long-post (note tweet) text.

## Decision summary (what replaces Apify)

| Platform | Tier 1 | Tier 2 | Tier 3 | Then |
|---|---|---|---|---|
| **X / Twitter** | **FxTwitter API v2** `GET https://api.fxtwitter.com/2/status/{id}` ([FxEmbed/FxEmbed](https://github.com/FxEmbed/FxEmbed), MIT, ~6.1k★, pushed daily) | **Syndication** `cdn.syndication.twimg.com/tweet-result?id=&token=` (endpoint behind vercel/react-tweet) — **throw if the tweet is an Article or note tweet** (syndication truncates those) | — | throw → `url_context` |
| **Instagram** | **Direct post-page JSON** `GET https://www.instagram.com/p/{sc}/` (Chrome UA + `Sec-Fetch-*: document/navigate/none`; retry once with Googlebot UA) → parse `<script type="application/json">` blocks, deep-search key `xig_polaris_media.if_not_gated_logged_out` | **FxEmbed** `GET https://api.fxembed.com/2/instagram/status/{sc}` (runs from Cloudflare IPs — survives a datacenter-IP wall) | **Embed page** `/p/{sc}/embed/captioned/` with `Sec-Fetch-Dest: iframe` (`contextJSON.gql_data.shortcode_media`) | throw → `url_context` |
| Instagram enrichment (optional, failure-ignored) | Embed page is the **only** anonymous source of `owner.followerCount` | | | |

**Rejected (with reason)**: twscrape / twikit / the-convocation/twitter-scraper (need logged-in
accounts, suspensions + X-signing breakage in 2026); Nitter (archived, C&D Aug 2026);
vxtwitter (Cloudflare 403 from servers); oEmbed (text only); Instagram GraphQL doc_id
queries (stale or require curl_cffi TLS impersonation); `?__a=1` (404); `api/v1/media` (401);
Instaloader / yt-dlp / gallery-dl subprocesses (Python, add nothing over the direct page
scrape without login/impersonation; gallery-dl needs a sessionid); cobalt (stale IG code,
AGPL); unmaintained TS libs. **No login cookies or burner accounts anywhere** (no
`INSTAGRAM_SESSIONID`).

### Field coverage vs today's Apify output

| Field | X: FxTwitter | IG: direct page | IG: FxEmbed | IG: embed page |
|---|---|---|---|---|
| core text / author / first image | ✅ | ✅ | ✅ | ✅ |
| X Article title + **full body** | ✅ `article.content.blocks[]` (Draft.js, same shape as apidojo's `contentState.blocks`) | | | |
| note-tweet full text | ✅ | | | |
| createdAt | ✅ | ✅ `taken_at` | ✅ | ❌ |
| like / comment(reply) counts | ✅ (+ reposts, quotes, views) | ✅ | ✅ | ✅ |
| author verified | ✅ | ✅* | ✅* | ✅* |
| followerCount | ✅ | ❌ | ❌ (`0` placeholder → map to null) | ✅ only source |
| IG location | | ✅ only source | ❌ | ❌ |
| IG play/view count | | ❌ | ❌ | `video_view_count` (maybe) |
| all carousel assets | | ✅ | ✅ | ✅ |

\* `isVerified` disagreed between sources for one account — treat as low-confidence.
Known accepted regressions vs Apify: IG `playCount` usually null; IG `location` null when
tier 1 fails. Neither is consumed beyond the prompt.

## Current state (verified by the cartographer)

- Only two files call Apify: `apps/worker/src/pipeline/instagram/apify.ts` (`fetchInstagramEvidence`,
  token resolver) and `apps/worker/src/pipeline/twitter/apify.ts` (`fetchTwitterEvidence`), plus the
  actor registry `twitter/providers.ts` (kaito/apidojo).
- Normalized shapes `InstagramEvidence` (`instagram/types.ts:28`) and `TwitterEvidence`
  (`twitter/types.ts:28`) are the contract — **keep both unchanged**. Normalizers are
  `normalizeApifyItem` in each `types.ts`.
- `frontmatter.apify` / `RunResult.apify` (`instagram/runner.ts:47,311-326`, `twitter/runner.ts:34,206-222`)
  is **written but never read** (not persisted; web/mobile/db never reference it).
- DB identity is `(providerId, sourceRecordId)` = `("instagram", shortcode)` / `("twitter", tweetId)`;
  slugs `ig-<shortcode>` / `x-<id>`. **Must not change** (else re-ingest duplicates).
- `twitter/runner.ts` persists `content_digest` (author, text, article, quotedText, 5 counts, 3 flags,
  mediaUrls, createdAt, lang) to `Post.contentDigest` — fill all of it.
- Routing + fallback: `gemini-runner.ts:391` (IG), `:410` (X). Any throw from the runner → logged and
  falls back to `url_context`. **Fetchers must throw on failure, never return empty evidence.**
- Media: runner `fetchGuardedImage(primaryImageUrl)` + `post-writer.ts` `localizeCoverImage` → `SOCIAL_IMAGE_DIR`.
  Both sources' CDN URLs (pbs.twimg.com, *.fbcdn.net / *.cdninstagram.com) returned 200 to a bare GET
  with no headers; IG URLs expire ~4.5 days (`oe=` param) — fine, we localize immediately.

## Commands you will need

| Purpose | Command | Expected |
|---|---|---|
| Install | `bun install` | lockfile updated, no `apify-client` |
| Typecheck | `bun run db:generate && bun run check-types` | exit 0 |
| Lint | `bun --cwd apps/worker run lint` | exit 0 |
| Worker tests | `bun --cwd apps/worker test` | all pass incl. new suites |
| CVE gone | `bun pm ls --all 2>/dev/null \| grep -E "apify-client\|form-data@4.0.[0-5]"` | no output |
| Residue | `rg -i apify -g '!docs/releases/**' -g '!plans/**' -g '!bun.lock' .` | no hits |

## Scope

**In scope**: `apps/worker/src/pipeline/{instagram,twitter}/*`, a new `apps/worker/src/pipeline/social/`
helper module, `gemini-runner.ts` (comments only), `setup.ts`, `apps/worker/package.json` + `bun.lock`,
`turbo.json`, `.env.example`, `scripts/create-production-env.ts`, docs listed in Step 6, privacy page.

**Out of scope** (file as separate beads):
- X thread unrolling via `/2/thread/{id}` (new capability, not parity).
- Self-hosting FxEmbed (Cloudflare Worker + needs X/IG account cookies — defeats the purpose).
- Side finding: `classification/adapters.ts:41` reads `frontmatter.contentDigest` but the IG runner writes
  `content_digest` — likely IG `retrievalText` never reaches classification. Verify + fix separately.
- Release-note history (`docs/releases/1.0.2.md`, `1.1.0.md`) — leave; close R3 in the next release notes.

## Git workflow

- Branch: `advisor/019-replace-apify`
- Commit explicit paths only; **never `git add -A`**. Suggested commits: (1) X fetcher, (2) IG fetcher,
  (3) remove apify-client + env/config, (4) docs.
- Do NOT push or open a PR unless instructed.

## Steps

### Step 0: VPS reachability probe (HUMAN-GATED — decides IG tier order)

Instagram commonly login-walls / 429s datacenter ASNs. Run on the production host (read-only):

```sh
UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36'
curl -s -o /tmp/ig.html -w '%{http_code} %{redirect_url}\n' -A "$UA" -H 'Accept: text/html' \
  -H 'Sec-Fetch-Dest: document' -H 'Sec-Fetch-Mode: navigate' -H 'Sec-Fetch-Site: none' \
  https://www.instagram.com/p/BQ0eAlwhDrw/; grep -c if_not_gated_logged_out /tmp/ig.html
curl -s -o /tmp/ig2.html -w '%{http_code}\n' -A 'Googlebot/2.1 (+http://www.google.com/bot.html)' \
  https://www.instagram.com/p/BQ0eAlwhDrw/; grep -c if_not_gated_logged_out /tmp/ig2.html
curl -s -o /tmp/ige.html -w '%{http_code}\n' -A "$UA" -H 'Sec-Fetch-Dest: iframe' -H 'Sec-Fetch-Mode: navigate' \
  https://www.instagram.com/p/BQ0eAlwhDrw/embed/captioned/; grep -c contextJSON /tmp/ige.html
curl -s https://api.fxembed.com/2/instagram/status/BQ0eAlwhDrw | head -c 200; echo
curl -s https://api.fxtwitter.com/2/status/2051025206228218103 | head -c 200; echo
```

- Direct page grep > 0 → keep IG order **direct → FxEmbed → embed**.
- Direct page walled (302 to `/accounts/login`, 429, or grep = 0) → reorder to **FxEmbed → direct → embed**.
  Implement order as a single constant array in code (no env var).
- If BOTH fxembed calls fail from the VPS → **STOP**.

### Step 1: Shared social HTTP helpers — `apps/worker/src/pipeline/social/http.ts`

- `fetchJson(url, {timeoutMs = 15000, headers, fetchImpl = fetch})` and `fetchText(url, {...same})`:
  `AbortSignal.timeout`; both throw a typed `SocialFetchError(provider, status, reason)` on non-2xx or a
  redirect to a login URL (`redirect: "manual"` for IG page fetches). **Only `fetchJson`** also throws on a
  non-JSON content-type (syndication returns HTML on miss) — `fetchText` must accept `text/html`.
  `fetchImpl` is the test seam (Step 4); every tier function threads it through.
- `findKeyDeep(obj, key)` — recursive search used for IG `xig_polaris_media` (no regex over JSON).
- `extractJsonScripts(html)` — iterate `<script type="application/json"...>` bodies, `JSON.parse` each in try/catch.
- Hosts are hardcoded constants; IDs come from `parseTwitterUrl` (numeric) / `parseInstagramUrl` (shortcode
  regex), so no SSRF surface is added. Media downloads keep going through `fetchGuardedImage`.
- `runChain(provider, tiers, validate)`: try each tier, **run `validate(evidence)` inside each tier** so a
  200-with-incomplete-data result falls through to the next tier rather than ending the chain; log `[instagram|twitter] tier <name> failed: <reason>`, throw an
  aggregate error if all fail (→ existing url_context fallback).

### Step 1b: Identity + forced-type helpers (makes the done criteria testable)

- **Identity fields always come from the parsed URL, never from upstream JSON**: X `tweetId ← parse.tweetId`,
  `url ← parse.canonicalUrl`; IG `shortcode ← parse.shortcode`, `url ← parse.canonicalUrl` (the IG fetcher's
  signature becomes `fetchInstagramEvidence({parse})`). Every tier sets `raw` to its upstream JSON. This
  guarantees slug `x-<id>` / `ig-<shortcode>` (`twitter/runner.ts:166-168`, `instagram/runner.ts:288-290`).
- Extract pure helpers from the runners, with no behaviour change: `socialIdentity(evidence, parse)` →
  `{providerId, sourceRecordId, slug}` and (X) `forcedType(evidence)` → `"FINDING" | "SOCIAL"`
  (`twitter/runner.ts:159-211`, `instagram/runner.ts:276-315`). Tests assert these directly; there's no
  need to mock `ai` (`mock.module` is process-global, see `post-writer.test.ts:16`).

### Step 2: X fetcher — replace `twitter/apify.ts` + `twitter/providers.ts` with `twitter/fetch.ts`

- `fetchTwitterEvidence({parse}): Promise<{evidence: TwitterEvidence; source: {provider: string; fetchedAt: string}}>`
- Tier `fxtwitter`: `GET https://api.fxtwitter.com/2/status/{tweetId}`. Throw if `!res.ok || json.code !== 200 || !json.status`.
  Map in new `normalizeFxTwitterStatus` (in `twitter/types.ts`, replacing `normalizeApifyItem`):
  - `text` ← `status.text || status.raw_text?.text` (media-only tweets have empty `text`)
  - `author.{username,name,id,isVerified,followerCount,profileImageUrl}` ← `author.{screen_name,name,id,verification.verified,followers,avatar_url}`
  - counts ← `likes, reposts, replies, quotes, views` (views may be null)
  - flags: `isReply = !!replying_to`, `isRetweet = !!reposted_by`, `isQuote = !!quote`; `quotedText ← quote?.text`
  - `tweetId ← parse.tweetId`, `url ← parse.canonicalUrl`, `raw ← status` (Step 1b)
  - `createdAt ← created_at` (normalize to ISO string), `lang ← lang`; `mediaUrls ← media.photos[].url` (photos only); `primaryImageUrl ← mediaUrls[0] ?? article.cover_media.media_info.original_img_url`
  - `article` ← `{title, previewText: preview_text, body: content.blocks.map(b=>b.text).filter(t=>t.trim()).join("\n\n"), coverImageUrl: cover_media?.media_info?.original_img_url ?? null}`
- Tier `syndication`: `tweet-result?id={id}&lang=en&token={((Number(id)/1e15)*Math.PI).toString(36).replace(/(0+|\.)/g,"")}`.
  **Throw if `article` or `note_tweet` present**; also throw on an empty `{}` / tombstone (truncated content → let url_context handle it rather than ship a
  preview-only post). Map remaining fields; `retweetCount`/`viewCount` = null.
- X per-tier validate: `tweetId && author.username && (text || article?.body || mediaUrls.length)`.
- Delete `normalizeApifyItem` and the Apify header comments in `twitter/types.ts` (:1-5, :99, :209).
- `runner.ts`: replace `apify` result/frontmatter field with nothing (delete it — unread); keep `provider_id`,
  `source_record_id`, slug, `content_digest` identical. Log `source.provider`.

**Verify**: Step 4 tests + `bun --cwd apps/worker test src/pipeline/twitter`.

### Step 3: Instagram fetcher — replace `instagram/apify.ts` with `instagram/fetch.ts`

- `fetchInstagramEvidence({parse}): Promise<{evidence: InstagramEvidence; source: {...}}>`, tier order from Step 0.
  **Every tier must fill the full `InstagramEvidence` shape** (`instagram/types.ts:30-57`): `shortcode`/`url` from
  `parse` (Step 1b), `id`, `raw`, `postType`, and `primaryVideoUrl`/`playCount`/`viewCount` (`null` when absent).
- Replace `normalizeApifyItem` (`instagram/types.ts:247`) with per-tier normalizers sharing the `as*` helpers; drop
  the Apify comments at `:1, :124, :222`.
- Tier `page`: Chrome UA + `Accept: text/html` + `Sec-Fetch-Dest/Mode/Site: document/navigate/none`; on missing JSON
  retry once with Googlebot UA. `media = findKeyDeep(scripts, "xig_polaris_media")?.if_not_gated_logged_out`.
  Map in `normalizeInstagramPageMedia`: `id←String(pk ?? id)`, `createdAt←new Date(taken_at*1000).toISOString()`, `postType` from
  `media_type` (1 image / 2 video→reel if `product_type==="clips"` / 8 carousel), `caption←caption.text`,
  `likeCount, commentCount`, `owner←user.{username,full_name,is_verified}`, `location←{id: String(pk), name, lat, lng}` (or `null`),
  `assets` from `carousel_media[]` or self, `primaryImageUrl←(carousel_media?.[0] ?? media).image_versions2.candidates[0].url`.
- Tier `fxembed`: `GET https://api.fxembed.com/2/instagram/status/{sc}`; **not-found is HTTP 500** → throw on any
  non-200 or null `status`. Map `text, created_at, likes, replies, author.{screen_name,name,verification.verified}`,
  `media.all[]`, `primaryImageUrl ← media.photos[0].url ?? media.videos[0].thumbnail_url`; `followers: 0 → null`.
- Tier `embed`: `/p/{sc}/embed/captioned/` with `Sec-Fetch-Dest: iframe`, `Sec-Fetch-Mode: navigate`; parse
  `contextJSON` → `gql_data.shortcode_media`. Map: `id←id`, `postType` from `__typename`
  (`GraphSidecar`→carousel, `GraphVideo`→reel, `GraphImage`→post), `caption←edge_media_to_caption.edges[0].node.text`,
  `likeCount←edge_media_preview_like.count`, `commentCount←edge_media_to_comment.count`,
  `viewCount←video_view_count`, `owner←owner.{username,is_verified,edge_followed_by.count}`,
  `primaryImageUrl←(edge_sidecar_to_children.edges[0].node ?? media).display_url`, `createdAt←null`, `location←null`.
  (Field names per the IG research probe — confirm against the recorded fixture.)
- Enrichment: if `owner.followerCount` is null after the winning tier and the winner wasn't `embed`, make one
  failure-ignored embed call to fill it (and only it).
- Per-tier validate (inside `runChain`): `owner.username && primaryImageUrl` (shortcode is always set from `parse`;
  empty caption is legitimate).
- Hashtags/mentions: keep the existing caption-regex fallback (`types.ts:92-102`).
- Pace IG calls: at most one in flight via a module-level promise chain whose stored tail is
  `next.catch(() => {})`, so one rejection never poisons later fetches. Volume is dozens/day.
- `runner.ts`: delete `apify` result/frontmatter field; keep `provider_id`, `source_record_id`, slug unchanged.

### Step 4: Tests (fixtures, no network in CI)

- Record one trimmed fixture per source into `apps/worker/src/pipeline/{twitter,instagram}/__fixtures__/`:
  FxTwitter normal tweet, FxTwitter **X Article** (e.g. status 2051025206228218103), FxTwitter note tweet,
  syndication tweet, syndication Article (to assert it throws), IG page HTML (trim to the JSON script tag),
  FxEmbed IG carousel, IG embed page.
- `twitter/fetch.test.ts` / `instagram/fetch.test.ts`: normalizer unit tests per fixture (use real 15–20 digit
  tweet IDs; `parseTwitterUrl` rejects shorter ones, `lib/twitter-url.ts:15`); assert `primaryImageUrl` host is a
  direct CDN (`pbs.twimg.com`, `*.cdninstagram.com` / `*.fbcdn.net`), since `fetchGuardedImage` refuses redirects
  (`safety/safe-fetch.ts:184-187`); `socialIdentity`/`forcedType` tests per fixture (Step 1b); chain tests passing a
  stub `fetchImpl`, asserting (a) tier fallthrough order, (b) throw when all tiers fail, (c) throw on
  missing required fields, (d) FxEmbed 500 → next tier, (e) IG login redirect → next tier.
- Keep `twitter/runner.test.ts` (update the header comment only).
- Live smoke is **not** a test file (a new env var would trip `turbo/no-undeclared-env-vars` under
  `--max-warnings 0`). Instead add `apps/worker/scripts/social-smoke.ts` (run by hand: `bun apps/worker/scripts/social-smoke.ts <url>`)
  that prints the normalized evidence for a URL.

### Step 5: Remove Apify entirely

- `apps/worker/package.json`: drop `"apify-client"`; `bun install`; confirm the "CVE gone" command is empty.
- Delete `instagram/apify.ts`, `twitter/apify.ts`, `twitter/providers.ts`.
- `turbo.json` globalEnv: remove `APIFY_TOKEN, APIFY_API_TOKEN, INSTAGRAM_ACTOR_ID, INSTAGRAM_MAX_ITEMS,
  INSTAGRAM_WAIT_SECS, X_PROVIDER, X_ACTOR_ID, X_MAX_ITEMS, X_WAIT_SECS`. **No new env vars.**
- `.env.example:169-196` and `scripts/create-production-env.ts:108-112`: remove the Apify block; replace with a
  one-line comment that IG/X ingest needs no keys. (Stale vars left in an existing `.env.production` are
  harmless — nothing validates unknown vars; mention removal in the release notes.)
- `apps/worker/src/setup.ts:138-144`: replace the APIFY_TOKEN check with an info line ("Instagram/X ingest: free
  public sources, no key needed").
- `gemini-runner.ts:412` and runner/type header comments: drop "Apify".

### Step 6: Docs + legal copy

- `AGENTS.md:228, 409` (mirrors CLAUDE.md).
- `README.md` (:32, 82, 292, 344, 353, 370 — remove "paid APIFY_TOKEN" rows/troubleshooting), `DEPLOY.md:30`,
  `CLAUDE.md:228, 408-409` (env section: Instagram no longer needs a paid token), `docs/ingest-flow.md:141`
  (document the tier chains), `docs/ROADMAP.md:89-115` (also fix the stale "X has no dedicated path"),
  `docs/HANDOFF-server-bootstrap.md:26,134`, `docs/launch/business/{00-business-model-canvas.md:153,172; 02-financial-assumptions.md:25}`
  (remove Apify cost line).
- `apps/web/app/(public)/privacy/page.tsx:100`: replace "e.g. Apify" with the new processors — public post
  IDs/URLs are sent to FxEmbed (api.fxtwitter.com / api.fxembed.com) and fetched from Instagram/X directly.
  **Flag to the owner for legal review before shipping.**
- `plans/005`: mark the form-data item resolved by 019; `plans/003`: drop `APIFY_API_TOKEN` from the alias list.

## Done criteria

- [ ] `rg -i apify` residue check (Commands table) returns nothing
- [ ] `apify-client` and `form-data@<4.0.6` absent from `bun.lock`
- [ ] X Article fixture → `article.body` ≥ 1000 chars and `forcedType` = FINDING; note-tweet fixture → full text
- [ ] All chain tests pass; each fetcher throws (never returns empty) when every tier fails
- [ ] `socialIdentity` tests assert `("twitter", id, "x-<id>")` / `("instagram", sc, "ig-<sc>")` for every tier's fixture
- [ ] Step 0 result recorded in this file; IG tier order matches it
- [ ] `bun --cwd apps/worker test`, `bun run check-types`, `bun --cwd apps/worker run lint` exit 0
- [ ] Manual worker run (`bun run worker:dev`) ingests one real tweet, one X Article and one IG carousel end-to-end
- [ ] `plans/README.md` status row updated

## STOP conditions

- Step 0: both FxEmbed endpoints unreachable from the VPS, or IG direct + embed + FxEmbed all fail there.
- FxTwitter no longer returns `article.content.blocks` for a known Article (body regression vs Apify).
- Any change would alter `providerId`, `sourceRecordId` or slug formats.
- Any approach starts requiring login cookies, account tokens, or a paid key — that violates the goal.

## Maintenance notes / risks

- **Third-party, no SLA**: FxEmbed is volunteer-run (very active; published 1000 req/min/IP for fxtwitter).
  Syndication is undocumented. IG page JSON depends on `Sec-Fetch-*` header behaviour and the
  `xig_polaris_media` key name — the same thing yt-dlp and Instaloader fell back to in 2026. The Gemini
  `url_context` fallback is the safety net; watch worker logs for `tier ... failed` frequency.
- **ToS**: logged-out, low-volume, user-initiated reads of single public posts — the same exposure Apify
  carried on our behalf, with no account at risk.
- **Privacy**: tweet IDs / IG shortcodes (public) go to FxEmbed; reflected in the privacy page (Step 6).
- If IG walls the VPS AND FxEmbed IG degrades, the remaining escape hatch is a residential egress proxy —
  explicitly NOT in scope.
