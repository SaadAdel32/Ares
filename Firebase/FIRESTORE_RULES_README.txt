ARES FIRESTORE RULES – COMMUNITY PERMISSIONS

The iOS source project uses Firebase project ID: ai-fitness-platform-bh.
The configured deployment source is Firebase/firestore.rules (see firebase.json).

PUBLISH THE RULES

From the project root folder in Terminal, run:

  firebase use ai-fitness-platform-bh
  firebase deploy --only firestore:rules --project ai-fitness-platform-bh

Or open Firebase Console, select ai-fitness-platform-bh, open Firestore Database > Rules,
replace the complete rules with Firebase/firestore.rules, then click Publish.

COMMUNITY OPERATIONS COVERED

- Read and create community posts.
- Owner edits/deletes posts.
- Like/unlike posts with the like document and counter updated in one transaction.
- Add/read/delete comments with comment creation and counter update in one batch.
- Save/unsave posts under users/{uid}/savedPosts.
- Create reports (each report gets a new document).
- Read groups and join with a member document plus memberCount batch update.
- Monthly achievement proof submission, moderator review, ranking reads and one vote per user/month.
- Admin/moderator roles: staff delete any post/comment, review reports, suspend members;
  admins manage the team and fitness groups. Suspended members cannot post or comment.

IMPORTANT

- Rules are enforced by Firestore, not Xcode. Editing the local file does not publish it.
- Firebase Authentication must have a signed-in user before Community operations can succeed.
- The app's GoogleService-Info.plist and .firebaserc both identify ai-fitness-platform-bh.
- Group catalogue documents must already exist under /groups.
- The FIRST admin must be created manually: /appAdmins/{FirebaseAuthUID} with field role = "admin".
  Admins then add moderators/admins from the app (More > Moderation Center). See ARES_ADMIN_AND_MODERATION.md.
- Do not replace production rules with allow read, write: if true.

TEST AFTER DEPLOYMENT

1. Sign out and back into Ares.
2. Open Community and load the feed.
3. Publish a text-only post.
4. Like and unlike the post.
5. Add a comment.
6. Save and unsave a post.
7. Join a listed group.
8. Report a post.

If you still see PERMISSION_DENIED, verify that the Firebase Console project is ai-fitness-platform-bh
and capture the exact operation/message that fails. A local source archive cannot publish rules to Firebase.
