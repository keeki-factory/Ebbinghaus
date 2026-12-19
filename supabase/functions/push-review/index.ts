// Sends review reminders through APNs. Invoked by pg_cron every 15 minutes
// (migrations/20261219120100_push_review_cron.sql) with the shared secret in `x-cron-secret`.
//
//   due:     ProblemSet.next has passed within the last 24h        -> "復習をしましょう！"
//   overdue: ProblemSet.next passed 24h-48h ago (one more reminder) -> "期限を過ぎています"
//
// notification_log (problem_set_id, next, kind) guarantees each reminder is sent once.
//
// APNs token-based auth:
// https://developer.apple.com/documentation/usernotifications/establishing-a-token-based-connection-to-apns
// https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns

import { createClient } from "@supabase/supabase-js";

const supabaseURL = Deno.env.get("SUPABASE_URL");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const cronSecret = Deno.env.get("PUSH_CRON_SECRET");
const apnsKeyP8 = Deno.env.get("APNS_KEY_P8");
const apnsKeyID = Deno.env.get("APNS_KEY_ID");
const teamID = Deno.env.get("APPLE_TEAM_ID");
const bundleID = Deno.env.get("APPLE_BUNDLE_ID");

if (!supabaseURL || !serviceRoleKey || !cronSecret || !apnsKeyP8 || !apnsKeyID || !teamID || !bundleID) {
  throw new Error("Missing push-review configuration.");
}

const admin = createClient(supabaseURL, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

const DAY = 24 * 60 * 60 * 1000;
const BATCH_LIMIT = 500;
const APNS_HOSTS = {
  sandbox: "https://api.sandbox.push.apple.com",
  production: "https://api.push.apple.com",
} as const;

type Kind = "due" | "overdue";
type Candidate = { id: string; user_id: string; name: string; next: string };
type DeviceToken = { token: string; user_id: string; environment: keyof typeof APNS_HOSTS };

Deno.serve(async (request: Request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed." }, 405);
  if (!timingSafeEqual(request.headers.get("x-cron-secret") ?? "", cronSecret)) {
    return json({ error: "Forbidden." }, 403);
  }

  try {
    const now = Date.now();
    const due = await claim("due", await candidates(now - DAY, now));
    const overdue = await claim("overdue", await candidates(now - 2 * DAY, now - DAY));
    const notifications = [
      ...due.map((set) => ({ set, kind: "due" as const })),
      ...overdue.map((set) => ({ set, kind: "overdue" as const })),
    ];
    if (notifications.length === 0) return json({ sent: 0, failed: 0, removedTokens: 0 });

    const userIDs = [...new Set(notifications.map(({ set }) => set.user_id))];
    const { data: tokens, error } = await admin
      .from("device_tokens")
      .select("token, user_id, environment")
      .in("user_id", userIDs);
    if (error) throw error;
    const tokensByUser = new Map<string, DeviceToken[]>();
    for (const token of tokens as DeviceToken[]) {
      tokensByUser.set(token.user_id, [...(tokensByUser.get(token.user_id) ?? []), token]);
    }

    let sent = 0;
    let failed = 0;
    const invalidTokens = new Set<string>();
    for (const { set, kind } of notifications) {
      for (const device of tokensByUser.get(set.user_id) ?? []) {
        const result = await sendNotification(device, set, kind);
        if (result === "ok") sent++;
        else failed++;
        if (result === "invalid_token") invalidTokens.add(device.token);
      }
    }

    if (invalidTokens.size > 0) {
      const { error: deleteError } = await admin.from("device_tokens").delete().in("token", [...invalidTokens]);
      if (deleteError) console.error("Failed to delete invalid tokens:", deleteError);
    }
    return json({ sent, failed, removedTokens: invalidTokens.size });
  } catch (error) {
    console.error("push-review failed:", error);
    return json({ error: "Internal error." }, 500);
  }
});

/** Problem sets whose `next` lies in (from, to]. */
async function candidates(from: number, to: number): Promise<Candidate[]> {
  const { data, error } = await admin
    .from("ProblemSet")
    .select("id, user_id, name, next")
    .lt("phase", 6)
    .gt("next", new Date(from).toISOString())
    .lte("next", new Date(to).toISOString())
    .order("next", { ascending: true })
    .limit(BATCH_LIMIT);
  if (error) throw error;
  return data as Candidate[];
}

/** Records the reminder and returns only the sets that were not notified yet. */
async function claim(kind: Kind, sets: Candidate[]): Promise<Candidate[]> {
  if (sets.length === 0) return [];
  const { data, error } = await admin
    .from("notification_log")
    .upsert(
      sets.map((set) => ({ problem_set_id: set.id, next: set.next, kind })),
      { onConflict: "problem_set_id,next,kind", ignoreDuplicates: true },
    )
    .select("problem_set_id");
  if (error) throw error;
  const claimed = new Set((data ?? []).map((row) => row.problem_set_id as string));
  return sets.filter((set) => claimed.has(set.id));
}

async function sendNotification(
  device: DeviceToken,
  set: Candidate,
  kind: Kind,
): Promise<"ok" | "invalid_token" | "error"> {
  const body = kind === "due"
    ? `${set.name} | 復習をしましょう！`
    : `${set.name} | 復習の期限を過ぎています。今日中に解きましょう！`;
  const response = await fetch(`${APNS_HOSTS[device.environment]}/3/device/${device.token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${await providerToken()}`,
      "apns-topic": bundleID!,
      "apns-push-type": "alert",
      "apns-priority": "10",
      "apns-collapse-id": `${set.id}-${kind}`.slice(0, 64),
      "content-type": "application/json",
    },
    body: JSON.stringify({
      aps: { alert: { title: "Ebbinghaus", body }, sound: "default" },
      problemSetId: set.id,
    }),
  });
  if (response.ok) return "ok";

  const reason = await response.json().then((value) => value?.reason as string | undefined).catch(() => undefined);
  console.warn(`APNs rejected ${device.token.slice(0, 8)}…: ${response.status} ${reason ?? ""}`);
  if (response.status === 410 || reason === "BadDeviceToken" || reason === "Unregistered") {
    return "invalid_token";
  }
  return "error";
}

