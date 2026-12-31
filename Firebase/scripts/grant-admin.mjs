// Grants (or changes) an Ares staff role from a trusted machine.
//
// Roles live in Firestore at appAdmins/{Firebase Auth UID}. The security rules
// never let an account give itself a role, so the very first admin has to be
// created with admin credentials, either here or in the Firebase Console.
//
// Usage (from this folder):
//   npm install
//   export GOOGLE_APPLICATION_CREDENTIALS=/path/to/service-account.json
//   node grant-admin.mjs admin@example.com            # role: admin
//   node grant-admin.mjs mod@example.com moderator    # role: moderator
//   node grant-admin.mjs someone@example.com member   # removes the role
//
// The service-account key comes from Firebase Console → Project settings →
// Service accounts → Generate new private key. Keep it out of the repository.

import { initializeApp, applicationDefault } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getFirestore, FieldValue } from "firebase-admin/firestore";

const [, , rawEmail, role = "admin"] = process.argv;
if (!rawEmail || !["admin", "moderator", "member"].includes(role)) {
  console.error("Usage: node grant-admin.mjs <email> [admin|moderator|member]");
  process.exit(1);
}

initializeApp({ credential: applicationDefault(), projectId: process.env.FIREBASE_PROJECT_ID || "ai-fitness-platform-bh" });

const email = rawEmail.trim().toLowerCase();
const user = await getAuth().getUserByEmail(email).catch(() => null);
if (!user) {
  console.error(`No Firebase account for ${email}. Create it in the app first (sign up and verify the email).`);
  process.exit(1);
}
if (!user.emailVerified) {
  console.error(`${email} hasn't verified its email yet. Open the verification link first: unverified accounts can't use Ares.`);
  process.exit(1);
}

const ref = getFirestore().collection("appAdmins").doc(user.uid);
if (role === "member") {
  await ref.delete();
  console.log(`Removed the staff role from ${email} (${user.uid}).`);
} else {
  await ref.set({
    role,
    name: user.displayName || email.split("@")[0],
    email,
    grantedBy: "bootstrap-script",
    grantedAt: FieldValue.serverTimestamp(),
  });
  const mfa = user.multiFactor?.enrolledFactors?.length ? "on" : "NOT set up yet";
  console.log(`${email} (${user.uid}) is now ${role}. Two-factor authentication: ${mfa}.`);
}
