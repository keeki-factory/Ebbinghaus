grant delete on public."ProblemSet" to authenticated;
grant delete on public."Problem" to authenticated;

create or replace function public.delete_problem_set(_problem_set_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
declare
    deleted_problem_set_count integer;
begin
    delete from public."Problem"
    where problem_set_id = _problem_set_id;

    delete from public."ProblemSet"
    where id = _problem_set_id;

    get diagnostics deleted_problem_set_count = row_count;
    if deleted_problem_set_count = 0 then
        raise exception 'Problem set not found or access denied';
    end if;
end;
$$;

revoke all on function public.delete_problem_set(uuid) from public, anon;
grant execute on function public.delete_problem_set(uuid) to authenticated;
