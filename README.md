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
- The slogan visitors see (the two `.tagline` lines in `public/index.html`, ES and EN) is separate from the page title and description, which keep the words people search for.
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
- **After rating** (`afterRate` in `public/index.html`): guests see "Regístrate y sube de nivel…" with a button that opens the
  sign-up window, and everyone sees a share button. It shares a link to that bathroom's card (`https://poodies.app/#bano-12`),
  the same as the "Compartir" button at the top of every card, or the home page after adding a new place, which is not public yet. The person's own scores are never in the shared text.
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

## Airports, stations, shopping centres and hospitals: which toilet
Airports, train, bus, metro or ferry stations, shopping centres and hospitals have many toilets, so each toilet is its own row in `bathrooms`, with its own score.
The form asks which one it is (terminal, floor, nearest gate or platform; `toilet_spot`) and lists the toilets of that place already on
Poodies, so people rate the existing one instead of describing it again. Supabase refuses the place or the rating without it (error PD003)
and the same toilet written twice (23505). What counts as one of these places is in `needs_toilet_spot()` in Supabase and `spotKind()` in
`public/index.html`: keep them the same. When approving on `/admin`, check that the new toilet isn't an existing one in other words.

## Baby changer and wheelchair shortcuts
The two buttons under "Añade tu opinión" ask for the location and leave on the map and the list only the bathrooms with a
baby changing table or wheelchair access, closest first. A bathroom counts when at least half of the people who answered that
question said yes and, from 5 answers on, only while at most 10% say no (`saysYes` in `public/index.html`, the same rule that puts it under the 😊 or the 😞 on its card).

## Legal (ratings, privacy, reports)
Applied in `supabase/migrations/20261214100000_review_legal_compliance.sql`. Not formal legal advice: have a lawyer review the texts.
- **Pages:** `/legal` (aviso legal, condiciones, privacidad, cookies) and `/valoraciones` ("Cómo funcionan las valoraciones"),
  with English versions at `/en/legal` and `/en/reviews` (`public/en/`). Linked from the footer, the profile form and the rating form.
  Responsible person: Alvar Nocete (non-profit personal project, so no NIF or address).
- **Analytics:** `public/assets/analytics.js` shows the cookie notice and loads Google Analytics 4 only after "Aceptar", and only on
  poodies.app (not on previews or `/admin`). The measurement ID is `GA_ID` in that file. If you add another tool or cookie, update
  section 4 of `/legal` and `/en/legal`.
- **Visit in the last 30 days** (Ley 10/2025): new ratings carry `visited_on` and `honest_declaration` (a checkbox); Supabase
  rejects new ratings without them (error PD001 / PD002). Edits keep the original date.
- **"✓ Con cuenta"** (not "Verificado"): an account does not mean the visit was checked (art. 27.7 LCD). The card links to `/valoraciones`,
  which says we can't guarantee visits and how ratings are checked (art. 20.4 TRLGDCU).
- **Public comments:** comments written from 2026-12-14 (`comment_public = true`) are shown on the card once the rating is approved.
  Older ones were written as private and stay private unless the author edits the rating. Admins can hide a comment on `/admin`.
- **Reports** (DSA art. 16): "⚑ Denunciar contenido" on each card → table `content_reports`, tab "Denuncias" on `/admin`. Close each one
  as "Retirado" or "Se mantiene" and email the person (button "✉️ Escribir").
- **Establishment replies:** "🏪 ¿Es tu local? Responde" → table `establishment_replies`, tab "Respuestas de locales" on `/admin`.
  Check the person is from the place before approving; the latest approved reply shows on the card.
- **Accounts for places** (`/locales`, ES/EN in one page, migration `20261228170000_establishment_accounts.sql`): a bar logs in with a normal
  account (no profile needed) and asks to manage its place → table `establishment_claims`, tab "Locales por confirmar" on `/admin`. Call the
  place's public phone before confirming: emails aren't verified. Once confirmed it sees its published ratings and replies to each one
  (`establishment_replies.rating_id`) or in general; replies still need approval in "Respuestas de locales" and show under the rating.
- **Rejection reason** (DSA art. 17): when rejecting a rating, admins can write a reason; the author sees it in "Mis valoraciones".
- **Minimum age 14** (LOPDGDD art. 7) for new and edited profiles.
