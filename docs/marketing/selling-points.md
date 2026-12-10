# Sirius — Selling points

_Reusable marketing copy for the product page, App Store, and social. Last updated 2026-06-29._

> **Superseded by the launch doc set.** The canonical brand, messaging, and launch copy now
> live in [`../launch/`](../launch/) — start with [`../launch/product/03-launch-copy.md`](../launch/product/03-launch-copy.md)
> and [`../launch/brand/01-messaging-framework.md`](../launch/brand/01-messaging-framework.md).
> This file is kept as a quick-reference and has been updated to the new thesis.

Sirius is the **life-context engine**. You capture anything — links, photos, notes, code
repositories, videos, documents, even voice memos — and AI drafts a clean, structured post.
Every capture becomes private **context about your life**, and the longer you use it, the more
it understands. Every capture lands in your private Catalog. Edit or delete anything, and
nothing is shared until you choose.

---

## Taglines (pick one for the hero; rest are alternates)

- **Your life, in context.** ← primary (brand line)
- Everything you capture becomes context you can use.
- Capture now. Sorted later.
- The longer you use it, the more it knows.
- Capture anything. Sirius drafts the rest.

## Punchy hooks (page bands, social, App Store promo)

1. **Capture now. Sorted later.**
2. **AI drafts it. You decide who sees it.**
3. **Your stuff — drafted, organized, and still yours.**
4. **From scattered links to a real catalog.**
5. **Save the thought. Skip the busywork.**
6. **A field journal for everything you capture.**
7. _(internal candidate, not for the public page)_ "The Tinder of your brain dump."

## Elevator pitch (≈40 words)

You collect more than you can keep up with — links, screenshots, half-formed notes. Sirius
takes whatever you throw at it and drafts a clean, organized post with AI. It stays
private until you choose to share it. Your catalog, your terms.

---

## Feature → benefit → proof

| Feature                                                                            | What you get                                                                                         | Why it's believable (proof)                                                                                                         |
| ---------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| **Capture anything** — links, photos, notes, repos, videos, documents, voice memos | One inbox for every kind of thing you want to remember                                               | Capture tab + iOS share sheet; the worker routes each kind through a tailored pipeline (URL, Instagram, YouTube, image batch, note) |
| **AI drafting**                                                                    | Raw input becomes a structured post — title, summary, tags, and details — instead of a dead bookmark | Gemini pipeline with schema-validated output; saved privately, editable + deletable                                                  |
| **Catalog**                                                                        | Your whole library in one place, from draft to published                                             | Catalog tab (private; public `/catalog/[handle]` planned — currently off (`PUBLIC_CATALOG_ENABLED=false`))                                                          |
| **In flight**                                                                      | See each capture's status while it processes, nothing lost                                           | "In flight" board in the Catalog, backed by the live ingest state machine                                                          |
| **Tree / Observatory**                                                             | Explore everything by theme and category, with related posts grouped together                        | Tree tab + web `/space`, fed by content embeddings                                                                                  |
| **Your data, your terms**                                                          | Originals are retained privately and you can export everything you've put in                         | Private originals store + one-tap archive/export from Settings (emailed download)                                                   |
| **Privacy by design**                                                              | No third-party advertising, no cross-app tracking                                                    | Stated in the privacy policy; the app ships no ad/tracking SDKs                                                                     |
| **Share or keep private**                                                          | Share with friends or a named group when you want — or don't                                         | Per-post visibility (Private / Friends / Group / Public — Public reaches friends only while the public catalog is off)                                                          |

---

## Objection handling (quick answers)

- **"Isn't this just another notes app?"** Notes apps store what you type. Sirius turns what you
  _capture_ into a finished, organized post for you — and groups it with everything related.
- **"Do I lose control of my stuff?"** No. Originals are kept privately, you can export
  everything, and nothing is shared until you choose.
- **"Is my data sold or tracked?"** No third-party ads, no cross-app tracking.
- **"Does it work offline?"** You can browse your Catalog offline, and captures made offline
  are queued and sent when you reconnect. AI drafting itself runs on the server, so it needs a
  connection.

## Proof points / numbers to drop in (fill when available)

- Formats supported out of the box: **7** (links, photos, notes, repos, videos, documents,
  voice memos).
- Time from capture to a finished draft: _measure and insert_.
- Platforms: **iOS + web**.
