// Gateway for every data operation of the iOS app.
//
// Each request must carry:
//   - Authorization: Bearer <Supabase access token>          (who the user is)
//   - a passkey-authenticated session (JWT amr)               (REQUIRE_PASSKEY)
//   - X-App-Attest-Key-Id / X-App-Attest-Assertion headers    (the request comes from the genuine app)
// Only "attest.challenge", "attest.register" and "assert.challenge" skip the assertion,
// because they are how a device obtains an attested key and a one-time challenge.
//
// The function talks to the database with the service role, so every query is scoped
// to the authenticated user's id explicitly. The tables are not reachable by the
// `authenticated` role directly (see migrations/20261219120000_app_attest_gateway.sql).

import { createClient } from "@supabase/supabase-js";
import {
  AppAttestError,
  decodeBase64,
  encodeBase64,
  verifyAssertion,
  verifyAttestation,
} from "../_shared/app_attest.ts";

const supabaseURL = Deno.env.get("SUPABASE_URL");
const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const teamID = Deno.env.get("APPLE_TEAM_ID");
const bundleID = Deno.env.get("APPLE_BUNDLE_ID");
const allowDevelopmentAttestation = Deno.env.get("APP_ATTEST_ALLOW_DEVELOPMENT") === "true";
const requirePasskey = Deno.env.get("REQUIRE_PASSKEY") !== "false";
const passkeyAMRMethods = (Deno.env.get("PASSKEY_AMR_METHODS") ?? "passkey,webauthn")
  .split(",")
  .map((value) => value.trim())
  .filter((value) => value.length > 0);

if (!supabaseURL || !anonKey || !serviceRoleKey || !teamID || !bundleID) {
  throw new Error("Missing SUPABASE_* or APPLE_TEAM_ID / APPLE_BUNDLE_ID configuration.");
}

const appID = `${teamID}.${bundleID}`;
const admin = createClient(supabaseURL, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});
const authClient = createClient(supabaseURL, anonKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

const DAY = 24 * 60 * 60 * 1000;
/** Days until the next review after finishing review number `index + 1`. */
const REVIEW_INTERVAL_DAYS = [3, 7, 14, 30];
const TOTAL_REVIEWS = 5;
const FIRST_REVIEW_DELAY_DAYS = 1;
const CHALLENGE_LIFETIME_MS = 5 * 60 * 1000;
const MAX_ACTIVE_CHALLENGES = 20;
const MAX_BODY_BYTES = 512 * 1024;
const MAX_PROBLEMS = 200;
const PROBLEM_TYPES = new Set(["short", "multi", "essay"]);

type User = { id: string; claims: Record<string, unknown> };

type ProblemSetRow = {
  id: string;
  user_id: string;
  name: string;
  phase: number;
  correctRate: number;
  next: string;
  shared_id: string | null;
  visibility: string;
};

type ProblemRow = {
  id: string;
  user_id: string;
  problem_set_id: string;
  problem: string;
  answer: unknown;
  misscount: number;
  answercount: number;
  problemType: string;
};

type ProblemInput = Pick<ProblemRow, "id" | "problem" | "answer" | "problemType">;

class RequestError extends Error {
  constructor(message: string, readonly status: number, readonly code = "bad_request") {
    super(message);
  }
}

Deno.serve(async (request: Request) => {
  try {
    if (request.method !== "POST") throw new RequestError("Method not allowed.", 405);

    const rawBody = new Uint8Array(await request.arrayBuffer());
    if (rawBody.length > MAX_BODY_BYTES) throw new RequestError("Request body is too large.", 413);
    let body: Record<string, unknown>;
    try {
      body = JSON.parse(new TextDecoder().decode(rawBody));
    } catch {
      throw new RequestError("Request body must be JSON.", 400);
    }
    if (!isRecord(body)) throw new RequestError("Request body must be a JSON object.", 400);

    const user = await authenticate(request);

    switch (body.action) {
      case "attest.challenge":
        return json(await issueChallenge(user, "attest"));
      case "attest.register":
        return json(await registerAttestedKey(user, body));
      case "assert.challenge":
        return json(await issueChallenge(user, "assert"));
    }

    await requireAssertion(request, rawBody, body, user);
    requirePasskeySession(user);

    switch (body.action) {
      case "problemSets.list":
        return json(await listProblemSets(user, body));
      case "problems.list":
        return json(await listProblems(user, body));
      case "problemSets.create":
        return json(await createProblemSet(user, body));
      case "problemSets.update":
        return json(await updateProblemSet(user, body));
      case "problemSets.delete":
        return json(await deleteProblemSet(user, body));
      case "results.submit":
        return json(await submitResult(user, body));
      case "deviceTokens.register":
        return json(await registerDeviceToken(user, body));
      case "deviceTokens.unregister":
        return json(await unregisterDeviceToken(user, body));
      default:
        throw new RequestError("Unknown action.", 400);
    }
  } catch (error) {
    if (error instanceof RequestError) {
      console.warn(`Request rejected (${error.status}):`, error.message);
      return json({ error: error.message, code: error.code }, error.status);
    }
    if (error instanceof AppAttestError) {
      console.warn("App Attest rejected:", error.message);
      return json({ error: error.message, code: "app_attest_failed" }, 401);
    }
    console.error("API request failed:", error);
    return json({ error: "Internal error.", code: "internal" }, 500);
  }
});

// ---------------------------------------------------------------------------
// Authentication

async function authenticate(request: Request): Promise<User> {
  const token = request.headers.get("Authorization")?.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) throw new RequestError("A Supabase access token is required.", 401, "unauthenticated");
  const { data, error } = await authClient.auth.getUser(token);
  if (error || !data.user) throw new RequestError("The Supabase session is invalid.", 401, "unauthenticated");
  const claims = decodeJWTClaims(token);
  if (claims.sub !== data.user.id) throw new RequestError("Token subject mismatch.", 401, "unauthenticated");
  return { id: data.user.id, claims };
}

