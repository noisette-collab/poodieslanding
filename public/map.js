// The bathroom map, drawn by Google Maps when possible and by Leaflet + OpenStreetMap otherwise.
// index.html only talks to the small object this file returns, so both look and work the same:
//
//   const map = await window.poodiesMakeMap(element, { center: [lat, lng], zoom, lang });
//   map.kind                          'google' or 'leaflet'
//   map.setView([lat, lng], zoom)     map.getZoom()     map.getCenter() -> { lat, lng }
//   map.fitBounds([[lat, lng], ...], { maxZoom, top, right, bottom, left })
//   map.getBounds(pad) -> { west, east, south, north, contains([lat, lng]) }
//   map.onClick(fn({ lat, lng }))     map.onMove(fn)   (after every pan or zoom)
//   map.marker([lat, lng], { html, cls, size, title, z, onClick, setup(el) }) -> { remove() }
//       (a square of size x size pixels centred on the spot, with html inside)
//   map.addControl(element, 'topleft' | 'bottomleft')
//   map.getBearing()  map.setBearing(0)  map.onRotate(fn)   (two-finger twist turns the map)
//   map.setLabels({ zoomIn, zoomOut, leafletTitle })   (texts of Leaflet's own buttons)
//
// Google Maps: the browser key and Map ID come from the Supabase function "map-key" (secrets
// GOOGLE_MAPS_BROWSER_KEY and GOOGLE_MAPS_MAP_ID), which also counts map loads and stops handing out
// the key once the day's share of Google's free 10,000 loads a month is used. Without a key, over the
// cap, or if Google does not load, the page shows the OpenStreetMap map as before.
(function () {
  const SUPABASE_URL = 'https://mvxpbhtvnjamnortkbec.supabase.co';
  const SUPABASE_KEY = 'sb_publishable_6SsuTuk7nj53XFl_hZdP-A_RYQOr0oB';
  const OSM_FLAG = 'poodiesMapOsm';   // set for this tab when Google refuses the key, so we don't retry

  function withTimeout(p, ms) {
    return Promise.race([p, new Promise((_, no) => setTimeout(() => no(new Error('timeout')), ms))]);
  }
  function loadScript(src) {
    return new Promise((ok, no) => {
      const s = document.createElement('script');
      s.src = src; s.async = true; s.onload = ok; s.onerror = () => no(new Error('could not load ' + src));
      document.head.appendChild(s);
    });
  }
  function loadCss(href) {
    const l = document.createElement('link');
    l.rel = 'stylesheet'; l.href = href;
    document.head.appendChild(l);
  }

  async function googleConfig() {
    if (/[?&]map=osm\b/.test(location.search)) return null;
    try { if (sessionStorage.getItem(OSM_FLAG)) return null; } catch (e) { /* private mode */ }
    try {
      const res = await withTimeout(fetch(SUPABASE_URL + '/functions/v1/map-key', { headers: { apikey: SUPABASE_KEY } }), 4000);
      if (!res.ok) return null;
      const c = await res.json();
      return c && c.key ? c : null;
    } catch (e) { return null; }
  }

  // ---------------------------------------------------------------- Google Maps
  async function makeGoogle(el, opts, cfg) {
    // If Google refuses the key (wrong website restriction, API not enabled...), switch this tab to
    // OpenStreetMap once instead of leaving a grey map with an error.
    window.gm_authFailure = function () {
      console.error('Google Maps refused the key; showing OpenStreetMap instead');
      try { if (!sessionStorage.getItem(OSM_FLAG)) { sessionStorage.setItem(OSM_FLAG, '1'); location.reload(); } } catch (e) { /* */ }
    };
    await withTimeout(new Promise((ok, no) => {
      window.__poodiesGoogleReady = ok;
      loadScript('https://maps.googleapis.com/maps/api/js?key=' + encodeURIComponent(cfg.key) + '&v=weekly&loading=async' +
        '&libraries=marker&language=' + (opts.lang === 'en' ? 'en' : 'es') + '&region=ES&callback=__poodiesGoogleReady').catch(no);
    }), 10000);
    const g = google.maps;
    const P = g.ControlPosition;
    el.classList.add('gmap');
    const gm = new g.Map(el, {
      center: { lat: opts.center[0], lng: opts.center[1] }, zoom: opts.zoom,
      mapId: cfg.mapId || 'DEMO_MAP_ID',
      // One finger moves the map (like before); the mouse wheel zooms only after clicking the map.
      gestureHandling: 'greedy', scrollwheel: false,
      clickableIcons: false,   // a tap on a shop or bar printed on the map lists the places there to rate
      headingInteractionEnabled: true, tiltInteractionEnabled: false,
      disableDefaultUI: true, zoomControl: true, zoomControlOptions: { position: P.LEFT_TOP },
      keyboardShortcuts: true,
    });
    gm.addListener('click', () => gm.setOptions({ scrollwheel: true }));
    el.addEventListener('mouseleave', () => gm.setOptions({ scrollwheel: false }));
    // Wait until the map has its size and position (getBounds needs it).
    await new Promise(ok => { const t = setTimeout(ok, 5000); g.event.addListenerOnce(gm, 'idle', () => { clearTimeout(t); ok(); }); });
    const ll = p => ({ lat: p[0], lng: p[1] });
    return {
      kind: 'google',
      setView(p, z) { gm.setCenter(ll(p)); gm.setZoom(z); },
      getZoom() { return gm.getZoom(); },
      getCenter() { const c = gm.getCenter(); return { lat: c.lat(), lng: c.lng() }; },
      fitBounds(pts, o) {
        const b = new g.LatLngBounds();
        pts.forEach(p => b.extend(ll(p)));
        gm.fitBounds(b, { top: o.top || 0, right: o.right || 0, bottom: o.bottom || 0, left: o.left || 0 });
        if (o.maxZoom) g.event.addListenerOnce(gm, 'idle', () => { if (gm.getZoom() > o.maxZoom) gm.setZoom(o.maxZoom); });
      },
      getBounds(pad) {
        const j = gm.getBounds().toJSON(), dy = (j.north - j.south) * (pad || 0), dx = (j.east - j.west) * (pad || 0);
        const b = { west: j.west - dx, east: j.east + dx, south: j.south - dy, north: j.north + dy };
        b.contains = p => p[0] >= b.south && p[0] <= b.north && p[1] >= b.west && p[1] <= b.east;
        return b;
      },
      onClick(fn) { gm.addListener('click', e => { if (e.latLng) fn({ lat: e.latLng.lat(), lng: e.latLng.lng() }); }); },
      onMove(fn) { gm.addListener('idle', fn); },
      marker(p, o) {
        const box = document.createElement('div');
        if (o.cls) box.className = o.cls;
        box.style.width = box.style.height = o.size + 'px';
        box.style.transform = 'translateY(50%)';   // Google anchors at the bottom; centre it on the spot
        box.innerHTML = o.html;
        const m = new g.marker.AdvancedMarkerElement({ map: gm, position: ll(p), content: box, title: o.title || '', zIndex: o.z || 0,
          gmpClickable: !!o.onClick });
        if (o.onClick) m.addEventListener('gmp-click', () => o.onClick());
        if (o.setup) o.setup(box);
        return { remove() { m.map = null; } };
      },
      addControl(node, pos) {
        node.classList.add('gmap-control');
        gm.controls[pos === 'bottomleft' ? P.LEFT_BOTTOM : P.LEFT_TOP].push(node);
      },
      getBearing() { return gm.getHeading() || 0; },
      setBearing(h) { gm.setHeading(h); },
      onRotate(fn) { gm.addListener('heading_changed', fn); },
      setLabels() { /* Google's buttons follow the language the map was loaded in */ },
    };
  }

  // ---------------------------------------------------------------- Leaflet + OpenStreetMap
  async function makeLeaflet(el, opts) {
    loadCss('vendor/leaflet-1.9.4/leaflet.css');
    await loadScript('vendor/leaflet-1.9.4/leaflet.js');
    await loadScript('vendor/leaflet-rotate-0.2.8/leaflet-rotate.js');
    // Two-finger twist rotates the map (shift + drag on a computer). Pins stay upright.
    const lm = L.map(el, { scrollWheelZoom: false, rotate: true, touchRotate: true, rotateControl: false, bearing: 0 })
      .setView(opts.center, opts.zoom);
    const prefix = lm.attributionControl.options.prefix || '';
    L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
      maxZoom: 19,
      attribution: '&copy; <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a>'
    }).addTo(lm);
    // Let the page scroll normally; zoom with the wheel only after clicking the map.
    lm.on('click', () => lm.scrollWheelZoom.enable());
    lm.on('mouseout', () => lm.scrollWheelZoom.disable());
    return {
      kind: 'leaflet',
      setView(p, z) { lm.setView(p, z); },
      getZoom() { return lm.getZoom(); },
      getCenter() { const c = lm.getCenter(); return { lat: c.lat, lng: c.lng }; },
      fitBounds(pts, o) {
        lm.fitBounds(L.latLngBounds(pts), { maxZoom: o.maxZoom,
          paddingTopLeft: [o.left || 0, o.top || 0], paddingBottomRight: [o.right || 0, o.bottom || 0] });
      },
      getBounds(pad) {
        const lb = pad ? lm.getBounds().pad(pad) : lm.getBounds();
        const b = { west: lb.getWest(), east: lb.getEast(), south: lb.getSouth(), north: lb.getNorth() };
        b.contains = p => lb.contains(p);
        return b;
      },
      onClick(fn) { lm.on('click', e => fn({ lat: e.latlng.lat, lng: e.latlng.lng })); },
      onMove(fn) { lm.on('moveend zoomend', fn); },
      marker(p, o) {
        const s = o.size;
        const m = L.marker(p, { icon: L.divIcon({ className: o.cls || '', iconSize: [s, s], iconAnchor: [s / 2, s / 2], html: o.html }),
          title: o.title || '', zIndexOffset: o.z || 0, keyboard: !!o.onClick, interactive: !!o.onClick });
        if (o.onClick) m.on('click', () => o.onClick());
        m.addTo(lm);
        if (o.setup) o.setup(m.getElement());
        return { remove() { m.remove(); } };
      },
      addControl(node, pos) {
        const C = L.Control.extend({ options: { position: pos }, onAdd() { L.DomEvent.disableClickPropagation(node); return node; } });
        new C().addTo(lm);
      },
      getBearing() { return lm.getBearing(); },
      setBearing(h) { lm.setBearing(h); },
      onRotate(fn) { lm.on('rotate', fn); },
      setLabels(t) {
        [[lm.zoomControl._zoomInButton, t.zoomIn], [lm.zoomControl._zoomOutButton, t.zoomOut]].forEach(([b, label]) => {
          b.title = label; b.setAttribute('aria-label', label);
        });
        lm.attributionControl.setPrefix(prefix.replace(/title="[^"]*"/, 'title="' + t.leafletTitle + '"'));
      },
    };
  }

  window.poodiesMakeMap = async function (el, opts) {
    const cfg = await googleConfig();
    if (cfg) {
      try { return await makeGoogle(el, opts, cfg); }
      catch (err) { console.error('Google Maps did not load; showing OpenStreetMap instead', err); el.innerHTML = ''; el.className = ''; }
    }
    return makeLeaflet(el, opts);
  };
})();
