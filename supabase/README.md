# Authentication setup

The app sends an email sign-in link and then requires a passkey. The passkey ceremony runs in an authentication browser session on the Supabase project domain; the Edge Function verifies the WebAuthn response before it records the Supabase session as verified.

## Deploy

1. Enable the Email provider in Supabase Auth and configure its email template to send a sign-in link.
2. Add `ebbinghaus://afterotp` to the Supabase Auth redirect URL allow list.
3. Apply the migration after the existing `public."ProblemSet"` and `public."Problem"` tables are present:

   ```sh
   supabase db push
   ```

4. Deploy the Edge Function:

   ```sh
   supabase functions deploy passkey
   ```

The function uses Supabase's `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` environment values. Never expose the service-role key to the iOS app.

By default, the WebAuthn relying-party ID is the hostname of `SUPABASE_URL`, and its origin is the URL origin. For a custom Supabase domain, set `PASSKEY_RP_ID` to its hostname and `PASSKEY_ORIGIN` to its exact HTTPS origin before deploying. Keep these values stable: changing them makes already-registered passkeys unusable. `PASSKEY_APP_CALLBACK` defaults to `ebbinghaus://passkey/complete` and must use a URL scheme registered by the app if changed.

The migrations add restrictive row-level policies so authenticated users can access their own problem sets and problems only after the Edge Function verifies a passkey for the current Supabase session. The problem-set deletion migration also installs the `delete_problem_set` RPC used by the app. Keep the passkey credential, challenge, and verified-session tables inaccessible to `anon` and `authenticated`; only the Edge Function's service-role client should access them.

New accounts without a passkey are required to register one during their first authenticated session. Later sessions require an assertion from a registered passkey. There is no email-only bypass if a registered passkey is unavailable.