function requirePasskeySession(user: User) {
  if (!requirePasskey) return;
  const amr = Array.isArray(user.claims.amr) ? user.claims.amr : [];
  const methods = amr.map((entry) => (isRecord(entry) ? entry.method : entry));
  if (!methods.some((method) => typeof method === "string" && passkeyAMRMethods.includes(method))) {
    throw new RequestError("Sign in with a passkey to continue.", 403, "passkey_required");
  }
}

async function issueChallenge(user: User, purpose: "attest" | "assert") {
  const now = new Date();
  const { error: cleanupError } = await admin
    .from("app_attest_challenges")
    .delete()
    .lt("expires_at", now.toISOString());
  if (cleanupError) throw cleanupError;

  const { count, error: countError } = await admin
    .from("app_attest_challenges")
    .select("id", { count: "exact", head: true })
    .eq("user_id", user.id)
    .is("used_at", null);
  if (countError) throw countError;
  if ((count ?? 0) >= MAX_ACTIVE_CHALLENGES) {
    throw new RequestError("Too many pending requests. Try again shortly.", 429, "rate_limited");
  }

  const challenge = encodeBase64(crypto.getRandomValues(new Uint8Array(32)));
  const { data, error } = await admin
    .from("app_attest_challenges")
    .insert({
      user_id: user.id,
      purpose,
      challenge,
      expires_at: new Date(now.getTime() + CHALLENGE_LIFETIME_MS).toISOString(),
    })
    .select("id")
    .single();
  if (error) throw error;
  return { challengeId: data.id as string, challenge };
}

