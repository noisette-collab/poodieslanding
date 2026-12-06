-- Guest votes, Google login, verified weight, levels and admin auto-approval.
--  * Anyone can rate a bathroom or add a new place without an account, giving only a first name.
--    It goes through two functions (guest_rate, guest_add_place) with anti-spam limits per device
--    (an id the browser keeps in localStorage) and per IP (stored only as a hash).
--  * Ratings from signed-in people count double in the average (bathrooms_map.avg_score).
--  * Signed-in people get a title from their first approved rating, and go up four levels by
--    approved ratings or by how many times their rated bathrooms were looked at.
--  * Places and ratings added by admins are published straight away, without review.
--  * Signed-in people also get a quick-spam limit (5 ratings in 10 minutes, 30 a day).
-- Run once in Supabase → SQL Editor for the poodies project.

-- ---- Columns -------------------------------------------------------------------------------
-- First name of a guest (null for signed-in people). Public, like the name shown on the place.
alter table public.ratings add column if not exists guest_name text check (char_length(guest_name) between 2 and 30);
alter table public.bathrooms add column if not exists guest_name text check (char_length(guest_name) between 2 and 30);
grant select (guest_name) on public.ratings to anon, authenticated;

-- Guest activity, for the limits only. Nobody can read it through the API.
create table if not exists public.guest_actions (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('rate', 'place')),
  bathroom_id bigint references public.bathrooms(id) on delete cascade,
  device_id uuid not null,
  ip_hash text,
  created_at timestamptz not null default now()
);
alter table public.guest_actions enable row level security;
revoke all on public.guest_actions from anon, authenticated;
create index if not exists guest_actions_device_idx on public.guest_actions (device_id, created_at);
create index if not exists guest_actions_ip_idx on public.guest_actions (ip_hash, created_at);

-- Who looked at which bathroom, once per device and day. Feeds the "views" of the levels.
create table if not exists public.bathroom_views (
  bathroom_id bigint not null references public.bathrooms(id) on delete cascade,
  device_id uuid not null,
  day date not null default current_date,
  viewer_id uuid,
  primary key (bathroom_id, device_id, day)
);
alter table public.bathroom_views enable row level security;
revoke all on public.bathroom_views from anon, authenticated;
create index if not exists bathroom_views_device_day_idx on public.bathroom_views (device_id, day);

-- ---- Helpers -------------------------------------------------------------------------------
-- Hash of the caller's IP (from the request headers Supabase passes on). Null when unknown.
create or replace function public.request_ip_hash()
returns text language sql stable set search_path = '' as $$
  select case when ip is null then null
    else encode(sha256(convert_to('poodies:' || ip, 'UTF8')), 'hex') end
  from (select coalesce(
    nullif(btrim((current_setting('request.headers', true)::json)->>'cf-connecting-ip'), ''),
    nullif(btrim(split_part((current_setting('request.headers', true)::json)->>'x-forwarded-for', ',', 1)), '')) as ip) h;
$$;
revoke execute on function public.request_ip_hash() from public, anon, authenticated;

-- A guest's first name: 2-30 characters, no links.
create or replace function public.clean_guest_name(p_name text)
returns text language plpgsql immutable set search_path = '' as $$
declare nm text := regexp_replace(btrim(coalesce(p_name, '')), '\s+', ' ', 'g');
begin
  if char_length(nm) < 2 or char_length(nm) > 30 or nm ~* '(https?:|www\.|\.(com|net|org|es|io)\b|@)' then
    raise exception 'a first name is needed' using errcode = '22023';
  end if;
  return nm;
end $$;
revoke execute on function public.clean_guest_name(text) from public, anon, authenticated;

