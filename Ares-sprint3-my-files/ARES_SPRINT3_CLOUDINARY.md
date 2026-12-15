# Sprint 3: photos and videos on Cloudinary

Firebase keeps the accounts, posts, profiles and achievements. Cloudinary now keeps the
media files, and Firestore stores only the https link Cloudinary returns.

| Where | Before (v7) | Now |
|---|---|---|
| Community post photo | Shrunk to under 430 KB and saved inside the post document | Uploaded to Cloudinary (`ares/community`), link in `imageURL` |
| Community post video | Not possible | Pick a video (up to 100 MB), uploaded to Cloudinary, link in `videoURL`, plays in the feed, post details, group and saved posts |
| Profile photo | Base64 copy in `users/{uid}.photoBase64` | Uploaded to Cloudinary (`ares/profiles`), link in `users/{uid}.photoURL`. The phone keeps a small copy for offline use, and other devices download it once |
| Achievement proof | Base64 copy in `proofImageBase64` | Uploaded to Cloudinary (`ares/achievements`), link saved in the same field so moderators' screens and the rules keep working |

Photos are shown through Cloudinary's automatic resizing (`f_auto,q_auto`), so the feed
loads small copies. Older posts, photos and proofs saved inline still display.
If Cloudinary isn't configured, every screen falls back to the v7 behaviour.

## Setup
The cloud name and unsigned upload preset are in `Ares-Info.plist`
(`CloudinaryCloudName`, `CloudinaryUploadPreset`). See CLOUDINARY_SETUP.md to use a
different Cloudinary account. No Cloudinary API key or secret is in the app.

## Firestore rules
Publish `Firebase/firestore.rules` (Firebase Console > Firestore > Rules, or
`firebase deploy --only firestore:rules`). New checks:
- `users/{uid}.photoURL` must be empty or an https Cloudinary image link.
- `communityPosts.videoURL` must be an https Cloudinary video link.

## Tests
- `cd scripts && npm install && npm run test:rules`: 17 rule tests in the Firestore emulator,
  3 of them new for Sprint 3 (profile photo link, post video link, proof link). All pass.
- Fixed `npm run test:rules`: on Node 22, `node --test scripts/rules-tests/` didn't find the
  test file, so it now names `*.test.mjs`.

## Files
New
- `IndvidualProject-main/Services/AresCloudinary.swift`: upload and display-link helper
- `ARES_SPRINT3_CLOUDINARY.md`, `CLOUDINARY_SETUP.md`

Changed
- `IndvidualProject-main/AresAdditions/Community/AresCommunityHub.swift`: photo and video upload, video player
- `IndvidualProject-main/AresAdditions/Firebase/Models/CommunityPostModel.swift`: `videoURL`
- `IndvidualProject-main/Views/Main/AccountSettingsView.swift`: profile photo upload
- `IndvidualProject-main/Services/Profile/AresProfileSync.swift`: `photoURL` sync
- `IndvidualProject-main/Models/User.swift`: optional `profilePhotoURL`
- `IndvidualProject-main/Views/Main/AchievementsView.swift`: proof upload and display
- `IndvidualProject-main/Views/Achievements/AchievementsHub.swift`: proof thumbnails
- `IndvidualProject-main/AresAdditions/Developer/AresDatabaseTestView.swift`: build label "Sprint 3"
- `Ares-Info.plist`: Cloudinary settings
- `firestore.rules`, `Firebase/firestore.rules`, `scripts/rules-tests/firestore.rules.test.mjs`, `scripts/package.json`
