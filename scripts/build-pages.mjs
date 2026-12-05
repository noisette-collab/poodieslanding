// Builds the site for GitHub Pages into _site/: a copy of public/ plus en/index.html, the English page
// that src/worker.js builds on Cloudflare (English title, description, share tags and headings in the HTML).
// GitHub Pages is used so poodies.app isn't on the shared Cloudflare addresses that Spanish operators
// block during LaLiga matches.
import { cpSync, readFileSync, writeFileSync, mkdirSync, rmSync } from 'node:fs';

const OUT = '_site';
rmSync(OUT, { recursive: true, force: true });
cpSync('public', OUT, { recursive: true });
rmSync(`${OUT}/_headers`, { force: true }); // Cloudflare-only file
writeFileSync(`${OUT}/CNAME`, 'poodies.app\n');
writeFileSync(`${OUT}/.nojekyll`, '');

const EN = {
  title: 'Poodies | Clean bathrooms wherever you go',
  description: 'Find clean bathrooms and toilets near you. On Poodies the community rates how clean the restrooms of bars, restaurants and venues are, so you know where to go.',
  ogTitle: 'Poodies · Clean bathrooms wherever you go',
  ogDescription: 'The community that rates and shares clean bathrooms in bars, restaurants and venues.',
  twitterDescription: 'The community that rates and shares clean bathrooms.',
  url: 'https://poodies.app/en'
};

let html = readFileSync('public/index.html', 'utf8');
const must = (re, to) => {
  if (!re.test(html)) throw new Error('build-pages: pattern not found: ' + re);
  html = html.replace(re, to);
};
const attr = (tag, key, value) => must(new RegExp(`(<${tag}\\b[^>]*${key}[^>]*\\b(?:content|href)=")[^"]*(")`), `$1${value}$2`);

must(/<html lang="es"/, '<html lang="en"');
must(/<title>[^<]*<\/title>/, `<title>${EN.title}</title>`);
attr('meta', 'name="description"', EN.description);
attr('link', 'rel="canonical"', EN.url);
attr('meta', 'property="og:url"', EN.url);
attr('meta', 'property="og:title"', EN.ogTitle);
attr('meta', 'property="og:description"', EN.ogDescription);
attr('meta', 'property="og:locale"', 'en_US');
attr('meta', 'property="og:locale:alternate"', 'es_ES');
attr('meta', 'name="twitter:title"', EN.ogTitle);
attr('meta', 'name="twitter:description"', EN.twitterDescription);
// Show the English blocks and hide the Spanish ones; the English tagline becomes the page's h1.
html = html.replace(/class="lang lang-es"/g, 'class="lang lang-es hidden"');
html = html.replace(/class="lang lang-en hidden"/g, 'class="lang lang-en"');
must(/<h1 class="tagline">([^<]*)<\/h1>/, '<h2 class="tagline">$1</h2>');
must(/<h2 class="tagline">(Clean bathrooms[^<]*)<\/h2>/, '<h1 class="tagline">$1</h1>');

// GitHub Pages serves this page at /en/, so relative paths (vendor/, assets/, logos) must start at the root.
html = html.replace(/\b(src|href)="(?=vendor\/|assets\/|poodies-logo)/g, '$1="/');

mkdirSync(`${OUT}/en`, { recursive: true });
writeFileSync(`${OUT}/en/index.html`, html);
console.log('Built _site/ for GitHub Pages');
