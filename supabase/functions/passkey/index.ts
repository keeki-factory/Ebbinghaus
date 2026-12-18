import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
  type AuthenticationResponseJSON,
  type AuthenticatorTransportFuture,
  type RegistrationResponseJSON,
  type WebAuthnCredential,
} from "@simplewebauthn/server";
import { createClient } from "@supabase/supabase-js";

const supabaseURL = Deno.env.get("SUPABASE_URL");
const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const supabaseOrigin = supabaseURL ? new URL(supabaseURL).origin : "";
const rpID = Deno.env.get("PASSKEY_RP_ID") ?? (supabaseURL ? new URL(supabaseURL).hostname : "");
const expectedOrigin = Deno.env.get("PASSKEY_ORIGIN") ?? supabaseOrigin;
const appCallback = Deno.env.get("PASSKEY_APP_CALLBACK") ?? "ebbinghaus://passkey/complete";

if (!supabaseURL || !anonKey || !serviceRoleKey || !rpID) {
  throw new Error("Missing required Supabase or passkey environment configuration.");
}

const admin = createClient(supabaseURL, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});
const encoder = new TextEncoder();
const corsHeaders = {
  "Access-Control-Allow-Origin": expectedOrigin,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

type PasskeyMode = "register" | "authenticate";

type ChallengeRow = {
  id: string;
  user_id: string;
  session_id: string;
  challenge: string;
  options: Record<string, unknown>;
  action: PasskeyMode;
};

type CredentialRow = {
  credential_id: string;
  public_key: string;
  sign_count: number;
  transports: string[];
};

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const url = new URL(request.url);
    if (request.method === "GET" && url.searchParams.get("page") === "1") {
      return await passkeyPage(url.searchParams.get("transaction_id"));
    }

    if (request.method !== "POST") {
      return json({ error: "Method not allowed." }, 405);
    }

    const body = await request.json() as Record<string, unknown>;
    switch (body.action) {
      case "start":
        return await startPasskeyFlow(request);
      case "status":
        return await getPasskeyStatus(request);
      case "options":
        return await getPasskeyOptions(body.transaction_id);
      case "finish":
        return await finishPasskeyFlow(body.transaction_id, body.credential);
      default:
        return json({ error: "Unknown action." }, 400);
    }
  } catch (error) {
    console.error("Passkey request failed:", error);
    const status = error instanceof PasskeyRequestError ? error.status : 500;
    return json({ error: error instanceof Error ? error.message : "Passkey request failed." }, status);
  }
});

async function startPasskeyFlow(request: Request): Promise<Response> {
  const { user, sessionID } = await authenticatedUser(request);
  const now = new Date().toISOString();
  const { error: cleanupError } = await admin
    .from("passkey_challenges")
    .delete()
    .lt("expires_at", now);
  if (cleanupError) throw cleanupError;

  const { count, error: countError } = await admin
    .from("passkey_challenges")
    .select("id", { count: "exact", head: true })
    .eq("user_id", user.id)
    .is("used_at", null);
  if (countError) throw countError;
  if ((count ?? 0) >= 3) {
    throw new PasskeyRequestError("Too many active passkey attempts. Try again shortly.", 429);
  }

  const { data: credentials, error: credentialError } = await admin
    .from("passkey_credentials")
    .select("credential_id, transports")
    .eq("user_id", user.id);
  if (credentialError) throw credentialError;

  const mode: PasskeyMode = credentials.length === 0 ? "register" : "authenticate";
  const options = mode === "register"
    ? await generateRegistrationOptions({
      rpName: "Ebbinghaus",
      rpID,
      userID: encoder.encode(user.id),
      userName: user.email ?? user.id,
      userDisplayName: user.email ?? "Ebbinghaus user",
      attestationType: "none",
      authenticatorSelection: {
        residentKey: "required",
        userVerification: "required",
      },
      excludeCredentials: credentials.map((credential) => ({
        id: credential.credential_id,
        transports: credential.transports as AuthenticatorTransportFuture[],
      })),
    })
    : await generateAuthenticationOptions({
      rpID,
      userVerification: "required",
      allowCredentials: credentials.map((credential) => ({
        id: credential.credential_id,
        transports: credential.transports as AuthenticatorTransportFuture[],
      })),
    });

  const { data: challenge, error: challengeError } = await admin
    .from("passkey_challenges")
    .insert({
      user_id: user.id,
      session_id: sessionID,
      challenge: options.challenge,
      options,
      action: mode,
    })
    .select("id")
    .single();
  if (challengeError) throw challengeError;

  const passkeyURL = new URL(request.url);
  passkeyURL.search = new URLSearchParams({
    page: "1",
    transaction_id: challenge.id,
  }).toString();

  return json({ url: passkeyURL.toString(), mode });
}

