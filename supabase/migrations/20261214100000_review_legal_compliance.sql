-- Legal requirements for the ratings (Spanish consumer law after Ley 10/2025, EU Digital Services Act).
--  * Ratings must be about a visit in the last 30 days: new ratings carry the visit date (visited_on),
--    checked here, and the person declares that they really went and have no tie to the place.
--  * Anyone (the establishment too) can report a rating, a place or an establishment reply
--    (table content_reports). Admins read and close them in /admin.
--  * Establishments can answer on their place's card (table establishment_replies). Each reply is
--    published only after an admin approves it, so nobody can pretend to be the place.
--  * When admins reject a rating they can give a reason; the author sees it in "Mis valoraciones".
--  * Minimum age for an account is 14 (Spanish data protection law, LOPDGDD art. 7).
-- Run once in Supabase → SQL Editor for the poodies project.

-- ---- Ratings: visit date, declaration and reason for a rejection ---------------------------
alter table public.ratings add column if not exists visited_on date;
alter table public.ratings add column if not exists honest_declaration boolean;
alter table public.ratings add column if not exists reject_reason text check (char_length(reject_reason) <= 300);
-- The visit date and the declaration are not personal; admins read them on /admin.
grant select (visited_on, honest_declaration) on public.ratings to anon, authenticated;
-- The rejection reason is read by its author through my_ratings() and by admins.
grant select (reject_reason) on public.ratings to authenticated;

-- New ratings (from now on) need a visit date in the last 30 days and the declaration.
-- Admins (who publish straight away) are not asked for them.
create or replace function public.ratings_require_visit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is not null and public.is_admin() then return new; end if;
  if new.visited_on is null or new.visited_on > current_date or new.visited_on < current_date - 30 then
    raise exception 'the visit must be in the last 30 days' using errcode = 'PD001';
  end if;
  if new.honest_declaration is not true then
    raise exception 'the declaration is needed' using errcode = 'PD002';
  end if;
  return new;
end $$;
revoke execute on function public.ratings_require_visit() from public, anon, authenticated;
drop trigger if exists ratings_require_visit on public.ratings;
create trigger ratings_require_visit before insert on public.ratings
  for each row execute function public.ratings_require_visit();

-- Guests send the visit date and the declaration in their answers too.
create or replace function public.insert_guest_rating(p_bathroom_id bigint, p_answers jsonb, p_name text)
returns void language sql security definer set search_path = '' as $$
  insert into public.ratings (bathroom_id, user_id, guest_name, status, score, comment,
    smell, toilet, floor, nice, room_size, toilet_count, gender_diff, has_paper, has_soap, has_brush,
    has_hygiene_products, has_air_freshener, has_hand_dryer, has_lock, has_baby_changer, is_accessible,
    visited_on, honest_declaration)
  select p_bathroom_id, null, p_name, 'pending', coalesce(a.score, 3), left(a.comment, 300),
    a.smell, a.toilet, a.floor, a.nice, a.room_size, a.toilet_count, a.gender_diff, a.has_paper, a.has_soap, a.has_brush,
    a.has_hygiene_products, a.has_air_freshener, a.has_hand_dryer, a.has_lock, a.has_baby_changer, a.is_accessible,
    a.visited_on, a.honest_declaration
  from jsonb_populate_record(null::public.ratings, p_answers) a;
$$;
revoke execute on function public.insert_guest_rating(bigint, jsonb, text) from public, anon, authenticated;

-- A rejection reason only makes sense on a rejected rating: clear it when the status changes.
create or replace function public.ratings_clear_reject_reason()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.status <> 'rejected' then new.reject_reason := null; end if;
  new.reject_reason := nullif(btrim(new.reject_reason), '');
  return new;
end $$;
revoke execute on function public.ratings_clear_reject_reason() from public, anon, authenticated;
drop trigger if exists ratings_clear_reject_reason on public.ratings;
create trigger ratings_clear_reject_reason before insert or update on public.ratings
  for each row execute function public.ratings_clear_reject_reason();

