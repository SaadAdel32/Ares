# Ares Firestore Community permissions deployment

The iOS app uses Firebase project ID `ai-fitness-platform-bh` (confirmed from `GoogleService-Info.plist` and `.firebaserc`). Firestore rules are server-side: changing the local file alone does not publish them.

## Recommended: deploy from the project root

Open Terminal, change directory to the folder containing `firebase.json`, then run:

```bash
firebase use ai-fitness-platform-bh
firebase deploy --only firestore:rules --project ai-fitness-platform-bh
```

The project's `firebase.json` points to `Firebase/firestore.rules`. The same contents are also copied to the root `firestore.rules` file for easier inspection; edit/deploy the `Firebase/firestore.rules` path because that is the configured source.

## Or publish in Firebase Console

1. Open https://console.firebase.google.com/ and select **ai-fitness-platform-bh**.
2. Open **Firestore Database → Rules**.
3. Replace the complete rules with `Firebase/firestore.rules`.
4. Click **Publish**.

## Verify the selected Firebase project

The app's `GoogleService-Info.plist` has `PROJECT_ID = ai-fitness-platform-bh`. Do not publish these rules to a different Firebase project.

## Important

- A user must be signed in to Firebase Authentication before using Community.
- Group documents must already exist in `/groups`; this client intentionally cannot create or edit the public group catalogue.
- Moderator accounts for monthly achievement proof review must be created manually at `/appAdmins/{FirebaseAuthUID}`.
- The new rules allow signed-in users to alter only the `likesCount` or `commentsCount` field on posts they do not own. Like-count changes must include the caller's like document in the same transaction; comment-count increases are limited to +1.
- These changes cannot be activated from Xcode. They must be published to the Firebase project.

## Community test order

After publishing, sign out and sign back in to refresh the Firebase auth session, then test:

1. Load the Community feed.
2. Publish a short text-only post.
3. Like and unlike that post.
4. Add a comment.
5. Save and unsave a post.
6. Join a listed group.
7. Report a post.

If Firebase still returns `PERMISSION_DENIED`, check the Firestore error details for the exact failed operation and confirm the Firebase Console project ID before changing rules again.
