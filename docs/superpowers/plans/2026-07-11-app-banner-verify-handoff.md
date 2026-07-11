# App-Store Banner + Verification-Email App Handoff Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** iOS visitors on web get a dismissible "get the app" top bar (native Smart App Banner in Safari + custom bar elsewhere), and email-verification links route into the iOS app (interstitial page for web sign-ups, direct universal-link open when the app is installed).

**Architecture:** Web-only changes ship immediately (meta tag, custom bar, `/email-verified` interstitial, AASA `applinks` block). Mobile changes (new `verify-link` screen, `+native-intent` mapping, `applinks` entitlement) ride the next App Store train — the entitlement is a native fingerprint change. Spec: `docs/superpowers/specs/2026-07-11-app-banner-verify-handoff-design.md`.

**Tech Stack:** Next.js 16 App Router (web), better-auth + @better-auth/expo, Expo Router (mobile), bun test.

## Global Constraints

- Package manager is **bun**; run repo commands from repo root unless noted. `bun --cwd <dir> run <script> --flag` swallows flags — use `bun run --cwd <dir> <script> --flag`.
- This repo runs a multi-agent swarm on main: commit ONLY explicit paths (`git add <paths> && git commit -m "..." -- <paths>`), never `git add -A`.
- App Store facts (fixed): App ID `6775729513`, App Store URL `https://apps.apple.com/us/app/sirius-ai/id6775729513`, Apple Team ID `L7U86T3YRV`, iOS bundle id `dev.copt.sirius`, deep-link scheme `siriusapp://` (NOT the bundle id).
- apps/web forbids `export const dynamic`/`runtime` (Cache Components); rely on dynamic APIs only.
- Web styling: zero-radius, theme via CSS vars (`var(--color-…)`) + Tailwind utility classes; fonts via `var(--font-mono|body|display)`.
- ESLint runs with `--max-warnings 0`; typecheck = `bun run check-types` (turbo). Force-bust turbo cache (`--force`) before trusting a PASS.
- Never commit `apps/mobile/ios/` or `android/` (gitignored, regenerated).
- Do not add a `test` script to `apps/web/package.json` (would change repo-wide `turbo run test` behavior); run `bun test <file>` directly.

---

### Task 1: Shared app-store constants (web)

**Files:**
- Create: `apps/web/lib/app-store.ts`
- Modify: `apps/web/app/(marketing)/constants.ts` (lines 1–13: re-export instead of defining)

**Interfaces:**
- Produces: `APP_STORE_ID: string`, `APP_STORE_URL: string`, `APP_STORE_BADGE: string` exported from `apps/web/lib/app-store.ts`. Later tasks import from `../../lib/app-store` (relative from `app/...`).

- [ ] **Step 1: Create the shared constants module**

```ts
// apps/web/lib/app-store.ts
// Single source of truth for the iOS App Store record, shared by the marketing
// pages, the root-layout Smart App Banner meta tag, the AppStoreBar chrome, and
// the /email-verified interstitial. IDs come from apps/mobile/eas.json
// (submit.production.ios: ascAppId + appleTeamId).

// App Store Connect app id (ascAppId).
export const APP_STORE_ID = "6775729513";

// Public listing URL.
export const APP_STORE_URL = `https://apps.apple.com/us/app/sirius-ai/id${APP_STORE_ID}`;

// Official Apple "Download on the App Store" badge (fetched from Apple's
// marketing toolbox, unmodified per their brand guidelines — it keeps its own
// rounded corners, the one intentional exception to our zero-radius rule).
export const APP_STORE_BADGE = "/product/app-store-badge.svg";
```

- [ ] **Step 2: Re-export from the marketing constants (no duplicate definition)**

In `apps/web/app/(marketing)/constants.ts`, replace the top of the file (the header comment through the `APP_STORE_BADGE` definition, currently lines 1–9) with:

```ts
// Shared constants for the marketing surface.

// App Store record + badge now live in the shared web lib (also consumed by
// the root layout's Smart App Banner and the /email-verified interstitial).
export { APP_STORE_BADGE, APP_STORE_URL } from "../../lib/app-store";
```

Leave everything from `CTA_CAPTION` down unchanged.

- [ ] **Step 3: Typecheck + lint**

Run: `bun run check-types --force --filter=web && bun run lint --force --filter=web` (from repo root)
Expected: both PASS (re-export keeps all existing `APP_STORE_URL`/`APP_STORE_BADGE` importers working).

- [ ] **Step 4: Commit**

```bash
git add apps/web/lib/app-store.ts "apps/web/app/(marketing)/constants.ts"
git commit -m "refactor(web): hoist App Store constants to shared lib" -- apps/web/lib/app-store.ts "apps/web/app/(marketing)/constants.ts"
```

---

### Task 2: Native Smart App Banner meta tag (iOS Safari)

**Files:**
- Modify: `apps/web/app/layout.tsx` (metadata export, lines 31–37)

**Interfaces:**
- Consumes: `APP_STORE_ID` from Task 1.

- [ ] **Step 1: Add `itunes` to the root metadata**

In `apps/web/app/layout.tsx`, add the import and extend `metadata`:

```ts
import { APP_STORE_ID } from "../lib/app-store";
```

```ts
export const metadata: Metadata = {
  metadataBase: new URL(SITE_URL),
  title: `${SITE_NAME} — Your life, in context.`,
  description:
    "Lesswhelmed is the life-context engine. Capture anything — links, photos, notes, repos, videos, documents, even voice memos — and AI drafts a clean, organized post you review and keep. Every capture becomes private context about your life. Private by default, yours to export.",
  applicationName: SITE_NAME,
  // iOS Safari Smart App Banner: shows Apple's own "GET"/"Open" bar site-wide.
  // Every other iOS browser gets the custom <AppStoreBar/> instead.
  itunes: { appId: APP_STORE_ID },
};
```

- [ ] **Step 2: Verify the tag renders**

Run: `bun run --cwd apps/web dev:app &` then `sleep 8 && curl -s http://localhost:3000/ | grep -o '<meta name="apple-itunes-app"[^>]*>'; kill %1`
Expected: `<meta name="apple-itunes-app" content="app-id=6775729513"/>`
(If port 3000 is busy from a running dev stack, just `curl -s http://localhost:3000/ | grep apple-itunes-app` against the existing server after the change hot-reloads.)

