// Builds the site for GitHub Pages into _site/: a copy of public/ plus en/index.html, the English page
// that src/worker.js builds on Cloudflare (English title, description, share tags and texts in the HTML,
// from src/english-page.mjs).
// GitHub Pages is used so poodies.app isn't on the shared Cloudflare addresses that Spanish operators
// block during LaLiga matches.
import { cpSync, readFileSync, writeFileSync, mkdirSync, rmSync } from 'node:fs';
import { toEnglish } from '../src/english-page.mjs';

const OUT = '_site';
rmSync(OUT, { recursive: true, force: true });
cpSync('public', OUT, { recursive: true });
rmSync(`${OUT}/_headers`, { force: true }); // Cloudflare-only file
writeFileSync(`${OUT}/CNAME`, 'poodies.app\n');
writeFileSync(`${OUT}/.nojekyll`, '');

const { html: english, missing } = toEnglish(readFileSync('public/index.html', 'utf8'));
if (missing.length) {
  throw new Error('build-pages: these texts of index.html were not found, update src/english-page.mjs:\n  ' + missing.join('\n  '));
}
let html = english;

// GitHub Pages serves this page at /en/, so relative paths (vendor/, assets/, logos) must start at the root.
html = html.replace(/\b(src|href)="(?=vendor\/|assets\/|poodies-logo)/g, '$1="/');

mkdirSync(`${OUT}/en`, { recursive: true });
writeFileSync(`${OUT}/en/index.html`, html);
console.log('Built _site/ for GitHub Pages');
