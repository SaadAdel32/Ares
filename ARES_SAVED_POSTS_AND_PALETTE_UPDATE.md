# Ares – Saved Posts and Palette Update

## What changed

### Saved Posts
- Added a **Saved Posts** destination to the Community introduction card, next to Fitness Groups.
- Loads up to 100 bookmark references from `users/{uid}/savedPosts`, ordered by `savedAt` (newest first).
- Fetches the original `communityPosts/{postId}` document for each bookmark so the screen displays the full post, not just a reference ID.
- Opens the normal Community Post detail screen from a saved card.
- Allows removing a bookmark directly from the Saved Posts screen; the item disappears as soon as Firestore confirms the delete.
- Supports pull-to-refresh and a manual refresh button.
- Skips deleted or unreadable post documents while continuing to load the remaining saved posts.

The project Firestore rules already include the required user-owned subcollection rule:

```javascript
match /users/{userId} {
  allow create, read, update, delete:
    if signedIn() && request.auth.uid == userId;

  match /savedPosts/{postId} {
    allow read, create, update, delete:
      if signedIn() && request.auth.uid == userId;
  }
}
```

The original post must also remain readable to signed-in users under `communityPosts/{postId}`.

### Palette and contrast

The AI Coach, Camera Coach and Community screens now share the central `AresPalette` values:

| Colour | Hex | Intended use |
|---|---|---|
| Navy | `#0E131F` | Main text, icons, controls and dark panels |
| Ivory | `#FFFAE5` | Main page background and text on crimson/navy fills |
| Slate | `#8B939C` | Secondary visual accents; avoid as small text on ivory/sand |
| Sand | `#E7CDA5` | Cards and list/form row surfaces |
| Crimson | `#C10027` | Primary action fills, selected filters and accents |

Contrast ratios were calculated using WCAG relative luminance:

- Navy on ivory: **17.72:1**
- Navy on sand: **12.08:1**
- 78%-opacity navy secondary text on ivory: **9.07:1**
- 78%-opacity navy secondary text on sand: **7.14:1**
- Ivory on crimson: **6.08:1**
- Crimson on sand: **4.15:1** (below 4.5:1 for normal text)

For that reason, crimson is not used as normal text on sand. It is used for icons/selected graphics or as a filled button background with ivory label text. Text and controls on sand use navy. Both tabs force the light palette so system dark appearance does not invert the intended contrast.

## Files updated
- `IndvidualProject-main/AresAdditions/Community/AresCommunityHub.swift`
- `IndvidualProject-main/Views/Main/AICoachView.swift`
- `IndvidualProject-main/Views/Main/CameraCoachView.swift` (CoachTheme now aliases the shared palette)

## How to test
1. Open Community while signed in.
2. Tap **Saved Posts**.
3. Bookmark a post from the Community feed and confirm it appears in Saved Posts.
4. Open the saved item and confirm its detail/comments view opens.
5. Remove the bookmark and confirm the card disappears.
6. Pull down on Saved Posts to refresh.
7. Check AI Coach, Camera Coach and Community in light and dark device settings; the two requested tabs retain the light Ares palette.

## Validation notes
- All 40 Swift source files pass Swift 6.2.1 frontend syntax parsing.
- `AccentColor.colorset/Contents.json` parses as valid JSON.
- The saved-post Firestore rules path exists in `Firebase/firestore.rules`.
- A complete Xcode/iOS build and live Firebase test were not run in this environment because Xcode and the iOS SDK are unavailable here.
