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
const IPHONE_LINE_INAPP =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1 Line/14.0.0/IAB";
const IPHONE_LINKEDIN_INAPP =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1 LinkedInApp";

const base = {
  platform: "iPhone",
  maxTouchPoints: 5,
  dismissedAt: null,
  now: 1_800_000_000_000,
};

describe("shouldShowAppStoreBar", () => {
  test("iPhone Safari-proper → false (native Smart App Banner owns it)", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_SAFARI })).toBe(
      false,
    );
  });

  test("iPhone Chrome → true", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_CHROME })).toBe(
      true,
    );
  });

  test("iPhone Firefox → true", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_FIREFOX })).toBe(
      true,
    );
  });

  test("iPhone Edge → true", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_EDGE })).toBe(
      true,
    );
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

  test("iPhone in-app webview keeping stock Safari tokens (Line) → true", () => {
    expect(shouldShowAppStoreBar({ ...base, userAgent: IPHONE_LINE_INAPP })).toBe(
      true,
    );
  });

  test("iPhone in-app webview keeping stock Safari tokens (LinkedIn) → true", () => {
    expect(
      shouldShowAppStoreBar({ ...base, userAgent: IPHONE_LINKEDIN_INAPP }),
    ).toBe(true);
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
