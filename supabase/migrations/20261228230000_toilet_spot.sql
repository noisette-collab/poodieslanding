-- Airports and stations have many toilets: say which one it is, or it is not a rating.
--  * bathrooms.toilet_spot: terminal, floor, nearest gate or platform. Required for airports and train, bus,
--    metro or ferry stations (needs_toilet_spot); empty for everything else.
--  * Each toilet is its own row, with its own score: "Aeroport del Prat · T1, planta 2, porta B12".
--    The spot is added to the name, so it shows wherever the name does (map, admin, "Mis valoraciones", /locales).
--  * The same toilet of the same place can't be added twice (capitals, accents and punctuation don't matter).
-- Errors: PD003 = the spot is missing or too short; 23505 = that toilet is already there.
-- The rules are repeated in needsSpot() and normName() in public/index.html.

alter table public.bathrooms add column if not exists toilet_spot text check (char_length(toilet_spot) between 3 and 60);
grant insert (toilet_spot) on public.bathrooms to authenticated;

-- Lowercase, no accents, only letters, numbers and single spaces.
create or replace function public.place_norm(t text)
returns text language sql immutable set search_path = '' as $$
  select btrim(regexp_replace(translate(lower(coalesce(t, '')), 'áàâäéèêëíìîïóòôöúùûüñç', 'aaaaeeeeiiiioooouuuunc'), '[^a-z0-9]+', ' ', 'g'));
$$;

-- By category; when the place has none (typed by hand), by its name.
create or replace function public.needs_toilet_spot(p_category text, p_name text)
returns boolean language sql immutable set search_path = '' as $$
  select case when p_category is not null then
      p_category in ('aerodrome', 'terminal', 'station', 'halt', 'train_station', 'bus_station', 'ferry_terminal')
    else public.place_norm(p_name) ~ '(^| )(aeropuerto|aeroport|airport|aerodromo|aerodrom)( |$)|^(estacion|estacio|gare)( |$)|(^| )(train|railway|bus|metro|subway|tube) station( |$)'
      and public.place_norm(p_name) !~ '(^| )(servicio|servei|serveis|gasolinera|gasolina|benzinera|esqui|ski|bar|cafe|cafeteria|restaurant|restaurante|hotel|hostal|parking)( |$)'
    end;
$$;

create or replace function public.bathrooms_require_spot()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  base text := btrim(new.name);
begin
  if not public.needs_toilet_spot(new.category, new.name) then
    new.toilet_spot := null;
    return new;
  end if;
  new.toilet_spot := regexp_replace(btrim(coalesce(new.toilet_spot, '')), '\s+', ' ', 'g');
  if char_length(public.place_norm(new.toilet_spot)) < 3 then
    raise exception 'say which toilet it is' using errcode = 'PD003';
  end if;
  new.toilet_spot := left(new.toilet_spot, 60);
  new.name := left(base, 117 - char_length(new.toilet_spot)) || ' · ' || new.toilet_spot;
  -- Google places carry no OpenStreetMap id, so look for the same name and toilet too.
  perform pg_advisory_xact_lock(hashtext(public.place_norm(new.name)));
  if exists (select 1 from public.bathrooms b where b.status <> 'rejected'
             and public.place_norm(b.name) = public.place_norm(new.name)
             and abs(b.lat - new.lat) < 0.05 and abs(b.lng - new.lng) < 0.05) then
    raise exception 'that toilet is already there' using errcode = '23505';
  end if;
  return new;
end $$;
revoke execute on function public.bathrooms_require_spot() from public, anon, authenticated;
drop trigger if exists bathrooms_require_spot on public.bathrooms;
create trigger bathrooms_require_spot before insert on public.bathrooms
  for each row execute function public.bathrooms_require_spot();

-- No rating for an airport or station that doesn't say which toilet it is (e.g. an old one published again).
create or replace function public.ratings_require_spot()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from public.bathrooms b where b.id = new.bathroom_id and b.toilet_spot is null
             and public.needs_toilet_spot(b.category, b.name)) then
    raise exception 'say which toilet it is' using errcode = 'PD003';
  end if;
  return new;
end $$;
revoke execute on function public.ratings_require_spot() from public, anon, authenticated;
drop trigger if exists ratings_require_spot on public.ratings;
create trigger ratings_require_spot before insert on public.ratings
  for each row execute function public.ratings_require_spot();

-- One row per OpenStreetMap place becomes one per place and toilet.
drop index if exists public.bathrooms_one_per_osm_place;
create unique index bathrooms_one_per_osm_place on public.bathrooms (osm_type, osm_id, (public.place_norm(toilet_spot)))
  where osm_id is not null and status <> 'rejected';

-- Guests: same function, now with the toilet.
create or replace function public.guest_add_place(p_place jsonb, p_answers jsonb, p_name text, p_device uuid)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  nm text := public.clean_guest_name(p_name);
  ip text := public.request_ip_hash();
  new_id bigint;
begin
  if p_device is null then raise exception 'device id missing' using errcode = '22023'; end if;
  perform public.guest_guard('place', null, p_device, ip);
  insert into public.bathrooms (name, address, city, lat, lng, osm_type, osm_id, category, toilet_spot, status, created_by, guest_name)
  select left(btrim(p->>'name'), 120), left(p->>'address', 200), left(p->>'city', 80), (p->>'lat')::double precision,
    (p->>'lng')::double precision, p->>'osm_type', (p->>'osm_id')::bigint, left(p->>'category', 40), left(p->>'toilet_spot', 60), 'pending', null, nm
  from (select p_place as p) x
  returning id into new_id;
  perform public.insert_guest_rating(new_id, p_answers, nm);
  insert into public.guest_actions (kind, bathroom_id, device_id, ip_hash) values ('place', new_id, p_device, ip);
  return new_id;
end $$;

-- Map: same view, plus what the page needs to show the toilets of one place together.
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
    max(r.created_at) AS last_rated_at,
    b.category,
    b.toilet_spot,
    b.osm_type,
    b.osm_id
   FROM bathrooms b
     LEFT JOIN ratings r ON r.bathroom_id = b.id AND r.status = 'approved'::text
  WHERE b.published
  GROUP BY b.id;
