// Ares AI backend.
//
// The iOS app never holds the OpenRouter key. It sends its prompt here with the
// signed-in member's Firebase ID token. This function checks the token, applies
// a daily limit per member, adds the key from Secret Manager and forwards the
// request to OpenRouter. The reply goes back to the app unchanged.

const { onRequest } = require("firebase-functions/v2/https");
const { defineSecret } = require("firebase-functions/params");
const logger = require("firebase-functions/logger");
const admin = require("firebase-admin");

admin.initializeApp();

const OPENROUTER_API_KEY = defineSecret("OPENROUTER_API_KEY");
const OPENROUTER_URL = "https://openrouter.ai/api/v1/chat/completions";
const MODEL = "openrouter/free";

const DAILY_LIMIT = 150;          // AI requests per member per day
const MAX_TOKENS = 4000;          // largest answer the app may ask for
const MAX_MESSAGES = 4;
const MAX_BODY_BYTES = 6 * 1024 * 1024; // room for one food photo

// Sprint 4: Ares Pro is checked on the server too.
// false: every signed-in member can use the AI. Keep it the same as
// requiresSubscription in AresSubscription.swift.
const REQUIRE_PRO = true;
const PRO_PRODUCTS = ["com.ares.pro.monthly", "com.ares.pro.yearly"]
  .flatMap((id) => [id, `${id}.off25`, `${id}.off50`]);
const BUNDLE_ID = "polytechnic.IndvidualProject-main";
const FREE_PRO_EMAILS = ["sa9879824@gmail.com", "humoodalkaabi999@gmail.com", "humoodalkaabi4@gmail.com"];

function fail(res, status, message) {
  res.status(status).json({ error: message });
}

// Only text and image parts in system/user messages are passed on.
function cleanMessages(messages) {
  if (!Array.isArray(messages) || messages.length === 0 || messages.length > MAX_MESSAGES) {
    return null;
  }
  const out = [];
  for (const m of messages) {
    if (!m || !["system", "user"].includes(m.role)) return null;
    if (typeof m.content === "string") {
      out.push({ role: m.role, content: m.content });
    } else if (Array.isArray(m.content)) {
      const parts = [];
      for (const p of m.content) {
        if (p && p.type === "text" && typeof p.text === "string") {
          parts.push({ type: "text", text: p.text });
        } else if (p && p.type === "image_url" && p.image_url && typeof p.image_url.url === "string") {
          parts.push({ type: "image_url", image_url: { url: p.image_url.url } });
        } else {
          return null;
        }
      }
      out.push({ role: m.role, content: parts });
    } else {
      return null;
    }
  }
  return out;
}

// Reads the payload of Apple's signed transaction (JWS) sent by the app.
function decodeTransaction(jws) {
  if (typeof jws !== "string" || jws.length > 20000) return null;
  const parts = jws.split(".");
  if (parts.length !== 3) return null;
  try {
    return JSON.parse(Buffer.from(parts[1], "base64url").toString("utf8"));
  } catch (err) {
    return null;
  }
}

// True when the member may use the AI: a free account, or an active Ares Pro
// subscription for this app that hasn't expired or been refunded.
// Before the App Store release, add Apple's SignedDataVerifier
// (@apple/app-store-server-library) to also check Apple's signature.
function hasActivePro(email, jws) {
  if (email && FREE_PRO_EMAILS.includes(String(email).toLowerCase())) return true;
  const t = decodeTransaction(jws);
  if (!t) return false;
  if (!PRO_PRODUCTS.includes(t.productId)) return false;
  if (t.bundleId && t.bundleId !== BUNDLE_ID) return false;
  if (t.revocationDate) return false;
  return typeof t.expiresDate === "number" && t.expiresDate > Date.now();
}

// True while the member has free access from a promo code (see AresProCodes.swift).
async function hasPromoAccess(uid) {
  const grant = await admin.firestore().doc(`proAccess/${uid}/grants/free`).get();
  const start = grant.exists && grant.get("redeemedAt");
  if (!start) return false;
  return start.toMillis() + (grant.get("days") || 0) * 86400000 > Date.now();
}