- [ ] **Step 3: Commit**

```bash
git add apps/web/app/layout.tsx
git commit -m "feat(web): iOS Safari Smart App Banner via itunes metadata" -- apps/web/app/layout.tsx
```

---

### Task 3: iOS-browser detection helper (TDD)

**Files:**
- Create: `apps/web/lib/app-banner/detect.ts`
- Test: `apps/web/lib/app-banner/detect.test.ts`

**Interfaces:**
- Produces:
  ```ts
  export interface DetectInput {
    userAgent: string;
    platform: string;        // navigator.platform
    maxTouchPoints: number;  // navigator.maxTouchPoints
    dismissedAt: number | null; // ms epoch from localStorage, null = never
    now: number;             // ms epoch
  }
  export const DISMISS_TTL_MS: number; // 30 days
  export function shouldShowAppStoreBar(input: DetectInput): boolean;
  ```

- [ ] **Step 1: Write the failing tests**

```ts
// apps/web/lib/app-banner/detect.test.ts
import { describe, expect, test } from "bun:test";

import { DISMISS_TTL_MS, shouldShowAppStoreBar } from "./detect";

const IPHONE_SAFARI =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1";
const IPHONE_CHROME =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/126.0.6478.54 Mobile/15E148 Safari/604.1";
const IPHONE_FIREFOX =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/127.0 Mobile/15E148 Safari/605.1.15";
const IPHONE_EDGE =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 EdgiOS/126.0.2592.56 Mobile/15E148 Safari/605.1.15";
const IPHONE_INAPP_WEBVIEW =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Instagram 334.0.4.32.98";
const IPAD_SAFARI_DESKTOP_UA =
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15";
const MAC_CHROME =
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
const ANDROID_CHROME =
  "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.6478.71 Mobile Safari/537.36";

const base = {
  platform: "iPhone",
  maxTouchPoints: 5,
  dismissedAt: null,
  now: 1_800_000_000_000,
};

describe("shouldShowAppStoreBar", () => {
  test("iPhone Safari-proper → false (native Smart App Banner owns it)", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_SAFARI })).toBe(false);
  });

  test("iPhone Chrome → true", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_CHROME })).toBe(true);
  });

  test("iPhone Firefox → true", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_FIREFOX })).toBe(true);
  });

  test("iPhone Edge → true", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_EDGE })).toBe(true);
  });

  test("iPhone in-app webview (no Safari token) → true", () => {
    expect(
      shouldShowAppStoreBar({ ...base, userAgent: IPHONE_INAPP_WEBVIEW }),
    ).toBe(true);
  });

  test("iPadOS masquerading as macOS: Safari-proper → false", () => {
    expect(
      shouldShowAppStoreBar({
        ...base,
        userAgent: IPAD_SAFARI_DESKTOP_UA,
        platform: "MacIntel",
        maxTouchPoints: 5,
      }),
    ).toBe(false);
  });

  test("real macOS Chrome (no touch) → false", () => {
    expect(
      shouldShowAppStoreBar({
        ...base,
        userAgent: MAC_CHROME,
        platform: "MacIntel",
        maxTouchPoints: 0,
      }),
    ).toBe(false);
  });

  test("Android Chrome → false (app is iOS-only)", () => {
    expect(
      shouldShowAppStoreBar({
        ...base,
        userAgent: ANDROID_CHROME,
        platform: "Linux armv81",
      }),
    ).toBe(false);
  });

  test("dismissed 1 day ago → false", () => {
    expect(
      shouldShowAppStoreBar({
        ...base,
        userAgent: IPHONE_CHROME,
        dismissedAt: base.now - 24 * 60 * 60 * 1000,
      }),
    ).toBe(false);
  });

  test("dismissed 31 days ago → true again", () => {
    expect(
      shouldShowAppStoreBar({
        ...base,
        userAgent: IPHONE_CHROME,
        dismissedAt: base.now - DISMISS_TTL_MS - 1,
      }),
    ).toBe(true);
  });
});
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cd apps/web && bun test lib/app-banner/detect.test.ts`
Expected: FAIL — `Cannot find module './detect'`.

- [ ] **Step 3: Implement the detector**

