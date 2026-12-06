// Serves the static site from public/. The only page built here is /en: the same index.html with the
// English title, description, share tags, headings and texts in the HTML itself (see src/english-page.mjs),
// so search engines and link previews see English without running JavaScript.
import { toEnglish } from './english-page.mjs';

async function englishPage(request, env) {
  const page = await env.ASSETS.fetch(new Request(new URL('/', request.url), request));
  if (!page.ok) return page;
  const { html, missing } = toEnglish(await page.text());
  if (missing.length) console.warn('English page: texts not found', missing);
  const headers = new Headers(page.headers);
  headers.delete('Content-Length');
  headers.delete('ETag');
  headers.set('Content-Type', 'text/html; charset=utf-8');
  headers.set('Cache-Control', 'no-cache');
  headers.set('Content-Language', 'en');
  return new Response(html, { status: 200, headers });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === '/en/' || url.pathname === '/en/index.html') {
      return Response.redirect(new URL('/en' + url.search + url.hash, url).toString(), 301);
    }
    if (url.pathname === '/en') return englishPage(request, env);
    return env.ASSETS.fetch(request);
  }
};
