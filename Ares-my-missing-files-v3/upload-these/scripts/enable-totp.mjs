// Turns on authenticator-app (TOTP) multi-factor authentication for the
// Firebase project. Ares requires it: without it, new accounts can't finish
// the two-factor setup step.
//
// Prerequisite: Firebase Console → Authentication → Settings → upgrade to
// "Firebase Authentication with Identity Platform" (needs the Blaze plan).
//
// Usage: export GOOGLE_APPLICATION_CREDENTIALS=/path/to/service-account.json
//        node enable-totp.mjs
import { initializeApp, applicationDefault } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";

initializeApp({ credential: applicationDefault(), projectId: process.env.FIREBASE_PROJECT_ID || "ai-fitness-platform-bh" });

const config = await getAuth().projectConfigManager().updateProjectConfig({
  multiFactorConfig: {
    // Accept codes from up to 5 neighbouring 30-second windows (clock drift).
    providerConfigs: [{ state: "ENABLED", totpProviderConfig: { adjacentIntervals: 5 } }],
  },
});
console.log("Multi-factor configuration:", JSON.stringify(config.multiFactorConfig, null, 2));
