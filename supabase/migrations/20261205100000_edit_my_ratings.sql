-- "Mis valoraciones": signed-in people see the ratings they sent and can edit them.
-- An edited rating goes back to pending: the team approves it again before the map uses it.
-- Everything goes through two functions that only ever touch the caller's own ratings, so the
-- ratings table keeps its current permissions (visitors and the map are not affected).
-- Run once in Supabase → SQL Editor for the poodies project.

-- When the person last changed their rating (null = never edited). Shown on the admin page.
alter table public.ratings add column if not exists edited_at timestamptz;
grant select (edited_at) on public.ratings to authenticated;

-- My ratings, newest first, with the bathroom and my private reason (so the form can be filled in again).
create or replace function public.my_ratings()
returns table (
  id bigint, bathroom_id bigint, bathroom_name text, address text, city text, lat double precision, lng double precision,
  score smallint, status text, created_at timestamptz, edited_at timestamptz,
  smell smallint, toilet smallint, floor smallint, nice smallint, room_size smallint, toilet_count smallint,
  gender_diff smallint, has_paper boolean, has_soap boolean, has_brush boolean, has_hygiene_products boolean,
  has_air_freshener boolean, has_hand_dryer boolean, has_lock boolean, has_baby_changer boolean,
  is_accessible boolean, comment text)
language sql stable security definer set search_path = '' as $$
  select r.id, r.bathroom_id, b.name, b.address, b.city, b.lat::double precision, b.lng::double precision,
    r.score, r.status, r.created_at, r.edited_at,
    r.smell, r.toilet, r.floor, r.nice, r.room_size, r.toilet_count, r.gender_diff, r.has_paper, r.has_soap,
    r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
    r.is_accessible, r.comment
  from public.ratings r join public.bathrooms b on b.id = r.bathroom_id
  where r.user_id = (select auth.uid())
  order by coalesce(r.edited_at, r.created_at) desc;
$$;
revoke execute on function public.my_ratings() from public, anon;
grant execute on function public.my_ratings() to authenticated;

-- Change one of my ratings. Same rules as a new rating: every question answered and a reason of 3+ characters.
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
    status = 'pending',
    edited_at = now()
    -- score is worked out again by the ratings_fill_score trigger
  where id = rating_id and user_id = (select auth.uid());
  if not found then
    raise exception 'rating not found' using errcode = 'P0002';
  end if;
end $$;
revoke execute on function public.update_my_rating(bigint, jsonb) from public, anon;
grant execute on function public.update_my_rating(bigint, jsonb) to authenticated;