```ts
// apps/web/lib/app-banner/detect.ts
// Pure decision logic for the custom "get the app" top bar (AppStoreBar).
// The native Smart App Banner (metadata.itunes in the root layout) covers iOS
// Safari-proper; this bar covers every OTHER iOS browser (Chrome/Firefox/Edge
// on iOS, in-app webviews like Mail/Instagram) — the two must never both show.
// Kept pure (all browser inputs passed in) so the UA matrix is unit-testable.

export interface DetectInput {
  userAgent: string;
  platform: string;
  maxTouchPoints: number;
  dismissedAt: number | null;
  now: number;
}

// A dismissal quiets the bar for 30 days, then it may reappear.
export const DISMISS_TTL_MS = 30 * 24 * 60 * 60 * 1000;

// Third-party iOS browsers brand the UA; Safari-proper carries none of these.
// GSA = the Google app's webview.
const NON_SAFARI_IOS = /CriOS|FxiOS|EdgiOS|OPiOS|GSA/;

function isIosDevice({ userAgent, platform, maxTouchPoints }: DetectInput) {
  if (/iPhone|iPad|iPod/.test(userAgent)) return true;
  // iPadOS reports a macOS UA + platform, but real Macs have no touch screen.
  return platform === "MacIntel" && maxTouchPoints > 1;
}

function isSafariProper(userAgent: string) {
  // Safari-proper: has the Safari token, no third-party brand, and no
  // Chrome-on-mac style token (iPadOS desktop UA has "Version/… Safari/…").
  return (
    /Safari\//.test(userAgent) &&
    /Version\//.test(userAgent) &&
    !NON_SAFARI_IOS.test(userAgent) &&
    !/Chrome\//.test(userAgent)
  );
}

export function shouldShowAppStoreBar(input: DetectInput): boolean {
  if (!isIosDevice(input)) return false;
  // Safari-proper shows Apple's native Smart App Banner instead.
  if (isSafariProper(input.userAgent)) return false;
  if (
    input.dismissedAt !== null &&
    input.now - input.dismissedAt < DISMISS_TTL_MS
  ) {
    return false;
  }
  return true;
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `cd apps/web && bun test lib/app-banner/detect.test.ts`
Expected: 10 pass, 0 fail. (In-app webview case passes because those UAs lack `Version/` — e.g. Instagram's — or lack `Safari/` entirely, so `isSafariProper` is false.)

- [ ] **Step 5: Commit**

```bash
git add apps/web/lib/app-banner/detect.ts apps/web/lib/app-banner/detect.test.ts
git commit -m "feat(web): pure iOS-browser detector for the app-store bar" -- apps/web/lib/app-banner/detect.ts apps/web/lib/app-banner/detect.test.ts
```

---

### Task 4: AppStoreBar component, mounted site-wide

**Files:**
- Create: `apps/web/app/_chrome/app-store-bar.tsx`
- Modify: `apps/web/app/layout.tsx` (body JSX)

**Interfaces:**
- Consumes: `shouldShowAppStoreBar`, `DISMISS_TTL_MS` (Task 3); `APP_STORE_URL` (Task 1).

- [ ] **Step 1: Write the component**

```tsx
// apps/web/app/_chrome/app-store-bar.tsx
"use client";

// Dismissible "get the app" top bar for iOS browsers that never show the
// native Smart App Banner (Chrome/Firefox/Edge on iOS, in-app webviews).
// Safari-proper is excluded — it gets Apple's banner from metadata.itunes.
// Decision logic lives in lib/app-banner/detect.ts (pure, unit-tested); this
// component only wires it to navigator/localStorage. Renders nothing on the
// server and on first paint, so there is no hydration mismatch.

import { useEffect, useState } from "react";

import { shouldShowAppStoreBar } from "../../lib/app-banner/detect";
import { APP_STORE_URL } from "../../lib/app-store";

const DISMISS_KEY = "lw.appbar.dismissedAt";

function readDismissedAt(): number | null {
  try {
    const raw = window.localStorage.getItem(DISMISS_KEY);
    if (!raw) return null;
    const parsed = Number(raw);
    return Number.isFinite(parsed) ? parsed : null;
  } catch {
    // Private mode / storage blocked: treat as never dismissed.
    return null;
  }
}

export function AppStoreBar() {
  const [visible, setVisible] = useState(false);

  useEffect(() => {
    setVisible(
      shouldShowAppStoreBar({
        userAgent: navigator.userAgent,
        platform: navigator.platform ?? "",
        maxTouchPoints: navigator.maxTouchPoints ?? 0,
        dismissedAt: readDismissedAt(),
        now: Date.now(),
      }),
    );
  }, []);

  if (!visible) return null;

  function dismiss() {
    try {
      window.localStorage.setItem(DISMISS_KEY, String(Date.now()));
    } catch {
      // Storage blocked: the bar still hides for this page view.
    }
    setVisible(false);
  }

  return (
    <div
      role="region"
      aria-label="Get the Lesswhelmed iOS app"
      className="flex items-center gap-3 border-b border-[var(--color-rule)] bg-[var(--color-paper-raised)] px-4 py-2.5"
    >
      <span className="font-[family-name:var(--font-display)] text-base italic text-[var(--color-accent)]">
        L.
      </span>
      <p className="min-w-0 flex-1 truncate font-[family-name:var(--font-body)] text-sm italic text-[var(--color-ink-muted)]">
        Lesswhelmed is better in the app.
      </p>
      <a
        href={APP_STORE_URL}
        className="shrink-0 border border-[var(--color-ink)] bg-[var(--color-ink)] px-3 py-1.5 font-[family-name:var(--font-mono)] text-[10px] uppercase tracking-[0.22em] text-[var(--color-paper)]"
      >
        Get the app
      </a>
      <button
        type="button"
        onClick={dismiss}
        aria-label="Dismiss"
        className="shrink-0 p-1 font-[family-name:var(--font-mono)] text-sm text-[var(--color-ink-subtle)]"
      >
        ✕
      </button>
    </div>
  );
}
```

- [ ] **Step 2: Mount it in the root layout**

In `apps/web/app/layout.tsx`:

```tsx
import { AppStoreBar } from "./_chrome/app-store-bar";
```

```tsx
      <body
        className={`${instrumentSerif.variable} ${newsreader.variable} ${jetbrainsMono.variable}`}
      >
        <ThemeProvider>
          <AppStoreBar />
          {children}
        </ThemeProvider>
      </body>
