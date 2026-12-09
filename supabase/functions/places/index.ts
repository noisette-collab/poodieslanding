// Place search for the Poodies search bar, asked from the server so the free OpenStreetMap services
// (Photon and Overpass) get a proper User-Agent and Referer and don't refuse the request.
// Deploy with verify_jwt = false (the page sends the publishable key, which is not a JWT).
// GET ?q=text&lat=41.38&lon=2.17  ->  { photon: {status, features}, overpass: {status, elements} }
let u_debug = false, u_server = -1;
const UA = 'Poodies/1.0 (+https://poodies.app)';
const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'GET, OPTIONS',
};
const PLACE_TAGS = ['amenity', 'shop', 'tourism', 'aeroway', 'leisure', 'railway:station', 'railway:halt', 'public_transport:station', 'highway:services', 'highway:rest_area', 'natural:beach', 'historic', 'office', 'building:train_station'];
const KINDS = 'restaurant|bar|cafe|pub|fast_food|ice_cream|biergarten|food_court|fuel|library|cinema|theatre|arts_centre|marketplace|toilets|nightclub';
const OVERPASS = ['https://overpass-api.de/api/interpreter', 'https://overpass.kumi.systems/api/interpreter', 'https://maps.mail.ru/osm/tools/overpass/api/interpreter'];
const ACCENTS: Record<string, string> = { a: 'aàáâä', e: 'eèéêë', i: 'iìíîï', o: 'oòóôö', u: 'uùúûü', n: 'nñ', c: 'cç' };
const norm = (x: string) => x.toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9]+/g, ' ').trim();

async function timed(url: string, init: RequestInit, ms: number) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), ms);
  try { return await fetch(url, { ...init, signal: ctl.signal }); } finally { clearTimeout(t); }
}

async function photon(q: string, lat: number, lon: number) {
  const url = 'https://photon.komoot.io/api/?q=' + encodeURIComponent(q) + '&lat=' + lat + '&lon=' + lon + '&limit=15'
    + PLACE_TAGS.map((x) => '&osm_tag=' + encodeURIComponent(x)).join('');
  try {
    const r = await timed(url, { headers: { 'User-Agent': UA, 'Referer': 'https://poodies.app/' } }, 6000);
    if (!r.ok) return { status: r.status, body: (await r.text()).slice(0, 200), features: [] };
    const d = await r.json();
    return { status: r.status, features: d.features || [] };
  } catch (e) { return { status: 0, error: String(e), features: [] }; }
}

async function overpass(q: string, lat: number, lon: number, plain = false) {
  // Accented letters: any single character (UTF-8 letters inside [...] don't work in Overpass' regex).
  const re = norm(q).split(' ').filter(Boolean).map((w) => plain ? w : [...w].map((ch) => 'aeiou'.includes(ch) ? '.{1,2}' : ch).join('')).join('.*');
  if (!re) return { status: 0, elements: [] };
  const around = '(around:15000,' + lat + ',' + lon + ')';
  const f = '["name"~"' + re + '",i]';
  // Kind first, then name: Overpass is much faster this way than with the name filter first.
  const query = '[out:json][timeout:20];(' +
    'nwr["amenity"~"^(' + KINDS + ')$"]' + f + around + ';' +
    'nwr["shop"~"^(mall|department_store|supermarket|bakery)$"]' + f + around + ';' +
    'nwr["tourism"~"^(hotel|hostel|museum|attraction|gallery)$"]' + f + around + ';' +
    'nwr["railway"="station"]' + f + around + ';' +
    ');out center tags 40;';
  const tried: unknown[] = [];
  for (const url of (u_server >= 0 ? [OVERPASS[u_server]] : OVERPASS)) {
    try {
      const r = await timed(url, { method: 'POST', body: 'data=' + encodeURIComponent(query),
        headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'User-Agent': UA, 'Referer': 'https://poodies.app/' } }, 15000);
      if (!r.ok) { tried.push(r.status); continue; }
      const text = await r.text();
      let d: any;
      try { d = JSON.parse(text); } catch { tried.push('not json: ' + text.slice(0, 300)); continue; }
      if (d.error || !d.elements) { tried.push('error: ' + JSON.stringify(d.error ?? d).slice(0, 300)); continue; }
      return { status: r.status, elements: d.elements || [], remark: d.remark, tried, query: u_debug ? query : undefined,
        meta: u_debug ? { url, generator: d.generator, osm3s: d.osm3s, keys: Object.keys(d), ct: r.headers.get('content-type') } : undefined };
    } catch (e) { tried.push(String(e)); }
  }
  return { status: 0, elements: [], tried };
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  const u = new URL(req.url);
  u_debug = u.searchParams.has('debug');
  u_server = u.searchParams.has('server') ? Number(u.searchParams.get('server')) : -1;
  const q = (u.searchParams.get('q') || '').slice(0, 80).trim();
  const lat = Number(u.searchParams.get('lat')), lon = Number(u.searchParams.get('lon'));
  if (q.length < 2 || !isFinite(lat) || !isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) {
    return new Response(JSON.stringify({ error: 'q, lat and lon are needed' }), { status: 400, headers: { ...CORS, 'Content-Type': 'application/json' } });
  }
  const la = Number(lat.toFixed(4)), lo = Number(lon.toFixed(4));
  const [p, o] = await Promise.all([photon(q, la, lo), overpass(q, la, lo, u.searchParams.has('plain'))]);
  return new Response(JSON.stringify({ photon: p, overpass: o }), {
    headers: { ...CORS, 'Content-Type': 'application/json', 'Cache-Control': 'public, max-age=300' },
  });
});
