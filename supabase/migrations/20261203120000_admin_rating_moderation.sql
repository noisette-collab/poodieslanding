-- Admin page (/admin): admins can see every rating with its author and bathroom, and approve or reject it.
-- Security lives here in row level security, not in the page: non-admins get nothing extra even if they open /admin.

-- Who is an admin. Nobody can read or change this table through the API; edit it in Supabase only.
create table if not exists public.admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.admins enable row level security;
revoke all on public.admins from anon, authenticated;

-- true when the signed-in user is an admin. security definer so it can read public.admins.
create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins a where a.user_id = (select auth.uid()));
$$;
revoke execute on function public.is_admin() from public, anon;
grant execute on function public.is_admin() to authenticated;

-- Admins read all ratings, profiles and bathrooms (unpublished ones too).
create policy "Admins read all ratings" on public.ratings
  for select to authenticated using ((select public.is_admin()));
create policy "Admins read all profiles" on public.profiles
  for select to authenticated using ((select public.is_admin()));
create policy "Admins read all bathrooms" on public.bathrooms
  for select to authenticated using ((select public.is_admin()));

-- Admins can change a rating's status, and only its status (column privilege), so scores stay as the user sent them.
create policy "Admins moderate ratings" on public.ratings
  for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
revoke update on public.ratings from anon, authenticated;
grant update (status) on public.ratings to authenticated;

-- Add admins in Supabase → SQL Editor (emails are kept out of this public repo):
--   insert into public.admins (user_id) select id from auth.users where lower(email) = 'someone@example.com';
