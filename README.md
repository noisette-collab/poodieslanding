# Poodies landing page

Single-page site for Poodies (ES/EN). Plain HTML, no build step; a small worker (`src/worker.js`) serves `/en`.

## Under construction mode
While `window.POODIES_CONSTRUCTION = true` (top of `public/index.html`, in `<head>`), everyone sees an
"Estamos en obras / We're under construction" cover. Admins (`public.admins`) tap "Acceso del equipo", sign in
and see the full site; other accounts keep seeing the cover. `/admin` works as always. Set it to `false` to open the site.
Note: it is a cover in the browser, not a lock: the page's code and the public Supabase data are still downloadable.

## Waitlist
Signups are saved to the `waitlist` table in the **poodies** Supabase project
(`mvxpbhtvnjamnortkbec`, eu-west-1). The page uses the publishable key, which can
only insert rows; reading the list requires the Supabase dashboard
(Table Editor → `waitlist`) or a service key. Emails are unique (case-insensitive).

Export the list: Supabase dashboard → Table Editor → `waitlist` → Export to CSV.

## Deploying (Cloudflare Workers)
The repo is connected to Cloudflare Workers Builds. Every push to `main` deploys
the `public/` folder as a static site, configured in `wrangler.jsonc`.
Test locally with `npx wrangler dev`.

Put every file the site serves in `public/`. The share image is served from
`https://poodies.app/assets/og-image.png`.

## Search engines (SEO)
- `public/robots.txt` lets everything be crawled except the admin panel and points to `public/sitemap.xml`.
- The Spanish page is `https://poodies.app/` and the English one `https://poodies.app/en`; both are in
  the sitemap with `hreflang` links, and the page sets its canonical URL, title and description per language.
- Crawlers (user agent containing "bot", "crawl", "spider"...) always get Spanish at `/`, since they browse in English.
- Structured data (schema.org Organization, WebSite and WebApplication) is in a JSON-LD block in `<head>`.
- When you change the page, update `<lastmod>` in the sitemap.

## Language
The page picks Spanish for Spanish/Catalan/Galician/Basque browsers and English
otherwise. `https://poodies.app/en` is always English (built by `src/worker.js` on Cloudflare and `scripts/build-pages.mjs` on GitHub Pages, both with `src/english-page.mjs`, so the HTML itself is in English before any JavaScript runs). Force one with `?lang=es` or `?lang=en`; the ES/EN buttons remember the choice.

Every text must exist in both languages: the Spanish page should have no English words and the English page
no Spanish ones (it matters for SEO). Texts written in JavaScript go in both `es` and `en` of the `TEXT`,
`AUTH_TEXT` or `MAP_TEXT` dictionaries in `public/index.html`. Texts written once in the HTML for both languages
(header, sign-in window, map) are in Spanish there; add their English to `src/english-page.mjs`.
`node scripts/build-pages.mjs` fails if a Spanish text listed there is no longer in the page.

## User accounts
People log in with email and password (Supabase Auth, "Confirm email" off; the first login creates the account). The first time, they fill in name,
age and city, saved in the `profiles` table (each person can only see their own row; admins
see everything in the dashboard). Only signed-in people with a profile can rate bathrooms,
one rating per person and bathroom; ratings stay `pending` until the team approves them.
The schema is in `supabase/migrations/`. In Supabase → Authentication → URL Configuration,
the Site URL must be `https://poodies.app` and the redirect list must include the preview domains.

## Rating without an account, Google login and levels
- **Guests** can rate a bathroom or add a place with just a first name. It goes through the Supabase functions
  `guest_rate` and `guest_add_place` (pending review like any rating). Anti-spam: a device id kept in localStorage
  plus a hash of the IP (table `guest_actions`, not readable through the API): one rating per bathroom and device
  every 30 days (3 per IP), at most 3 actions in 10 minutes / 15 a day per device and 10 / 40 per IP, 3 new places a day.
  Signed-in people are limited to 5 ratings in 10 minutes and 30 a day.
- **Weight:** in `bathrooms_map.avg_score` a signed-in rating counts double a guest one. The card shows who rated
  lately (first name, ✓ for accounts, level) and the date of the latest rating.
- **Google login** ("Continuar con Google") shows only when Google is enabled in Supabase → Authentication → Providers.
- **Levels** (signed-in only; `public.poodies_level`): 🧻 Rollito Novato from the 1st approved rating, 🚽 Cazador de Tronos
  at 5 ratings or 100 views, 🍷 Sumiller de Porcelana at 20 or 1,000, 🕵️ Inspector Poodies at 50 or 10,000. Views = other
  devices opening the card of a bathroom you rated (one per device and day, table `bathroom_views`).
- **Admins** publish straight away: their new places and ratings are approved on insert.

## Adding new places
Signed-in people can add a bar or restaurant with "＋ Añadir un local" (or the `#anadir` link). They pick
the place from OpenStreetMap (search by name with Photon, or tap the map), so the name and address come
from the map data, and then rate it. The new row in `bathrooms` has `status = 'pending'` (hidden from the
public map, `published` follows `status`), and its rating is pending too. An admin approves both; after that
everyone can rate it. The person who added it sees it on the map as a grey ⏳ pin until then.
