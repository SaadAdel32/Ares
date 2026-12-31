#!/bin/bash
# Deploys the Ares AI backend (the aresAI Cloud Function).
# On a Mac: double-click this file, or run  bash deploy_backend.command  in Terminal.
# Needs Node.js (https://nodejs.org) and the Firebase project on the Blaze plan.
set -e
cd "$(dirname "$0")"
PROJECT=ai-fitness-platform-bh

if ! command -v firebase >/dev/null 2>&1; then
  echo "Installing the Firebase command-line tools…"
  npm install -g firebase-tools
fi

firebase projects:list >/dev/null 2>&1 || firebase login

echo "Installing the backend's packages…"
(cd functions && npm install --no-audit --no-fund)

if [ -f functions/openrouter.key ]; then
  echo "Saving the OpenRouter key in Firebase Secret Manager…"
  firebase functions:secrets:set OPENROUTER_API_KEY --project "$PROJECT" --data-file functions/openrouter.key
else
  echo "No functions/openrouter.key file. Paste the key when asked:"
  firebase functions:secrets:set OPENROUTER_API_KEY --project "$PROJECT"
fi

echo "Deploying…"
firebase deploy --only functions --project "$PROJECT"
echo "Done. The app's AI now runs through https://us-central1-$PROJECT.cloudfunctions.net/aresAI"
