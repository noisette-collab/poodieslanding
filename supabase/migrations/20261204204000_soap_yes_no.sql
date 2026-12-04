-- Soap becomes yes/no (has_soap), like paper. No soap takes 0.3 off. Every rating needs a written reason.
-- Score: smell x3, toilet x3, floor x2, nice x1, size x0.5; no paper -0.5; no soap -0.3;
-- +0.1 per extra "Sí", -0.1 for no brush / no wheelchair access; within 1-5.
-- Older ratings: soap 3-5 counts as "Sí", 1-2 as "No".
-- The map passes single columns to the formula (never whole rows: visitors can't read the private comment).
-- Run once in Supabase → SQL Editor for the poodies project.

alter table public.ratings add column if not exists has_soap boolean;
update public.ratings set has_soap = (soap >= 3) where soap is not null and has_soap is null;
grant select (has_soap) on public.ratings to anon, authenticated;

alter table public.ratings drop constraint if exists ratings_criteria_all_or_none;
alter table public.ratings add constraint ratings_criteria_all_or_none check (
  (smell is null and floor is null and toilet is null)
  or (smell is not null and floor is not null and toilet is not null));

create or replace function public.rating_score(
  score smallint, smell smallint, toilet smallint, floor smallint, nice smallint, size smallint,
  has_paper boolean, has_soap boolean, has_brush boolean, has_hygiene_products boolean, has_air_freshener boolean,
  has_hand_dryer boolean, has_lock boolean, has_baby_changer boolean, is_accessible boolean)
returns numeric language sql immutable set search_path = '' as $$
  select case when smell is null then score::numeric else greatest(1, least(5,
      (3 * smell + 3 * toilet + 2 * floor + coalesce(nice, 0) + 0.5 * coalesce(size, 0))
        / (8 + case when nice is null then 0 else 1 end + case when size is null then 0 else 0.5 end)
      - case when has_paper is false then 0.5 else 0 end
      - case when has_soap is false then 0.3 else 0 end
      + 0.1 * ((has_brush is true)::int + (has_hygiene_products is true)::int
             + (has_air_freshener is true)::int + (has_hand_dryer is true)::int
             + (has_lock is true)::int + (has_baby_changer is true)::int
             + (is_accessible is true)::int
             - (has_brush is false)::int - (is_accessible is false)::int)))
  end;
$$;
grant execute on function public.rating_score(smallint, smallint, smallint, smallint, smallint, smallint,
  boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean) to anon, authenticated;

-- Used by the rating trigger (runs as the table owner, so whole rows are fine there).
create or replace function public.rating_value(r public.ratings)
returns numeric language sql immutable set search_path = '' as $$
  select public.rating_score(r.score, r.smell, r.toilet, r.floor, r.nice, r.size, r.has_paper, r.has_soap,
    r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
    r.is_accessible);
$$;

create or replace function public.ratings_fill_score()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' and new.smell is not null and (new.has_paper is null or new.has_soap is null or new.nice is null) then
    raise exception 'paper, soap and nice are required' using errcode = '23514';
  end if;
  if new.smell is not null then
    new.score := round(public.rating_value(new));
  end if;
  return new;
end $$;

-- Every new rating needs a written reason (at least 10 characters), not only scores of 3 or less.
create or replace function public.ratings_require_reason()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.comment := nullif(btrim(new.comment), '');
  if char_length(coalesce(new.comment, '')) < 10 then
    raise exception 'a rating needs a reason' using errcode = 'P0001';
  end if;
  return new;
end $$;

-- Map: new formula, plus how many people saw soap.
create or replace view public.bathrooms_map with (security_invoker = true) as
 SELECT b.id,
    b.name,
    b.address,
    b.city,
    b.lat,
    b.lng,
    round(avg(public.rating_score(r.score, r.smell, r.toilet, r.floor, r.nice, r.size, r.has_paper, r.has_soap,
      r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
      r.is_accessible)) FILTER (WHERE r.id IS NOT NULL), 1) AS avg_score,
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
    count(r.has_soap)::integer AS soap_answers
   FROM bathrooms b
     LEFT JOIN ratings r ON r.bathroom_id = b.id AND r.status = 'approved'::text
  WHERE b.published
  GROUP BY b.id;

-- The old formula (soap as 1-5) is no longer used.
drop function if exists public.rating_value_of(smallint, smallint, smallint, smallint, smallint, smallint, smallint,
  boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean);