async function getPasskeyStatus(request: Request): Promise<Response> {
  const { user, sessionID } = await authenticatedUser(request);
  const [{ data: verified, error: verificationError }, { count, error: credentialError }] = await Promise.all([
    admin
      .from("passkey_verified_sessions")
      .select("session_id")
      .eq("user_id", user.id)
      .eq("session_id", sessionID)
      .maybeSingle(),
    admin
      .from("passkey_credentials")
      .select("credential_id", { count: "exact", head: true })
      .eq("user_id", user.id),
  ]);
  if (verificationError) throw verificationError;
  if (credentialError) throw credentialError;

  return json({ verified: verified !== null, hasCredential: (count ?? 0) > 0 });
}

async function getPasskeyOptions(transactionID: unknown): Promise<Response> {
  const challenge = await loadChallenge(transactionID);
  return json({ action: challenge.action, options: challenge.options });
}

async function finishPasskeyFlow(transactionID: unknown, rawCredential: unknown): Promise<Response> {
  if (!isRecord(rawCredential)) {
    throw new PasskeyRequestError("Missing passkey credential response.", 400);
  }

  const challenge = await loadChallenge(transactionID);
  const { data: consumed, error: consumeError } = await admin
    .from("passkey_challenges")
    .update({ used_at: new Date().toISOString() })
    .eq("id", challenge.id)
    .is("used_at", null)
    .gt("expires_at", new Date().toISOString())
    .select("id")
    .maybeSingle();
  if (consumeError) throw consumeError;
  if (!consumed) {
    throw new PasskeyRequestError("This passkey challenge has expired or was already used.", 409);
  }

  if (challenge.action === "register") {
    await verifyRegistration(challenge, parseRegistrationResponse(rawCredential));
  } else {
    await verifyAuthentication(challenge, parseAuthenticationResponse(rawCredential));
  }

  const { error: verifiedError } = await admin
    .from("passkey_verified_sessions")
    .upsert(
      { user_id: challenge.user_id, session_id: challenge.session_id },
      { onConflict: "user_id,session_id" },
    );
  if (verifiedError) throw verifiedError;

  return json({ redirectURL: appCallback });
}

async function verifyRegistration(
  challenge: ChallengeRow,
  credentialResponse: RegistrationResponseJSON,
): Promise<void> {
  const verification = await verifyRegistrationResponse({
      response: credentialResponse,
      expectedChallenge: challenge.challenge,
      expectedOrigin,
      expectedRPID: rpID,
      requireUserVerification: true,
    }).catch(() => {
      throw new PasskeyRequestError("Passkey registration could not be verified.", 401);
    });

  if (!verification.verified || !verification.registrationInfo?.userVerified) {
    throw new PasskeyRequestError("Passkey registration could not be verified.", 401);
  }

  const info = verification.registrationInfo;
  const { error } = await admin.from("passkey_credentials").insert({
    credential_id: info.credential.id,
    user_id: challenge.user_id,
    public_key: encodeBase64URL(info.credential.publicKey),
    sign_count: info.credential.counter,
    transports: info.credential.transports ?? [],
    device_type: info.credentialDeviceType,
    backed_up: info.credentialBackedUp,
  });
  if (error) throw error;
}

async function verifyAuthentication(
  challenge: ChallengeRow,
  credentialResponse: AuthenticationResponseJSON,
): Promise<void> {
  const { data: credentialRow, error: credentialError } = await admin
    .from("passkey_credentials")
    .select("credential_id, public_key, sign_count, transports")
    .eq("user_id", challenge.user_id)
    .eq("credential_id", credentialResponse.id)
    .maybeSingle();
  if (credentialError) throw credentialError;
  if (!credentialRow) {
    throw new PasskeyRequestError("The passkey is not registered for this account.", 401);
  }

  const credential = credentialRow as CredentialRow;
  const webAuthnCredential: WebAuthnCredential = {
    id: credential.credential_id,
    publicKey: decodeBase64URL(credential.public_key),
    counter: Number(credential.sign_count),
    transports: credential.transports as AuthenticatorTransportFuture[],
  };
  const verification = await verifyAuthenticationResponse({
      response: credentialResponse,
      expectedChallenge: challenge.challenge,
      expectedOrigin,
      expectedRPID: rpID,
      credential: webAuthnCredential,
      requireUserVerification: true,
    }).catch(() => {
      throw new PasskeyRequestError("Passkey authentication could not be verified.", 401);
    });

  if (!verification.verified || !verification.authenticationInfo.userVerified) {
    throw new PasskeyRequestError("Passkey authentication could not be verified.", 401);
  }

  const { error: updateError } = await admin
    .from("passkey_credentials")
    .update({ sign_count: verification.authenticationInfo.newCounter })
    .eq("user_id", challenge.user_id)
    .eq("credential_id", credential.credential_id);
  if (updateError) throw updateError;
}

