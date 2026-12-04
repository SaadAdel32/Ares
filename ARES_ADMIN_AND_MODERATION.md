# Ares – Admin and moderator accounts

## Roles
| Role | Can do |
|---|---|
| **Member** | Normal app use. |
| **Moderator** | Review reported posts; remove any post (with its comments and likes) or any comment and its replies; suspend or unsuspend members; approve or reject monthly achievement proofs. |
| **Admin** | Everything a moderator can do, plus: add and remove admins and moderators, and create, edit, hide and delete fitness groups. |

Firestore security rules enforce all of these permissions, not just the app's buttons. A modified app can't do more than its role allows.

## One-time setup (create the first admin)
1. **Publish the new rules**: `firebase deploy --only firestore:rules --project ai-fitness-platform-bh`,
   or paste `Firebase/firestore.rules` into Firebase Console → Firestore → Rules → Publish.
2. Find your account's UID in Firebase Console → Authentication → Users.
3. In Firestore, create the document **`appAdmins/{that UID}`** with the field `role` (string) = `admin`.
   Optionally add `name` and `email` so you show up properly in the team list.
4. Reopen the app. **More → Staff → Moderation Center** appears, with your Admin badge.

After that, add everyone else from the app: Moderation Center → Admins & moderators → **+**, then search by email.
The person must have signed in to Ares with cloud features at least once, so their `users` document exists.

Existing `appAdmins` documents without a `role` field count as **moderators**.

## Where staff find the tools
- **More → Moderation Center**
  - *Reported posts*: grouped by post, most-reported first. Choose Remove post, Keep post and dismiss reports, or Suspend author.
  - *Suspended members*: swipe or touch and hold to lift a suspension.
  - *Admins & moderators* (admin only): touch and hold to change a role, swipe to remove one. Nobody can change their own role, so an admin can't lock themselves out.
  - *Fitness groups* (admin only): create, edit, hide or delete groups.
- **In Community**
  - Feed cards show a shield menu (Remove post, Suspend author).
  - In a post, the ••• menu has a Moderation section, and every comment and reply has a shield menu (Delete comment, Suspend author).
  - Member profiles show role badges to staff, and a Suspend member button.
- **Achievements tab**: the proof review queue, which was already there and is now part of the same role system.
- **Profile → Account** shows your role.

## Suspensions
A suspended member can still use the app and read Community, but can't create posts or comments. Firestore rules block it, and the app shows a banner. Staff accounts can't be suspended; remove the role first.

## Firestore changes
- New collection `suspendedUsers/{uid}` with `name`, `reason`, `suspendedBy` and `suspendedAt`.
- `appAdmins/{uid}` now holds `role`, `name`, `email`, `grantedBy` and `grantedAt`.
- `postReports` are readable by staff and move from `pending` to `dismissed` or `actioned`.
- Admins can read the basic `users/{uid}` profile (name and email) to look people up. `savedPosts` stay private.
- No new composite indexes are needed.

## Not covered
- Removing a member's Firebase Authentication account (deleting the login itself) needs the Firebase Admin SDK on a server. Suspension is the in-app equivalent.
- Posts shared to a deleted group stay in Firestore but no longer appear in the app.
- Neither the rules nor the Swift code was compiled or tested here, because there's no Xcode and no Firebase emulator in this environment. Publish the rules, build in Xcode, and test with one admin, one moderator and one member account.
