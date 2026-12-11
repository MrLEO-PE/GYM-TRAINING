-- Run this ONCE in Supabase: SQL Editor -> New query -> paste -> Run.
-- 1) Change 'CHANGE_ME' below to your teacher code first.
-- 2) After it runs, students (the public key) can read, add and edit records
--    but can no longer DELETE any. Deleting a student now needs the teacher code,
--    which is checked here on the server, never in the page.
-- It does not stop a determined student from editing records through the public key;
-- the daily snapshots and the Backup button are what protect against that.

create extension if not exists pgcrypto;

-- The code, stored only as a hash, in a table the public key cannot see.
create table if not exists public.app_secret (id int primary key, code_hash text not null);
alter table public.app_secret enable row level security;
insert into public.app_secret (id, code_hash)
values (1, encode(digest('CHANGE_ME', 'sha256'), 'hex'))
on conflict (id) do update set code_hash = excluded.code_hash;

-- Row Level Security on the data table: read, insert, update allowed; no delete policy.
alter table public.workouts enable row level security;
drop policy if exists "Allow anon full access" on public.workouts;   -- the original open policy (allowed delete)
drop policy if exists anon_select on public.workouts;
drop policy if exists anon_insert on public.workouts;
drop policy if exists anon_update on public.workouts;
create policy anon_select on public.workouts for select to anon using (true);
create policy anon_insert on public.workouts for insert to anon with check (true);
create policy anon_update on public.workouts for update to anon using (true) with check (true);

-- The only way to delete a student: this function, with the right teacher code.
create or replace function public.teacher_delete(p_user_id text, p_code text)
returns boolean
language plpgsql
security definer
set search_path = public, extensions
as $$
begin
  if p_user_id like '\_\_%' then return false; end if;   -- never the machine list or snapshots
  if not exists (select 1 from public.app_secret
                 where id = 1 and code_hash = encode(digest(p_code, 'sha256'), 'hex')) then
    return false;
  end if;
  delete from public.workouts where user_id = p_user_id;
  return true;
end;
$$;
revoke all on function public.teacher_delete(text, text) from public;
grant execute on function public.teacher_delete(text, text) to anon;