async function authenticatedUser(request: Request): Promise<{ user: { id: string; email?: string }; sessionID: string }> {
  const authorization = request.headers.get("Authorization");
  const token = authorization?.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) throw new PasskeyRequestError("A valid Supabase access token is required.", 401);

  const authClient = createClient(supabaseURL!, anonKey!, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data, error } = await authClient.auth.getUser(token);
  if (error || !data.user) throw new PasskeyRequestError("The Supabase session is invalid.", 401);

  const claims = decodeJWTClaims(token);
  if (claims.sub !== data.user.id || typeof claims.session_id !== "string" || !isUUID(claims.session_id)) {
    throw new PasskeyRequestError("The Supabase session does not contain a valid session ID.", 401);
  }

  return { user: data.user, sessionID: claims.session_id };
}

async function loadChallenge(transactionID: unknown): Promise<ChallengeRow> {
  if (typeof transactionID !== "string" || !isUUID(transactionID)) {
    throw new PasskeyRequestError("Invalid passkey transaction.", 400);
  }
  const { data, error } = await admin
    .from("passkey_challenges")
    .select("id, user_id, session_id, challenge, options, action, expires_at, used_at")
    .eq("id", transactionID)
    .gt("expires_at", new Date().toISOString())
    .is("used_at", null)
    .maybeSingle();
  if (error) throw error;
  if (!data) throw new PasskeyRequestError("The passkey transaction has expired or is invalid.", 410);
  return data as ChallengeRow;
}

