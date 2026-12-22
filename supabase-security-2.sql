-- Step 2. Run ONCE in Supabase: SQL Editor -> New query -> paste -> Run.
-- Needs supabase-security.sql (step 1) to have been run first.
--
-- 1) Change history: before any student record (or the class machine list) is changed or
--    deleted, the server keeps the previous version in a table the public key cannot see.
--    One copy per student per 30 minutes, every delete always, kept 120 days.
--    So even a bad overwrite through the public key can be undone.
-- 2) The teacher code is checked here on the server, and can be changed from the app
--    (Class -> Change teacher code). The page no longer needs to know the code.

create extension if not exists pgcrypto;

-- ---------- 1. change history ----------
create table if not exists public.workouts_history (
  id         bigserial primary key,
  user_id    text not null,
  data       jsonb,
  updated_at text,
  saved_at   timestamptz not null default now(),
  op         text not null
);
create index if not exists workouts_history_user_time on public.workouts_history (user_id, saved_at desc);
create index if not exists workouts_history_time on public.workouts_history (saved_at);
alter table public.workouts_history enable row level security;   -- no policies: invisible to the public key

create or replace function public.keep_old_workout() returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  begin   -- a problem here must never block a student's save
    if old.user_id not like '\_\_BACKUP%' and (tg_op = 'DELETE' or not exists (
         select 1 from public.workouts_history h
         where h.user_id = old.user_id and h.saved_at > now() - interval '30 minutes')) then
      insert into public.workouts_history (user_id, data, updated_at, op)
      values (old.user_id, old.data::jsonb, old.updated_at::text, tg_op);
    end if;
    if random() < 0.05 then
      delete from public.workouts_history where saved_at < now() - interval '120 days' and op <> 'DELETE';
    end if;
  exception when others then
    null;
  end;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function public.keep_old_workout() from public, anon, authenticated;

drop trigger if exists keep_old_workout on public.workouts;
create trigger keep_old_workout before update or delete on public.workouts
for each row execute function public.keep_old_workout();

-- ---------- 2. teacher code checked on the server ----------
create or replace function public.teacher_check(p_code text) returns boolean
language sql security definer set search_path = public, extensions
as $$
  select exists (select 1 from public.app_secret
                 where id = 1 and code_hash = encode(digest(coalesce(p_code, ''), 'sha256'), 'hex'));
$$;
revoke all on function public.teacher_check(text) from public;
grant execute on function public.teacher_check(text) to anon;

create or replace function public.teacher_set_code(p_old text, p_new text) returns boolean
language plpgsql security definer set search_path = public, extensions
as $$
begin
  if length(coalesce(p_new, '')) < 8 then return false; end if;
  update public.app_secret set code_hash = encode(digest(p_new, 'sha256'), 'hex')
  where id = 1 and code_hash = encode(digest(coalesce(p_old, ''), 'sha256'), 'hex');
  return found;
end;
$$;
revoke all on function public.teacher_set_code(text, text) from public;
grant execute on function public.teacher_set_code(text, text) to anon;

-- ---------- how to undo a bad change (run by hand, only when needed) ----------
-- See the saved versions of one student:
--   select id, saved_at, op, jsonb_array_length(data->'history') as sessions
--   from public.workouts_history where user_id = 'Mat' order by saved_at desc;
-- Put one version back (replace 123 with the id you chose):
--   update public.workouts set data = (select data from public.workouts_history where id = 123),
--          updated_at = now() where user_id = 'Mat';
-- Bring back a deleted student:
--   insert into public.workouts (user_id, data, updated_at)
--   select user_id, data, now() from public.workouts_history where id = 123;