async function consumeChallenge(user: User, purpose: "attest" | "assert", challengeID: unknown): Promise<string> {
  if (typeof challengeID !== "string" || !isUUID(challengeID)) {
    throw new RequestError("A challenge is required.", 401, "challenge_invalid");
  }
  const now = new Date().toISOString();
  const { data, error } = await admin
    .from("app_attest_challenges")
    .update({ used_at: now })
    .eq("id", challengeID)
    .eq("user_id", user.id)
    .eq("purpose", purpose)
    .is("used_at", null)
    .gt("expires_at", now)
    .select("challenge")
    .maybeSingle();
  if (error) throw error;
  if (!data) throw new RequestError("The challenge has expired or was already used.", 401, "challenge_invalid");
  return data.challenge as string;
}

async function registerAttestedKey(user: User, body: Record<string, unknown>) {
  const keyID = requireString(body.keyId, "keyId", 100);
  const attestation = requireString(body.attestation, "attestation", 20000);
  const challenge = await consumeChallenge(user, "attest", body.challengeId);

  const verified = await verifyAttestation({
    keyID,
    attestation: decodeBase64(attestation),
    challenge: decodeBase64(challenge),
    appID,
    allowDevelopment: allowDevelopmentAttestation,
  });

  const { error } = await admin.from("app_attest_keys").insert({
    key_id: keyID,
    user_id: user.id,
    public_key: verified.publicKeySPKI,
    sign_count: 0,
    environment: verified.environment,
    receipt: verified.receipt,
  });
  if (error) {
    if (error.code === "23505") throw new RequestError("This key is already registered.", 409, "key_exists");
    throw error;
  }
  return { ok: true };
}

async function requireAssertion(
  request: Request,
  rawBody: Uint8Array,
  body: Record<string, unknown>,
  user: User,
) {
  const keyID = request.headers.get("X-App-Attest-Key-Id");
  const assertion = request.headers.get("X-App-Attest-Assertion");
  if (!keyID || !assertion) {
    throw new RequestError("App Attest assertion is required.", 401, "attest_key_unknown");
  }

  const { data: key, error } = await admin
    .from("app_attest_keys")
    .select("key_id, public_key, sign_count, environment")
    .eq("key_id", keyID)
    .maybeSingle();
  if (error) throw error;
  if (!key) throw new RequestError("Unknown App Attest key.", 401, "attest_key_unknown");
  if (key.environment === "development" && !allowDevelopmentAttestation) {
    throw new RequestError("Development keys are not accepted.", 401, "attest_key_unknown");
  }

  // The assertion signs the exact request body, which contains a one-time challenge.
  const counter = await verifyAssertion({
    assertion: decodeBase64(assertion),
    clientData: rawBody,
    publicKeySPKI: key.public_key,
    appID,
    previousCounter: Number(key.sign_count),
  });
  await consumeChallenge(user, "assert", body.challengeId);

  const { data: updated, error: updateError } = await admin
    .from("app_attest_keys")
    .update({ sign_count: counter, last_used_at: new Date().toISOString() })
    .eq("key_id", keyID)
    .eq("sign_count", key.sign_count)
    .select("key_id");
  if (updateError) throw updateError;
  if (!updated || updated.length === 0) {
    throw new RequestError("Concurrent assertion detected.", 409, "assertion_replayed");
  }
}

// ---------------------------------------------------------------------------
// Problem sets

async function listProblemSets(user: User, body: Record<string, unknown>) {
  const now = Date.now();
  const nowISO = new Date(now).toISOString();
  const dayAgoISO = new Date(now - DAY).toISOString();
  // phase 6 = finished under the old schedule (before completed sets were deleted).
  let query = admin.from("ProblemSet").select("*").eq("user_id", user.id).lt("phase", 6);

  // "today": notified within the last 24h. "overdue": notified more than 24h ago.
  switch (body.type) {
    case "today":
      query = query.lte("next", nowISO).gte("next", dayAgoISO);
      break;
    case "overdue":
      query = query.lt("next", dayAgoISO);
      break;
    case "upcoming":
      query = query.gt("next", nowISO);
      break;
    default:
      throw new RequestError("Unknown list type.", 400);
  }

  const { data, error } = await query.order("next", { ascending: true });
  if (error) throw error;
  return { problemSets: (data as ProblemSetRow[]).map(normalizeProblemSet) };
}

