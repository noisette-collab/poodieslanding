// Place search for the Poodies search bar, through Google Maps (Places API (New)).
// The key lives only here, as the Supabase secret GOOGLE_MAPS_KEY; the page never sees it.
// Deploy with verify_jwt = false (the page sends the publishable key, which is not a JWT).
//
//   GET ?q=text&lat=41.38&lon=2.17&session=<uuid>&lang=es
//     -> { google: { status, places: [{ id, name, address, category }] } }
//   GET ?place_id=<id>&session=<uuid>&lang=es      (when a place is picked; ends the session)
//     -> { place: { lat, lng, address, city } }
//
// Billing: suggestions + the picked place's details in one session count as one session; only
// "Essentials" fields are asked (location, address), never the name, so details stay in the cheapest tier.
const KEY = Deno.env.get('GOOGLE_MAPS_KEY') || '';
// Daily caps so Poodies stays inside Google's free usage (10,000 a month of each); counted in public.places_usage.
const CAP = { suggest: 300, details: 300 };
async function underCap(kind: 'suggest' | 'details') {
  try {
    const r = await fetch(Deno.env.get('SUPABASE_URL') + '/rest/v1/rpc/places_take', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '',
        Authorization: 'Bearer ' + (Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '') },
      body: JSON.stringify({ p_kind: kind, p_cap: CAP[kind] }),
    });
    return r.ok && (await r.json()) === true;
  } catch { return false; }  // if the count can't be checked, don't spend
}
const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });

// Google place types -> the categories the page knows (labels in index.html, "cats").
const CATEGORY: [RegExp, string][] = [
  [/^fast_food_restaurant$/, 'fast_food'], [/restaurant$/, 'restaurant'], [/^(bar|wine_bar|cocktail_bar|night_club)$/, 'bar'],
  [/^pub$/, 'pub'], [/^(cafe|coffee_shop|bakery)$/, 'cafe'], [/^ice_cream_shop$/, 'ice_cream'], [/^gas_station$/, 'fuel'],
  [/^(hotel|lodging|hostel)$/, 'hotel'], [/^shopping_mall$/, 'mall'], [/^supermarket$/, 'supermarket'], [/^(airport|international_airport)$/, 'aerodrome'],
  // Many toilets: the page asks which one it is (needsSpot in index.html).
  [/^(train_station|subway_station|light_rail_station|transit_station)$/, 'station'], [/^bus_station$/, 'bus_station'], [/^ferry_terminal$/, 'ferry_terminal'],
  [/^library$/, 'library'], [/^movie_theater$/, 'cinema'], [/^performing_arts_theater$/, 'theatre'], [/^hospital$/, 'hospital'],
];
const category = (types: string[] = []) => {
  for (const t of types) for (const [re, c] of CATEGORY) if (re.test(t)) return c;
  return null;
};

async function google(url: string, init: RequestInit) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), 7000);
  try { return await fetch(url, { ...init, signal: ctl.signal }); } finally { clearTimeout(t); }
}

async function suggest(q: string, lat: number, lon: number, session: string, lang: string) {
  const r = await google('https://places.googleapis.com/v1/places:autocomplete', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', 'X-Goog-Api-Key': KEY },
    body: JSON.stringify({
      input: q, languageCode: lang, sessionToken: session || undefined,
      locationBias: { circle: { center: { latitude: lat, longitude: lon }, radius: 30000 } },
    }),
  });
  if (!r.ok) return { status: r.status, error: (await r.text()).slice(0, 1500), places: [] };
  const d = await r.json();
  const places = (d.suggestions || []).map((s: any) => s.placePrediction).filter(Boolean)
    // Businesses and landmarks only: no streets, towns or postcodes.
    .filter((p: any) => (p.types || []).some((t: string) => t === 'establishment' || t === 'point_of_interest'))
    .map((p: any) => ({
      id: p.placeId,
      name: p.structuredFormat?.mainText?.text || p.text?.text || '',
      address: p.structuredFormat?.secondaryText?.text || '',
      category: category(p.types),
    }));
  return { status: 200, places };
}

async function details(id: string, session: string, lang: string) {
  const qs = new URLSearchParams({ languageCode: lang });
  if (session) qs.set('sessionToken', session);
  const r = await google('https://places.googleapis.com/v1/places/' + encodeURIComponent(id) + '?' + qs, {
    headers: { 'X-Goog-Api-Key': KEY, 'X-Goog-FieldMask': 'location,formattedAddress,addressComponents' },
  });
  if (!r.ok) return { status: r.status, error: (await r.text()).slice(0, 1500) };
  const d = await r.json();
  const comps: any[] = d.addressComponents || [];
  const pick = (type: string) => comps.find((c) => (c.types || []).includes(type))?.longText;
  const street = [pick('route'), pick('street_number')].filter(Boolean).join(', ');
  return {
    status: 200,
    place: {
      lat: d.location?.latitude ?? null, lng: d.location?.longitude ?? null,
      address: street || d.formattedAddress || null,
      city: pick('locality') || pick('postal_town') || pick('administrative_area_level_2') || null,
    },
  };
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (!KEY) return json({ google: { status: 503, error: 'GOOGLE_MAPS_KEY is not set', places: [] } });
  const u = new URL(req.url);
  const lang = u.searchParams.get('lang') === 'en' ? 'en' : 'es';
  const session = (u.searchParams.get('session') || '').replace(/[^A-Za-z0-9-]/g, '').slice(0, 64);
  const placeId = (u.searchParams.get('place_id') || '').replace(/[^A-Za-z0-9_-]/g, '').slice(0, 300);
  if (placeId) {
    if (!(await underCap('details'))) return json({ error: 'daily limit reached' }, 429);
    const r = await details(placeId, session, lang);
    return r.status === 200 ? json(r) : json({ error: r.error }, 502);
  }
  const q = (u.searchParams.get('q') || '').slice(0, 80).trim();
  const lat = Number(u.searchParams.get('lat')), lon = Number(u.searchParams.get('lon'));
  if (q.length < 2 || !isFinite(lat) || !isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
    return json({ error: 'q, lat and lon are needed' }, 400);
  }
  if (!(await underCap('suggest'))) return json({ google: { status: 429, error: 'daily limit reached', places: [] } });
  return json({ google: await suggest(q, lat, lon, session, lang) });
});
