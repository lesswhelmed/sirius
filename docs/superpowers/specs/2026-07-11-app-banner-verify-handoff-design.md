# App-first web banner + verification-email → app handoff

**Date:** 2026-07-11
**Status:** Approved (design review in-conversation)

## Problem

1. Web visitors on iPhone get no prompt that a native iOS app exists — they just
   continue on web. We want a top bar on web offering to open or download the app.
2. Email-verification links land on the web app instead of routing into the iOS
   app. Web-originated sign-ups pass no `callbackURL` (sign-up) or `"/"` (resend),
   so the emailed link always returns to the web root. App-originated sign-ups
   *should* already deep-link back (`callbackURL: "/"` rewritten by the
   `@better-auth/expo` client plugin to `siriusapp://`), but this is unverified in
   practice and must be tested end-to-end.

## Fixed facts (discovered, not decisions)

- App Store listing: `https://apps.apple.com/us/app/sirius-ai/id6775729513`
  (already in `apps/web/app/(marketing)/constants.ts` as `APP_STORE_URL`;
  ascAppId `6775729513`, Apple Team ID `L7U86T3YRV`, bundle id `dev.copt.sirius`).
- AASA file already served by
  `apps/web/app/.well-known/apple-app-site-association/route.ts` (currently
  `webcredentials` only); `apps/mobile/app.json` already carries
  `associatedDomains: ["webcredentials:lesswhelmed.com"]`.
- `packages/auth` sets `autoSignInAfterVerification: true`; the expo SERVER
  plugin attaches a `?cookie=` param only when redirecting to a trusted
  non-http(s) callback (`siriusapp://`), consumed by
  `apps/mobile/src/lib/verify-email-cookie.ts` via `+native-intent.ts`.
- Prod `AUTH_TRUSTED_ORIGINS=siriusapp://` (verified in `.env.production` mirror).

## Part 1 — Top bar on web (all pages, iOS devices, dismissible)

### 1a. Native Smart App Banner (iOS Safari)

Add to the root layout metadata (`apps/web/app/layout.tsx`):

```ts
itunes: { appId: "6775729513" }
```

→ emits `<meta name="apple-itunes-app" content="app-id=6775729513">` site-wide.
Safari on iOS renders Apple's banner: "GET" when not installed, "Open" when
installed; natively dismissible. No custom UI code. The appId should be imported
from a shared constant (move/alias `APP_STORE_URL` + new `APP_STORE_ID` into a
shared web lib, e.g. `apps/web/lib/app-store.ts`, re-exported by the marketing
constants to avoid duplication).

### 1b. Custom dismissible top bar (all other iOS browsers)

New client component `AppStoreBar` mounted in the root layout (`app/layout.tsx`),
so it appears on every page group.

Show conditions (client-side, renders `null` on SSR — no hydration flash):
- iOS device: `iPhone|iPad|iPod` UA **or** iPadOS desktop-UA case
  (`navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1`).
- NOT Safari-proper (Safari gets the native banner; never double). Detection:
  UA contains `CriOS|FxiOS|EdgiOS|OPiOS|GSA` or is missing `Safari`, or is an
  in-app webview (no `Safari/` token). If genuinely Safari → render nothing.
- Not dismissed: `localStorage` key (e.g. `lw.appbar.dismissedAt`) younger than
  30 days suppresses the bar.

Content & behavior:
- App icon + copy "Lesswhelmed is better in the app" + **Get the app** button →
  `APP_STORE_URL` + ✕ dismiss button (writes the localStorage timestamp).
- Single CTA to the App Store (the store shows "Open" if installed —
  custom-scheme open attempts from non-Safari browsers are flaky; YAGNI).
- Styling: matches the site system — zero-radius, theme-aware (light/dark via
  the existing `data-theme` tokens), compact bar pinned at the top of the
  document flow (not fixed-overlay, to avoid covering content).
- Accessibility: `role="region"` with label, ✕ has `aria-label="Dismiss"`.

## Part 2 — Verification email lands in the app

### 2a. New `/email-verified` page (web, `(auth)` group)

`apps/web/app/(auth)/email-verified/page.tsx` — "Email verified ✓" card using
the existing auth card styles.

- iPhone (client UA check): primary button **Open the Lesswhelmed app**
  (`siriusapp://` link; once Universal Links ship, the page itself is usually
  intercepted before render) + App Store badge (`APP_STORE_BADGE`) + quiet
  "Continue on web" link (→ `/`, which routes signed-in users onward; the web
  session cookie IS set here thanks to `autoSignInAfterVerification`).