async function listProblems(user: User, body: Record<string, unknown>) {
  const problemSet = await loadOwnedProblemSet(user, body.problemSetId);
  const problems = await loadProblems(problemSet.id);
  return { problems };
}

async function createProblemSet(user: User, body: Record<string, unknown>) {
  const name = requireName(body.name);
  const inputs = requireProblems(body.problems);

  const problemSet: ProblemSetRow = {
    id: crypto.randomUUID(),
    user_id: user.id,
    name,
    phase: 0,
    correctRate: 0,
    next: new Date(Date.now() + FIRST_REVIEW_DELAY_DAYS * DAY).toISOString(),
    shared_id: null,
    visibility: "private",
  };
  const { error: setError } = await admin.from("ProblemSet").insert(problemSet);
  if (setError) throw setError;

  // Fresh ids, so that re-sending a draft never collides with an earlier attempt.
  const rows: ProblemRow[] = inputs.map((input) => ({
    ...input,
    id: crypto.randomUUID(),
    user_id: user.id,
    problem_set_id: problemSet.id,
    misscount: 0,
    answercount: 0,
  }));
  const { error: problemError } = await admin.from("Problem").insert(rows);
  if (problemError) {
    await admin.from("ProblemSet").delete().eq("id", problemSet.id).eq("user_id", user.id);
    throw problemError;
  }
  return { problemSet: normalizeProblemSet(problemSet) };
}

/** Replaces the problems of a set. Review progress (phase / next) is kept. */
async function updateProblemSet(user: User, body: Record<string, unknown>) {
  const problemSet = await loadOwnedProblemSet(user, body.problemSetId);
  const name = requireName(body.name);
  const inputs = requireProblems(body.problems);
  const existing = await loadProblems(problemSet.id);
  const existingByID = new Map(existing.map((problem) => [problem.id, problem]));
  const keepIDs = new Set(inputs.map((input) => input.id));

  const rows: ProblemRow[] = inputs.map((input) => {
    const current = existingByID.get(input.id);
    return {
      ...input,
      user_id: user.id,
      problem_set_id: problemSet.id,
      misscount: current?.misscount ?? 0,
      answercount: current?.answercount ?? 0,
    };
  });

  // New ids must not collide with problems of other sets.
  const newIDs = rows.filter((row) => !existingByID.has(row.id)).map((row) => row.id);
  if (newIDs.length > 0) {
    const { data: collisions, error } = await admin.from("Problem").select("id").in("id", newIDs);
    if (error) throw error;
    if (collisions.length > 0) throw new RequestError("Problem id already exists.", 409);
  }

  const { error: upsertError } = await admin.from("Problem").upsert(rows, { onConflict: "id" });
  if (upsertError) throw upsertError;

  const removedIDs = existing.filter((problem) => !keepIDs.has(problem.id)).map((problem) => problem.id);
  if (removedIDs.length > 0) {
    const { error } = await admin
      .from("Problem")
      .delete()
      .eq("problem_set_id", problemSet.id)
      .in("id", removedIDs);
    if (error) throw error;
  }

  const { data: updated, error: setError } = await admin
    .from("ProblemSet")
    .update({ name })
    .eq("id", problemSet.id)
    .eq("user_id", user.id)
    .select("*")
    .single();
  if (setError) throw setError;
  return { problemSet: normalizeProblemSet(updated as ProblemSetRow), problems: await loadProblems(problemSet.id) };
}

async function deleteProblemSet(user: User, body: Record<string, unknown>) {
  const problemSet = await loadOwnedProblemSet(user, body.problemSetId);
  await removeProblemSet(user, problemSet.id);
  return { ok: true };
}

