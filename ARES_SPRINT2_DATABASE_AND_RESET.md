# Sprint 2: Database Test Screen, water and step tracking, password reset

## 1. Developer Database Test Screen
More > Developer > Database Test (Debug builds only, the section is inside `#if DEBUG`).
Tap **Run All Checks**. It needs a connected cloud account (log in first).

Checks, each with pass/fail, detail and time in ms:
1. Firebase sign-in
2. Create / read / update / delete a document in `devDatabaseTests`
3. Water: add, read, update, delete (through `AresTrackingService`)
4. Steps: save, add, delete on test day 2000-01-01 (never touches a real day)
5. Rules: writing a record for another member is refused

Every test record is deleted afterwards, even if a check fails.

## 2. Water and step tracking (Firestore)
`AresAdditions/Tracking/AresTrackingService.swift` (`AresTrackingService.shared`):
- Water: `addWater(amountMl:at:)`, `waterLogs(for:)`, `waterSummary(for:goalMl:)`, `updateWater(id:amountMl:)`, `deleteWater(id:)`
- Steps: `saveSteps(_:for:goal:)`, `stepEntry(for:)`, `addSteps(_:for:)`, `stepHistory(days:)`, `deleteSteps(for:)`

Collections: `waterLogs/{autoID}` and `steps/{uid_yyyy-MM-dd}` (one per day). Both already had rules.
Queries filter on `userId` only, so no new Firestore index is needed.

Unit tests (no Firebase needed): `Tests/AresTrackingModelsTests.swift`
```
cp Tests/AresTrackingModelsTests.swift /tmp/main.swift
swiftc IndvidualProject-main/AresAdditions/Tracking/AresTrackingModels.swift /tmp/main.swift -o /tmp/ares-tracking-check && /tmp/ares-tracking-check
```

## 3. Password reset
Log In > **Forgot password?** sends a Firebase reset email. After choosing a new password
in the email, the member logs in with it as usual: when it doesn't match the password saved
on the device, the app checks it with Firebase, and if Firebase accepts it, saves the new
hash on the device and logs in.

Limit: an account that never connected to the cloud (made offline and never logged in online)
has no Firebase account, so no email is sent for it.

## Firestore rules
Added `devDatabaseTests` to `firestore.rules` and `Firebase/firestore.rules`. Publish them:
```
firebase deploy --only firestore:rules --project ai-fitness-platform-bh
```
