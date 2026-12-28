-- Shopping centres and hospitals also have many toilets: the same rule as airports and stations
-- (20261228230000_toilet_spot.sql). Keep it the same as spotKind() in public/index.html.
create or replace function public.needs_toilet_spot(p_category text, p_name text)
returns boolean language sql immutable set search_path = '' as $$
  select case when p_category is not null then
      p_category in ('aerodrome', 'terminal', 'station', 'halt', 'train_station', 'bus_station', 'ferry_terminal', 'mall', 'hospital')
    else public.place_norm(p_name) ~ '(^| )(aeropuerto|aeroport|airport|aerodromo|aerodrom|hospital)( |$)|^(estacion|estacio|gare)( |$)|(^| )(train|railway|bus|metro|subway|tube) station( |$)|(^| )(centro|centre) comercial( |$)|(^| )shopping (centre|center|mall)( |$)'
      and public.place_norm(p_name) !~ '(^| )(servicio|servei|serveis|gasolinera|gasolina|benzinera|esqui|ski|bar|cafe|cafeteria|restaurant|restaurante|hotel|hostal|parking)( |$)'
    end;
$$;

-- The two already published, with the toilet the team says their rating is about.
update public.bathrooms set toilet_spot = 'Planta de ginecología y operaciones', category = 'hospital',
    name = name || ' · Planta de ginecología y operaciones'
  where name = 'Hospital General de Granollers' and toilet_spot is null;
update public.bathrooms set toilet_spot = 'Al lado de Fnac', name = name || ' · Al lado de Fnac'
  where name = 'Centre comercial L''illa Diagonal' and toilet_spot is null;