async function removeProblemSet(user: User, problemSetID: string) {
  for (const table of ["correctRate", "notification_log", "Problem"]) {
    const { error } = await admin.from(table).delete().eq("problem_set_id", problemSetID);
    if (error) throw error;
  }
  const { error } = await admin.from("ProblemSet").delete().eq("id", problemSetID).eq("user_id", user.id);
  if (error) throw error;
}

async function submitResult(user: User, body: Record<string, unknown>) {
  const problemSet = await loadOwnedProblemSet(user, body.problemSetId);
  const problems = await loadProblems(problemSet.id);
  if (!Array.isArray(body.results)) throw new RequestError("results must be an array.", 400);

  const outcomes = new Map<string, boolean>();
  for (const result of body.results) {
    if (
      !isRecord(result) || typeof result.problemId !== "string" || !isUUID(result.problemId) ||
      typeof result.correct !== "boolean"
    ) {
      throw new RequestError("Invalid result entry.", 400);
    }
    // Swift encodes UUIDs in upper case; Postgres returns them in lower case.
    const problemID = result.problemId.toLowerCase();
    if (outcomes.has(problemID)) throw new RequestError("Duplicate result entry.", 400);
    outcomes.set(problemID, result.correct);
  }
  if (outcomes.size !== problems.length || !problems.every((problem) => outcomes.has(problem.id))) {
    throw new RequestError("Results must cover every problem of the set exactly once.", 400);
  }

  const updatedProblems = problems.map((problem) => ({
    ...problem,
    answercount: problem.answercount + 1,
    misscount: problem.misscount + (outcomes.get(problem.id) ? 0 : 1),
  }));
  const { error: problemError } = await admin.from("Problem").upsert(updatedProblems, { onConflict: "id" });
  if (problemError) throw problemError;

  const correct = [...outcomes.values()].filter(Boolean).length;
  const rate = Math.floor(correct * 100 / problems.length);
  const reviewCount = Math.min(problemSet.phase + 1, TOTAL_REVIEWS);
  // Only a due set (notified already) advances the schedule.
  const countsAsReview = body.countsAsReview === true && Date.parse(problemSet.next) <= Date.now();

  const { error: rateError } = await admin
    .from("correctRate")
    .upsert(
      { count: reviewCount, user_id: user.id, problem_set_id: problemSet.id, rate },
      { onConflict: "count,user_id,problem_set_id" },
    );
  if (rateError) throw rateError;

  const { data: history, error: historyError } = await admin
    .from("correctRate")
    .select("count, user_id, problem_set_id, rate")
    .eq("user_id", user.id)
    .eq("problem_set_id", problemSet.id)
    .order("count", { ascending: true });
  if (historyError) throw historyError;

  const update: Partial<ProblemSetRow> = { correctRate: rate };
  let completed = false;
  if (countsAsReview) {
    const phase = problemSet.phase + 1;
    if (phase >= TOTAL_REVIEWS) {
      completed = true;
    } else {
      update.phase = phase;
      update.next = new Date(Date.now() + REVIEW_INTERVAL_DAYS[phase - 1] * DAY).toISOString();
    }
  }

  if (completed) {
    // Completed sets are deleted (decision 2026/12/18.md Q7).
    await removeProblemSet(user, problemSet.id);
    return { problemSet: null, completed: true, countedAsReview: true, reviewCount, history };
  }

  const { data: updated, error: setError } = await admin
    .from("ProblemSet")
    .update(update)
    .eq("id", problemSet.id)
    .eq("user_id", user.id)
    .select("*")
    .single();
  if (setError) throw setError;
  return {
    problemSet: normalizeProblemSet(updated as ProblemSetRow),
    completed: false,
    countedAsReview: countsAsReview,
    reviewCount,
    history,
  };
}

async function loadOwnedProblemSet(user: User, problemSetID: unknown): Promise<ProblemSetRow> {
  if (typeof problemSetID !== "string" || !isUUID(problemSetID)) {
    throw new RequestError("Invalid problem set id.", 400);
  }
  const { data, error } = await admin
    .from("ProblemSet")
    .select("*")
    .eq("id", problemSetID)
    .eq("user_id", user.id)
    .maybeSingle();
  if (error) throw error;
  if (!data) throw new RequestError("Problem set not found.", 404, "not_found");
  return data as ProblemSetRow;
}

