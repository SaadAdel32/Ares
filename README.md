# Ares — Social Fitness & Wellness Platform

S4-G3 | IT8108 Mobile Programming

Ares is a SwiftUI iOS and iPadOS application for fitness tracking, nutrition, AI workout coaching, community participation, achievements, and Apple Health integration.

## Requirements and setup

1. Install Xcode 27 on macOS.
2. Clone this repository and open `Ares.xcodeproj`.
3. Obtain the authorized Firebase configuration file from your project administrator and place it at `Ares/Resources/GoogleService-Info.plist`.
4. Configure the private Gemini and USDA API keys in `Ares/Services/AI/GeminiKey.swift`, which defines `GeminiKey.value` and `USDAKey.value`. Keep that file out of Git.
5. Resolve Swift packages if prompted, select the Ares scheme, and run the app on an iPhone or iPad simulator. Check Xcode signing if running on a device.

The required private configuration and demonstration test-account credentials are supplied separately to authorized assessors. Never commit them or the private Moodle README to this public repository.

## Technologies and references

- [Firebase iOS SDK](https://github.com/firebase/firebase-ios-sdk) — Authentication, Firestore
- [MediaPipe Tasks](https://github.com/google-ai-edge/mediapipe) — Pose Landmarker Lite
- [Riccardo Riccio's fitness exercise classification project](https://github.com/RiccardoRiccio/Fitness-AI-Trainer-With-Automatic-Exercise-Recognition-and-Counting) — Core ML exercise model reference
- Cloudinary — media storage
- Google Gemini, USDA FoodData Central, Google OAuth 2.0 — AI, food search and sign-in
- SwiftUI, SwiftData, Apple Vision, Core ML, HealthKit, AVFoundation and WidgetKit
- Node.js tooling for Firebase backend scripts and rule tests

## Testing

Reported simulator configurations: iPhone 18 Pro (iOS 27.3) and iPad (A16) (iPadOS 27.3). A physical iPhone is needed for the camera-based exercise coach. Use dedicated test accounts, not personal accounts. The final iPad toolbar patch should be verified on a Mac before submission.
