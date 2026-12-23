import { readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { defineConfig } from 'astro/config';
import { build } from 'vite';

/**
 * Puts all scripts into the page. Each component has its own, and they share a few modules: a dozen files of
 * less than a kilobyte that would take two rounds of requests.
 */
const inlineScripts = {
  name: 'inline-scripts',
  hooks: {
    'astro:build:done': async ({ dir }) => {
      const page = new URL('index.html', dir);
      const html = await readFile(page, 'utf8');
      const tag = /<script type="module" src="([^"]+)"><\/script>/g;
      const files = [...html.matchAll(tag)].map(([, src]) => fileURLToPath(new URL(`.${src}`, dir)));
      const result = await build({
        configFile: false,
        logLevel: 'warn',
        plugins: [{
          name: 'page-scripts',
          resolveId: (id) => (id === 'page-scripts' ? id : undefined),
          load: (id) => (id === 'page-scripts' ? files.map((file) => `import ${JSON.stringify(file)};`).join('\n') : undefined),
        }],
        build: { write: false, target: 'esnext', modulePreload: false, rolldownOptions: { input: 'page-scripts' } },
      });
      const code = result.output[0].code.trim().replaceAll('</script', '<\\/script');
      await writeFile(page, html.replace(tag, '').replace('</body>', () => `<script type="module">${code}</script></body>`));
      const assets = new URL('_astro/', dir);
      for (const file of await readdir(assets)) if (file.endsWith('.js')) await rm(new URL(file, assets));
    },
  },
};

/** Where the page is published, such as `https://example.com`. Search engines and link previews need full addresses. */
const site = process.env.SITE_URL || undefined;
if (!site && process.argv.includes('build')) {
  console.warn('SITE_URL is not set: the build has no canonical address, preview image or sitemap entries.');
}

export default defineConfig({
  site,
  devToolbar: { enabled: false },
  build: { inlineStylesheets: 'always' },
  integrations: [inlineScripts],
});
