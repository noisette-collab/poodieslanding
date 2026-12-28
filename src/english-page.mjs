// Turns public/index.html (Spanish) into the English page served at /en, so search engines and link
// previews get English in the HTML itself, before any JavaScript runs. Used by src/worker.js (Cloudflare)
// and scripts/build-pages.mjs (GitHub Pages).
//
// The parts of the page that are written once for both languages (header, sign-in window, map) are
// translated here with exact text swaps; the page's JavaScript translates them too once it runs.
// When you change one of these Spanish texts in index.html, change it here as well:
// `node scripts/build-pages.mjs` fails and names the text it could not find.

export const EN = {
  title: 'Poodies | Clean bathrooms wherever you go',
  description: 'Find clean bathrooms and toilets near you. On Poodies the community rates how clean the restrooms of bars, restaurants and venues are, so you know where to go.',
  ogTitle: 'Poodies · Clean bathrooms wherever you go',
  ogDescription: 'The community that rates and shares clean bathrooms in bars, restaurants and venues.',
  twitterDescription: 'The community that rates and shares clean bathrooms.',
  url: 'https://poodies.app/en'
};

// [Spanish, English, how many times it appears]
const SWAPS = [
  // <head>
  ['<html lang="es"', '<html lang="en"', 1],
  ['<meta property="og:image:alt" content="Logotipo de Poodies" />', '<meta property="og:image:alt" content="Poodies logo" />', 1],
  ['"alternateName": "Poodies, baños limpios allá donde vayas"', '"alternateName": "Poodies, clean bathrooms wherever you go"', 1],
  ['"description": "Mapa de baños y lavabos de bares, restaurantes y locales con la limpieza valorada por la comunidad."',
    '"description": "Map of the bathrooms and toilets of bars, restaurants and venues, with their cleanliness rated by the community."', 1],
  // Header
  ['data-auth-i18n="login">Entrar<', 'data-auth-i18n="login">Log in<', 1],
  ['>Mis valoraciones<', '>My ratings<', 2],
  ['data-auth-i18n="logout">Salir<', 'data-auth-i18n="logout">Log out<', 2], // header + Hola menu
  ['data-auth-i18n="myVenue">Mi local<', 'data-auth-i18n="myVenue">My place<', 2], // Hola menu + header
  ['data-auth-i18n="myProfile">Mi perfil<', 'data-auth-i18n="myProfile">My profile<', 1],
  // Sign-in window and "Mis valoraciones" window
  ['aria-label="Cerrar"', 'aria-label="Close"', 3],
  ['>Entra en Poodies<', '>Log in to Poodies<', 1],
  ['>Con tu correo electrónico y tu contraseña.<', '>With your email and password.<', 1],
  ['data-auth-i18n="google">Continuar con Google<', 'data-auth-i18n="google">Continue with Google<', 1],
  ['data-auth-i18n="orEmail">o con tu correo<', 'data-auth-i18n="orEmail">or with your email<', 1],
  ['>Correo electrónico<', '>Email<', 2],
  ['>Contraseña<', '>Password<', 1],
  ['aria-label="Mostrar contraseña"', 'aria-label="Show password"', 2],
  ['>Recordarme en este dispositivo<', '>Remember me on this device<', 1],
  ['data-auth-i18n="enter">Entrar<', 'data-auth-i18n="enter">Log in<', 1],
  ['>¿Has olvidado tu contraseña?<', '>Forgot your password?<', 1],
  ['>¿Nuevo en Poodies?<', '>New to Poodies?<', 1],
  ['>Crea tu cuenta<', '>Create your account<', 1],
  ['>Recupera tu contraseña<', '>Reset your password<', 1],
  ['>Pon tu correo electrónico y te enviamos un enlace para elegir una contraseña nueva.<', ">Enter your email and we'll send you a link to choose a new password.<", 1],
  ['>Envíame el enlace<', '>Send me the link<', 1],
  ['>Volver a iniciar sesión<', '>Back to login<', 1],
  ['>Elige una contraseña nueva<', '>Choose a new password<', 1],
  ['>Mínimo 6 caracteres.<', '>At least 6 characters.<', 1],
  ['>Contraseña nueva<', '>New password<', 1],
  ['>Guardar contraseña<', '>Save password<', 1],
  ['>Volver a mi perfil<', '>Back to my profile<', 1],
  ['>Mira tu correo<', '>Check your email<', 1],
  ['>Usar otro correo<', '>Use another email<', 1],
  ['>Cuéntanos un poco de ti<', '>Tell us a bit about you<', 1],
  ['>Solo lo necesario para que puedas puntuar baños.<', '>Just what we need so you can rate bathrooms.<', 1],
  ['>Nombre<', '>Name<', 1],
  ['>Edad<', '>Age<', 1],
  ['>Ciudad<', '>City<', 1],
  ['>Guardar<', '>Save<', 1],
  ['>Cambiar contraseña<', '>Change password<', 1],
  // Map
  ['>Baños cerca de ti<', '>Bathrooms near you<', 1],
  ['>Mira la nota media de los baños que vamos publicando y valora los que conozcas.<', '>See the average score of the bathrooms we publish, and rate the ones you know.<', 1],
  ['placeholder="Busca un lugar" aria-label="Busca un lugar"', 'placeholder="Search for a place" aria-label="Search for a place"', 1],
  ['aria-label="Borrar"', 'aria-label="Clear"', 1],
  ['>📍 Usar mi ubicación<', '>📍 Use my location<', 1],
  ['aria-label="Mapa de baños"', 'aria-label="Bathroom map"', 1],
  // Footer
  ['>Próximamente · Global · <', '>Coming soon · Global · <', 1]
];

const count = (s, part) => s.split(part).length - 1;
const replaceTag = (html, re, to, missing) => {
  if (!re.test(html)) { missing.push(String(re)); return html; }
  return html.replace(re, to);
};

// Returns { html, missing }: `missing` lists the texts that were not found as expected (the page changed).
export function toEnglish(html) {
  const missing = [];
  for (const [es, en, times] of SWAPS) {
    const n = count(html, es);
    if (n !== times) { missing.push(`${es} (found ${n}, expected ${times})`); if (!n) continue; }
    html = html.split(es).join(en);
  }
  const attr = (tag, key, value) => {
    html = replaceTag(html, new RegExp(`(<${tag}\\b[^>]*${key}[^>]*\\b(?:content|href)=")[^"]*(")`), `$1${value}$2`, missing);
  };
  html = replaceTag(html, /<title>[^<]*<\/title>/, `<title>${EN.title}</title>`, missing);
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
  // The Spanish tagline comes first in the page, so once both are h1 the first one goes back to h2.
  html = replaceTag(html, /<h2 class="tagline">([^<]*)<\/h2>/, '<h1 class="tagline">$1</h1>', missing);
  html = replaceTag(html, /<h1 class="tagline">([^<]*)<\/h1>/, '<h2 class="tagline">$1</h2>', missing);
  return { html, missing };
}
