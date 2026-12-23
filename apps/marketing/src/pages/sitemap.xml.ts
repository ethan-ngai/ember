import type { APIRoute } from 'astro';

/** Every page that should be found. */
const PAGES = ['/'];

export const GET: APIRoute = ({ site }) => {
  const urls = site ? PAGES.map((page) => `<url><loc>${new URL(page, site)}</loc></url>`) : [];
  return new Response(
    `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${urls.join('')}</urlset>\n`,
    { headers: { 'Content-Type': 'application/xml' } },
  );
};
