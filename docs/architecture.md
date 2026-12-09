# Architecture

How Lesswhelmed is put together: the ingest queue, the worker pipeline, the data model, the embedding space, and the workspace layout.
For a step-by-step walkthrough of one submission see [`ingest-flow.md`](./ingest-flow.md); [`../CLAUDE.md`](../CLAUDE.md) is the contributor/agent guide. The code is the source of truth: where any doc (this one or CLAUDE.md) disagrees with it, the code wins. Internal names (`sirius`, `siriusapp://`, `dev.copt.sirius`) date from before the product was renamed and are kept for compatibility.

---

## How it works

The core is a producer/consumer queue backed by the `IngestSubmission` table. The web app and the worker
never call each other directly. They share only the Postgres database and the `@repo/db` helpers.

```
                    ┌─────────────── apps/web ───────────────┐
  bearer token  ──► /api/ingest, /api/ingest-images, /api/ingest-file           │
  session auth  ──► /api/app/ingest, /api/app/ingest-images, /api/app/ingest-file│
                    └────────────────────┬───────────────────┘
                                         ▼
                         IngestSubmission row (pending)
                                         │
                       apps/worker polls + claims (optimistic lock)
                                         ▼
                              pending → processing
                                         │
       ┌──────────────┬──────────────────┼───────────────┬──────────────┐
       ▼              ▼                  ▼               ▼              ▼
    safety        runGemini          writePost       assignOrg      reflection
  (scan input)  (raw analysis)   (Post upsert,     (project +     (owner questions,
                                  media, tags)      embeddings)     non-fatal)
                                         │
                                         ▼
          completed (original moved to ORIGINALS_DIR)  ──►  web serves the post
```

### 1. Submit (web)

All submission logic goes through `apps/web/lib/ingest/submit.ts`. It computes a dedup `contentHash`,
stages binary bytes to disk, and calls `createSubmission` (`packages/db/src/ingest.ts`), which inserts a
`pending` row. Two auth paths share that logic:

| Route                                       | Auth                                               | Used by                     | Attribution     |
| ------------------------------------------- | -------------------------------------------------- | --------------------------- | --------------- |
| `/api/ingest`, `/api/ingest-images`, `/api/ingest-file` | Bearer `INGEST_TOKEN` (constant-time compare in `lib/ingest/auth.ts`) | iOS Shortcuts, scripts | none            |
| `/api/app/ingest`, `/api/app/ingest-images`, `/api/app/ingest-file` | better-auth session                                | web composer, mobile app    | `submittedById` |

### 2. Claim (worker)

`apps/worker/src/index.ts` polls every `INGEST_POLL_INTERVAL_MS` and keeps up to
`INGEST_WORKER_CONCURRENCY` jobs in flight (capped at 8).

- `claimNextNonImage` takes one url/note/file row.
- `claimReadyImageBatch` waits until all `totalCount` rows of an image `batchId` are present, then claims
  the whole batch as one `SIGHT` post.
- Claiming flips `pending → processing` with a guarded `updateMany`; the row count check is the optimistic lock.
- On shutdown the worker drains active jobs for `INGEST_SHUTDOWN_DRAIN_MS`, then exits. Lease reclaim
  recovers anything still `processing`.

### 3. Analyze (worker)

`apps/worker/src/pipeline/pipeline.ts` runs these stages in order:

| Stage        | What it does                                                                                     | Fatal? |
| ------------ | ------------------------------------------------------------------------------------------------ | ------ |
| `safety`     | Content-safety gate on user material. Harmful input is quarantined, the row goes `flagged`, no post is written. Fails closed. | yes |
| `runGemini`  | Produces the post body (see below). Skipped when the mobile app sent a valid on-device draft.   | yes    |
| `writePost`  | Persists the post (step 4).                                                                     | yes    |
| `assignOrg`  | Embeds the post, links categories, and files user-attributed posts under a Project.            | no     |
| `reflection` | Generates 3-5 personalized questions inviting the owner to write their own take.               | no     |

**The body is a raw analysis, not a styled post.** The model writes a maximal-detail analysis in a
neutral analyst voice. Every prompt builder embeds the shared contract in
`pipeline/analysis-contract.ts`: `##` sections for Overview, Full breakdown, Key claims & facts, Notable
quotes, Entities, Data & numbers, Context & metadata, and Open questions (300-1200 words; SIGHT 150-500).
It lands in `Post.content`, so search and embeddings benefit with no schema change. `gemini-runner.ts`
uses the Vercel AI SDK (`generateText` + `Output.object(zodSchema)`).

**Routing by input.** The worker forces the post type after the model returns, so a model regression
cannot change it.

