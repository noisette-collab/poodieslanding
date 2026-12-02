# Poodies landing page

Single-page waitlist site for Poodies (ES/EN). Plain HTML, no build step.

## Waitlist
Signups are saved to the `waitlist` table in the **poodies** Supabase project
(`mvxpbhtvnjamnortkbec`, eu-west-1). The page uses the publishable key, which can
only insert rows; reading the list requires the Supabase dashboard
(Table Editor → `waitlist`) or a service key. Emails are unique (case-insensitive).

Export the list: Supabase dashboard → Table Editor → `waitlist` → Export to CSV.

## Going live (GitHub Pages)
1. Repo **Settings → Pages**.
2. Source: **Deploy from a branch**, branch `main`, folder `/ (root)`. Save.
3. After a minute the site is at https://noisette-collab.github.io/poodieslanding/

If you later use a custom domain, update the `canonical`, `og:url`, `og:image`
and `twitter:image` URLs in `index.html` to match.

## Language
The page picks Spanish for Spanish/Catalan/Galician/Basque browsers and English
otherwise. Force one with `?lang=es` or `?lang=en`; the ES/EN buttons remember the choice.
