// One-off admin helper — run on YOUR machine, with YOUR Firebase credentials.
// It marks the Ares free-list test accounts (and only those) as email-verified,
// so you can use them without waiting for the verification email.
//
// It is NOT deployed and is NOT part of the app. It only runs when you run it,
// signed in as a project admin — so it can't be used by anyone else.
//
// Run:
//   cd functions
//   npm install            (if you haven't already)
//   firebase login         (once, if needed)
//   node verify_test_account.js
//
// It needs admin access to your Firebase project. Easiest way:
//   gcloud auth application-default login
// or set GOOGLE_APPLICATION_CREDENTIALS to a service-account key file path.

const admin = require("firebase-admin");

// Only these addresses can be touched — the same free-Pro list as the server.
const TEST_EMAILS = ["sa9879824@gmail.com", "humoodalkaabi999@gmail.com", "humoodalkaabi4@gmail.com"];

admin.initializeApp({ projectId: "ai-fitness-platform-bh" });

(async () => {
  for (const email of TEST_EMAILS) {
    try {
      const user = await admin.auth().getUserByEmail(email);
      if (user.emailVerified) {
        console.log(`• ${email} — already verified, nothing to do.`);
        continue;
      }
      await admin.auth().updateUser(user.uid, { emailVerified: true });
      await admin.auth().revokeRefreshTokens(user.uid);
      console.log(`✓ ${email} — verified. Sign out and back in on the app to finish.`);
    } catch (err) {
      if (err.code === "auth/user-not-found") {
        console.log(`– ${email} — no account yet. Sign up in the app first (any password), then run this again.`);
      } else {
        console.log(`✗ ${email} — ${err.message}`);
      }
    }
  }
  process.exit(0);
})();
