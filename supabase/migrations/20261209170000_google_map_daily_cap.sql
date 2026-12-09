-- Google Maps on the page (Supabase function "map-key"): count map loads per day in places_usage too,
-- so the map stays inside Google's 10,000 free loads a month (320 a day, then OpenStreetMap).
alter table public.places_usage drop constraint if exists places_usage_kind_check;
alter table public.places_usage add constraint places_usage_kind_check check (kind in ('suggest', 'details', 'map'));
