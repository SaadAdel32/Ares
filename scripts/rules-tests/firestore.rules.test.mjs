// Firestore security-rules tests for the account, profile and achievement
// review rules. Runs against the local emulator only (no real project data):
//   cd scripts && npm install && npm run test:rules
import { test, before, after, beforeEach } from "node:test";
import { readFileSync } from "node:fs";
import {
  initializeTestEnvironment, assertFails, assertSucceeds,
} from "@firebase/rules-unit-testing";
import { doc, getDoc, setDoc, updateDoc, serverTimestamp, collection, query, where, getDocs } from "firebase/firestore";

let env;
const MONTH = "2026-12";

before(async () => {
  env = await initializeTestEnvironment({
    projectId: "demo-ares",
    firestore: { rules: readFileSync(new URL("../../Firebase/firestore.rules", import.meta.url), "utf8") },
  });
});
after(async () => env.cleanup());
beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "appAdmins/admin1"), { role: "admin" });
    await setDoc(doc(db, "appAdmins/mod1"), { role: "moderator" });
    await setDoc(doc(db, "monthlyAchievementEntries/e1"), entry("member1", "pending"));
    await setDoc(doc(db, "monthlyAchievementEntries/eMod"), entry("mod1", "pending"));
    await setDoc(doc(db, "monthlyAchievementEntries/eRejected"), { ...entry("member1", "rejected"), reviewNote: "Blurry" });
  });
});

function entry(userId, status) {
  return {
    userId, username: "x", challengeTitle: "Run 10 km", metricValue: 10, metricUnit: "km",
    description: "done", proofImageBase64: "data:image/jpeg;base64,AA==", monthKey: MONTH, status,
  };
}
const as = (uid, verified = true, email = `${uid}@example.com`) =>
  env.authenticatedContext(uid, { email, email_verified: verified }).firestore();
const review = (status) => ({ status, reviewedBy: "mod1", reviewedAt: serverTimestamp() });

test("unverified accounts can't read or write", async () => {
  const db = as("member1", false);
  await assertFails(getDoc(doc(db, "monthlyAchievementEntries/e1")));
  await assertFails(setDoc(doc(db, "users/member1"), { name: "M", email: "member1@example.com" }));
});

test("profile email must match the signed-in account", async () => {
  const db = as("member1");
  await assertSucceeds(setDoc(doc(db, "users/member1"), { name: "M", email: "member1@example.com" }));
  await assertFails(setDoc(doc(db, "users/member1"), { name: "M", email: "admin1@example.com" }));
  await assertFails(setDoc(doc(db, "users/member2"), { name: "M", email: "member1@example.com" }));
});

test("moderator approves and rejects other members' pending entries", async () => {
  const db = as("mod1");
  await assertSucceeds(updateDoc(doc(db, "monthlyAchievementEntries/e1"), review("approved")));
});

test("moderator can reject, and store a reason the author can read", async () => {
  const mod = as("mod1");
  await assertSucceeds(updateDoc(doc(mod, "monthlyAchievementEntries/e1"), review("rejected")));
  await assertSucceeds(setDoc(doc(mod, "achievementReviewNotes/e1"),
    { entryId: "e1", userId: "member1", note: "Proof unreadable", reviewedBy: "mod1", createdAt: serverTimestamp() }));
  await assertSucceeds(getDoc(doc(as("member1"), "achievementReviewNotes/e1")));
  await assertFails(getDoc(doc(as("member2"), "achievementReviewNotes/e1")));
  await assertFails(setDoc(doc(as("member2"), "achievementReviewNotes/e1"),
    { entryId: "e1", userId: "member1", note: "x", reviewedBy: "member2" }));
});

test("extra fields in a review are refused", async () => {
  await assertFails(updateDoc(doc(as("mod1"), "monthlyAchievementEntries/e1"), { ...review("approved"), reviewNote: "ok" }));
});

