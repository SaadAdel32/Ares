# Sprint 4: steps history, reset password and Google sign-in

## What is new
- **Steps History** (More > Fitness tools > Steps History): bar chart for 7 or 30 days with total, daily average, best day and days at goal. Steps come from Apple Health when it is connected, and are never uploaded. Without Apple Health, the member can enter a day's steps, which are saved in `steps`.
- **Database Test**: 3 Cloudinary checks (upload a photo, save its link, open it), so 16 checks in total. Each run leaves one 1-pixel photo in the Cloudinary folder `ares/tests`, because deleting needs the API secret.
- **Reset Password** (Profile > Account > Reset Password): a signed-in member can change the password after confirming the current one, or get a reset link by email when they forgot it.
- **Continue with Google** (Log In and Create Account), next to email and password. A new Google member gets an Ares account with their Google name and email, skips the verification email and goes to the profile setup. Like every member, they choose a username later in Edit Profile. Members without an Ares password confirm sensitive changes with Google, and can choose a password in Reset Password.

`firestore.rules` and `Firebase/firestore.rules` are the merged rules published in Firebase on 25 December: the group's rules plus the Cloudinary link checks. They are already live, so there is nothing to publish.

## Turning on Google sign-in (once)
Google is already turned on in the group's Firebase project. A teammate only needs the new `GoogleService-Info.plist` (from Abdulla, or steps 2 and 3), then steps 4 and 5.

1. Firebase Console > Authentication > Sign-in method > Add new provider > Google. Switch on Enable, choose a support email, Save.
2. Project settings (gear icon) > General > Your apps > the iOS app with bundle ID `Polytechnic.AIFitnessDatabase`. Download `GoogleService-Info.plist`.
3. Open it and check that it contains `CLIENT_ID`. If not, wait a minute and download it again.
4. In Finder, replace `IndvidualProject-main/GoogleService-Info.plist` with it. The name must stay exactly `GoogleService-Info.plist`, without "(1)".
5. Xcode: Product > Clean Build Folder, then Run.

No package or URL scheme is needed: the app opens Google's page with Apple's AuthenticationServices. Until step 4 is done, Debug builds say "Google sign-in isn't set up yet" and Release builds hide the button. Every teammate's copy needs the new plist.

## Try it in the simulator
1. More > Database Test: the text at the bottom should say "Build: Sprint 4, update 3 (25 Dec)".
2. More > Steps History: enter steps for several days, then switch between 7 and 30 days and touch a bar.
3. More > Database Test > Run All Checks: 16 passed.
4. Profile > Reset Password > Email Me a Reset Link: the email should arrive. Then try Change Password and log in with the new one.
5. Log out > Log In > Continue with Google: choose an account. A new one opens the profile setup, a known one opens Home.

To show Apple Health data in the simulator, open its Health app, add Steps data by hand, then connect Apple Health in Ares.

## Files
New: everything in `AresAdditions/Tracking/`, `Services/Auth/AresGoogleOAuth.swift`, `Services/Auth/AresGoogleAuth.swift`, `Views/Authentication/AresGoogleViews.swift`, `Views/Main/AresPasswordSettingsView.swift`, `Views/Main/AresAccount.xcstrings` and `Assets.xcassets/GoogleG.imageset/`.

Edited on top of the group's versions from 18 December, with only these additions:
- `Views/Main/AresMoreView.swift`: Steps History link.
- `Views/Main/ProfileView.swift`: Reset Password link.
- `Views/Authentication/SignUpView.swift`: `AresGoogleSignInSection()` under the Create Account button.

These were not in the repository's `IndvidualProject-main` folder before, so compare them with your own copy before replacing it:
- `Views/Authentication/LoginView.swift`: `AresGoogleSignInSection()` under "Forgot password?".
- `Views/Authentication/AccountSecurityGateViews.swift` and `Views/Main/AccountSettingsView.swift`: members who only use Google confirm with Google.
- `Models/User.swift` and `Services/AresCloudinary.swift` (Sprint 3): Account Settings needs both.
- `AresAdditions/Developer/AresDatabaseTestView.swift`: Cloudinary checks.

## Tests
- `Tests/AresTrackingInsightsTests.swift`: 24 checks. `Tests/AresGoogleOAuthTests.swift`: 21 checks. `Tests/AresTrackingModelsTests.swift` (Sprint 2): 33 checks.
- `scripts/rules-tests/firestore.rules.test.mjs`: 19 rule tests, 2 of them new. Run `cd scripts && npm install && npm run test:rules`.