-- Limits for guests. Raises PT429 (HTTP 429) when someone goes too fast, 23505 when already rated.
create or replace function public.guest_guard(p_kind text, p_bathroom_id bigint, p_device uuid, p_ip text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext(p_device::text));
  if p_kind = 'rate' then
    -- One rating per bathroom and device every 30 days; at most 3 per bathroom and IP (friends on the bar's wifi).
    if exists (select 1 from public.guest_actions a where a.kind = 'rate' and a.bathroom_id = p_bathroom_id
               and a.device_id = p_device and a.created_at > now() - interval '30 days')
       or (p_ip is not null and (select count(*) from public.guest_actions a where a.kind = 'rate'
               and a.bathroom_id = p_bathroom_id and a.ip_hash = p_ip and a.created_at > now() - interval '30 days') >= 3) then
      raise exception 'already rated' using errcode = '23505';
    end if;
  end if;
  -- Quick spam: per device 3 actions in 10 minutes and 15 a day; per IP 10 in 10 minutes and 40 a day.
  if (select count(*) from public.guest_actions a where a.device_id = p_device and a.created_at > now() - interval '10 minutes') >= 3
     or (select count(*) from public.guest_actions a where a.device_id = p_device and a.created_at > now() - interval '1 day') >= 15
     or (p_ip is not null and (
          (select count(*) from public.guest_actions a where a.ip_hash = p_ip and a.created_at > now() - interval '10 minutes') >= 10
       or (select count(*) from public.guest_actions a where a.ip_hash = p_ip and a.created_at > now() - interval '1 day') >= 40)) then
    raise exception 'too many in a short time' using errcode = 'PT429';
  end if;
  -- New places: at most 3 a day per device.
  if p_kind = 'place' and (select count(*) from public.guest_actions a where a.kind = 'place' and a.device_id = p_device
                           and a.created_at > now() - interval '1 day') >= 3 then
    raise exception 'too many places' using errcode = 'PT429';
  end if;
end $$;
revoke execute on function public.guest_guard(text, bigint, uuid, text) from public, anon, authenticated;

-- Insert a guest rating from the form's answers (the triggers check every answer and work out the score).
create or replace function public.insert_guest_rating(p_bathroom_id bigint, p_answers jsonb, p_name text)
returns void language sql security definer set search_path = '' as $$
  insert into public.ratings (bathroom_id, user_id, guest_name, status, score, comment,
    smell, toilet, floor, nice, room_size, toilet_count, gender_diff, has_paper, has_soap, has_brush,
    has_hygiene_products, has_air_freshener, has_hand_dryer, has_lock, has_baby_changer, is_accessible)
  select p_bathroom_id, null, p_name, 'pending', coalesce(a.score, 3), left(a.comment, 300),
    a.smell, a.toilet, a.floor, a.nice, a.room_size, a.toilet_count, a.gender_diff, a.has_paper, a.has_soap, a.has_brush,
    a.has_hygiene_products, a.has_air_freshener, a.has_hand_dryer, a.has_lock, a.has_baby_changer, a.is_accessible
  from jsonb_populate_record(null::public.ratings, p_answers) a;
$$;
revoke execute on function public.insert_guest_rating(bigint, jsonb, text) from public, anon, authenticated;

-- ---- Guest actions (callable by anyone) ----------------------------------------------------
-- Rate a published bathroom without an account. Pending until the team approves it.
create or replace function public.guest_rate(p_bathroom_id bigint, p_answers jsonb, p_name text, p_device uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  nm text := public.clean_guest_name(p_name);
  ip text := public.request_ip_hash();
begin
  if p_device is null then raise exception 'device id missing' using errcode = '22023'; end if;
  if not exists (select 1 from public.bathrooms b where b.id = p_bathroom_id and b.published) then
    raise exception 'bathroom not found' using errcode = 'P0002';
  end if;
  perform public.guest_guard('rate', p_bathroom_id, p_device, ip);
  perform public.insert_guest_rating(p_bathroom_id, p_answers, nm);
  insert into public.guest_actions (kind, bathroom_id, device_id, ip_hash) values ('rate', p_bathroom_id, p_device, ip);
end $$;
revoke execute on function public.guest_rate(bigint, jsonb, text, uuid) from public;
grant execute on function public.guest_rate(bigint, jsonb, text, uuid) to anon, authenticated;

-- Add a new place and its rating without an account. Both stay pending until the team approves them.
create or replace function public.guest_add_place(p_place jsonb, p_answers jsonb, p_name text, p_device uuid)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  nm text := public.clean_guest_name(p_name);
  ip text := public.request_ip_hash();
  new_id bigint;
begin
  if p_device is null then raise exception 'device id missing' using errcode = '22023'; end if;
  perform public.guest_guard('place', null, p_device, ip);
  insert into public.bathrooms (name, address, city, lat, lng, osm_type, osm_id, category, status, created_by, guest_name)
  select left(btrim(p->>'name'), 120), left(p->>'address', 200), left(p->>'city', 80), (p->>'lat')::double precision,
    (p->>'lng')::double precision, p->>'osm_type', (p->>'osm_id')::bigint, left(p->>'category', 40), 'pending', null, nm
  from (select p_place as p) x
  returning id into new_id;
  perform public.insert_guest_rating(new_id, p_answers, nm);
  insert into public.guest_actions (kind, bathroom_id, device_id, ip_hash) values ('place', new_id, p_device, ip);
  return new_id;
end $$;
revoke execute on function public.guest_add_place(jsonb, jsonb, text, uuid) from public;
grant execute on function public.guest_add_place(jsonb, jsonb, text, uuid) to anon, authenticated;

-- ---- Admins publish straight away ----------------------------------------------------------
create or replace function public.admin_auto_approve()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select auth.uid()) is not null and public.is_admin() then
    new.status := 'approved';
  end if;
  return new;
end $$;
revoke execute on function public.admin_auto_approve() from public, anon, authenticated;
-- Trigger names sort before bathrooms_sync_published, so "published" follows the new status.
drop trigger if exists bathrooms_admin_approve on public.bathrooms;
create trigger bathrooms_admin_approve before insert on public.bathrooms
  for each row execute function public.admin_auto_approve();
drop trigger if exists ratings_admin_approve on public.ratings;
create trigger ratings_admin_approve before insert on public.ratings
  for each row execute function public.admin_auto_approve();

drop policy if exists "Signed-in users with a profile can propose a place" on public.bathrooms;
create policy "Signed-in users with a profile can propose a place" on public.bathrooms
  for insert to authenticated with check (
    (status = 'pending' or (select public.is_admin()))
    and created_by = (select auth.uid())
    and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
  );
drop policy if exists "Signed-in users with a profile can send a rating for review" on public.ratings;
create policy "Signed-in users with a profile can send a rating for review" on public.ratings
  for insert to authenticated with check (
    (status = 'pending' or (select public.is_admin()))
    and user_id = (select auth.uid())
    and exists (select 1 from public.profiles p where p.id = (select auth.uid()))
    and exists (select 1 from public.bathrooms b where b.id = ratings.bathroom_id
                and (b.published or (b.created_by = (select auth.uid()) and b.status = 'pending')))
  );

-- An admin editing their own rating keeps it published.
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
    status = case when public.is_admin() then 'approved' else 'pending' end,
    edited_at = now()
  where id = rating_id and user_id = (select auth.uid());
  if not found then
    raise exception 'rating not found' using errcode = 'P0002';
  end if;
end $$;
revoke execute on function public.update_my_rating(bigint, jsonb) from public, anon;
grant execute on function public.update_my_rating(bigint, jsonb) to authenticated;

-- ---- Quick-spam limit for signed-in people -------------------------------------------------
create or replace function public.ratings_rate_limit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.user_id is not null and not public.is_admin() then
    if (select count(*) from public.ratings r where r.user_id = new.user_id and r.created_at > now() - interval '10 minutes') >= 5
       or (select count(*) from public.ratings r where r.user_id = new.user_id and r.created_at > now() - interval '1 day') >= 30 then
      raise exception 'too many ratings in a short time' using errcode = 'PT429';
    end if;
  end if;
  return new;
end $$;
revoke execute on function public.ratings_rate_limit() from public, anon, authenticated;
drop trigger if exists ratings_rate_limit on public.ratings;
create trigger ratings_rate_limit before insert on public.ratings
  for each row execute function public.ratings_rate_limit();

-- ---- Views and levels ----------------------------------------------------------------------
-- Count one look at a bathroom's card (once per device and day, at most 300 a day per device).
create or replace function public.count_bathroom_view(p_bathroom_id bigint, p_device uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_device is null or not exists (select 1 from public.bathrooms b where b.id = p_bathroom_id and b.published) then return; end if;
  if (select count(*) from public.bathroom_views v where v.device_id = p_device and v.day = current_date) >= 300 then return; end if;
  insert into public.bathroom_views (bathroom_id, device_id, viewer_id) values (p_bathroom_id, p_device, (select auth.uid()))
  on conflict do nothing;
end $$;
revoke execute on function public.count_bathroom_view(bigint, uuid) from public;
grant execute on function public.count_bathroom_view(bigint, uuid) to anon, authenticated;

-- Level from approved ratings or views: 0 = no title yet, then 1-4.
--  1 Rollito Novato          from the 1st rating
--  2 Cazador de Tronos       5 ratings or 100 views
--  3 Sumiller de Porcelana   20 ratings or 1,000 views
--  4 Inspector Poodies       50 ratings or 10,000 views
create or replace function public.poodies_level(n_ratings bigint, n_views bigint)
returns smallint language sql immutable set search_path = '' as $$
  select (case when n_ratings < 1 then 0
    when n_ratings >= 50 or n_views >= 10000 then 4
    when n_ratings >= 20 or n_views >= 1000 then 3
    when n_ratings >= 5 or n_views >= 100 then 2
    else 1 end)::smallint;
$$;
grant execute on function public.poodies_level(bigint, bigint) to anon, authenticated;

-- Approved ratings and views of one person (views of the bathrooms they rated, since the day they rated them, not their own).
create or replace function public.user_stats(p_user uuid)
returns table (ratings_count bigint, views bigint, level smallint)
language sql stable security definer set search_path = '' as $$
  with s as (
    select (select count(*) from public.ratings r where r.user_id = p_user and r.status = 'approved') as n,
      (select count(*) from public.ratings r join public.bathroom_views v on v.bathroom_id = r.bathroom_id
         and v.day >= r.created_at::date and v.viewer_id is distinct from p_user
       where r.user_id = p_user and r.status = 'approved') as w)
  select s.n, s.w, public.poodies_level(s.n, s.w) from s;
$$;
revoke execute on function public.user_stats(uuid) from public, anon, authenticated;

create or replace function public.my_level()
returns table (ratings_count bigint, views bigint, level smallint)
language sql stable security definer set search_path = '' as $$
  select * from public.user_stats((select auth.uid())) where (select auth.uid()) is not null;
$$;
revoke execute on function public.my_level() from public, anon;
grant execute on function public.my_level() to authenticated;

-- Latest approved ratings of a bathroom: first name, verified (has an account), level and date.
create or replace function public.bathroom_raters(p_bathroom_id bigint)
returns table (name text, verified boolean, level smallint, rated_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select coalesce(r.guest_name, split_part(btrim(p.name), ' ', 1)),
    r.user_id is not null,
    case when r.user_id is null then 0::smallint else (select s.level from public.user_stats(r.user_id) s) end,
    r.created_at
  from public.ratings r
  join public.bathrooms b on b.id = r.bathroom_id and b.published
  left join public.profiles p on p.id = r.user_id
  where r.bathroom_id = p_bathroom_id and r.status = 'approved' and (r.guest_name is not null or p.id is not null)
  order by r.created_at desc
  limit 5;
$$;
revoke execute on function public.bathroom_raters(bigint) from public;
grant execute on function public.bathroom_raters(bigint) to anon, authenticated;

-- ---- Map: signed-in votes count double, plus the date of the latest rating ----------------
create or replace view public.bathrooms_map with (security_invoker = true) as
 SELECT b.id,
    b.name,
    b.address,
    b.city,
    b.lat,
    b.lng,
    round(sum(public.rating_points(r.score, r.smell, r.toilet, r.floor, r.nice, r.room_size, r.has_paper, r.has_soap,
      r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
      r.is_accessible) * (case when r.user_id is not null then 2 else 1 end)) FILTER (WHERE r.id IS NOT NULL)
      / nullif(sum(case when r.user_id is not null then 2 else 1 end) FILTER (WHERE r.id IS NOT NULL), 0), 1) AS avg_score,
    count(r.id)::integer AS ratings_count,
    round(avg(r.paper), 1) AS avg_paper,
    round(avg(r.soap), 1) AS avg_soap,
    round(avg(r.smell), 1) AS avg_smell,
    round(avg(r.floor), 1) AS avg_floor,
    round(avg(r.toilet), 1) AS avg_toilet,
    count(r.has_brush) FILTER (WHERE r.has_brush)::integer AS brush_yes,
    count(r.has_brush)::integer AS brush_answers,
    count(r.has_hygiene_products) FILTER (WHERE r.has_hygiene_products)::integer AS hygiene_yes,
    count(r.has_hygiene_products)::integer AS hygiene_answers,
    count(r.has_air_freshener) FILTER (WHERE r.has_air_freshener)::integer AS freshener_yes,
    count(r.has_air_freshener)::integer AS freshener_answers,
    count(r.has_hand_dryer) FILTER (WHERE r.has_hand_dryer)::integer AS dryer_yes,
    count(r.has_hand_dryer)::integer AS dryer_answers,
    count(r.has_lock) FILTER (WHERE r.has_lock)::integer AS lock_yes,
    count(r.has_lock)::integer AS lock_answers,
    count(r.has_baby_changer) FILTER (WHERE r.has_baby_changer)::integer AS changer_yes,
    count(r.has_baby_changer)::integer AS changer_answers,
    count(r.is_accessible) FILTER (WHERE r.is_accessible)::integer AS accessible_yes,
    count(r.is_accessible)::integer AS accessible_answers,
    mode() WITHIN GROUP (ORDER BY r.room_size) AS room_size,
    mode() WITHIN GROUP (ORDER BY r.toilet_count) AS toilet_count,
    round(avg(r.size), 1) AS avg_size,
    round(avg(r.nice), 1) AS avg_nice,
    count(r.has_paper) FILTER (WHERE r.has_paper)::integer AS paper_yes,
    count(r.has_paper)::integer AS paper_answers,
    mode() WITHIN GROUP (ORDER BY r.gender_diff) AS gender_diff,
    count(r.has_soap) FILTER (WHERE r.has_soap)::integer AS soap_yes,
    count(r.has_soap)::integer AS soap_answers,
    max(r.created_at) AS last_rated_at
   FROM bathrooms b
     LEFT JOIN ratings r ON r.bathroom_id = b.id AND r.status = 'approved'::text
  WHERE b.published
  GROUP BY b.id;
