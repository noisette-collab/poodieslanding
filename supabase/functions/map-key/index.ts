// Hands the page what it needs to draw the map with Google Maps (Maps JavaScript API):
//   GET -> { key, mapId }   or   { key: null, reason }   (then the page shows OpenStreetMap)
// The browser key is not secret (Google sends it to every visitor's browser) but it only works on
// poodies.app and the previews, because of its website restriction in Google Cloud. It lives in the
// Supabase secret GOOGLE_MAPS_BROWSER_KEY so it can be changed without touching the page; the Map ID
// (Google Cloud > Map management) in GOOGLE_MAPS_MAP_ID.
// Deploy with verify_jwt = false (the page sends the publishable key, which is not a JWT).
//
// Each call is one map shown, which Google bills as one "map load". Google gives 10,000 free a
// month, so after 320 in a day the page gets no key and uses OpenStreetMap until the next day.
const KEY = Deno.env.get('GOOGLE_MAPS_BROWSER_KEY') || '';
const MAP_ID = Deno.env.get('GOOGLE_MAPS_MAP_ID') || '';
const DAILY_CAP = 320;
const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
};
const json = (body: unknown) =>
  new Response(JSON.stringify(body), { headers: { ...CORS, 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } });

async function underCap() {
  try {
    const sr = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') || '';
    const r = await fetch(Deno.env.get('SUPABASE_URL') + '/rest/v1/rpc/places_take', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', apikey: sr, Authorization: 'Bearer ' + sr },
      body: JSON.stringify({ p_kind: 'map', p_cap: DAILY_CAP }),
    });
    return r.ok && (await r.json()) === true;
  } catch { return false; }  // if the count can't be checked, don't spend
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (!KEY) return json({ key: null, reason: 'GOOGLE_MAPS_BROWSER_KEY is not set' });
  if (!(await underCap())) return json({ key: null, reason: 'daily cap reached' });
  return json({ key: KEY, mapId: MAP_ID || null });
});
