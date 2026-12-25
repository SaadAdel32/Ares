# Ares – Accounts, email verification and two-factor setup

Ares accounts now live entirely in **Firebase Authentication**. The app no longer keeps
its own email/password table, and it never stores a password.

## Required Firebase Console steps (once per project)

The app code is complete, but these project settings must be on. Steps 2–3 are only needed
for the optional two-factor authentication: without them everything else works, and turning
on 2FA in Account & Security shows "isn't enabled for this Ares server yet".

1. **Email/Password sign-in**: Authentication → Sign-in method → Email/Password → Enable.
2. **Identity Platform upgrade** (needed for 2FA): Authentication → Settings → upgrade to
   *Firebase Authentication with Identity Platform*. This needs the Blaze plan.
3. **Turn on authenticator-app (TOTP) 2FA**, from the `scripts` folder:
   ```
   npm install
   export GOOGLE_APPLICATION_CREDENTIALS=/path/to/service-account.json
   node enable-totp.mjs
   ```
4. **Email templates** (optional but recommended): Authentication → Templates. Set the sender
   name to "Ares" and check the *Email address verification*, *Password reset* and
   *Email address change* templates. Firebase sends these emails itself.
5. **Email enumeration protection**: Authentication → Settings → leave it **on**. The app
   handles the generic "invalid credential" error it produces.
6. **Optional password policy**: Authentication → Settings → Password policy. Match the app
   (8+ characters with letters and numbers) to enforce it on the server as well.
7. **Deploy the security rules**: `firebase deploy --only firestore:rules,firestore:indexes`.
   The rules now require a verified email for every read and write.
8. **Create the first admin**: see ARES_ADMIN_AND_MODERATION.md (`scripts/grant-admin.mjs`).

## Account flow

Sign up → verification email → **Verify Email** screen (it checks automatically every
5 seconds and when you return to the app) → profile questionnaire → app.

Two-factor authentication is **optional**. Members turn it on (QR code, "Open in
authenticator app", or manual key, confirmed with a 6-digit code) or off in
Profile → Account & Security. To make it mandatory for everyone again, set
`AresSecurityConfig.requireTwoFactor = true` in `Utilities/AppSession.swift`.

Sign in → email and password → (only if 2FA is on) 6-digit authenticator code → app.

There is no way around email verification. Each one is a separate root screen, and the Firestore rules
reject requests from accounts whose email isn't verified.

## Accounts from older builds

Older builds saved accounts on the device, with plaintext passwords. On first launch the
app wipes every stored password that is already linked to Firebase. A member with an older,
local-only account signs in with the same email and password once. Ares then creates the
Firebase account, sends the verification email, and links the existing profile and meal
history by email. If that old password is too weak for the new rules, the member signs up
again with the same email, and the history is still linked.

## Testing the rules

```
cd scripts && npm install && npm run test:rules
```
This runs `rules-tests/firestore.rules.test.mjs` against the local Firestore emulator only.
It doesn't touch the real project.
