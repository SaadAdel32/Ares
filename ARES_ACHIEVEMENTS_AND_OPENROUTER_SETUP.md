# Ares Achievements, App-wide Controls, and OpenRouter Setup

## App navigation

- Profile has been removed from the bottom tab bar and is now opened from the person icon at the top-right.
- The ellipsis (More) button sits beside the profile icon and is attached to every primary navigation stack. It opens the same More sheet from every main section and remains available as the user opens detail screens.
- Achievements is now a bottom tab beside Home, Meals, AI Coach, and Community.
- The More sheet contains Profile & Settings, Meal Planner, Workout History, AI Settings, and Community tools.

## Monthly achievement voting

1. A signed-in member opens **Achievements** and taps **Submit**.
2. They choose a monthly challenge, enter their result, describe it, and attach a proof screenshot/photo.
3. Every new submission is stored with `status: "pending"`; it is not shown in the public ranking until a moderator approves it.
4. Approved entries appear in the monthly ranking. A signed-in member can vote for one other member's entry once per month.
5. The ranking is calculated from the monthly vote documents. The Ares team still verifies the final ranking and awards the prize manually; the app does not process a payment or ship a physical prize.

### Configure a moderator

After the user's account has been created in Firebase Authentication:

1. Open Firebase Console → Authentication → Users and copy the moderator's **UID**.
2. Open Firestore Database → Data.
3. Create a top-level collection named `appAdmins` if it does not exist.
4. Create a document whose document ID is exactly that Firebase Authentication UID. The document can be empty (or contain a harmless field such as `role: "moderator"`).
5. The moderator signs out and back in or reopens Ares. The **Proof review queue** will appear in Achievements.

Only an administrator using the Firebase Console should create `appAdmins` documents. Client rules deny creating, editing, or deleting them.

### Firestore rules deployment

The project includes updated rules at `Firebase/firestore.rules` and a composite index at `firestore.indexes.json`. From the project root, run `firebase login`, then `firebase use ai-fitness-platform-bh`, then `firebase deploy --only firestore:rules,firestore:indexes`. You can also copy the exact rules file into Firebase Console → Firestore Database → Rules and click Publish; deploy the index using Firebase CLI. The rules support the existing community operations and the new proof review/voting collections. Do not publish `firestore.rules.dev` for production.

### Proof image storage

To avoid adding a Firebase Storage dependency to the current Xcode project, evidence is compressed and stored as a Base64 JPEG field in the Firestore entry document. The app caps the image data at 300 KB and the security rules cap the encoded field. For large video evidence or a production-scale service, move evidence files to Firebase Storage and keep only a Storage download path in Firestore.

## OpenRouter configuration

- All Ares AI requests now pass through `AresOpenRouter.chatCompletion`.
- All requests read one shared `AresOpenRouter.OPENROUTER_API_KEY` value.
- The value is stored in Apple Keychain under `Ares.OpenRouter` / `OPENROUTER_API_KEY`.
- Existing keys stored by the earlier AI Coach screen under `NutriPlan.OpenRouter` are migrated automatically the first time the key is read.
- Add or replace the key once in **More → AI Settings**. Workout generation and exercise alternatives reuse it.

The current direct iOS request is suitable for personal development/testing with a user's own key. For a public production app, put the OpenRouter key in a server-side secret and proxy authenticated requests through a backend; a shared key embedded in a distributed mobile app can be extracted. OpenRouter's API uses a Bearer key for the chat-completions endpoint and recommends keeping keys out of client-side code.
