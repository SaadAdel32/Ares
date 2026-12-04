# Fix: Community shows “Missing or insufficient permissions”

The Community screens read and write Firestore documents. The Swift code and the rules file are both in this project, but **Firestore rules are not deployed automatically by Xcode**. Firebase rejects Community requests until the production rules are published to the Firebase project used by this app.

## Publish the production rules (recommended)

1. Open [Firebase Console](https://console.firebase.google.com/) and select **`ai-fitness-platform-bh`**. This is the `PROJECT_ID` in `IndvidualProject-main/GoogleService-Info.plist`.
2. Open **Build → Firestore Database → Rules**.
3. Replace the editor contents with the complete contents of **`Firebase/firestore.rules`** in this project.
4. Press **Publish**.
5. Under **Build → Authentication → Sign-in method**, make sure **Email/Password** is enabled.
6. Sign out and back into Ares, then open Community again.

The app now replaces Firestore’s generic permissions message with this setup guidance when it detects a permission-denied error.

## Optional: deploy with Firebase CLI

The project now includes `firebase.json` and `.firebaserc`, configured to deploy `Firebase/firestore.rules` to `ai-fitness-platform-bh`.

From the `Ares_Complete_Project` folder, run:

```bash
npm install -g firebase-tools
firebase login
firebase deploy --only firestore:rules
```

Review the selected project before deploying. The command above publishes the production rules, not the development rules.

## Important security note

Do **not** publish `Firebase/firestore.rules.dev` to a live project. It grants every authenticated user unrestricted read/write access to every Firestore document. Use `Firebase/firestore.rules` for the real app.

## Check the iOS Firebase app registration

I also found a configuration mismatch that should be corrected:

- Xcode target bundle identifier: `polytechnic.IndvidualProject-main`
- Current `GoogleService-Info.plist` bundle identifier: `Polytechnic.AIFitnessDatabase`

In Firebase Console, register an iOS app under project `ai-fitness-platform-bh` with the exact Xcode bundle identifier `polytechnic.IndvidualProject-main`, download its new `GoogleService-Info.plist`, and replace the current file in `IndvidualProject-main/`. Do not manually edit only the `BUNDLE_ID` text in the plist; download the matching configuration from Firebase. This mismatch is separate from Firestore rules and may cause Firebase app/API-key configuration problems.

## What the production rules permit

- Signed-in users can read Community posts, likes, comments, and public groups.
- Signed-in users can create a post or comment only with their own Firebase Authentication UID in `userId`.
- Users can like posts, save posts under their own user document, and join groups.
- A post owner can edit/delete their own post; signed-in users can update only the like/comment counters on posts.
- Signed-in users can create moderation reports identifying themselves as the reporter.

If the error remains after publishing, verify that the Firebase Console project selected is exactly `ai-fitness-platform-bh` and that the app is signed into Firebase Authentication. The Community tab uses the Firebase Authentication UID, not the local SwiftData UUID.
