create table if not exists public.passkey_credentials (
    credential_id text primary key,
    user_id uuid not null references auth.users(id) on delete cascade,
    public_key text not null,
    sign_count bigint not null default 0,
    transports text[] not null default '{}',
    device_type text not null,
    backed_up boolean not null default false,
    created_at timestamptz not null default now()
);

create index if not exists passkey_credentials_user_id_idx
    on public.passkey_credentials (user_id);

create table if not exists public.passkey_challenges (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    session_id uuid not null,
    challenge text not null,
    options jsonb not null,
    action text not null check (action in ('register', 'authenticate')),
    expires_at timestamptz not null default now() + interval '5 minutes',
    used_at timestamptz
);

create index if not exists passkey_challenges_expiry_idx
    on public.passkey_challenges (expires_at);

create table if not exists public.passkey_verified_sessions (
    user_id uuid not null references auth.users(id) on delete cascade,
    session_id uuid not null,
    verified_at timestamptz not null default now(),
    primary key (user_id, session_id)
);

alter table public.passkey_credentials enable row level security;
alter table public.passkey_challenges enable row level security;
alter table public.passkey_verified_sessions enable row level security;

revoke all on public.passkey_credentials from public, anon, authenticated;
revoke all on public.passkey_challenges from public, anon, authenticated;
revoke all on public.passkey_verified_sessions from public, anon, authenticated;
grant all on public.passkey_credentials to service_role;
grant all on public.passkey_challenges to service_role;
grant all on public.passkey_verified_sessions to service_role;

create or replace function public.passkey_verified_for_current_session()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
    select exists (
        select 1
        from public.passkey_verified_sessions as verified
        where verified.user_id = (select auth.uid())
          and verified.session_id = ((select auth.jwt()) ->> 'session_id')::uuid
    );
$$;

revoke all on function public.passkey_verified_for_current_session() from public;
grant execute on function public.passkey_verified_for_current_session() to authenticated;

alter table public."ProblemSet" enable row level security;
alter table public."Problem" enable row level security;

grant select, insert, update on public."ProblemSet" to authenticated;
grant select, insert, update on public."Problem" to authenticated;

create policy "owner_access_problem_sets"
    on public."ProblemSet"
    as permissive
    for all
    to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()));

create policy "passkey_required_for_problem_sets"
    on public."ProblemSet"
    as restrictive
    for all
    to authenticated
    using (
        user_id = (select auth.uid())
        and (select public.passkey_verified_for_current_session())
    )
    with check (
        user_id = (select auth.uid())
        and (select public.passkey_verified_for_current_session())
    );

create policy "owner_access_problems"
    on public."Problem"
    as permissive
    for all
    to authenticated
    using (
        exists (
            select 1
            from public."ProblemSet" as problem_set
            where problem_set.id = "Problem".problem_set_id
              and problem_set.user_id = (select auth.uid())
        )
    )
    with check (
        exists (
            select 1
            from public."ProblemSet" as problem_set
            where problem_set.id = "Problem".problem_set_id
              and problem_set.user_id = (select auth.uid())
        )
    );

create policy "passkey_required_for_problems"
    on public."Problem"
    as restrictive
    for all
    to authenticated
    using (
        (select public.passkey_verified_for_current_session())
        and exists (
            select 1
            from public."ProblemSet" as problem_set
            where problem_set.id = "Problem".problem_set_id
              and problem_set.user_id = (select auth.uid())
        )
    )
    with check (
        (select public.passkey_verified_for_current_session())
        and exists (
            select 1
            from public."ProblemSet" as problem_set
            where problem_set.id = "Problem".problem_set_id
              and problem_set.user_id = (select auth.uid())
        )
    );

create policy "block_anon_problem_sets"
    on public."ProblemSet"
    as restrictive
    for all
    to anon
    using (false)
    with check (false);

create policy "block_anon_problems"
    on public."Problem"
    as restrictive
    for all
    to anon
    using (false)
    with check (false);