test("usernames are unique and must be reserved in the same write", async () => {
  const { writeBatch } = await import("firebase/firestore");
  const a = as("member1");
  const batch = writeBatch(a);
  batch.set(doc(a, "usernames/spartan_1"), { uid: "member1" });
  batch.set(doc(a, "users/member1"), { name: "M", email: "member1@example.com", username: "spartan_1" });
  await assertSucceeds(batch.commit());
  // Someone else can't take it, or set it without reserving.
  await assertFails(setDoc(doc(as("member2"), "usernames/spartan_1"), { uid: "member2" }));
  await assertFails(setDoc(doc(as("member2"), "users/member2"), { name: "N", email: "member2@example.com", username: "spartan_1" }));
  await assertFails(setDoc(doc(as("member2"), "usernames/Bad Name"), { uid: "member2" }));
});

test("staff can approve their own entry; nobody re-reviews a decided one", async () => {
  await assertSucceeds(updateDoc(doc(as("mod1"), "monthlyAchievementEntries/eMod"), review("approved")));
  await assertFails(updateDoc(doc(as("mod1"), "monthlyAchievementEntries/eRejected"), review("approved")));
});

test("authors remove their own approved entry with its votes in one batch", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "monthlyAchievementEntries/mine"), entry("member1", "approved"));
    await setDoc(doc(db, `monthlyAchievementVotes/${MONTH}_member3`), { monthKey: MONTH, entryId: "mine", voterId: "member3" });
  });
  const { writeBatch } = await import("firebase/firestore");
  const db = as("member1");
  const batch = writeBatch(db);
  batch.delete(doc(db, `monthlyAchievementVotes/${MONTH}_member3`));
  batch.delete(doc(db, "achievementReviewNotes/mine"));
  batch.delete(doc(db, "monthlyAchievementEntries/mine"));
  await assertSucceeds(batch.commit());
});

test("staff remove other members' approved entries; other members can't", async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, "monthlyAchievementEntries/eApproved"), entry("member1", "approved"));
    await setDoc(doc(db, `monthlyAchievementVotes/${MONTH}_member2`), { monthKey: MONTH, entryId: "eApproved", voterId: "member2" });
  });
  const { deleteDoc } = await import("firebase/firestore");
  await assertFails(deleteDoc(doc(as("member2"), "monthlyAchievementEntries/eApproved")));
  await assertFails(deleteDoc(doc(as("member2"), `monthlyAchievementVotes/${MONTH}_member2`)));
  await assertSucceeds(deleteDoc(doc(as("mod1"), "monthlyAchievementEntries/eApproved")));
  await assertSucceeds(deleteDoc(doc(as("admin1"), `monthlyAchievementVotes/${MONTH}_member2`)));
});

test("members can't approve entries", async () => {
  const db = as("member2");
  await assertFails(updateDoc(doc(db, "monthlyAchievementEntries/e1"), { ...review("approved"), reviewedBy: "member2" }));
});

test("authors see their own rejected entries; others don't", async () => {
  await assertSucceeds(getDocs(query(collection(as("member1"), "monthlyAchievementEntries"), where("userId", "==", "member1"))));
  await assertFails(getDoc(doc(as("member2"), "monthlyAchievementEntries/eRejected")));
});

test("staff list every pending entry", async () => {
  await assertSucceeds(getDocs(query(collection(as("mod1"), "monthlyAchievementEntries"), where("status", "==", "pending"))));
  await assertFails(getDocs(query(collection(as("member2"), "monthlyAchievementEntries"), where("status", "==", "pending"))));
});

test("new entries must be pending and can't carry review fields", async () => {
  const db = as("member2");
  await assertSucceeds(setDoc(doc(db, "monthlyAchievementEntries/n1"), { ...entry("member2", "pending"), createdAt: serverTimestamp() }));
  await assertFails(setDoc(doc(db, "monthlyAchievementEntries/n2"), { ...entry("member2", "approved"), createdAt: serverTimestamp() }));
  await assertFails(setDoc(doc(db, "monthlyAchievementEntries/n3"), { ...entry("member2", "pending"), reviewedBy: "member2", createdAt: serverTimestamp() }));
});

test("roles: no self-promotion; admins can grant others", async () => {
  await assertFails(setDoc(doc(as("member1"), "appAdmins/member1"), { role: "admin", grantedBy: "member1" }));
  await assertFails(setDoc(doc(as("admin1"), "appAdmins/admin1"), { role: "moderator", grantedBy: "admin1" }));
  await assertSucceeds(setDoc(doc(as("admin1"), "appAdmins/member1"), { role: "moderator", grantedBy: "admin1" }));
  await assertSucceeds(getDoc(doc(as("admin1"), "appAdmins/admin1")));
});

