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