// Counts today's requests for this member. Returns false once over the limit.
async function withinDailyLimit(uid) {
  const day = new Date().toISOString().slice(0, 10);
  const ref = admin.firestore().collection("aiUsage").doc(`${uid}_${day}`);
  return admin.firestore().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const count = snap.exists ? snap.get("count") || 0 : 0;
    if (count >= DAILY_LIMIT) return false;
    tx.set(ref, {
      userId: uid,
      day,
      count: count + 1,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    }, { merge: true });
    return true;
  });
}

exports.aresAI = onRequest(
  {
    region: "us-central1",
    secrets: [OPENROUTER_API_KEY],
    timeoutSeconds: 120,
    memory: "256MiB",
    maxInstances: 10,
  },
  async (req, res) => {
    if (req.method !== "POST") return fail(res, 405, "Use POST.");

    // 1. Who is asking?
    const match = (req.get("Authorization") || "").match(/^Bearer (.+)$/);
    if (!match) return fail(res, 401, "Sign in to use the AI features.");
    let uid;
    let email;
    try {
      const decoded = await admin.auth().verifyIdToken(match[1]);
      uid = decoded.uid;
      email = decoded.email;
    } catch (err) {
      return fail(res, 401, "Your session expired. Sign in again.");
    }

    // 1b. Does this member have Ares Pro?
    if (REQUIRE_PRO && !hasActivePro(email, (req.body || {}).subscription)) {
      let promo = false;
      try {
        promo = await hasPromoAccess(uid);
      } catch (err) {
        logger.error("promo access check failed", err);
      }
      if (!promo) return fail(res, 403, "This is an Ares Pro feature. Open Profile → Ares Pro to subscribe.");
    }

    // 2. Is the request reasonable?
    if ((req.rawBody ? req.rawBody.length : 0) > MAX_BODY_BYTES) {
      return fail(res, 413, "The photo is too large. Try a smaller one.");
    }
    const body = req.body || {};
    const messages = cleanMessages(body.messages);
    if (!messages) return fail(res, 400, "The AI request was not in the expected format.");

    const maxTokens = Math.min(Math.max(parseInt(body.max_tokens, 10) || 600, 1), MAX_TOKENS);
    const temperature = Math.min(Math.max(Number(body.temperature) || 0.4, 0), 1.5);
    const effort = body.reasoning && ["low", "medium", "high"].includes(body.reasoning.effort)
      ? body.reasoning.effort
      : null;

    // 3. Daily limit per member, so one account can't use up the credits.
    try {
      if (!(await withinDailyLimit(uid))) {
        return fail(res, 429, "You've reached today's AI limit. Try again tomorrow.");
      }
    } catch (err) {
      logger.error("aiUsage counter failed", err);
      return fail(res, 500, "The AI service is busy. Try again.");
    }

    // 4. Forward to OpenRouter with the key from Secret Manager.
    const payload = { model: MODEL, messages, max_tokens: maxTokens, temperature };
    if (effort) payload.reasoning = { effort };

    let upstream;
    try {
      upstream = await fetch(OPENROUTER_URL, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${OPENROUTER_API_KEY.value()}`,
          "Content-Type": "application/json",
          "X-OpenRouter-Title": "Ares Fitness",
        },
        body: JSON.stringify(payload),
        signal: AbortSignal.timeout(110 * 1000),
      });
    } catch (err) {
      logger.error("OpenRouter unreachable", err);
      return fail(res, 504, "The AI took too long to answer. Try again.");
    }

    const text = await upstream.text();
    if (!upstream.ok) {
      logger.warn("OpenRouter error", { status: upstream.status, uid, details: text.slice(0, 300) });
      if (upstream.status === 401) return fail(res, 502, "The server's AI key is not valid. Tell the Ares team.");
      if (upstream.status === 402) return fail(res, 502, "The AI account is out of credits. Tell the Ares team.");
      if (upstream.status === 429) return fail(res, 429, "The AI is busy right now. Wait a moment and try again.");
      return fail(res, 502, `The AI service returned an error (${upstream.status}).`);
    }

    res.status(200).type("application/json").send(text);
  }
);
