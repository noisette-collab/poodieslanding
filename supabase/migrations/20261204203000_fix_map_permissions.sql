-- Fix: the map (bathrooms_map) stopped loading for visitors. It passed whole rating rows to rating_value(),
-- and reading a whole row needs access to every column, including the private "comment" that visitors
-- cannot read ("permission denied for table ratings"). The map now passes only the columns it needs.
-- Run once in Supabase → SQL Editor for the poodies project.

create or replace function public.rating_value_of(
  score smallint, smell smallint, toilet smallint, floor smallint, soap smallint, nice smallint, size smallint,
  has_paper boolean, has_brush boolean, has_hygiene_products boolean, has_air_freshener boolean,
  has_hand_dryer boolean, has_lock boolean, has_baby_changer boolean, is_accessible boolean)
returns numeric language sql immutable set search_path = '' as $$
  select case when smell is null then score::numeric else greatest(1, least(5,
      (3 * smell + 3 * toilet + 2 * floor + soap + coalesce(nice, 0) + 0.5 * coalesce(size, 0))
        / (9 + case when nice is null then 0 else 1 end + case when size is null then 0 else 0.5 end)
      - case when has_paper is false then 0.5 else 0 end
      + 0.1 * ((has_brush is true)::int + (has_hygiene_products is true)::int
             + (has_air_freshener is true)::int + (has_hand_dryer is true)::int
             + (has_lock is true)::int + (has_baby_changer is true)::int
             + (is_accessible is true)::int
             - (has_brush is false)::int - (is_accessible is false)::int)))
  end;
$$;
grant execute on function public.rating_value_of(smallint, smallint, smallint, smallint, smallint, smallint, smallint,
  boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean) to anon, authenticated;

-- The rating trigger keeps using rating_value(row); it now calls the same formula.
create or replace function public.rating_value(r public.ratings)
returns numeric language sql immutable set search_path = '' as $$
  select public.rating_value_of(r.score, r.smell, r.toilet, r.floor, r.soap, r.nice, r.size, r.has_paper,
    r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
    r.is_accessible);
$$;

create or replace view public.bathrooms_map with (security_invoker = true) as
 SELECT b.id,
    b.name,
    b.address,
    b.city,
    b.lat,
    b.lng,
    round(avg(public.rating_value_of(r.score, r.smell, r.toilet, r.floor, r.soap, r.nice, r.size, r.has_paper,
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
    mode() WITHIN GROUP (ORDER BY r.gender_diff) AS gender_diff
   FROM bathrooms b
     LEFT JOIN ratings r ON r.bathroom_id = b.id AND r.status = 'approved'::text
  WHERE b.published
  GROUP BY b.id;
