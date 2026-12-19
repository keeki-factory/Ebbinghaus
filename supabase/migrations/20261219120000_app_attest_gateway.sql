-- All app data now goes through the `api` Edge Function, which checks
-- the Supabase session, a passkey sign-in, and an App Attest assertion.
-- Plan: 2026/12/18.md (Q5, Q10)

-- App Attest -----------------------------------------------------------------

create table if not exists public.app_attest_keys (
    key_id text primary key,
    user_id uuid references auth.users(id) on delete set null,
    public_key text not null,
    sign_count bigint not null default 0,
    environment text not null check (environment in ('development', 'production')),
    receipt text not null,
    created_at timestamptz not null default now(),
    last_used_at timestamptz
);

create table if not exists public.app_attest_challenges (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    purpose text not null check (purpose in ('attest', 'assert')),
    challenge text not null,
    expires_at timestamptz not null,
    used_at timestamptz
);

create index if not exists app_attest_challenges_user_idx
    on public.app_attest_challenges (user_id) where used_at is null;
create index if not exists app_attest_challenges_expiry_idx
    on public.app_attest_challenges (expires_at);

-- Push notifications ---------------------------------------------------------

create table if not exists public.device_tokens (
    token text primary key,
    user_id uuid not null references auth.users(id) on delete cascade,
    environment text not null check (environment in ('sandbox', 'production')),
    updated_at timestamptz not null default now()
);

create index if not exists device_tokens_user_id_idx on public.device_tokens (user_id);

create table if not exists public.notification_log (
    problem_set_id uuid not null references public."ProblemSet"(id) on delete cascade,
    next timestamptz not null,
    kind text not null check (kind in ('due', 'overdue')),
    sent_at timestamptz not null default now(),
    primary key (problem_set_id, next, kind)
);

create index if not exists problem_set_next_idx on public."ProblemSet" (next);

-- Only the Edge Functions (service_role) may touch these tables.
alter table public.app_attest_keys enable row level security;
alter table public.app_attest_challenges enable row level security;
alter table public.device_tokens enable row level security;
alter table public.notification_log enable row level security;

revoke all on public.app_attest_keys from public, anon, authenticated;
revoke all on public.app_attest_challenges from public, anon, authenticated;
revoke all on public.device_tokens from public, anon, authenticated;
revoke all on public.notification_log from public, anon, authenticated;
grant all on public.app_attest_keys to service_role;
grant all on public.app_attest_challenges to service_role;
grant all on public.device_tokens to service_role;
grant all on public.notification_log to service_role;

-- Close direct access to the app data -----------------------------------------
-- The RLS policies from 20261127120000_passkey_auth.sql stay as a second line of
-- defence, but `authenticated` no longer has table privileges at all.

revoke all on public."ProblemSet" from anon, authenticated;
revoke all on public."Problem" from anon, authenticated;
grant all on public."ProblemSet" to service_role;
grant all on public."Problem" to service_role;

do $$
begin
    if to_regclass('public."correctRate"') is not null then
        execute 'revoke all on public."correctRate" from anon, authenticated';
        execute 'grant all on public."correctRate" to service_role';
    end if;
end;
$$;

revoke execute on function public.delete_problem_set(uuid) from authenticated;
