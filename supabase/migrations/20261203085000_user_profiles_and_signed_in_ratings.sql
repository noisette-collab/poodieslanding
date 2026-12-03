-- User sign-in: profiles (name, age, city) and ratings tied to a signed-in user.
-- Run once in Supabase → SQL Editor for the poodies project.

-- Profiles: one per signed-in user. Each person can only read and edit their own row.
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 60),
  age smallint not null check (age between 13 and 120),
  city text not null check (char_length(btrim(city)) between 1 and 80),
  email text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.profiles enable row level security;

create policy "Users read their own profile" on public.profiles
  for select to authenticated using (id = (select auth.uid()));
create policy "Users create their own profile" on public.profiles
  for insert to authenticated with check (id = (select auth.uid()));
create policy "Users update their own profile" on public.profiles
  for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Copy the email from the auth user (so admins see it in the table) and keep updated_at current.
create or replace function public.profiles_set_defaults()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.email := (select u.email from auth.users u where u.id = new.id);
  new.updated_at := now();
  return new;
end $$;
revoke execute on function public.profiles_set_defaults() from public, anon, authenticated;
create trigger profiles_set_defaults before insert or update on public.profiles
  for each row execute function public.profiles_set_defaults();

-- Ratings belong to a user now: one rating per user and bathroom. Older anonymous ratings keep user_id null.
alter table public.ratings add column user_id uuid references auth.users(id) on delete set null default auth.uid();
create unique index ratings_one_per_user on public.ratings (bathroom_id, user_id) where user_id is not null;
create index ratings_user_id_idx on public.ratings (user_id);

-- Only signed-in people with a profile can send a rating (still pending until the team approves it).
drop policy "Anyone can send a rating for review" on public.ratings;
create policy "Signed-in users with a profile can send a rating for review" on public.ratings
  for insert to authenticated with check (
    status = 'pending'
    and user_id = (select auth.uid())
    and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
    and exists (select 1 from public.bathrooms b where b.id = ratings.bathroom_id and b.published)
  );
create policy "Users read their own ratings" on public.ratings
  for select to authenticated using (user_id = (select auth.uid()));