```

- [ ] **Step 3: Typecheck + lint + existing tests**

Run (repo root): `bun run check-types --force --filter=web && bun run lint --force --filter=web && cd apps/web && bun test lib/app-banner/detect.test.ts`
Expected: all PASS.

- [ ] **Step 4: Visual smoke via dev server**

With the dev server running (`http://localhost:3000`), fetch with a spoofed UA:
`curl -s -A "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/126.0 Mobile/15E148 Safari/604.1" http://localhost:3000/ | grep -c "Get the app"`
Expected: `0` — correct: the bar is client-rendered after mount (SSR renders nothing by design). This confirms no SSR leakage. Real rendering is covered by the unit matrix + the manual device pass in Task 12.

- [ ] **Step 5: Commit**

```bash
git add apps/web/app/_chrome/app-store-bar.tsx apps/web/app/layout.tsx
git commit -m "feat(web): dismissible get-the-app top bar for non-Safari iOS browsers" -- apps/web/app/_chrome/app-store-bar.tsx apps/web/app/layout.tsx
```

---

### Task 5: `/email-verified` interstitial page

**Files:**
- Create: `apps/web/app/(auth)/email-verified/page.tsx`

**Interfaces:**
- Consumes: `APP_STORE_URL`, `APP_STORE_BADGE` (Task 1); auth card styles from `apps/web/app/(auth)/auth.module.css` (existing: `.card`, `.mark`, `.eyebrow`, `.title`, `.subtitle`, `.rule`, `.form`, `.button`, `.error`, `.footer`).
- Produces: route `/email-verified` — the `callbackURL` target for Task 6. Reads better-auth's `?error=` redirect param.

- [ ] **Step 1: Write the page**

```tsx
// apps/web/app/(auth)/email-verified/page.tsx
"use client";

// Landing target for web-originated email-verification links (better-auth
// redirects here after consuming the token; autoSignInAfterVerification means
// a web session cookie is already set on success). On invalid/expired tokens
// better-auth appends ?error=<code> — show a resend path, not a false success.
// App-originated verifications never land here (their callback is the
// siriusapp:// deep link), and with the app installed the universal link on
// /api/auth/verify-email opens the app before the web endpoint is ever hit.

import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { Suspense, useEffect, useState } from "react";

import { APP_STORE_BADGE, APP_STORE_URL } from "../../../lib/app-store";
import styles from "../auth.module.css";

export default function EmailVerifiedPage() {
  return (
    <Suspense fallback={null}>
      <EmailVerifiedContent />
    </Suspense>
  );
}

function EmailVerifiedContent() {
  const params = useSearchParams();
  const error = params.get("error");

  // UA check only after mount (SSR-safe); iPad included via touch heuristic.
  const [isIos, setIsIos] = useState(false);
  useEffect(() => {
    setIsIos(
      /iPhone|iPad|iPod/.test(navigator.userAgent) ||
        (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1),
    );
  }, []);

  if (error) {
    return (
      <div className={styles.card}>
        <span className={styles.mark} aria-hidden="true">
          Lesswhelmed.
        </span>
        <p className={styles.eyebrow}>Members &middot; Returned to sender</p>
        <h1 className={styles.title}>
          That link <em>expired.</em>
        </h1>
        <p className={styles.subtitle}>
          Verification links are single-use and short-lived. Request a fresh
          one and try again.
        </p>
        <div className={styles.rule} />
        <div className={styles.footer}>
          <Link href="/verify-email">Resend the letter →</Link>
          <Link href="/sign-in">← Back to entry</Link>
        </div>
      </div>
    );
  }

  return (
    <div className={styles.card}>
      <span className={styles.mark} aria-hidden="true">
        Lesswhelmed.
      </span>
      <p className={styles.eyebrow}>Members &middot; Registered</p>
      <h1 className={styles.title}>
        Email <em>verified.</em>
      </h1>
      <p className={styles.subtitle}>
        Your account is ready. Lesswhelmed is best in the iOS app — capture
        from anywhere with the share sheet.
      </p>
      <div className={styles.rule} />
      <div className={styles.form}>
        {isIos ? (
          <a className={styles.button} href="siriusapp:///" style={{ display: "grid", placeItems: "center", textDecoration: "none" }}>
            Open the app
          </a>
        ) : null}
        <a href={APP_STORE_URL} style={{ justifySelf: "center", alignSelf: "center" }}>
          {/* Apple badge keeps its own corners per brand guidelines. */}
          {/* eslint-disable-next-line @next/next/no-img-element -- static local SVG badge, no optimization needed */}
          <img src={APP_STORE_BADGE} alt="Download on the App Store" height={44} />
        </a>
      </div>
      <div className={styles.footer}>
        <Link href="/">Continue on the web →</Link>
      </div>
    </div>
  );
}
```