- Desktop: verified heading + "Continue on web" + App Store badge.
- Error handling: better-auth redirects to the callback with `?error=...` on
  invalid/expired tokens. Read the param: show "link expired / invalid" state
  with guidance to resend (link to `/verify-email` resend page) instead of a
  false success.

### 2b. Point web-originated sends at it

- `apps/web/app/(auth)/sign-up/page.tsx`: add `callbackURL: "/email-verified"`
  to the `signUp.email({...})` call.
- `apps/web/app/(auth)/verify-email/page.tsx` (resend): change
  `callbackURL: "/"` → `"/email-verified"`.

### 2c. Verify the app-originated flow end-to-end (diagnosis task)

In dev (verify URL is console-logged by `packages/auth`): sign up in the iOS
simulator app → confirm the logged verify URL's `callbackURL` is a
`siriusapp://` deep link → open the URL → confirm the app opens signed in
(cookie consumed by `+native-intent.ts`). If broken, diagnose with
systematic-debugging and fix; the fix is in-scope for this work. On-device
(prod) confirmation is a manual user test with exact steps provided.

## Part 3 — Universal Links

So tapping the verification email on an iPhone with the app installed opens
the app directly. **Correction to the original approval (user-approved
2026-07-11):** iOS Universal Links do NOT fire on HTTP redirects — only on
direct link taps. The emailed link points at `/api/auth/verify-email?token=…`
(which 302s to the callback), so the AASA must scope the VERIFY ENDPOINT
itself, not `/email-verified`.

- **AASA route** (`.well-known/apple-app-site-association/route.ts`): add an
  `applinks` block alongside `webcredentials`:

  ```json
  {
    "applinks": {
      "details": [
        {
          "appIDs": ["L7U86T3YRV.dev.copt.sirius"],
          "components": [
            { "/": "/api/auth/verify-email", "comment": "verification email tap opens the app" }
          ]
        }
      ]
    }
  }
  ```

  Scope is deliberately narrow; extensible later to `/u/*` invites and
  `/listing/*`. With the app installed, the tap opens the APP carrying the
  token (the web endpoint is never hit); the app verifies the token itself and
  ends up signed in (`autoSignInAfterVerification` sets the session cookie on
  the verify response, stored by the expo client). Without the app, Safari
  hits the endpoint → interstitial, exactly as Part 2.
- **`apps/mobile/app.json`**: `associatedDomains` gains
  `"applinks:lesswhelmed.com"` (beside the existing webcredentials entry).
  This is a NATIVE change → fingerprint change → requires a new EAS build +
  App Store release (next release train; remember the marketing-version bump
  rule). Until it ships, iPhone users use the interstitial's buttons — still a
  clean handoff.
- **New mobile screen `apps/mobile/src/app/(auth)/verify-link.tsx`**: consumes
  the universal link. Reads `?token=`, calls
  `authClient.verifyEmail({ query: { token } })` (the expo client stores the
  session cookie from the response — user ends up verified AND signed in),
  clears the verify-pending flag, routes to `/`. On error (expired/invalid
  token): alert + route to sign-in (attempting an unverified sign-in already
  routes to verify-pending with its Resend button). Register in
  `apps/mobile/docs/ROUTES.md`.
- **`apps/mobile/src/app/+native-intent.ts`**: map an incoming
  `https://lesswhelmed.com/api/auth/verify-email?token=…` universal link to
  `/verify-link?token=…`. Must never throw (expo-router constraint documented
  in the file). Placed before the generic `cookie`/`error` param branches.

## Part 4 — Testing & verification

- **Web unit/integration:** AppStoreBar show/hide logic (iOS non-Safari UA
  matrix, dismiss persistence, SSR renders nothing) — pure-function UA logic
  extracted for testability. `/email-verified` success + error states.
- **AASA:** route unit check (JSON shape, content-type) + post-deploy `curl`.
- **Dev flow drive (agent-run):** web sign-up → logged verify URL → open →
  lands on `/email-verified` signed in. Simulator app sign-up → logged URL
  carries `siriusapp://` callback → opening it returns to the app signed in.
- **Manual (user, on device):** native Smart App Banner appearance in Safari,
  custom bar in Chrome iOS, universal-link open after the next App Store
  build. Exact steps to be provided at handoff.

## Out of scope

- Android (app is iOS-only).
- Universal-link scope beyond `/api/auth/verify-email`.
- Session handoff web→app (cookie transfer via universal link) — not safely
  possible; manual sign-in after universal-link open is accepted.
