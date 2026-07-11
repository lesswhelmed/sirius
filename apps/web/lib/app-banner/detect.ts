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
  // Safari-proper: the UA ENDS with the Safari token (in-app browsers like
  // Line/LinkedIn/Facebook keep the stock WKWebView UA and append their own
  // token after it), has no third-party brand, and no Chrome-on-mac style
  // token (iPadOS desktop UA has "Version/… Safari/…").
  return (
    /Safari\/[\d.]+$/.test(userAgent) &&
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
