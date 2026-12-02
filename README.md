# Poodies landing page

Single-page waitlist site for Poodies (ES/EN). Plain HTML, no build step.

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
