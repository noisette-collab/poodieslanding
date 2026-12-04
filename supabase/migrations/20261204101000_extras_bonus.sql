-- The yes/no extras now count toward the score: each "Sí" adds 0.1 to the average of the items
-- (paper, soap, smell, floor, toilet, size). A "No" on brush (escobilla) or wheelchair access subtracts 0.1;
-- other "No" answers and unanswered extras change nothing. The result stays between 1 and 5.
-- Example: items average 3.5, with brush, lock and hand dryer, not accessible = 3.5 + 0.3 - 0.1 = 3.7.
-- Run in Supabase → SQL Editor for the poodies project (after 20261204090000_low_score_reason.sql).

-- Score of one rating (rounded to 1-5). The low-score reason rule uses this score, extras included.
create or replace function public.ratings_fill_score()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.paper is not null then
    new.score := round(greatest(1, least(5,
      (new.paper + new.soap + new.smell + new.floor + new.toilet + coalesce(new.size, 0))
        / (case when new.size is null then 5.0 else 6.0 end)
      + 0.1 * ((new.has_brush is true)::int + (new.has_hygiene_products is true)::int
             + (new.has_air_freshener is true)::int + (new.has_hand_dryer is true)::int
             + (new.has_lock is true)::int + (new.has_baby_changer is true)::int
             + (new.is_accessible is true)::int
             - (new.has_brush is false)::int - (new.is_accessible is false)::int))));
  end if;
  return new;
end $$;

-- Average shown on the map: the same formula per rating (applies to the ratings already approved too).
create or replace view public.bathrooms_map with (security_invoker = true) as
 SELECT b.id,
    b.name,
    b.address,
    b.city,
    b.lat,
    b.lng,
    round(avg(
        CASE
            WHEN r.paper IS NOT NULL THEN greatest(1, least(5,
              (r.paper + r.soap + r.smell + r.floor + r.toilet + COALESCE(r.size::integer, 0))::numeric /
              CASE WHEN r.size IS NULL THEN 5.0 ELSE 6.0 END
              + 0.1 * ((r.has_brush IS TRUE)::integer + (r.has_hygiene_products IS TRUE)::integer
                     + (r.has_air_freshener IS TRUE)::integer + (r.has_hand_dryer IS TRUE)::integer
                     + (r.has_lock IS TRUE)::integer + (r.has_baby_changer IS TRUE)::integer
                     + (r.is_accessible IS TRUE)::integer
                     - (r.has_brush IS FALSE)::integer - (r.is_accessible IS FALSE)::integer)))
            ELSE r.score::numeric
        END), 1) AS avg_score,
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
    round(avg(r.size), 1) AS avg_size
   FROM bathrooms b
     LEFT JOIN ratings r ON r.bathroom_id = b.id AND r.status = 'approved'::text
  WHERE b.published
  GROUP BY b.id;