- [ ] **Step 2: Typecheck + lint**

Run (repo root): `bun run check-types --force --filter=web && bun run lint --force --filter=web`
Expected: PASS. If the `no-img-element` disable comment trips `--max-warnings 0` differently in this repo's flat config, check how other files render static images (`grep -rn "no-img-element" apps/web`) and match that pattern.

- [ ] **Step 3: Render smoke**

With dev server running:
`curl -s http://localhost:3000/email-verified | grep -o "Email <em>verified.</em>\|verified"` → non-empty;
`curl -s "http://localhost:3000/email-verified?error=invalid_token" | grep -c "expired"` → ≥ 1.

- [ ] **Step 4: Commit**

```bash
git add "apps/web/app/(auth)/email-verified/page.tsx"
git commit -m "feat(web): /email-verified interstitial routing verified users to the iOS app" -- "apps/web/app/(auth)/email-verified/page.tsx"
```

---

### Task 6: Point web-originated verification sends at the interstitial

**Files:**
- Modify: `apps/web/app/(auth)/sign-up/page.tsx:27-31`
- Modify: `apps/web/app/(auth)/verify-email/page.tsx:33-36`

**Interfaces:**
- Consumes: route `/email-verified` (Task 5).

- [ ] **Step 1: Web sign-up passes the callback**

In `apps/web/app/(auth)/sign-up/page.tsx`, the `signUp.email` call becomes:

```ts
    const { error } = await signUp.email({
      email,
      password,
      name,
      // Land the emailed verify link on the app-handoff interstitial instead
      // of the web root (see /email-verified).
      callbackURL: "/email-verified",
    });
```

- [ ] **Step 2: Web resend passes the same callback**

In `apps/web/app/(auth)/verify-email/page.tsx`:

```ts
    const { error } = await sendVerificationEmail({
      email,
      callbackURL: "/email-verified",
    });
```

- [ ] **Step 3: Typecheck**

Run (repo root): `bun run check-types --force --filter=web`
Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add "apps/web/app/(auth)/sign-up/page.tsx" "apps/web/app/(auth)/verify-email/page.tsx"
git commit -m "feat(web): route web verification emails to /email-verified" -- "apps/web/app/(auth)/sign-up/page.tsx" "apps/web/app/(auth)/verify-email/page.tsx"
```

---

### Task 7: AASA `applinks` block (TDD)

**Files:**
- Modify: `apps/web/app/.well-known/apple-app-site-association/route.ts`
- Test: `apps/web/app/.well-known/apple-app-site-association/route.test.ts`

**Interfaces:**
- Produces: AASA JSON with BOTH `webcredentials` (unchanged) and `applinks` scoped to `/api/auth/verify-email`.

- [ ] **Step 1: Write the failing test**

```ts
// apps/web/app/.well-known/apple-app-site-association/route.test.ts
import { describe, expect, test } from "bun:test";

import { GET } from "./route";

describe("AASA", () => {
  test("serves webcredentials AND applinks scoped to the verify endpoint", async () => {
    const res = GET();
    expect(res.headers.get("content-type")).toContain("application/json");
    const body = await res.json();
    expect(body.webcredentials.apps).toEqual(["L7U86T3YRV.dev.copt.sirius"]);
    expect(body.applinks.details).toEqual([
      {
        appIDs: ["L7U86T3YRV.dev.copt.sirius"],
        components: [
          {
            "/": "/api/auth/verify-email",
            comment: "verification email tap opens the app",
          },
        ],
      },
    ]);
  });
});
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cd apps/web && bun test app/.well-known/apple-app-site-association/route.test.ts`
Expected: FAIL — `body.applinks` undefined.

- [ ] **Step 3: Extend the route**

```ts
// apps/web/app/.well-known/apple-app-site-association/route.ts
// Apple App Site Association (AASA): links lesswhelmed.com to the iOS app.
// - webcredentials: iCloud Keychain offers saved credentials on the mobile
//   sign-in screen (↔ ios.associatedDomains in apps/mobile/app.json).
// - applinks: Universal Links. Scoped to the better-auth verify endpoint so
//   tapping a verification EMAIL on an iPhone with the app installed opens the
//   app directly with the token (universal links do NOT fire on the 302
//   redirect, which is why the endpoint — not /email-verified — is listed).
//   The app consumes the token in (auth)/verify-link.tsx via +native-intent.
// Served as a route handler (not a public/ file) so Content-Type is
// application/json despite the extensionless path. Team ID comes from
// apps/mobile/eas.json (submit.production.ios.appleTeamId); the suffix is the
// bundle identifier.
const APP_ID = "L7U86T3YRV.dev.copt.sirius";

