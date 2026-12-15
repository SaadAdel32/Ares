# Ares – Photos and videos on Cloudinary

Firebase still holds the accounts, posts, comments, groups and achievements.
Cloudinary now holds the **media files**: Community post photos and videos, and
Achievement proof photos. Firestore only stores the Cloudinary link.

## What changed
| Where | Before | Now (once Cloudinary is set up) |
|---|---|---|
| Community post photo | Squeezed to under 430 KB and saved inside the Firestore post | Uploaded to Cloudinary (`ares/community`), link saved in `imageURL` |
| Community post video | Not possible | Pick a video (up to 100 MB), uploaded to Cloudinary, link saved in `videoURL`, plays in the feed |
| Achievement proof photo | Saved inside Firestore (`proofImageBase64`) | Uploaded to Cloudinary (`ares/achievements`), link saved in the same field so the Firestore rules don't need to change |

Photos are shown through Cloudinary's automatic resizing (`f_auto,q_auto`), so the feed loads small copies.
Old posts with inline photos still display. If Cloudinary isn't set up yet, the app keeps the old
behaviour (inline photos, no video option), so nothing breaks in the meantime.

## Setup (about 5 minutes)
1. Sign up or log in at https://cloudinary.com. Your **Cloud name** is on the dashboard.
2. Go to **Settings → Upload → Upload presets → Add upload preset**.
   - Signing mode: **Unsigned**
   - Folder: leave empty (the app picks `ares/community` or `ares/achievements`)
   - Optional but recommended: limit allowed formats to `jpg, png, heic, mp4, mov`
     and set a max file size.
   - Save, and copy the preset's name.
3. Open `Ares-Info.plist` (next to the Xcode project) and replace:
   - `YOUR_CLOUD_NAME` with your cloud name
   - `YOUR_UNSIGNED_UPLOAD_PRESET` with the preset name
4. Build and run. The post composer now says **Attach Photo or Video**.

## Security
- No Cloudinary **API key or API secret** is in the app. Never put the secret in the app:
  anyone can extract it from the app file.
- An unsigned preset means anyone who knows your cloud name and preset name could upload
  files to your account. Keep the preset's format and size limits on. For a public release,
  switch to signed uploads made by a small server (for example a Firebase Cloud Function)
  that holds the secret.
- Deleting a post deletes the Firestore document only; the file stays in Cloudinary.
  Remove files from the Cloudinary Media Library if needed.

## Files
- `IndvidualProject-main/Services/AresCloudinary.swift`: upload and display-link helper.
- `AresAdditions/Community/AresCommunityHub.swift`: photo/video posts.
- `Views/Main/AchievementsView.swift`: proof photo upload.
- `AresAdditions/Firebase/Models/CommunityPostModel.swift`: new `videoURL` field.