// APNs provider token (ES256 JWT). Apple requires refreshing it at most once per 20 minutes
// and at least once per hour, so it is cached for 30 minutes.
let cachedToken: { value: string; issuedAt: number } | undefined;

async function providerToken(): Promise<string> {
  const now = Date.now();
  if (cachedToken && now - cachedToken.issuedAt < 30 * 60 * 1000) return cachedToken.value;

  const der = decodeBase64(
    apnsKeyP8!
      .replace(/\\n/g, "\n")
      .replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "")
      .replace(/\s+/g, ""),
  );
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der.buffer as ArrayBuffer,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const issuedAt = Math.floor(now / 1000);
  const encoder = new TextEncoder();
  const header = base64URL(encoder.encode(JSON.stringify({ alg: "ES256", kid: apnsKeyID })));
  const claims = base64URL(encoder.encode(JSON.stringify({ iss: teamID, iat: issuedAt })));
  const signingInput = `${header}.${claims}`;
  // WebCrypto returns the raw r||s signature that JWS ES256 expects.
  const signature = new Uint8Array(
    await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, encoder.encode(signingInput)),
  );
  const value = `${signingInput}.${base64URL(signature)}`;
  cachedToken = { value, issuedAt: now };
  return value;
}

function timingSafeEqual(a: string, b: string): boolean {
  const encoder = new TextEncoder();
  const left = encoder.encode(a);
  const right = encoder.encode(b);
  let difference = left.length ^ right.length;
  for (let index = 0; index < Math.max(left.length, right.length); index++) {
    difference |= (left[index] ?? 0) ^ (right[index] ?? 0);
  }
  return difference === 0;
}

function base64URL(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function decodeBase64(value: string): Uint8Array {
  const binary = atob(value);
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

function json(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), { status, headers: { "Content-Type": "application/json" } });
}
