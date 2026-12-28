-- Score: the number of toilets and women's vs men's now count, and the average keeps its decimals.
--  * Toilets (toilet_count): 1 changes nothing, 2 adds 0.1, 3 or more adds 0.2.
--  * One of the two bathrooms (women's / men's) better than the other (gender_diff 1 or 3): 0.2 off.
--    Alike, or not answered: nothing.
--  * Fix: the weighted average was a division of whole numbers, so Postgres dropped its decimals
--    (3.89 counted as 3) and scores came out up to 0.9 too low.
-- Same formula as overallScore() in public/index.html. Explained to visitors on /valoraciones and /en/reviews.

create or replace function public.rating_points(
  score smallint, smell smallint, toilet smallint, floor smallint, nice smallint, room_size smallint,
  has_paper boolean, has_soap boolean, has_brush boolean, has_hygiene_products boolean, has_air_freshener boolean,
  has_hand_dryer boolean, has_lock boolean, has_baby_changer boolean, is_accessible boolean,
  toilet_count smallint, gender_diff smallint)
returns numeric language sql immutable set search_path = '' as $$
  select case when smell is null then score::numeric else greatest(1, least(5,
      (3 * smell + 3 * toilet + 2 * floor + coalesce(nice, 0))::numeric
        / (8 + case when nice is null then 0 else 1 end)
      - case when has_paper is false then 0.5 else 0 end
      - case when has_soap is false then 0.3 else 0 end
      + case room_size when 1 then -0.2 when 3 then 0.2 else 0 end
      + case toilet_count when 2 then 0.1 when 3 then 0.2 else 0 end
      - case when gender_diff in (1, 3) then 0.2 else 0 end
      + 0.1 * ((has_brush is true)::int + (has_hygiene_products is true)::int
             + (has_air_freshener is true)::int + (has_hand_dryer is true)::int
             + (has_lock is true)::int + (has_baby_changer is true)::int
             + (is_accessible is true)::int
             - (has_brush is false)::int - (is_accessible is false)::int)))
  end;
$$;
grant execute on function public.rating_points(smallint, smallint, smallint, smallint, smallint, smallint,
  boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean, smallint, smallint) to anon, authenticated;

-- Used by the rating trigger and by the establishments' page.
create or replace function public.rating_value(r public.ratings)
returns numeric language sql immutable set search_path = '' as $$
  select public.rating_points(r.score, r.smell, r.toilet, r.floor, r.nice, r.room_size, r.has_paper, r.has_soap,
    r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
    r.is_accessible, r.toilet_count, r.gender_diff);
$$;

-- Map: same view, with the two new answers in the formula.
create or replace view public.bathrooms_map with (security_invoker = true) as
 SELECT b.id,
    b.name,
    b.address,
    b.city,
    b.lat,
    b.lng,
    round(sum(public.rating_points(r.score, r.smell, r.toilet, r.floor, r.nice, r.room_size, r.has_paper, r.has_soap,
      r.has_brush, r.has_hygiene_products, r.has_air_freshener, r.has_hand_dryer, r.has_lock, r.has_baby_changer,
      r.is_accessible, r.toilet_count, r.gender_diff) * (case when r.user_id is not null then 2 else 1 end)) FILTER (WHERE r.id IS NOT NULL)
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

-- The previous formula (without the two new answers) is no longer used.
drop function public.rating_points(smallint, smallint, smallint, smallint, smallint, smallint,
  boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean);

-- Whole-number score kept on each rating ("Mis valoraciones"): work it out again where it changes.
update public.ratings r set score = round(public.rating_value(r))
  where r.smell is not null and r.score is distinct from round(public.rating_value(r));
