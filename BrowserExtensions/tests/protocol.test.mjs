// Node tests for the shared message builders. Run: node --test BrowserExtensions/tests/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const require = createRequire(import.meta.url);
const P = require('../shared/protocol.js');
const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const ctx = { browser: 'chrome', extensionVersion: '1.0.0' };

test('envelope fields and request ids', () => {
  const a = P.ping(ctx);
  const b = P.ping(ctx);
  assert.equal(a.v, 1);
  assert.equal(a.type, 'ping');
  assert.equal(a.browser, 'chrome');
  assert.match(a.requestId, /^[A-Za-z0-9._:-]{1,64}$/);
  assert.notEqual(a.requestId, b.requestId);
});

test('download message keeps only allow-listed headers and valid fields', () => {
  const msg = P.download(ctx, {
    url: 'https://h.test/a.zip',
    referrer: 'about:blank',
    pageURL: 'https://h.test/',
    filename: 'a.zip',
    mimeType: 'Application/ZIP; charset=binary',
    fileSize: 12,
    headers: { 'user-agent': 'UA', Authorization: 'Bearer x', Cookie: 'a=b', Referer: 'https://h.test/', 'X-Evil': '1', 'Accept-Language': 'en\r\nX: y' },
    cookies: null,
    explicit: true,
  });
  assert.equal(msg.type, 'download');
  assert.equal(msg.referrer, null);
  assert.equal(msg.mimeType, 'application/zip');
  assert.deepEqual(msg.headers, { 'User-Agent': 'UA', Referer: 'https://h.test/' });
  assert.equal(msg.explicit, true);
  assert.equal(msg.incognito, false);
  assert.equal(P.download(ctx, { url: 'blob:https://h.test/1' }), null);
  assert.equal(P.download(ctx, { url: 'javascript:alert(1)' }), null);
});

test('cookie header is bounded to 8 KiB and skips malformed cookies', () => {
  assert.equal(P.cookieHeader([{ name: 'a', value: '1' }, { name: 'b', value: '2' }]), 'a=1; b=2');
  assert.equal(P.cookieHeader([{ name: 'bad;name', value: '1' }, { name: 'c', value: 'x\ny' }]), null);
  assert.equal(P.cookieHeader([{ name: 'big', value: 'x'.repeat(9000) }]), null);
  assert.equal(P.cookieHeader([]), null);
});

test('batch and media builders validate and bound their lists', () => {
  const batch = P.downloadBatch(ctx, { urls: ['https://h.test/a', 'mailto:x', 'http://h.test/b'], referrer: 'https://h.test/' });
  assert.deepEqual(batch.urls, ['https://h.test/a', 'http://h.test/b']);
  assert.equal(P.downloadBatch(ctx, { urls: ['data:x'] }), null);
  const media = P.media(ctx, { pageTitle: 'T\u0000itle', candidates: [{ url: 'https://h.test/v.m3u8', mime: 'application/x-mpegURL', size: 5 }, { url: 'blob:x' }] });
  assert.equal(media.candidates.length, 1);
  assert.equal(media.candidates[0].mime, 'application/x-mpegurl');
  assert.equal(media.pageTitle, 'Title');
});

test('response recognition', () => {
  assert.equal(P.isAccepted({ v: 1, type: 'accepted', downloadIDs: [] }), true);
  assert.equal(P.isAccepted({ v: 1, type: 'rejected', reason: 'excluded' }), false);
  assert.equal(P.isResponse({ v: 2, type: 'accepted' }), false);
  assert.equal(P.isResponse(null), false);
});

test('manifests parse and declare the expected identities', () => {
  const chrome = JSON.parse(readFileSync(join(root, 'chrome/manifest.json'), 'utf8'));
  const firefox = JSON.parse(readFileSync(join(root, 'firefox/manifest.json'), 'utf8'));
  const safari = JSON.parse(readFileSync(join(root, 'safari/manifest.json'), 'utf8'));
  for (const m of [chrome, firefox, safari]) assert.equal(m.manifest_version, 3);
  assert.ok(chrome.key && chrome.key.length > 300);
  assert.equal(chrome.background.service_worker, 'background.js');
  assert.deepEqual(chrome.optional_permissions, ['cookies']);
  assert.equal(firefox.browser_specific_settings.gecko.id, 'nexus-download-manager@nexusdm.app');
  assert.equal(firefox.browser_specific_settings.gecko.strict_min_version, '128.0');
  assert.ok(Array.isArray(firefox.background.scripts));
  assert.equal(safari.background.persistent, false);
  assert.ok(!safari.permissions.includes('downloads'));
});
