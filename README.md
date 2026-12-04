# Poodies landing page

Single-page site for Poodies (ES/EN). Plain HTML, no build step; a small worker (`src/worker.js`) serves `/en`.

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
otherwise. `https://poodies.app/en` is always English (built by `src/worker.js` with English tags in the HTML). Force one with `?lang=es` or `?lang=en`; the ES/EN buttons remember the choice.

## User accounts
People log in with email and password (Supabase Auth, "Confirm email" off; the first login creates the account). The first time, they fill in name,
age and city, saved in the `profiles` table (each person can only see their own row; admins
see everything in the dashboard). Only signed-in people with a profile can rate bathrooms,
one rating per person and bathroom; ratings stay `pending` until the team approves them.
The schema is in `supabase/migrations/`. In Supabase → Authentication → URL Configuration,
the Site URL must be `https://poodies.app` and the redirect list must include the preview domains.

## Adding new places
Signed-in people can add a bar or restaurant with "＋ Añadir un local" (or the `#anadir` link). They pick
the place from OpenStreetMap (search by name with Photon, or tap the map), so the name and address come
from the map data, and then rate it. The new row in `bathrooms` has `status = 'pending'` (hidden from the
public map, `published` follows `status`), and its rating is pending too. An admin approves both; after that
everyone can rate it. The person who added it sees it on the map as a grey ⏳ pin until then.
