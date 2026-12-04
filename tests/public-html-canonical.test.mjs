import assert from 'node:assert/strict';
import { resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';

const project = resolve(fileURLToPath(new URL('..', import.meta.url)));
const bundle = await build({
  entryPoints: [resolve(project, 'src/lib/public-html-canonical.ts')],
  bundle: true, format: 'esm', platform: 'node', write: false,
});
const { getPublicHtmlCanonical } = await import(`data:text/javascript;base64,${Buffer.from(bundle.outputFiles[0].text).toString('base64')}`);
const canonical = (path, status = 200, type = 'text/html; charset=utf-8', method = 'GET') =>
  getPublicHtmlCanonical(new Request('https://bellza.pt' + path, { method }), new Response(null, { status, headers: { 'Content-Type': type } }));

test('canonical uses the public content URL without campaign query strings or trailing slashes', () => {
  assert.equal(canonical('/?utm_source=fixture'), 'https://bellza.pt/');
  assert.equal(canonical('/blog/'), 'https://bellza.pt/blog');
  assert.equal(canonical('/blog/artigo-sintetico?utm_source=fixture'), 'https://bellza.pt/blog/artigo-sintetico');
  assert.equal(canonical('/s/ESTUDIO-SINTETICO'), 'https://bellza.pt/s/estudio-sintetico');
  assert.equal(canonical('/contacto', 200, 'text/html', 'HEAD'), 'https://bellza.pt/contacto');
  for (const path of ['/software-saloes-beleza', '/software-barbearias', '/software-estetica']) {
    assert.equal(canonical(path + '?utm_source=fixture'), 'https://bellza.pt' + path);
    assert.equal(canonical(path, 404), null);
  }
});

test('non-content and intentionally unindexed pages have no canonical HTTP hint', () => {
  for (const path of ['/s/bellza-qa-b', '/s/bellza-studio-demo', '/admin', '/login', '/signup', '/auth/callback', '/rss.xml', '/sitemap.xml']) {
    assert.equal(canonical(path), null, path);
  }
  assert.equal(canonical('/blog/artigo-ausente', 404), null);
  assert.equal(canonical('/s/estudio-ausente', 404), null);
  assert.equal(canonical('/', 500), null);
  assert.equal(canonical('/', 200, 'application/json'), null);
  assert.equal(canonical('/', 200, 'text/html', 'POST'), null);
});