// Sprint 3: Cloudinary links for profile photos and community post videos.
const IMG = "https://res.cloudinary.com/zmu9kq5z/image/upload/v1/ares/profiles/a.jpg";
const VID = "https://res.cloudinary.com/zmu9kq5z/video/upload/v1/ares/community/v.mp4";
const post = (extra = {}) => ({
  userId: "member1", username: "M", type: "Workout", title: "Workout", content: "Leg day",
  likesCount: 0, commentsCount: 0, createdAt: serverTimestamp(), ...extra,
});

test("profile photo link must be a Cloudinary image or empty", async () => {
  const db = as("member1");
  const base = { name: "M", email: "member1@example.com" };
  await assertSucceeds(setDoc(doc(db, "users/member1"), { ...base, photoURL: IMG }));
  await assertSucceeds(setDoc(doc(db, "users/member1"), { ...base, photoURL: "" }));
  await assertFails(setDoc(doc(db, "users/member1"), { ...base, photoURL: "https://evil.example.com/image/upload/a.jpg" }));
  await assertFails(setDoc(doc(db, "users/member1"), { ...base, photoURL: "http://res.cloudinary.com/zmu9kq5z/image/upload/a.jpg" }));
  await assertFails(setDoc(doc(db, "users/member1"), { ...base, photoURL: VID }));
  await assertFails(setDoc(doc(db, "users/member1"), { ...base, photoURL: 42 }));
});

test("community posts accept a Cloudinary video and refuse other links", async () => {
  const db = as("member1");
  await assertSucceeds(setDoc(doc(db, "communityPosts/p1"), post()));
  await assertSucceeds(setDoc(doc(db, "communityPosts/p2"), post({ videoURL: VID, imageURL: IMG })));
  await assertFails(setDoc(doc(db, "communityPosts/p3"), post({ videoURL: "https://example.com/video/upload/v.mp4" })));
  await assertFails(setDoc(doc(db, "communityPosts/p4"), post({ videoURL: IMG })));
});

test("achievement proofs may be a Cloudinary link", async () => {
  const db = as("member2");
  await assertSucceeds(setDoc(doc(db, "monthlyAchievementEntries/c1"),
    { ...entry("member2", "pending"), proofImageBase64: IMG, createdAt: serverTimestamp() }));
});

// Sprint 4: the queries and writes behind the Steps History screen.
const TODAY = "2026-12-25";
test("members save and list their own step days only", async () => {
  const mine = as("member1");
  const other = as("member2");
  const entry = (steps) => ({ userId: "member1", dayKey: TODAY, steps, goal: 8000, updatedAt: serverTimestamp() });
  const history = (db) => query(collection(db, "steps"), where("userId", "==", "member1"));

  await assertSucceeds(setDoc(doc(mine, `steps/member1_${TODAY}`), entry(8000), { merge: true }));
  await assertSucceeds(setDoc(doc(mine, `steps/member1_${TODAY}`), entry(9500), { merge: true }));
  await assertSucceeds(getDocs(history(mine)));
  await assertFails(getDocs(history(other)));
  await assertFails(setDoc(doc(other, `steps/member1_${TODAY}`), entry(1), { merge: true }));
});

// Sprint 4: a member who joined with Google (Google confirms the email, so there is no
// verification email) saves their profile and username with the same rules as everyone else.
test("a new Google member can create a profile and choose a username", async () => {
  const { writeBatch } = await import("firebase/firestore");
  const db = env.authenticatedContext("google1", {
    email: "New.Member@gmail.com", email_verified: true, firebase: { sign_in_provider: "google.com" },
  }).firestore();
  await assertSucceeds(getDoc(doc(db, "users/google1")));
  await assertSucceeds(setDoc(doc(db, "users/google1"),
    { name: "New Member", email: "new.member@gmail.com", photoURL: "", photoBase64: "", isProfileComplete: false }));
  const batch = writeBatch(db);
  batch.set(doc(db, "usernames/new.member"), { uid: "google1" });
  batch.set(doc(db, "users/google1"), { username: "new.member" }, { merge: true });
  await assertSucceeds(batch.commit());
});