async function loadProblems(problemSetID: string): Promise<ProblemRow[]> {
  const { data, error } = await admin
    .from("Problem")
    .select("*")
    .eq("problem_set_id", problemSetID);
  if (error) throw error;
  return data as ProblemRow[];
}

// ---------------------------------------------------------------------------
// Device tokens

async function registerDeviceToken(user: User, body: Record<string, unknown>) {
  const token = requireString(body.token, "token", 200);
  if (!/^[0-9a-f]{64,200}$/i.test(token)) throw new RequestError("Invalid device token.", 400);
  if (body.environment !== "sandbox" && body.environment !== "production") {
    throw new RequestError("Invalid APNs environment.", 400);
  }
  const { error } = await admin.from("device_tokens").upsert(
    {
      token: token.toLowerCase(),
      user_id: user.id,
      environment: body.environment,
      updated_at: new Date().toISOString(),
    },
    { onConflict: "token" },
  );
  if (error) throw error;
  return { ok: true };
}

async function unregisterDeviceToken(user: User, body: Record<string, unknown>) {
  const token = requireString(body.token, "token", 200);
  const { error } = await admin
    .from("device_tokens")
    .delete()
    .eq("token", token.toLowerCase())
    .eq("user_id", user.id);
  if (error) throw error;
  return { ok: true };
}

// ---------------------------------------------------------------------------
// Validation helpers

function requireName(value: unknown): string {
  const name = typeof value === "string" ? value.trim() : "";
  if (name.length === 0 || name.length > 100) throw new RequestError("Invalid problem set name.", 400);
  return name;
}

function requireProblems(value: unknown): ProblemInput[] {
  if (!Array.isArray(value) || value.length === 0 || value.length > MAX_PROBLEMS) {
    throw new RequestError(`Between 1 and ${MAX_PROBLEMS} problems are required.`, 400);
  }
  const ids = new Set<string>();
  return value.map((item) => {
    if (!isRecord(item)) throw new RequestError("Invalid problem.", 400);
    // Swift encodes UUIDs in upper case; Postgres returns them in lower case.
    const id = typeof item.id === "string" ? item.id.toLowerCase() : undefined;
    if (id === undefined || !isUUID(id) || ids.has(id)) throw new RequestError("Invalid problem id.", 400);
    ids.add(id);
    const problem = typeof item.problem === "string" ? item.problem.trim() : "";
    if (problem.length === 0 || problem.length > 5000) throw new RequestError("Invalid problem text.", 400);
    if (typeof item.problemType !== "string" || !PROBLEM_TYPES.has(item.problemType)) {
      throw new RequestError("Invalid problem type.", 400);
    }
    // The app sends the answer payload as base64 (Swift Data), the same value it stored before.
    if (typeof item.answer !== "string" || item.answer.length === 0 || item.answer.length > 40000) {
      throw new RequestError("Invalid answer.", 400);
    }
    return { id, problem, answer: item.answer, problemType: item.problemType };
  });
}

function requireString(value: unknown, name: string, maxLength: number): string {
  if (typeof value !== "string" || value.length === 0 || value.length > maxLength) {
    throw new RequestError(`Invalid ${name}.`, 400);
  }
  return value;
}

function normalizeProblemSet(row: ProblemSetRow): ProblemSetRow {
  return { ...row, next: new Date(row.next).toISOString() };
}

function decodeJWTClaims(token: string): Record<string, unknown> {
  const payload = token.split(".")[1];
  if (!payload) throw new RequestError("Invalid JWT.", 401, "unauthenticated");
  return JSON.parse(new TextDecoder().decode(decodeBase64(payload)));
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isUUID(value: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

function json(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}
