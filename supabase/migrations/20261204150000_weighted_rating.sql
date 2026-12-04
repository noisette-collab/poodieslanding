-- New way to rate a bathroom:
--  * Paper becomes yes/no (has_paper). No paper takes 0.5 off.
--  * New 1-5 item "nice": pretty, cosy, well designed.
--  * Weighted average: smell x3, toilet cleanliness x3, floor x2, soap x1, nice x1, size x0.5.
--  * Extras as before: +0.1 per "Sí", -0.1 for no brush and for no wheelchair access. Result within 1-5.
--  * New info field (not scored) gender_diff: 1 = women's bathroom clearly better, 2 = about the same,
--    3 = men's bathroom clearly better.
-- Older ratings keep working: paper 3-5 counts as "Sí", 1-2 as "No"; ratings without "nice" skip it.
-- Run once in Supabase → SQL Editor for the poodies project.

alter table public.ratings
  add column if not exists has_paper boolean,
  add column if not exists nice smallint check (nice between 1 and 5),
  add column if not exists gender_diff smallint check (gender_diff between 1 and 3);

update public.ratings set has_paper = (paper >= 3) where paper is not null and has_paper is null;

-- Paper is no longer one of the 1-5 items.
alter table public.ratings drop constraint if exists ratings_criteria_all_or_none;
alter table public.ratings add constraint ratings_criteria_all_or_none check (
  (soap is null and smell is null and floor is null and toilet is null)
  or (soap is not null and smell is not null and floor is not null and toilet is not null));
alter table public.ratings drop constraint if exists ratings_size_with_criteria;
alter table public.ratings add constraint ratings_size_with_criteria check (smell is null or size is not null);

-- One place for the formula, used by the rating trigger and by the map.
create or replace function public.rating_value(r public.ratings)
returns numeric language sql immutable set search_path = '' as $$
  select case when r.smell is null then r.score::numeric else greatest(1, least(5,
      (3 * r.smell + 3 * r.toilet + 2 * r.floor + r.soap + coalesce(r.nice, 0) + 0.5 * coalesce(r.size, 0))
        / (9 + case when r.nice is null then 0 else 1 end + case when r.size is null then 0 else 0.5 end)
      - case when r.has_paper is false then 0.5 else 0 end
      + 0.1 * ((r.has_brush is true)::int + (r.has_hygiene_products is true)::int
             + (r.has_air_freshener is true)::int + (r.has_hand_dryer is true)::int
             + (r.has_lock is true)::int + (r.has_baby_changer is true)::int
             + (r.is_accessible is true)::int
             - (r.has_brush is false)::int - (r.is_accessible is false)::int)))
  end;
$$;
grant execute on function public.rating_value(public.ratings) to anon, authenticated;

-- Score of one rating (1-5). New ratings must answer paper and "nice".
create or replace function public.ratings_fill_score()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' and new.smell is not null and (new.has_paper is null or new.nice is null) then
    raise exception 'paper and nice are required' using errcode = '23514';
  end if;
  if new.smell is not null then
    new.score := round(public.rating_value(new));
  end if;
  return new;
end $$;

-- Ratings are readable column by column (the private comment is left out): add the new columns.
grant select (has_paper, nice, gender_diff) on public.ratings to anon, authenticated;

-- Map: weighted average, plus the new item, paper answers and the women/men difference.
create or replace view public.bathrooms_map with (security_invoker = true) as
 SELECT b.id,
    b.name,
    b.address,
    b.city,
    b.lat,
    b.lng,
    round(avg(public.rating_value(r)) FILTER (WHERE r.id IS NOT NULL), 1) AS avg_score,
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
    mode() WITHIN GROUP (ORDER BY r.gender_diff) AS gender_diff
   FROM bathrooms b
     LEFT JOIN ratings r ON r.bathroom_id = b.id AND r.status = 'approved'::text
  WHERE b.published
  GROUP BY b.id;
