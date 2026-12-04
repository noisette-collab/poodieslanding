// Serves the static site from public/. The only page built here is /en: the same index.html with the
// English title, description, share tags and headings in the HTML itself, so search engines and link
// previews see English without running JavaScript.
const EN = {
  title: 'Poodies | Clean bathrooms wherever you go',
  description: 'Find clean bathrooms and toilets near you. On Poodies the community rates how clean the restrooms of bars, restaurants and venues are, so you know where to go.',
  ogTitle: 'Poodies · Clean bathrooms wherever you go',
  ogDescription: 'The community that rates and shares clean bathrooms in bars, restaurants and venues.',
  twitterDescription: 'The community that rates and shares clean bathrooms.',
  url: 'https://poodies.app/en'
};

const setAttr = (name, value) => ({ element(el) { el.setAttribute(name, value); } });

async function englishPage(request, env) {
  const page = await env.ASSETS.fetch(new Request(new URL('/', request.url), request));
  if (!page.ok) return page;
  const rewritten = new HTMLRewriter()
    .on('html', setAttr('lang', 'en'))
    .on('title', { element(el) { el.setInnerContent(EN.title); } })
    .on('meta[name="description"]', setAttr('content', EN.description))
    .on('link[rel="canonical"]', setAttr('href', EN.url))
    .on('meta[property="og:url"]', setAttr('content', EN.url))
    .on('meta[property="og:title"]', setAttr('content', EN.ogTitle))
    .on('meta[property="og:description"]', setAttr('content', EN.ogDescription))
    .on('meta[property="og:locale"]', setAttr('content', 'en_US'))
    .on('meta[property="og:locale:alternate"]', setAttr('content', 'es_ES'))
    .on('meta[name="twitter:title"]', setAttr('content', EN.ogTitle))
    .on('meta[name="twitter:description"]', setAttr('content', EN.twitterDescription))
    // Show the English blocks and hide the Spanish ones; the English tagline becomes the page's h1.
    .on('.lang.lang-es', { element(el) { el.setAttribute('class', el.getAttribute('class') + ' hidden'); } })
    .on('.lang.lang-en', { element(el) { el.setAttribute('class', el.getAttribute('class').replace(/\s*\bhidden\b/, '')); } })
    .on('.lang-es h1.tagline', { element(el) { el.tagName = 'h2'; } })
    .on('.lang-en h2.tagline', { element(el) { el.tagName = 'h1'; } })
    .transform(page);
  const headers = new Headers(rewritten.headers);
  headers.set('Cache-Control', 'no-cache');
  headers.set('Content-Language', 'en');
  return new Response(rewritten.body, { status: 200, headers });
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
