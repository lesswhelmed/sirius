<div align="center">

# Lesswhelmed

**Capture anything. Get back something worth keeping.**

Share a link, a photo, a note, or a voice memo, and Lesswhelmed turns it into a clean,
organized post in your own private library.

[Open on the web](https://lesswhelmed.com) · [Download on the App Store](https://apps.apple.com/us/app/sirius-ai/id6775729513)

[![License: PolyForm Noncommercial 1.0.0](https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-lightgrey)](./LICENSE)

</div>

<table>
  <tr>
    <td align="center"><img src="docs/images/02-capture.png" width="220" alt="The Capture screen: paste a link or write a note, or add photos, audio, video, files, or a code repo"><br><sub>Capture anything</sub></td>
    <td align="center"><img src="docs/images/03-catalog.png" width="220" alt="The Catalog: a private library of posts with covers, categories, and tags, plus search and Ask your library"><br><sub>Your private Catalog</sub></td>
    <td align="center"><img src="docs/images/05-post-detail.png" width="220" alt="A finished post: photo, title, tags, and write-up, with controls for audience and editing"><br><sub>Each capture becomes a post</sub></td>
  </tr>
</table>

## What it is

You save more than you can ever get back to: tabs, screenshots, half-thoughts, links you
meant to read. Most apps just hold the pile. Lesswhelmed reads what you send it, writes it
up, and files it, so the pile turns into a library you can actually use.

It runs as an iPhone app and on the web at [lesswhelmed.com](https://lesswhelmed.com).

## How it works

1. **Capture.** Send it a link, photos, a note, a video, a document, a GitHub repo, or a
   voice memo from the Capture tab. From any other app, tap Share and pick Lesswhelmed to send
   a link, some text, or up to 8 photos. You barely have to open the app.
2. **It writes the post.** AI turns each capture into a post with a title, tags, a
   category, a cover image, and a detailed write-up of what's in it. Your own notes are
   kept word for word.
3. **It's filed for you.** The post lands in your Catalog, sorted by topic and ready to
   search.

<table>
  <tr>
    <td align="center"><img src="docs/images/01-onboarding.png" width="220" alt="First-run guide: open anything, tap Share, pick Lesswhelmed"><br><sub>Share from any app in three taps</sub></td>
  </tr>
</table>

## What you can do with it

- **Find things again.** Search your Catalog by words or by meaning, so you can find a post
  even when you've forgotten what it was called.
- **Ask your library.** Chat with your own posts in the iPhone app. Answers point back to
  the posts they came from.
- **Add your own take.** Posts come with a few questions that invite you to write (or, in
  the iPhone app, say) what you think about it. Your answers sit alongside the write-up.
- **Share on your terms.** Everything is private by default. Choose per post whether to
  share it with your friends or with a named group. The Friends tab shows what you
  and your friends have shared.
- **See the shape of your ideas.** Explore lays your posts out as a list of topics and as a
  map, and points out connections and corners you haven't visited in a while.
- **Take it with you.** Your original uploads are kept privately until you delete the post.
  Export everything at any time from Settings on the web and get a download link by email.

<table>
  <tr>
    <td align="center"><img src="docs/images/04-friends.png" width="220" alt="The Friends feed: posts you and your friends have shared"><br><sub>Friends: what you've all shared</sub></td>
    <td align="center"><img src="docs/images/06-explore-categories.png" width="220" alt="Explore: rediscover old posts, see which ones connect, and browse topics"><br><sub>Explore: topics and connections</sub></td>
  </tr>
</table>

## Free and Pro

The free tier includes capture, your Catalog, search, and Explore, with a weekly limit on
AI write-ups. Past the limit, captures are still saved as plain bookmarks with your own
material, and they stay searchable. Pro lifts the limit, and you can turn those bookmarks
into full posts later.

## Get it

- **Web:** [lesswhelmed.com](https://lesswhelmed.com)
- **iPhone:** [App Store](https://apps.apple.com/us/app/sirius-ai/id6775729513)

## Find how…

For developers and the curious:

- How it works under the hood → [docs/architecture.md](./docs/architecture.md)
- Run it locally, commands, and configuration → [docs/development.md](./docs/development.md)
- What happens to a capture, step by step → [docs/ingest-flow.md](./docs/ingest-flow.md)
- How search ranks results → [docs/search-ranking.md](./docs/search-ranking.md)
- How the Friends feed works → [docs/friends-feed.md](./docs/friends-feed.md)
- Notes, materials, and excerpts → [docs/materials-and-notes.md](./docs/materials-and-notes.md)
- Content safety → [docs/safety-guardrails.md](./docs/safety-guardrails.md)
- Accessibility → [docs/accessibility.md](./docs/accessibility.md)
- Mobile screens and deep links → [apps/mobile/docs/ROUTES.md](./apps/mobile/docs/ROUTES.md)
- Deploying to production → [DEPLOY.md](./DEPLOY.md)
- Guide for coding agents and contributors → [CLAUDE.md](./CLAUDE.md)

## Contributions

This is a solo-maintained project. **Issues and bug reports are welcome.** PRs are reviewed at the
maintainer's discretion and may be reimplemented rather than merged directly — open an issue first if
you're planning anything substantial.

## License

Lesswhelmed is licensed under the [PolyForm Noncommercial License 1.0.0](./LICENSE). It's free
to use for personal and other noncommercial purposes. Commercial use requires permission from
the maintainer.
