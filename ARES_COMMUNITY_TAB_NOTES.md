# Ares + Community tab

## Edits to existing Ares files (only these two)
- `IndvidualProject_mainApp.swift`: configures Firebase in `init`, creates the Firebase account bridge, passes it to `MainTabView`, and attaches it to the session.
- `Views/Main/MainTabView.swift`: adds the Community tab (before Profile).

## New code (`IndvidualProject-main/AresAdditions/`)
- `Integration/AresFirebase.swift` – Firebase configuration + account bridge (Ares login -> Firebase Auth).
- `Community/AresCommunityHub.swift` – Feed, post details (likes/comments/replies), create post, fitness groups, group details, member profile (adapted from the reference app).
- `Firebase/Models` + `Firebase/Services` – posts and groups only.
- `GoogleService-Info.plist` (copied from the reference app). Project file: Firebase package added.

## Setup
1. Open the project; Xcode resolves packages (internet once).
2. Firebase Console: enable Email/Password sign-in and publish `Firebase/firestore.rules`.
3. Plist bundle id is `Polytechnic.AIFitnessDatabase`; the app is `polytechnic.IndvidualProject-main`. If Firebase rejects requests, register the Ares bundle id and replace the plist.
4. Create groups in the `groups` collection (console).

Not compiled here (no Xcode). Six tabs: iPhone shows the last two under "More".

## Update
- Planner tab removed from `MainTabView` (5 tabs now: Home, Meals, AI Coach, Community, Profile). `PlannerView.swift` itself is untouched.
- "Missing or insufficient permissions": publish `Firebase/firestore.rules` (or `firestore.rules.dev` for quick testing) in Firebase Console > Firestore Database > Rules > Publish.