-- "Mis valoraciones" now also returns the visit date and the reason for a rejection.
drop function if exists public.my_ratings();
create function public.my_ratings()
returns table (
  id bigint, bathroom_id bigint, bathroom_name text, address text, city text, lat double precision, lng double precision,
  score smallint, status text, created_at timestamptz, edited_at timestamptz,
  smell smallint, toilet smallint, floor smallint, nice smallint, room_size smallint, toilet_count smallint,
  gender_diff smallint, has_paper boolean, has_soap boolean, has_brush boolean, has_hygiene_products boolean,
  has_air_freshener boolean, has_hand_dryer boolean, has_lock boolean, has_baby_changer boolean,
  is_accessible boolean, comment text, visited_on date, reject_reason text)
language sql stable security definer set search_path = '' as $$
  select r.id, r.bathroom_id, b.name, b.address, b.city, b.lat::double precision, b.lng::double precision,
    r.score, r.status, r.created_at, r.edited_at,
    r.smell, r.toilet, r.floor, r.nice, r.room_size, r.toilet_count, r.gender_diff, r.has_paper, r.has_soap,
    r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
    r.is_accessible, r.comment, r.visited_on, r.reject_reason
  from public.ratings r join public.bathrooms b on b.id = r.bathroom_id
  where r.user_id = (select auth.uid())
  order by coalesce(r.edited_at, r.created_at) desc;
$$;
revoke execute on function public.my_ratings() from public, anon;
grant execute on function public.my_ratings() to authenticated;

