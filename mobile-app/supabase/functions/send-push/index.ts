// REQ-FEAT-030 (2026-11-30) - the one place that knows how to talk to FCM.
// Plan: governance/planning/REQ-FEAT-030-PUSH-NOTIFICATIONS-PLAN.md.
//
// Deployed with verify_jwt=false (see deploy call) - callers can't present a
// Supabase user JWT (Postgres triggers can't, and this project's mobile
// apps don't use Supabase Auth at all - SUPABASE_APP_AUTH.sql). Instead this
// checks the `x-push-secret` header against the value in
// `get_app_secret('push_function_secret')` (SUPABASE_PUSH_INFRA.sql) - the
// same value every trigger that calls this function reads from the same
// vault entry, so there's nothing to keep in sync by hand.
//
// FCM project credentials (`fcm_service_account_json` in the same secret
// store) are NOT set yet as of this deploy - the Firebase project this
// needs doesn't exist yet (blocked on the user, see plan doc). Until it's
// set, this function still does everything up to "which tokens would this
// have gone to" and reports `configured: false` instead of crashing -
// lets the DB-lookup/auth wiring be verified live today without Firebase.

import { createClient } from "jsr:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

interface PushTarget {
  subject_type: "teacher" | "student";
  subject_id: string;
}

interface PushRequest {
  targets?: PushTarget[];
  audience?: "teachers" | "students" | "everyone";
  title: string;
  body: string;
  data?: Record<string, string>;
}

function jsonResponse(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

// Minimal RS256 JWT Bearer exchange for a Google service account - no
// firebase-admin dependency, just Web Crypto (available in Deno/Edge
// Functions natively) + the OAuth2 token endpoint. Only called once FCM
// credentials actually exist; see getFcmAccessToken's caller.
async function getFcmAccessToken(serviceAccountJson: string): Promise<string> {
  const sa = JSON.parse(serviceAccountJson) as {
    client_email: string;
    private_key: string;
  };

  const now = Math.floor(Date.now() / 1000);
  const header = { alg: "RS256", typ: "JWT" };
  const claims = {
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  };
  const enc = (obj: unknown) =>
    btoa(JSON.stringify(obj)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  const unsigned = `${enc(header)}.${enc(claims)}`;

  const pkcs8 = sa.private_key
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s/g, "");
  const keyBytes = Uint8Array.from(atob(pkcs8), (c) => c.charCodeAt(0));
  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    keyBytes,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sigBuf = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    new TextEncoder().encode(unsigned),
  );
  const sig = btoa(String.fromCharCode(...new Uint8Array(sigBuf)))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  const assertion = `${unsigned}.${sig}`;

  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const json = await res.json();
  if (!res.ok) throw new Error(`FCM token exchange failed: ${JSON.stringify(json)}`);
  return json.access_token as string;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return jsonResponse({ error: "POST only" }, 405);

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);

  const expectedSecret = await admin.rpc("get_app_secret", { p_name: "push_function_secret" });
  const gotSecret = req.headers.get("x-push-secret");
  if (!expectedSecret.data || gotSecret !== expectedSecret.data) {
    return jsonResponse({ error: "Not authorized" }, 401);
  }

  let payload: PushRequest;
  try {
    payload = await req.json();
  } catch {
    return jsonResponse({ error: "Invalid JSON body" }, 400);
  }
  if (!payload.title || !payload.body) {
    return jsonResponse({ error: "title and body are required" }, 400);
  }
  if (!payload.targets?.length && !payload.audience) {
    return jsonResponse({ error: "targets or audience is required" }, 400);
  }

  // Resolve the recipient device_tokens rows.
  let tokenRows: { fcm_token: string }[] = [];
  if (payload.audience === "everyone") {
    const { data } = await admin.from("device_tokens").select("fcm_token");
    tokenRows = data ?? [];
  } else if (payload.audience === "teachers" || payload.audience === "students") {
    const subjectType = payload.audience === "teachers" ? "teacher" : "student";
    const { data } = await admin.from("device_tokens").select("fcm_token").eq("subject_type", subjectType);
    tokenRows = data ?? [];
  } else if (payload.targets?.length) {
    const seen = new Set<string>();
    for (const t of payload.targets) {
      const { data } = await admin
        .from("device_tokens")
        .select("fcm_token")
        .eq("subject_type", t.subject_type)
        .eq("subject_id", t.subject_id);
      for (const row of data ?? []) {
        if (!seen.has(row.fcm_token)) {
          seen.add(row.fcm_token);
          tokenRows.push(row);
        }
      }
    }
  }

  const requested = tokenRows.length;
  if (requested === 0) {
    return jsonResponse({ requested: 0, sent: 0, failed: 0, deleted: 0, configured: true });
  }

  const fcmServiceAccountJson = await admin.rpc("get_app_secret", { p_name: "fcm_service_account_json" });
  if (!fcmServiceAccountJson.data) {
    // Firebase project not provisioned yet (see plan doc) - report who
    // *would* have been pushed to without pretending a send happened.
    return jsonResponse({ requested, sent: 0, failed: 0, deleted: 0, configured: false });
  }

  let sa: { project_id: string };
  let accessToken: string;
  try {
    sa = JSON.parse(fcmServiceAccountJson.data);
    accessToken = await getFcmAccessToken(fcmServiceAccountJson.data);
  } catch (e) {
    return jsonResponse({ requested, sent: 0, failed: requested, deleted: 0, configured: true, error: String(e) }, 500);
  }

  let sent = 0, failed = 0, deleted = 0;
  const errors: string[] = [];

  for (const row of tokenRows) {
    try {
      const res = await fetch(
        `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`,
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${accessToken}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            message: {
              token: row.fcm_token,
              notification: { title: payload.title, body: payload.body },
              data: payload.data ?? {},
              android: { priority: "high" },
            },
          }),
        },
      );
      if (res.ok) {
        sent++;
      } else {
        const errBody = await res.json().catch(() => ({}));
        const status = errBody?.error?.status;
        if (status === "UNREGISTERED" || status === "NOT_FOUND" || status === "INVALID_ARGUMENT") {
          await admin.from("device_tokens").delete().eq("fcm_token", row.fcm_token);
          deleted++;
        } else {
          failed++;
          errors.push(JSON.stringify(errBody));
        }
      }
    } catch (e) {
      failed++;
      errors.push(String(e));
    }
  }

  return jsonResponse({ requested, sent, failed, deleted, configured: true, errors });
});
