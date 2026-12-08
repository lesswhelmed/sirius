import {
  expoClient,
  getCookie,
  storageAdapter,
} from "@better-auth/expo/client";
import { createAuthClient } from "better-auth/react";

import { authSecureStorage } from "@/lib/secure-storage";

const baseURL =
  process.env.EXPO_PUBLIC_AUTH_BASE_URL ?? "http://localhost:3000";

export const authClient = createAuthClient({
  baseURL,
  // No session refetch on app foreground: the sync engine
  // (src/lib/sync/engine.ts revalidateThenSync) already confirms the server
  // session on every foreground for signed-in users and signs out on an
  // authoritative "none". For signed-out users the focus refetch only flipped
  // useSession().isPending (better-auth sets isPending = data === null on
  // every refetch), which remounted the (auth) screens and wiped in-progress
  // input during iOS password autofill.
  sessionOptions: {
    refetchOnWindowFocus: false,
  },
  plugins: [
    expoClient({
      scheme: "siriusapp",
      storagePrefix: "siriusapp",
      // Never raw SecureStore: the plugin reads synchronously at import time,
      // and a locked-device launch would throw errSecInteractionNotAllowed
      // before any screen mounts. See secure-storage.ts.
      storage: authSecureStorage,
    }),
  ],
});

export const {
  signIn,
  signUp,
  signOut,
  useSession,
  getSession,
  requestPasswordReset,
  resetPassword,
  deleteUser,
} = authClient;

export { baseURL as authBaseURL };

// Synchronous session-cookie header value ("" when signed out).
// @better-auth/expo >=1.7 made `authClient.getCookie()` async, but it is just
// `getCookie(await storage.getItemAsync("<storagePrefix>_cookie"))`. Callers that
// build headers synchronously (audio player sources in useMemo, upload/SSE/chat
// header builders, the Siri capture keychain mirror) read the same key through
// the same chunk-aware adapter, synchronously — identical to the pre-1.7 getter.
// Never throws: authSecureStorage swallows keychain errors (→ "").
const COOKIE_STORAGE_KEY = "siriusapp_cookie";
const cookieStorage = storageAdapter(authSecureStorage);
export function getSessionCookie(): string {
  try {
    return getCookie(cookieStorage.getItem(COOKIE_STORAGE_KEY));
  } catch {
    return "";
  }
}