async function passkeyPage(transactionID: string | null): Promise<Response> {
  const challenge = await loadChallenge(transactionID);
  const endpoint = `${new URL(supabaseURL!).origin}/functions/v1/passkey`;
  const transaction = JSON.stringify(challenge.id);
  const html = `<!doctype html>
<html lang="ja">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Ebbinghaus - Passkey</title>
  <style>
    body{font:17px -apple-system,BlinkMacSystemFont,sans-serif;margin:0;padding:32px;display:grid;min-height:80vh;place-items:center;background:#f2f7ff;color:#15233b}
    main{max-width:440px;text-align:center}button{font:inherit;padding:14px 22px;border:0;border-radius:12px;background:#1769d2;color:white}
    #message{margin:18px 0;color:#526174}
  </style>
</head>
<body>
  <main>
    <h1>パスキー認証</h1>
    <p id="message">このアカウントのパスキーを確認しています。</p>
    <button id="retry" hidden>もう一度試す</button>
    <p><a href="${appCallback}">アプリに戻る</a></p>
  </main>
  <script>
    const endpoint = ${JSON.stringify(endpoint)};
    const transactionID = ${transaction};
    const message = document.getElementById("message");
    const retry = document.getElementById("retry");
    const decode = (value) => {
      const base64 = value.replace(/-/g, "+").replace(/_/g, "/");
      const binary = atob(base64 + "=".repeat((4 - base64.length % 4) % 4));
      return Uint8Array.from(binary, (character) => character.charCodeAt(0));
    };
    const encode = (buffer) => {
      let binary = "";
      for (const byte of new Uint8Array(buffer)) binary += String.fromCharCode(byte);
      return btoa(binary).replace(/\\+/g, "-").replace(/\\//g, "_").replace(/=+$/g, "");
    };
    const request = async (payload) => {
      const response = await fetch(endpoint, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload),
      });
      const result = await response.json();
      if (!response.ok) throw new Error(result.error || "パスキー認証に失敗しました。");
      return result;
    };
    async function authenticate() {
      retry.hidden = true;
      try {
        const { action, options } = await request({ action: "options", transaction_id: transactionID });
        let credential;
        if (action === "register") {
          const publicKey = {
            ...options,
            challenge: decode(options.challenge),
            user: { ...options.user, id: decode(options.user.id) },
            excludeCredentials: (options.excludeCredentials || []).map((item) => ({
              ...item, id: decode(item.id),
            })),
          };
          const result = await navigator.credentials.create({ publicKey });
          if (!result) throw new Error("パスキー登録がキャンセルされました。");
          const response = result.response;
          credential = {
            id: result.id,
            rawId: encode(result.rawId),
            type: result.type,
            response: {
              attestationObject: encode(response.attestationObject),
              clientDataJSON: encode(response.clientDataJSON),
              transports: response.getTransports ? response.getTransports() : [],
            },
            clientExtensionResults: result.getClientExtensionResults(),
          };
        } else {
          const publicKey = {
            ...options,
            challenge: decode(options.challenge),
            allowCredentials: (options.allowCredentials || []).map((item) => ({
              ...item, id: decode(item.id),
            })),
          };
          const result = await navigator.credentials.get({ publicKey });
          if (!result) throw new Error("パスキー認証がキャンセルされました。");
          const response = result.response;
          credential = {
            id: result.id,
            rawId: encode(result.rawId),
            type: result.type,
            response: {
              authenticatorData: encode(response.authenticatorData),
              clientDataJSON: encode(response.clientDataJSON),
              signature: encode(response.signature),
              userHandle: response.userHandle ? encode(response.userHandle) : null,
            },
            clientExtensionResults: result.getClientExtensionResults(),
          };
        }

        message.textContent = "サーバーで認証を確認しています。";
        const result = await request({
          action: "finish",
          transaction_id: transactionID,
          credential,
        });
        window.location.assign(result.redirectURL);
      } catch (error) {
        message.textContent = error instanceof Error ? error.message : "パスキー認証に失敗しました。";
        retry.hidden = false;
      }
    }
    retry.addEventListener("click", authenticate);
    authenticate();
  </script>
</body>
</html>`;
  return new Response(html, {
    headers: {
      ...corsHeaders,
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });
}

function decodeJWTClaims(token: string): Record<string, unknown> {
  const payload = token.split(".")[1];
  if (!payload) throw new Error("Invalid JWT.");
  const base64 = payload.replace(/-/g, "+").replace(/_/g, "/");
  const binary = atob(base64 + "=".repeat((4 - base64.length % 4) % 4));
  const bytes = Uint8Array.from(binary, (character) => character.charCodeAt(0));
  return JSON.parse(new TextDecoder().decode(bytes));
}

function encodeBase64URL(value: Uint8Array): string {
  let binary = "";
  for (const byte of value) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function decodeBase64URL(value: string): Uint8Array {
  const base64 = value.replace(/-/g, "+").replace(/_/g, "/");
  const binary = atob(base64 + "=".repeat((4 - base64.length % 4) % 4));
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

class PasskeyRequestError extends Error {
  constructor(message: string, readonly status: number) {
    super(message);
  }
}

function parseRegistrationResponse(value: Record<string, unknown>): RegistrationResponseJSON {
  const response = value.response;
  if (
    value.type !== "public-key" ||
    typeof value.id !== "string" ||
    typeof value.rawId !== "string" ||
    value.id !== value.rawId ||
    !isRecord(response) ||
    typeof response.attestationObject !== "string" ||
    typeof response.clientDataJSON !== "string"
  ) {
    throw new PasskeyRequestError("Invalid passkey registration response.", 400);
  }

  const transports = Array.isArray(response.transports)
    ? response.transports.filter(isAuthenticatorTransport)
    : [];
  return {
    id: value.id,
    rawId: value.rawId,
    type: "public-key",
    response: {
      attestationObject: response.attestationObject,
      clientDataJSON: response.clientDataJSON,
      transports,
    },
    clientExtensionResults: {},
  };
}

function parseAuthenticationResponse(value: Record<string, unknown>): AuthenticationResponseJSON {
  const response = value.response;
  if (
    value.type !== "public-key" ||
    typeof value.id !== "string" ||
    typeof value.rawId !== "string" ||
    value.id !== value.rawId ||
    !isRecord(response) ||
    typeof response.authenticatorData !== "string" ||
    typeof response.clientDataJSON !== "string" ||
    typeof response.signature !== "string" ||
    (response.userHandle !== null && typeof response.userHandle !== "string")
  ) {
    throw new PasskeyRequestError("Invalid passkey authentication response.", 400);
  }

  return {
    id: value.id,
    rawId: value.rawId,
    type: "public-key",
    response: {
      authenticatorData: response.authenticatorData,
      clientDataJSON: response.clientDataJSON,
      signature: response.signature,
      userHandle: response.userHandle,
    },
    clientExtensionResults: {},
  };
}

function isAuthenticatorTransport(value: unknown): value is AuthenticatorTransportFuture {
  return typeof value === "string" &&
    ["ble", "cable", "hybrid", "internal", "nfc", "smart-card", "usb"].includes(value);
}

function isUUID(value: string): boolean {
  return /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(value);
}

function json(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}
