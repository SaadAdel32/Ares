# Ares – Apple Health integration (Sprint 2, Feature 11)

Owner: Tariq Salah Ebrahim Alyasi (202402678) · Group S4-G3

## What was added

| Screen / part | Where | What it does |
|---|---|---|
| Connect Apple Health | Home card → **Connect**, or **More › Fitness tools › Apple Health** | Step 1: the member must choose how much history Ares can read (**Last 30 days** or **All of my history**). Step 2 explains the iOS Health permission sheet (Turn On All, or only some categories). Ares never reads data from before the chosen window; it can be changed later on the Activity Summary. |
| Health Activity Summary | Same entry points once connected | Today's steps ring and goal, active energy, exercise minutes, distance, resting heart rate, a 7-day steps chart with goal line, daily average, best day, step streak, recent workouts, editable daily step goal, share to Community, disconnect. |
| Home dashboard card | Home tab, under Today's Macros | Today's steps ring, active energy and exercise minutes, plus **net calories** (calories eaten from Meals minus active energy from Health). Before connecting, it shows a small invite that can be hidden. |
| Share to Community | Activity Summary → **Share to Community** card | The member picks **Today, 7 Days, 30 Days or All**, sees a preview of the post, then opens the normal Create Post screen with that draft. All Community rules (suspension, 500 characters, groups, Firestore rules) still apply. |

## Data Ares reads (read-only)

Steps, active energy, Apple Exercise Time, walking + running distance, resting heart rate and workouts.
Ares never writes to Apple Health and never uploads Health data to Firebase. It only leaves the phone if the member chooses to publish a post.

## When permission is refused

iOS never tells an app that read access was refused. Ares therefore:

* treats each data type separately, so one refused type never hides the others;
* shows refused or empty types as zero instead of an error;
* shows a "No activity found yet" card explaining how to turn access on in the Health app;
* keeps every other part of the app working normally (Meals, AI Coach, Community, Achievements);
* hides the Health card entirely on devices without HealthKit (for example iPad).

## Files

| File | Type | Purpose |
|---|---|---|
| `IndvidualProject-main/AresAdditions/Health/AresHealthModels.swift` | Model | Daily activity, workout and summary types, plus streak, average, goal and net-calorie maths |
| `IndvidualProject-main/AresAdditions/Health/AresHealthManager.swift` | Service | HealthKit permission, connect/disconnect, daily statistics, workouts, resting heart rate |
| `IndvidualProject-main/AresAdditions/Health/AresHealthViews.swift` | View | Connect screen, Activity Summary, Home card |
| `IndvidualProject-main/Views/Main/HomeView.swift` | View (changed) | Shows the Health card on the Home dashboard |
| `IndvidualProject-main/Views/Main/AresMoreView.swift` | View (changed) | Apple Health entry in More |
| `IndvidualProject-main/AresAdditions/Community/AresCommunityHub.swift` | View (changed) | Create Post can open with a draft; new `AresShareToCommunityView` |
| `IndvidualProject-main/Localizable.xcstrings`, `InfoPlist.xcstrings` | Strings | Arabic translations for every new string and the Health permission text |
| `Ares-Info.plist` | Config | `NSHealthShareUsageDescription` (the Health permission text) |
| `Ares.entitlements` | Config | HealthKit capability |
| `IndvidualProject-main.xcodeproj` | Project (changed) | Uses `Ares.entitlements`, which turns on HealthKit |
| `Tests/AresHealthMathTests.swift` | Test | Checks for the activity maths |

## Opening and running the project

1. Open `IndvidualProject-main.xcodeproj` in Xcode 26 or later. `GoogleService-Info.plist` is already in the `IndvidualProject-main` folder.
2. Xcode downloads the Firebase and MediaPipe packages automatically. If it doesn't, choose **File › Packages › Resolve Package Versions**.
3. Select the **IndvidualProject-main** target › **Signing & Capabilities** and check your team. **HealthKit** should be listed; if Xcode shows a warning next to it, click **Fix**, or remove and re-add **HealthKit**.
4. Choose an iPhone simulator or your iPhone, then **Product › Clean Build Folder** and **Run**.

## Testing Apple Health in the Simulator

The Simulator has HealthKit but no data. Open the **Health** app in the Simulator › **Browse** › **Activity** › **Steps** › **Add Data**, and add a few entries for today and the past few days (also Active Energy and a Workout if you like). Then pull down to refresh the Activity Summary in Ares.

To test refusal: in the Health app tap your profile picture › **Apps** › **Ares** and turn categories off, then refresh Ares. To see the permission sheet again, delete Ares from the Simulator and run it again.

## Running the maths tests

```bash
cp Tests/AresHealthMathTests.swift /tmp/main.swift
swiftc IndvidualProject-main/AresAdditions/Health/AresHealthModels.swift /tmp/main.swift -o /tmp/ares-health-check && /tmp/ares-health-check
```

Expected last line: `All Apple Health maths tests passed.`
