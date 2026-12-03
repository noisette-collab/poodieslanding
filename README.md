# Poodies landing page

Single-page site for Poodies (ES/EN). Plain HTML, no build step.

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

Put every file the site serves in `public/`. The share image is referenced by its
raw GitHub URL so link previews work on any domain; if you add a custom domain you
can point `og:image` and `twitter:image` at it instead.

## Language
The page picks Spanish for Spanish/Catalan/Galician/Basque browsers and English
otherwise. Force one with `?lang=es` or `?lang=en`; the ES/EN buttons remember the choice.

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