export function GET() {
  return Response.json(
    {
      webcredentials: { apps: [APP_ID] },
      applinks: {
        details: [
          {
            appIDs: [APP_ID],
            components: [
              {
                "/": "/api/auth/verify-email",
                comment: "verification email tap opens the app",
              },
            ],
          },
        ],
      },
    },
    { headers: { "cache-control": "public, max-age=3600" } },
  );
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `cd apps/web && bun test app/.well-known/apple-app-site-association/route.test.ts`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add apps/web/app/.well-known/apple-app-site-association/route.ts apps/web/app/.well-known/apple-app-site-association/route.test.ts
git commit -m "feat(web): AASA applinks — verification email opens the iOS app" -- apps/web/app/.well-known/apple-app-site-association/route.ts apps/web/app/.well-known/apple-app-site-association/route.test.ts
```

---

### Task 8: Mobile `applinks` entitlement

**Files:**
- Modify: `apps/mobile/app.json` (ios.associatedDomains)

- [ ] **Step 1: Add the applinks domain**

```json
			"associatedDomains": [
				"webcredentials:lesswhelmed.com",
				"applinks:lesswhelmed.com"
			],
```

(Keep the file's tab indentation.)

- [ ] **Step 2: Note the native-change consequence**

This is a NATIVE fingerprint change: it takes effect only in the next EAS build + App Store release (remember to bump `expo.version` before that build — closed-train rule). No action now beyond the edit; Task 11 documents it in the handoff.

- [ ] **Step 3: Commit**

```bash
git add apps/mobile/app.json
git commit -m "feat(mobile): associated-domains applinks entitlement for lesswhelmed.com" -- apps/mobile/app.json
```

---

### Task 9: Mobile `verify-link` screen (universal-link token consumer)

**Files:**
- Create: `apps/mobile/src/app/(auth)/verify-link.tsx`
- Modify: `apps/mobile/docs/ROUTES.md` (add the route row in the (auth) table near `/verify-pending`, line ~133)

**Interfaces:**
- Consumes: `authClient` (`@/lib/auth-client`), `clearEmailVerificationPending` (`@/lib/verify-email-cookie`), `Screen`/`PageHeader` (`@/components/sirius`), theme hooks (`@/constants/theme-context`).
- Produces: route `/verify-link?token=<t>` — the `+native-intent` mapping target (Task 10). `authClient.verifyEmail({ query: { token } })` verifies AND signs in (expo client stores the session cookie from the response).

- [ ] **Step 1: Write the screen**

```tsx
// apps/mobile/src/app/(auth)/verify-link.tsx
// Universal-link landing: an emailed verification link tapped on a device
// with the app installed opens the app HERE (via +native-intent.ts mapping
// https://lesswhelmed.com/api/auth/verify-email?token=… → /verify-link).
// The web endpoint was never hit, so this screen consumes the token itself:
// authClient.verifyEmail verifies it and — because packages/auth sets
// autoSignInAfterVerification — the response carries the session cookie,
// which the expo client plugin stores automatically. Success → signed in.
import { router, useLocalSearchParams } from "expo-router";
import { useEffect, useRef, useState } from "react";
import { ActivityIndicator, StyleSheet, Text, View } from "react-native";

import { PageHeader, Screen, TextLink } from "@/components/sirius";
import type { Theme } from "@/constants/theme";
import { useTheme, useThemedStyles } from "@/constants/theme-context";
import { authClient } from "@/lib/auth-client";
import { clearEmailVerificationPending } from "@/lib/verify-email-cookie";

export default function VerifyLinkScreen() {
  const t = useTheme();
  const styles = useThemedStyles(makeStyles);
  const { token } = useLocalSearchParams<{ token?: string }>();
  const [failed, setFailed] = useState(false);
  // Guard double-run (Fast Refresh / param identity churn): verify once.
  const started = useRef(false);

  useEffect(() => {
    if (started.current) return;
    started.current = true;
    if (!token) {
      setFailed(true);
      return;
    }
    (async () => {
      const { error } = await authClient.verifyEmail({ query: { token } });
      if (error) {
        setFailed(true);
        return;
      }
      // Session cookie stored by the expo client; the armed verify-return
      // window (verify-email-cookie.ts) is no longer needed.
      clearEmailVerificationPending();
      // index.tsx routes by session: signed in → library / first-run help.
      router.replace("/");
    })();
  }, [token]);

  return (
    <Screen>
      <View style={styles.container}>
        {failed ? (
          <>
            <PageHeader
              eyebrow="Verification"
              title="That link expired"
              titleAccent="."
            />
            <Text style={styles.body}>
              Verification links are single-use and short-lived. Sign in and
              we&apos;ll send you a fresh one.
            </Text>
            <TextLink
              label="Go to sign in"
              tone={t.color.inkMuted}
              onPress={() => router.replace("/(auth)/sign-in")}
            />
          </>
        ) : (
          <>
            <PageHeader
              eyebrow="Verification"
              title="Verifying your email"
              titleAccent="…"
            />
            <ActivityIndicator color={t.color.accent} />
          </>
        )}
      </View>
    </Screen>
  );
}

function makeStyles(t: Theme) {
  return StyleSheet.create({
    container: {
      flex: 1,
      paddingHorizontal: t.space.xl,
      paddingTop: 96,
      gap: t.space.xl,
    },
    body: {
      fontFamily: t.font.serif,
      fontSize: 17,
      lineHeight: 25,
      color: t.color.inkMuted,
    },
  });
}
```

Before finalizing, check the actual prop/typography contracts against `verify-pending.tsx` (same directory) and `apps/mobile/docs/THEMING.md` — match them exactly (e.g. if `PageHeader` has no `titleAccent="…"` support for ellipsis, use `titleAccent="."`; if `t.color.accent` isn't the token name, use the one `verify-pending.tsx`/theme.ts uses).

- [ ] **Step 2: Register the route in ROUTES.md**

In `apps/mobile/docs/ROUTES.md`, add to the (auth) route table (near the `/verify-pending` row at line ~133):

```markdown
| `/verify-link` | `(auth)/verify-link.tsx` | Universal-link landing: consumes an emailed verify token (`?token=`), signs the user in, routes to `/`. Mapped from `https://lesswhelmed.com/api/auth/verify-email` by `+native-intent.ts`. |
```

- [ ] **Step 3: Typecheck + lint mobile**

Run (repo root): `bun run check-types --force --filter=mobile && bun run lint --force --filter=mobile`
Expected: PASS.

- [ ] **Step 4: Commit**

```bash
git add "apps/mobile/src/app/(auth)/verify-link.tsx" apps/mobile/docs/ROUTES.md
git commit -m "feat(mobile): verify-link screen consumes emailed verify tokens from universal links" -- "apps/mobile/src/app/(auth)/verify-link.tsx" apps/mobile/docs/ROUTES.md
```

---

### Task 10: `+native-intent` universal-link mapping

**Files:**
- Modify: `apps/mobile/src/app/+native-intent.ts` (insert after the `u/` branch at line ~49, before the `if (query)` cookie/error block)
- Modify: `apps/mobile/docs/ROUTES.md` (deep-link map section, near the `siriusapp://` entries)

**Interfaces:**
- Consumes: route `/verify-link` (Task 9).
- Produces: incoming `https://lesswhelmed.com/api/auth/verify-email?token=…` → `/verify-link?token=…`.

- [ ] **Step 1: Add the mapping branch**

In `apps/mobile/src/app/+native-intent.ts`, after the `u/` friend-links branch and before the `if (query)` block:

```ts
    // Universal link: the verification EMAIL points at the better-auth verify
    // endpoint; with the app installed iOS opens the app instead of Safari
    // (AASA applinks in apps/web). The web endpoint was never hit, so hand the
    // token to /verify-link, which verifies it in-app and signs the user in.
    // Matched on the path (host already stripped into `base` above) so dev
    // hosts (sirius.local) and prod (lesswhelmed.com) both route.
    if (base.endsWith("/api/auth/verify-email")) {
      return query ? `/verify-link?${query}` : "/verify-link";
    }
```

(Note: `base` for `https://lesswhelmed.com/api/auth/verify-email` is `lesswhelmed.com/api/auth/verify-email` — scheme stripped, leading slashes trimmed — so `endsWith` is the right match.)

- [ ] **Step 2: Update the deep-link map**

In `apps/mobile/docs/ROUTES.md`'s deep-link/native-intent section, add:

```markdown
- `https://lesswhelmed.com/api/auth/verify-email?token=…` (universal link) → `/verify-link?token=…` (in-app verification; `+native-intent.ts`).
```

- [ ] **Step 3: Typecheck + lint + mobile tests**

Run (repo root): `bun run check-types --force --filter=mobile && bun run lint --force --filter=mobile && bun run --cwd apps/mobile test`
Expected: PASS (mobile suite exists; if any existing test covers `+native-intent` routing, extend it with the verify-email case following its established mocking pattern — check `grep -rn "native-intent" apps/mobile/src --include="*.test.*"` first).

- [ ] **Step 4: Commit**

```bash
git add apps/mobile/src/app/+native-intent.ts apps/mobile/docs/ROUTES.md
git commit -m "feat(mobile): map verify-email universal links to /verify-link" -- apps/mobile/src/app/+native-intent.ts apps/mobile/docs/ROUTES.md
```

---

### Task 11: End-to-end dev verification (server-side, agent-run)

**Files:**
- No source changes. Requires the dev stack's web app + Postgres running and `RESEND_API_KEY` NOT required (dev logs the verify URL to the web server console instead of relying on email receipt — `packages/auth/src/index.ts:147`).

- [ ] **Step 1: Start the web app (if not already running)**

`bun run --cwd apps/web dev:app` in the background (plain :3000, no portless needed for curl-level checks). Capture its stdout to a log file so the verify URL is readable, e.g. `bun run --cwd apps/web dev:app > /tmp/web-dev.log 2>&1 &` (use the session scratchpad dir, not /tmp).

- [ ] **Step 2: Web-originated flow — sign up via HTTP with the interstitial callback**

```bash
curl -s -X POST http://localhost:3000/api/auth/sign-up/email \
  -H "content-type: application/json" \
  -d '{"email":"verify-e2e-web@example.com","password":"test-password-1","name":"Verify E2E","callbackURL":"/email-verified"}'
```

Expected: JSON response (user created, unverified). Then grep the web log for the logged URL:
`grep "verify-email URL for verify-e2e-web@example.com" <logfile> | tail -1`
Expected: a URL like `http://localhost:3000/api/auth/verify-email?token=…&callbackURL=/email-verified`.

- [ ] **Step 3: Follow the verify URL, assert interstitial redirect + session cookie**

```bash
curl -s -D - -o /dev/null "<logged verify URL>" | grep -i "^location\|set-cookie"
```

Expected: `location: …/email-verified` AND a `set-cookie: better-auth.session_token=…` header (autoSignInAfterVerification). Then confirm the page itself: `curl -s http://localhost:3000/email-verified | grep -c "verified"` ≥ 1.

- [ ] **Step 4: App-originated flow — sign up with a siriusapp:// callback (server side of the deep-link return)**

```bash
curl -s -X POST http://localhost:3000/api/auth/sign-up/email \
  -H "content-type: application/json" \
  -d '{"email":"verify-e2e-app@example.com","password":"test-password-1","name":"Verify E2E App","callbackURL":"siriusapp:///"}'
```

Grep the logged verify URL for this user; it must contain `callbackURL=siriusapp` (URL-encoded is fine). Follow it:

```bash
curl -s -D - -o /dev/null "<logged verify URL>" | grep -i "^location"
```

Expected: `location: siriusapp:///?cookie=…` — the expo server plugin attached the session cookie to the trusted non-http callback. **This is the diagnosis step for the user's original report:** if the Location is NOT a `siriusapp://` URL (e.g. falls back to web or errors), STOP and debug with superpowers:systematic-debugging before continuing — the server half of the app deep-link return is broken and fixing it is in-scope.

- [ ] **Step 5: Expired/invalid token path**

```bash
curl -s -D - -o /dev/null "http://localhost:3000/api/auth/verify-email?token=garbage&callbackURL=/email-verified" | grep -i "^location"
```

Expected: `location: …/email-verified?error=…` — and the interstitial's error branch renders (`curl -s "http://localhost:3000/email-verified?error=invalid_token" | grep -c expired` ≥ 1).

- [ ] **Step 6: Clean up test users**

```bash
cd packages/db && bun -e '
import { prisma } from "./src/index.ts";
const r = await prisma.user.deleteMany({ where: { email: { in: ["verify-e2e-web@example.com", "verify-e2e-app@example.com"] } } });
console.log("deleted", r.count);
await prisma.$disconnect();
'
```

Expected: `deleted 2`. (Adjust the import to the package's actual export if `./src/index.ts` doesn't resolve — check `packages/db/package.json` exports.)

- [ ] **Step 7: Record results**

No commit (no source changes). Report each check's PASS/FAIL verbatim in the task result — especially Step 4's Location header, which answers whether the app-originated flow was ever actually broken.

---

### Task 12: Handoff doc — manual device tests + release-train note

**Files:**
- Create: `docs/superpowers/plans/2026-07-11-app-banner-verify-handoff-manual-tests.md`

- [ ] **Step 1: Write the manual test runbook**

```markdown
# Manual device tests — app banner + verify handoff (2026-07-11)

Web changes are live after the next `bun run deploy`. Items 4–5 additionally
require the next App Store build (the `applinks:lesswhelmed.com` entitlement
is a native change — bump `expo.version` before that build, closed-train rule).

## 1. Native Smart App Banner (iPhone, Safari)
- Open https://lesswhelmed.com in Safari on your iPhone.
- EXPECT: Apple's banner at the top — "Lesswhelmed … GET" (or "Open" if the
  app is installed). Dismiss with its ✕; EXPECT it stays gone for that site.
- Report: banner shown? correct app? Open vs GET state correct?

## 2. Custom top bar (iPhone, Chrome)
- Open https://lesswhelmed.com in Chrome on the same iPhone.
- EXPECT: our own slim top bar — "Lesswhelmed is better in the app." +
  [Get the app] + ✕. Tapping Get the app lands on the App Store listing.
- Tap ✕, reload: EXPECT the bar stays hidden (30-day snooze).
- Also confirm on desktop (any browser): EXPECT no bar, ever.

## 3. Web sign-up verification → interstitial (iPhone)
- Sign up at https://lesswhelmed.com/sign-up with a fresh email; open the
  verification email ON THE PHONE (app NOT installed, or before the new
  build ships) and tap the link.
- EXPECT: Safari lands on "Email verified." with [Open the app] + the App
  Store badge + "Continue on the web". [Open the app] opens the app if
  installed (signed OUT — sign in normally; expected).

## 4. App sign-up verification → app, signed in (needs current app build)
- In the app: create an account (fresh email). Open the verification email
  on the same phone and tap the link.
- EXPECT: the app opens and you are SIGNED IN (no manual sign-in).
- If instead you land on the web: report exactly what opened — this is the
  original bug report's repro; Task 11 Step 4 checked the server half.

## 5. Universal link direct-open (ONLY after the next App Store build)
- With the new build installed: sign up on the WEB with a fresh email, open
  the verification email on the phone, tap the link.
- EXPECT: the APP opens directly (no Safari), shows "Verifying your email…",
  then you're signed in.
- Also verify AASA is being served: `curl -s https://lesswhelmed.com/.well-known/apple-app-site-association`
  must show both `webcredentials` and `applinks`. (Apple's CDN caches AASA;
  first-install association can take a few hours after deploy.)

Report results per item — pass/fail + what you saw.
```

- [ ] **Step 2: Commit**

```bash
git add docs/superpowers/plans/2026-07-11-app-banner-verify-handoff-manual-tests.md
git commit -m "docs: manual device test runbook for app banner + verify handoff" -- docs/superpowers/plans/2026-07-11-app-banner-verify-handoff-manual-tests.md
```

---

### Task 13: Full-repo gate

- [ ] **Step 1: Force-busted repo-wide checks**

Run (repo root): `bun run check-types --force && bun run lint --force && bun run test`
Expected: all PASS (web has no test script — its bun tests ran in Tasks 3/7; mobile suite ran in Task 10).

- [ ] **Step 2: Confirm clean, committed tree**

`git status` → clean; `git log --oneline -10` → the task commits above.
