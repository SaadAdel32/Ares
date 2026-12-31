#!/bin/bash
# Publishes the Ares Firestore security rules to your Firebase project.
# This is what makes comments, the proof video and the follow features work.
#
# Run it: double-click this file, or in Terminal:  bash publish_firebase_rules.command
# You need Node.js (https://nodejs.org). The script installs the Firebase CLI if needed.
set -e
cd "$(dirname "$0")"
PROJECT=ai-fitness-platform-bh

if ! command -v firebase >/dev/null 2>&1; then
  echo "Installing the Firebase command-line tools..."
  npm install -g firebase-tools
fi

# Log in the first time (opens your browser).
firebase projects:list >/dev/null 2>&1 || firebase login

echo "Publishing Firestore rules to $PROJECT ..."
firebase deploy --only firestore:rules --project "$PROJECT"

echo ""
echo "Done. Comments and the new features are now enabled."
echo "If a comment still fails, the account you are signed in with needs its email verified -"
echo "run  node functions/verify_test_account.js  to verify the free test accounts."
