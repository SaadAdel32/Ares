# Ares AI backend

Every AI feature in the app (AI Coach, food scanner, weekly review, proof check, Achievement of the Month, monthly recap) now goes through one Firebase Cloud Function called `aresAI`. The OpenRouter key is stored on the server in Firebase Secret Manager, so it isn't inside the app any more.

## How a request flows

1. The app sends the prompt plus the member's Firebase sign-in token to `aresAI`.
2. The function checks the token and the member's daily limit (150 AI requests per day, counted in the `aiUsage` collection).
3. It adds the key, sends the request to OpenRouter and returns the answer to the app.

If the function isn't deployed yet, the app falls back to a key saved in More → AI Settings, so the app still works during development.

## Files

- `functions/index.js` holds the backend code.
- `functions/package.json` lists its packages.
- `firebase.json` tells Firebase where the functions are.
- `IndvidualProject-main/Services/AresAIBackend.swift` is the app side.

## Deploy (once, from a Mac)

Cloud Functions need the Firebase Blaze (pay as you go) plan. It includes 2 million free function calls a month, which is far more than the app uses.

1. Install Node.js from nodejs.org if the Mac doesn't have it.
2. Double-click `deploy_backend.command` in the project folder. If macOS blocks it, run `bash deploy_backend.command` in Terminal instead.

The script logs in to Firebase, saves the OpenRouter key from `functions/openrouter.key` in Secret Manager and deploys the function. The key file stays on your Mac: it's in `.gitignore` and must never be uploaded to GitHub.

To see the server logs, run `firebase functions:log`.

## Ares Pro

The AI features only work for Ares Pro members (`Services/AresSubscription.swift`). Everyone can still see them, with a PRO tag; tapping one opens the Ares Pro screen. The app checks the subscription before every AI request.

Testing in Xcode uses `IndvidualProject-main/Ares.storekit` (monthly 4.99 and yearly 39.99 with a one-week free trial), selected in the shared scheme. If the plans don't load, choose it in Product → Scheme → Edit Scheme → Run → Options → StoreKit Configuration. Debug builds also have an "Unlock Pro for testing" button on the Ares Pro screen.

For the App Store, create the same two product IDs (`com.ares.pro.monthly`, `com.ares.pro.yearly`) in one subscription group in App Store Connect.
