// Google Analytics 4 with consent (art. 22.2 LSSI): nothing is loaded from Google and no cookie is set
// until the visitor accepts. The choice is kept in localStorage ("poodies-consent") and asked again after
// a year. Any element with data-cookie-settings reopens the notice, so consent can be withdrawn.
// Not included in admin.html, so the team's work there is not counted.
(function () {
  const GA_ID = 'G-2DT0SX5E32'; // Measurement ID of the "Poodies" property. Empty = no notice, no Analytics.
  const HOSTS = ['poodies.app', 'www.poodies.app']; // previews and local copies never send visits
  const KEY = 'poodies-consent';
  const YEAR = 365 * 24 * 3600 * 1000;
  const TEXT = {
    es: {
      label: 'Aviso de cookies',
      body: '¿Nos dejas contar tu visita? Usamos cookies de Google Analytics para saber cuánta gente entra y qué páginas mira. Solo se activan si aceptas.',
      more: 'Más información', href: '/legal#cookies', no: 'Rechazar', yes: 'Aceptar'
    },
    en: {
      label: 'Cookie notice',
      body: 'May we count your visit? We use Google Analytics cookies to learn how many people come and which pages they see. They only work if you accept.',
      more: 'More information', href: '/en/legal#cookies', no: 'Reject', yes: 'Accept'
    }
  };
  const settingsLinks = () => document.querySelectorAll('[data-cookie-settings]');
  if (!GA_ID) { settingsLinks().forEach(el => { el.hidden = true; }); return; }

  let choice = null; // kept here too, in case the browser blocks localStorage
  try {
    const saved = JSON.parse(localStorage.getItem(KEY) || 'null');
    if (saved && (saved.v === 'yes' || saved.v === 'no') && Date.now() - saved.t < YEAR) choice = saved.v;
  } catch (e) {}

  let loaded = false;
  function start() {
    window['ga-disable-' + GA_ID] = false;
    if (loaded || !HOSTS.includes(location.hostname)) return;
    loaded = true;
    window.dataLayer = window.dataLayer || [];
    window.gtag = function () { window.dataLayer.push(arguments); };
    window.gtag('consent', 'default', {
      analytics_storage: 'granted', ad_storage: 'denied', ad_user_data: 'denied', ad_personalization: 'denied'
    });
    window.gtag('js', new Date());
    // Sign-in links carry codes in the address: send only the path and the campaign (utm_...) tags.
    const params = new URLSearchParams(location.search);
    [...params.keys()].forEach(k => { if (!k.startsWith('utm_')) params.delete(k); });
    const query = params.toString();
    window.gtag('config', GA_ID, {
      page_location: location.origin + location.pathname + (query ? '?' + query : ''),
      page_referrer: document.referrer.split(/[?#]/)[0],
      allow_google_signals: false,
      allow_ad_personalization_signals: false,
      cookie_expires: 395 * 24 * 3600 // 13 months
    });
    const script = document.createElement('script');
    script.async = true;
    script.src = 'https://www.googletagmanager.com/gtag/js?id=' + GA_ID;
    document.head.appendChild(script);
  }

  function stop() {
    window['ga-disable-' + GA_ID] = true;
    const domains = ['', '; domain=' + location.hostname, '; domain=.' + location.hostname.replace(/^www\./, '')];
    document.cookie.split(';').map(c => c.split('=')[0].trim()).filter(name => /^_ga(_|$)/.test(name)).forEach(name => {
      domains.forEach(d => { document.cookie = name + '=; path=/; max-age=0' + d; });
    });
  }

  let notice = null;
  function draw() {
    if (!notice) return;
    const t = TEXT[document.documentElement.lang === 'en' ? 'en' : 'es'];
    notice.setAttribute('aria-label', t.label);
    notice.querySelector('span').textContent = t.body;
    const link = notice.querySelector('a');
    link.textContent = t.more;
    link.href = t.href;
    notice.querySelector('[data-choice="no"]').textContent = t.no;
    notice.querySelector('[data-choice="yes"]').textContent = t.yes;
  }
  function decide(value) {
    choice = value;
    try { localStorage.setItem(KEY, JSON.stringify({ v: value, t: Date.now() })); } catch (e) {}
    notice.remove();
    notice = null;
    if (value === 'yes') start(); else stop();
  }
  function ask() {
    if (notice) return;
    if (!document.getElementById('cookie-notice-style')) {
      const style = document.createElement('style');
      style.id = 'cookie-notice-style';
      style.textContent = `
        .cookie-notice { position: fixed; left: 12px; right: 12px; bottom: 12px; z-index: 900; max-width: 560px; margin: 0 auto;
          background: #fff; color: #2d3748; border: 1px solid #e9d5ff; border-radius: 14px; padding: 14px 16px;
          box-shadow: 0 10px 30px rgba(26, 35, 50, 0.3); font-size: 0.9rem; line-height: 1.45; }
        .cookie-notice p { margin: 0 0 10px; }
        .cookie-notice a { color: #2c7a7d; }
        .cookie-notice div { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
        .cookie-notice button { min-height: 44px; border: none; border-radius: 8px; background: #1a2332; color: #fff;
          font: inherit; font-weight: 700; cursor: pointer; }
        .cookie-notice button:hover { background: #2d3748; }`;
      document.head.appendChild(style);
    }
    notice = document.createElement('section');
    notice.className = 'cookie-notice';
    // Both buttons look the same on purpose: rejecting must be as easy as accepting.
    notice.innerHTML = '<p><span></span> <a></a></p><div><button type="button" data-choice="no"></button><button type="button" data-choice="yes"></button></div>';
    notice.querySelectorAll('button').forEach(b => b.addEventListener('click', () => decide(b.dataset.choice)));
    draw();
    document.body.appendChild(notice);
  }

  settingsLinks().forEach(el => el.addEventListener('click', e => { e.preventDefault(); ask(); }));
  // The main page changes language without reloading.
  new MutationObserver(draw).observe(document.documentElement, { attributes: true, attributeFilter: ['lang'] });
  if (choice === 'yes') start(); else if (!choice) ask();
})();