| Input                     | Path                                                                  | Forced type                |
| ------------------------- | --------------------------------------------------------------------- | -------------------------- |
| Note                      | single call; the author's note is kept **verbatim**, analysis appended after a `---` divider | `BLOG`  |
| URL (generic)             | two calls: `url_context` extraction, then a structuring call          | `FINDING`                  |
| Single GitHub repo URL    | `@repo/github-ingest` structure + key files; falls back to `url_context` | `FINDING`               |
| Single Instagram URL      | Apify path (`pipeline/instagram/`); falls back to `url_context`        | `SOCIAL`                   |
| Single X / Twitter URL    | Apify path (`pipeline/twitter/`); falls back to `url_context`          | `SOCIAL` (`FINDING` for articles) |
| Single YouTube URL        | transcript/chunk path (`pipeline/youtube/`); falls back to `url_context` | `FINDING`               |
| Image batch               | inline image parts                                                    | `SIGHT`                    |
| Document / audio / video  | Gemini file part (documents try `pipeline/document/` first)           | `FINDING` / `BLOG` / `SIGHT` |

`url_context` needs two calls because Gemini cannot combine tools and JSON mode in one request.

**Reflection.** `pipeline/reflection/generate.ts` writes `ReflectionPrompt` rows using the owner's
`User.voiceProfile`, their categories and focus areas, and related posts. It is skipped for stubs and
bearer ingests, and can be turned off with `REFLECTION_ENABLED=false`. The owner's answers
(`ReflectionResponse`, text or audio + transcript) are the human-written layer shown on the post page,
with the same audience as the post.

### 4. Persist (worker)

`post-writer.ts`:

- copies image batches to `SIGHT_IMAGE_DIR` (default `apps/web/public/sight/<batchId>/`); the
  Instagram/social path uses `SOCIAL_IMAGE_DIR` (default `public/social/`);
- stores image URLs as structured metadata on `Post.images` (the body holds no image references);
- `connectOrCreate`s Tag and Category rows;
- **upserts** the `Post` keyed by source identity (`providerId_sourceRecordId`), not by slug.

The worker then marks the submission(s) `completed` and **moves** the staged binary into the private
`ORIGINALS_DIR` (keyed `{userId}/{submissionId}/{file}`), recording `IngestSubmission.retainedFilePath`.
Originals are kept until the user deletes the post. Failed and skipped submissions drop their staged bytes.

**Serving media.** `next start` only serves `public/` files that existed at build time, so runtime-written
images are served by the catch-all route handlers `apps/web/app/sight/[...path]/route.ts` and
`apps/web/app/social/[...path]/route.ts` (via `lib/media/serve-media.ts`, path-traversal guarded).
Originals are never public: they are only reachable through owner-gated routes such as
`GET /api/app/posts/[slug]/source`.

### Freemium stubs and Pro regenerate

A free user past the weekly AI cap (`AI_WEEKLY_LIMIT`) still gets a post. `manual-stub.ts` writes their
own material verbatim as a `DRAFT` with `Post.aiTreatment = "stub"` and no AI body. Embeddings still run,
so the capture is searchable. Upgrade prompts live in the UI, keyed off that marker.

`POST /api/app/posts/[slug]/regenerate` (Pro only, checked server-side) calls `requeueForRegeneration`,
which puts the original submissions back to `pending` with `force=true` and restores the staged file from
`retainedFilePath`. The worker re-runs the full pipeline and updates the same `Post` in place
(`aiTreatment` flips to `"full"`).

Bearer ingests have no per-user quota but are capped server-side; over the cap they also
get a stub.

---

## Data model

The two tables at the center of the pipeline:

- **`IngestSubmission`** is the queue.
  - `status`: `pending → processing → completed | failed`, plus `skipped` (idempotent re-run) and
    `flagged` (rejected by the safety gate).
  - `kind`: `url | image | note | video | audio | document`.
  - `force=true` salts the `contentHash` to bypass dedup and regenerate. Dedup is per submitter for signed-in submissions; bearer-token submissions (no user) dedup globally.
  - `batchId` / `totalCount` group image rows into one `SIGHT` post.
  - `retainedFilePath` points at the kept original; `visibility` and `shareGroupIds` carry the audience
    chosen at submit time onto the post.
- **`Post`** is what the apps serve.
  - Upserted by `slug`.
  - `type`: `BLOG | FINDING | SIGHT | SOCIAL | CONCRETE`. SIGHT galleries live in the `images` JSON column.
  - `status`: `PUBLISHED | DRAFT | ARCHIVED`.
  - `visibility`: `PRIVATE | FRIENDS | GROUP | PUBLIC` (default `PRIVATE`). `GROUP` posts are linked to
    share groups through `PostShareGroup`; read access is decided in `canReadPost`.
  - `aiTreatment`: `"full" | "stub"`.

The full schema is `packages/db/prisma/schema.prisma`.

---

## Embedding space and search

Posts, projects, and the category taxonomy are embedded with Gemini and drawn as an explorable scene.

**What persists where**

| Table               | Contents                                                              |
| ------------------- | --------------------------------------------------------------------- |
| `PostEmbedding`     | per-post vector + owner                                               |
| `PostCategoryMatch` | post → category links with scores, written by the worker's classify step |
| `ProjectEmbedding`  | owner-scoped project vectors                                          |
| `CategoryEmbedding` | category vectors                                                      |

