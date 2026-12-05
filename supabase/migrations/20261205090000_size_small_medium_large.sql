-- Rating form, round 4:
--  * Bathroom size is now small / medium / large (room_size 1-3) and no longer a 1-5 item:
--    small takes 0.2 off, medium changes nothing, large adds 0.2.
--  * Every question must be answered (size, number of toilets, women's vs men's and every extra).
-- Score: smell x3, toilet x3, floor x2, nice x1; no paper -0.5; no soap -0.3; size -0.2 / 0 / +0.2;
-- +0.1 per extra "Sí", -0.1 for no brush / no wheelchair access; within 1-5.
-- Older ratings: size 1-2 = small, 3 = medium, 4-5 = large.
-- Run once in Supabase → SQL Editor for the poodies project.

update public.ratings set room_size = case when size <= 2 then 1 when size = 3 then 2 else 3 end
  where size is not null and room_size is null;

-- New ratings no longer send the 1-5 size.
alter table public.ratings drop constraint if exists ratings_size_with_criteria;

create or replace function public.rating_points(
  score smallint, smell smallint, toilet smallint, floor smallint, nice smallint, room_size smallint,
  has_paper boolean, has_soap boolean, has_brush boolean, has_hygiene_products boolean, has_air_freshener boolean,
  has_hand_dryer boolean, has_lock boolean, has_baby_changer boolean, is_accessible boolean)
returns numeric language sql immutable set search_path = '' as $$
  select case when smell is null then score::numeric else greatest(1, least(5,
      (3 * smell + 3 * toilet + 2 * floor + coalesce(nice, 0))
        / (8 + case when nice is null then 0 else 1 end)
      - case when has_paper is false then 0.5 else 0 end
      - case when has_soap is false then 0.3 else 0 end
      + case room_size when 1 then -0.2 when 3 then 0.2 else 0 end
      + 0.1 * ((has_brush is true)::int + (has_hygiene_products is true)::int
             + (has_air_freshener is true)::int + (has_hand_dryer is true)::int
             + (has_lock is true)::int + (has_baby_changer is true)::int
             + (is_accessible is true)::int
             - (has_brush is false)::int - (is_accessible is false)::int)))
  end;
$$;
grant execute on function public.rating_points(smallint, smallint, smallint, smallint, smallint, smallint,
  boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean) to anon, authenticated;

-- Used by the rating trigger (runs as the table owner, so whole rows are fine there).
create or replace function public.rating_value(r public.ratings)
returns numeric language sql immutable set search_path = '' as $$
  select public.rating_points(r.score, r.smell, r.toilet, r.floor, r.nice, r.room_size, r.has_paper, r.has_soap,
    r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
    r.is_accessible);
$$;

-- Every question is required on new ratings.
create or replace function public.ratings_fill_score()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' and new.smell is not null and (
       new.has_paper is null or new.has_soap is null or new.nice is null or new.room_size is null
       or new.toilet_count is null or new.gender_diff is null
       or new.has_brush is null or new.has_hygiene_products is null or new.has_air_freshener is null
       or new.has_hand_dryer is null or new.has_lock is null or new.has_baby_changer is null
       or new.is_accessible is null) then
    raise exception 'every question must be answered' using errcode = '23514';
  end if;
  if new.smell is not null then
    new.score := round(public.rating_value(new));
  end if;
  return new;
end $$;

-- Map: new formula (single columns only: visitors can't read the private comment, so no whole rows).
create or replace view public.bathrooms_map with (security_invoker = true) as
 SELECT b.id,
    b.name,
    b.address,
    b.city,
    b.lat,
    b.lng,
    round(avg(public.rating_points(r.score, r.smell, r.toilet, r.floor, r.nice, r.room_size, r.has_paper, r.has_soap,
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


-- The previous formula is no longer used.
drop function if exists public.rating_score(smallint, smallint, smallint, smallint, smallint, smallint,
  boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean);