-- ---- Reports (DSA art. 16, Ley 10/2025) ----------------------------------------------------
create table if not exists public.content_reports (
  id bigint generated always as identity primary key,
  bathroom_id bigint references public.bathrooms(id) on delete set null,
  target text not null check (target in ('ratings', 'place', 'reply')),
  reason text not null check (reason in ('fake', 'conflict', 'offensive', 'personal_data', 'illegal', 'wrong_place', 'other')),
  details text not null check (char_length(details) between 10 and 2000),
  reporter_name text not null check (char_length(reporter_name) between 2 and 80),
  reporter_email text not null check (reporter_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' and char_length(reporter_email) <= 200),
  is_establishment boolean not null default false,
  reporter_id uuid default auth.uid(),
  ip_hash text,
  status text not null default 'open' check (status in ('open', 'removed', 'kept')),
  resolution text check (char_length(resolution) <= 1000),
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);
alter table public.content_reports enable row level security;
revoke all on public.content_reports from anon, authenticated;
grant select, update (status, resolution, resolved_at) on public.content_reports to authenticated;
create index if not exists content_reports_ip_idx on public.content_reports (ip_hash, created_at);
drop policy if exists "Admins read reports" on public.content_reports;
create policy "Admins read reports" on public.content_reports for select to authenticated using ((select public.is_admin()));
drop policy if exists "Admins close reports" on public.content_reports;
create policy "Admins close reports" on public.content_reports for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

-- Anyone can report. At most 5 reports an hour and 20 a day from one IP.
create or replace function public.report_content(p_bathroom_id bigint, p_target text, p_reason text, p_details text,
  p_name text, p_email text, p_is_establishment boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare ip text := public.request_ip_hash();
begin
  if ip is not null and (
       (select count(*) from public.content_reports c where c.ip_hash = ip and c.created_at > now() - interval '1 hour') >= 5
    or (select count(*) from public.content_reports c where c.ip_hash = ip and c.created_at > now() - interval '1 day') >= 20) then
    raise exception 'too many reports' using errcode = 'PT429';
  end if;
  insert into public.content_reports (bathroom_id, target, reason, details, reporter_name, reporter_email, is_establishment, ip_hash)
  values (p_bathroom_id, p_target, p_reason, btrim(p_details), btrim(p_name), lower(btrim(p_email)), coalesce(p_is_establishment, false), ip);
end $$;
revoke execute on function public.report_content(bigint, text, text, text, text, text, boolean) from public;
grant execute on function public.report_content(bigint, text, text, text, text, text, boolean) to anon, authenticated;

-- ---- Establishment replies (Ley 10/2025) ---------------------------------------------------
create table if not exists public.establishment_replies (
  id bigint generated always as identity primary key,
  bathroom_id bigint not null references public.bathrooms(id) on delete cascade,
  body text not null check (char_length(body) between 10 and 1000),
  author_name text not null check (char_length(author_name) between 2 and 80),
  author_role text not null check (char_length(author_role) between 2 and 60),
  contact_email text not null check (contact_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' and char_length(contact_email) <= 200),
  contact_phone text check (char_length(contact_phone) <= 30),
  user_id uuid default auth.uid(),
  ip_hash text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);
alter table public.establishment_replies enable row level security;
revoke all on public.establishment_replies from anon, authenticated;
grant select, update (status, reviewed_at) on public.establishment_replies to authenticated;
create index if not exists establishment_replies_bathroom_idx on public.establishment_replies (bathroom_id, status, created_at);
drop policy if exists "Admins read replies" on public.establishment_replies;
create policy "Admins read replies" on public.establishment_replies for select to authenticated using ((select public.is_admin()));
drop policy if exists "Admins moderate replies" on public.establishment_replies;
create policy "Admins moderate replies" on public.establishment_replies for update to authenticated
  using ((select public.is_admin())) with check ((select public.is_admin()));

-- Send a reply for review. At most 3 an hour per IP and 3 pending per place.
create or replace function public.submit_establishment_reply(p_bathroom_id bigint, p_body text, p_name text,
  p_role text, p_email text, p_phone text)
returns void language plpgsql security definer set search_path = '' as $$
declare ip text := public.request_ip_hash();
begin
  if not exists (select 1 from public.bathrooms b where b.id = p_bathroom_id and b.published) then
    raise exception 'bathroom not found' using errcode = 'P0002';
  end if;
  if (ip is not null and (select count(*) from public.establishment_replies e where e.ip_hash = ip
        and e.created_at > now() - interval '1 hour') >= 3)
     or (select count(*) from public.establishment_replies e where e.bathroom_id = p_bathroom_id and e.status = 'pending') >= 3 then
    raise exception 'too many replies' using errcode = 'PT429';
  end if;
  insert into public.establishment_replies (bathroom_id, body, author_name, author_role, contact_email, contact_phone, ip_hash)
  values (p_bathroom_id, btrim(p_body), btrim(p_name), btrim(p_role), lower(btrim(p_email)), nullif(btrim(p_phone), ''), ip);
end $$;
revoke execute on function public.submit_establishment_reply(bigint, text, text, text, text, text) from public;
grant execute on function public.submit_establishment_reply(bigint, text, text, text, text, text) to anon, authenticated;

-- The latest approved reply of a place, for its card (no contact details).
create or replace function public.bathroom_reply(p_bathroom_id bigint)
returns table (body text, author_role text, replied_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select e.body, e.author_role, coalesce(e.reviewed_at, e.created_at)
  from public.establishment_replies e
  join public.bathrooms b on b.id = e.bathroom_id and b.published
  where e.bathroom_id = p_bathroom_id and e.status = 'approved'
  order by coalesce(e.reviewed_at, e.created_at) desc
  limit 1;
$$;
revoke execute on function public.bathroom_reply(bigint) from public;
grant execute on function public.bathroom_reply(bigint) to anon, authenticated;

-- ---- Minimum age 14 ------------------------------------------------------------------------
-- "not valid": existing profiles are left as they are; new and edited ones must be 14 or older.
alter table public.profiles drop constraint if exists profiles_age_check;
alter table public.profiles add constraint profiles_age_check check (age between 14 and 120) not valid;

-- ---- Written comments become public once approved ------------------------------------------
-- Until now the written reason was private ("only the Poodies team will see it"). Comments written
-- from now on are shown on the place's card, with the first name, once an admin approves the rating.
-- Older comments were written under the promise of privacy, so they stay private (comment_public = false)
-- unless their author edits the rating with the new form. Admins can hide a comment (comment_public = false).
alter table public.ratings add column if not exists comment_public boolean not null default false;
grant select (comment_public) on public.ratings to authenticated;
-- Admins ("Admins moderate ratings" policy) can hide or show a comment and give a reason when they reject.
grant update (comment_public, reject_reason) on public.ratings to authenticated;

create or replace function public.ratings_comment_public_on_insert()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.comment_public := new.comment is not null;
  return new;
end $$;
revoke execute on function public.ratings_comment_public_on_insert() from public, anon, authenticated;
drop trigger if exists ratings_comment_public_on_insert on public.ratings;
create trigger ratings_comment_public_on_insert before insert on public.ratings
  for each row execute function public.ratings_comment_public_on_insert();

-- Editing a rating (with the new form, which says the comment is public) makes its comment public too.
create or replace function public.update_my_rating(rating_id bigint, answers jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  why text := left(nullif(btrim(answers->>'comment'), ''), 300);
begin
  if (select auth.uid()) is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  if exists (select 1 from unnest(array['smell', 'toilet', 'floor', 'nice', 'room_size', 'toilet_count', 'gender_diff',
      'has_paper', 'has_soap', 'has_brush', 'has_hygiene_products', 'has_air_freshener', 'has_hand_dryer', 'has_lock',
      'has_baby_changer', 'is_accessible']) k where answers->>k is null) then
    raise exception 'every question must be answered' using errcode = '23514';
  end if;
  if char_length(coalesce(why, '')) < 3 then
    raise exception 'a rating needs a reason' using errcode = 'P0001';
  end if;
  update public.ratings set
    smell = (answers->>'smell')::smallint, toilet = (answers->>'toilet')::smallint,
    floor = (answers->>'floor')::smallint, nice = (answers->>'nice')::smallint,
    room_size = (answers->>'room_size')::smallint, toilet_count = (answers->>'toilet_count')::smallint,
    gender_diff = (answers->>'gender_diff')::smallint,
    has_paper = (answers->>'has_paper')::boolean, has_soap = (answers->>'has_soap')::boolean,
    has_brush = (answers->>'has_brush')::boolean, has_hygiene_products = (answers->>'has_hygiene_products')::boolean,
    has_air_freshener = (answers->>'has_air_freshener')::boolean, has_hand_dryer = (answers->>'has_hand_dryer')::boolean,
    has_lock = (answers->>'has_lock')::boolean, has_baby_changer = (answers->>'has_baby_changer')::boolean,
    is_accessible = (answers->>'is_accessible')::boolean,
    comment = why,
    comment_public = true,
    status = case when public.is_admin() then 'approved' else 'pending' end,
    edited_at = now()
  where id = rating_id and user_id = (select auth.uid());
  if not found then
    raise exception 'rating not found' using errcode = 'P0002';
  end if;
end $$;
revoke execute on function public.update_my_rating(bigint, jsonb) from public, anon;
grant execute on function public.update_my_rating(bigint, jsonb) to authenticated;

-- Latest approved ratings of a place: first name, has an account, level, date, visit date and public comment.
drop function if exists public.bathroom_raters(bigint);
create function public.bathroom_raters(p_bathroom_id bigint)
returns table (name text, verified boolean, level smallint, rated_at timestamptz, visited_on date, comment text)
language sql stable security definer set search_path = '' as $$
  select coalesce(r.guest_name, split_part(btrim(p.name), ' ', 1)),
    r.user_id is not null,
    case when r.user_id is null then 0::smallint else (select s.level from public.user_stats(r.user_id) s) end,
    r.created_at,
    r.visited_on,
    case when r.comment_public then r.comment end
  from public.ratings r
  join public.bathrooms b on b.id = r.bathroom_id and b.published
  left join public.profiles p on p.id = r.user_id
  where r.bathroom_id = p_bathroom_id and r.status = 'approved' and (r.guest_name is not null or p.id is not null)
  order by r.created_at desc
  limit 10;
$$;
revoke execute on function public.bathroom_raters(bigint) from public;
grant execute on function public.bathroom_raters(bigint) to anon, authenticated;

-- ---- Keep data only as long as the privacy policy says ------------------------------------
-- Spam-control rows (browser id + IP hash) after 12 months; closed reports and reviewed replies after 3 years.
-- Runs after each new guest action, so no scheduler is needed.
create or replace function public.purge_old_private_data()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from public.guest_actions where created_at < now() - interval '12 months';
  delete from public.content_reports where status <> 'open' and resolved_at < now() - interval '3 years';
  delete from public.establishment_replies where status = 'rejected' and reviewed_at < now() - interval '3 years';
  update public.establishment_replies set contact_email = 'borrado@poodies.app', contact_phone = null, ip_hash = null
    where status = 'approved' and reviewed_at < now() - interval '3 years' and contact_email <> 'borrado@poodies.app';
  return null;
end $$;
revoke execute on function public.purge_old_private_data() from public, anon, authenticated;
drop trigger if exists guest_actions_purge on public.guest_actions;
create trigger guest_actions_purge after insert on public.guest_actions
  for each statement execute function public.purge_old_private_data();