**`@repo/embedding-scene`** (`packages/embedding-scene`) holds the scene-graph types
(`EmbeddingScene`, `SceneNode`), the pure queries (`categoryChildren`, `projectNodes`, `linkedPosts`, and
more), and the `useSceneSelection` hook. It also contains the scene build/layout code and the shared R3F
`SpaceScene` component. Web and mobile both use it, so the outline and drill-in behave identically.

**Clients.** Both read `GET /api/app/embedding-scene` (session-authed, owner-scoped):

- web: `/space`, the Observatory (3D scene + taxonomy outline + drill-in Index);
- mobile: the **Explore** tab (route `tree`), with the same outline, a Focus areas section, and an inline map.

**Search.** `searchCorpus` in `packages/db/src/search.ts` combines Postgres full-text search with
embedding cosine similarity and merges them with Reciprocal Rank Fusion. It backs
`GET /api/app/search`, the web catalog, the mobile Catalog search, and the MCP `full_text_search` tool.
Details in [`search-ranking.md`](./search-ranking.md).

**Scripts.** `apps/worker/scripts/backfill-post-embeddings.ts` embeds existing posts;
`apps/worker/scripts/smoke-scene.ts` builds the scene for one owner and prints PASS/FAIL sanity lines.

---

## Workspaces

| Path                                  | What it is                                                                                 |
| ------------------------------------- | ------------------------------------------------------------------------------------------ |
| `apps/web`                            | Next.js 16 App Router: catalog, ingest UI, Friends hub, Observatory, auth, all HTTP APIs   |
| `apps/worker`                         | Long-running Bun daemon: polls the DB, runs the pipeline, builds data archives (no build step) |
| `apps/mobile`                         | Expo / React Native client. Tabs: Capture, Catalog, Friends, Explore, Account. On-device drafting (llama.rn) is built in but parked; the worker drafts captures |
| `apps/mcp`                            | Bun HTTP MCP server exposing each user's own posts to AI agents (API-key auth, read-only)   |
| `apps/docs`                           | Unused Turborepo starter stub. Ignore                                                      |
| `packages/db`                         | `@repo/db`: Prisma schema, generated client, domain DB helpers                             |
| `packages/auth`                       | `@repo/auth`: the single Better Auth instance + email                                      |
| `packages/ui`                         | `@repo/ui`: shared React components                                                        |
| `packages/embedding-scene`            | `@repo/embedding-scene`: scene types, pure queries, `useSceneSelection`                    |
| `packages/ingest-draft`               | `@repo/ingest-draft`: versioned draft schemas shared by on-device drafting and the worker  |
| `packages/extraction`                 | `@repo/extraction`: URL `url_context` extraction shared by `/api/app/extract` and the worker |
| `packages/safety`                     | `@repo/safety`: content-safety classifier used by the web publish/edit gate               |
| `packages/github-ingest`              | `@repo/github-ingest`: GitHub repo URL parsing + evidence gathering                        |
| `packages/ingest-classify`            | `@repo/ingest-classify`: capture-tray classification for display and pre-submit validation |
| `packages/research-agent`             | `@repo/research-agent`: core of the "Ask your library" chat agent behind `/api/app/chat` |
| `packages/{eslint,typescript}-config` | Shared configs                                                                             |
| `plugins/sirius-research`             | Claude Code plugin that connects to `apps/mcp` and adds corpus-research skills             |

**Stack:** TypeScript `~6.0.3`, React 19, Next.js 16, Tailwind v4, Prisma 7 (pg driver adapter), Zod 4,
Better Auth, Vercel AI SDK + Gemini, Expo SDK 56, bun + Turborepo.

---

## vs. `copt-dev`

Lesswhelmed is a simplified descendant of `copt-dev`. The main difference is how posts get published:

|                   | `copt-dev`                   | `sirius-2-simple`                 |
| ----------------- | ---------------------------- | --------------------------------- |
| Publish mechanism | git branch + commit + PR     | direct DB upsert                  |
| Post storage      | MDX files in the repo        | `Post` rows in Postgres           |
| Worker output     | `mdx-writer.ts`              | `post-writer.ts`                  |
| Review step       | PR review before merge       | none, writes are immediate        |
| Trade-off         | auditable, slower, git-bound | fast, simpler, no version history |

Comments in `apps/worker` note what was removed in the migration.

---

## Related docs

- [`ingest-flow.md`](./ingest-flow.md): one submission end to end, with file:line citations
- [`friends-feed.md`](./friends-feed.md): the Friends hub and merged shared feed
- [`materials-and-notes.md`](./materials-and-notes.md): materials, author notes, and excerpts
- [`safety-guardrails.md`](./safety-guardrails.md): the content-safety gate
- [`SECURITY-data-scoping.md`](./SECURITY-data-scoping.md): how reads are scoped per user
- [`search-ranking.md`](./search-ranking.md): search ranking, fusion, and the test harness
