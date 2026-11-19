// Node tests for the shared capture policy. Run: node --test BrowserExtensions/tests/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const Policy = require('../shared/policy.js');

const baseConfig = Policy.normalizeConfig({
  enabled: true,
  captureEnabled: true,
  capturedExtensions: ['zip', 'DMG', '.pdf'],
  excludedDomains: ['example.org', '*.blocked.test'],
  excludedExtensions: ['exe'],
  minimumCaptureSize: 1024,
  detectMedia: true,
  acceptCookies: false,
});

const item = (overrides) => Object.assign({ url: 'https://files.example.com/app.zip', fileSize: 4096 }, overrides);

test('normalizeConfig lower-cases and strips dots, rejects junk', () => {
  assert.deepEqual(baseConfig.capturedExtensions, ['zip', 'dmg', 'pdf']);
  assert.deepEqual(baseConfig.excludedDomains, ['example.org', 'blocked.test']);
  const junk = Policy.normalizeConfig({ enabled: 'yes', minimumCaptureSize: -5, capturedExtensions: 'zip' });
  assert.equal(junk.enabled, false);
  assert.equal(junk.minimumCaptureSize, 0);
  assert.deepEqual(junk.capturedExtensions, []);
  assert.equal(Policy.normalizeConfig(null).captureEnabled, false);
});

test('eligible download passes', () => {
  assert.deepEqual(Policy.evaluateDownload(item(), baseConfig, { enabled: true }), { eligible: true, reason: 'ok' });
});

test('user toggle, app disable and capture-off are honored', () => {
  assert.equal(Policy.evaluateDownload(item(), baseConfig, { enabled: false }).reason, 'paused');
  assert.equal(Policy.evaluateDownload(item(), Object.assign({}, baseConfig, { enabled: false }), {}).reason, 'disabled');
  assert.equal(Policy.evaluateDownload(item(), Object.assign({}, baseConfig, { captureEnabled: false }), {}).reason, 'capture-off');
  assert.equal(Policy.evaluateDownload(item(), null, {}).eligible, false);
});

test('incognito, blob: and data: downloads are never captured', () => {
  assert.equal(Policy.evaluateDownload(item({ incognito: true }), baseConfig, {}).reason, 'incognito');
  assert.equal(Policy.evaluateDownload(item({ url: 'blob:https://example.com/123' }), baseConfig, {}).reason, 'scheme');
  assert.equal(Policy.evaluateDownload(item({ url: 'data:application/zip;base64,AAAA' }), baseConfig, {}).reason, 'scheme');
  assert.equal(Policy.evaluateDownload(item({ url: 'file:///tmp/a.zip' }), baseConfig, {}).reason, 'scheme');
});

test('finalUrl is preferred over url', () => {
  const r = Policy.evaluateDownload(item({ url: 'https://redirect.example.com/go', finalUrl: 'https://cdn.example.com/a.zip' }), baseConfig, {});
  assert.equal(r.eligible, true);
});

test('excluded domains match the host and its subdomains, and the page host', () => {
  assert.equal(Policy.evaluateDownload(item({ url: 'https://example.org/a.zip' }), baseConfig, {}).reason, 'excluded-domain');
  assert.equal(Policy.evaluateDownload(item({ url: 'https://dl.example.org/a.zip' }), baseConfig, {}).reason, 'excluded-domain');
  assert.equal(Policy.evaluateDownload(item({ url: 'https://x.blocked.test/a.zip' }), baseConfig, {}).reason, 'excluded-domain');
  assert.equal(Policy.evaluateDownload(item({ url: 'https://notexample.org/a.zip' }), baseConfig, {}).eligible, true);
  assert.equal(Policy.evaluateDownload(item({ referrer: 'https://www.example.org/page' }), baseConfig, {}).reason, 'excluded-domain');
});

test('extension filters use the file name first, then the URL path', () => {
  assert.equal(Policy.evaluateDownload(item({ url: 'https://h.test/setup.exe' }), baseConfig, {}).reason, 'excluded-extension');
  assert.equal(Policy.evaluateDownload(item({ url: 'https://h.test/page.html' }), baseConfig, {}).reason, 'extension-not-captured');
  assert.equal(Policy.evaluateDownload(item({ url: 'https://h.test/download?id=1', filename: '/Users/me/Downloads/Report.PDF' }), baseConfig, {}).eligible, true);
  assert.equal(Policy.evaluateDownload(item({ url: 'https://h.test/download' }), baseConfig, {}).reason, 'extension-not-captured');
  const anyType = Object.assign({}, baseConfig, { capturedExtensions: [] });
  assert.equal(Policy.evaluateDownload(item({ url: 'https://h.test/download' }), anyType, {}).eligible, true);
  assert.equal(Policy.evaluateDownload(item({ url: 'https://h.test/x.exe' }), anyType, {}).reason, 'excluded-extension');
});

test('minimum size applies only to known sizes', () => {
  assert.equal(Policy.evaluateDownload(item({ fileSize: 10 }), baseConfig, {}).reason, 'too-small');
  assert.equal(Policy.evaluateDownload(item({ fileSize: 1024 }), baseConfig, {}).eligible, true);
  assert.equal(Policy.evaluateDownload(item({ fileSize: null }), baseConfig, {}).eligible, true);
  assert.equal(Policy.evaluateDownload(item({ fileSize: -1 }), baseConfig, {}).eligible, true);
});

test('hostMatches handles case, dots and wildcards', () => {
  assert.equal(Policy.hostMatches('Sub.Example.COM', ['example.com']), true);
  assert.equal(Policy.hostMatches('example.com.', ['.example.com']), true);
  assert.equal(Policy.hostMatches('badexample.com', ['example.com']), false);
  assert.equal(Policy.hostMatches('a.b.c', ['*.c']), true);
  assert.equal(Policy.hostMatches('', ['example.com']), false);
  assert.equal(Policy.hostMatches('example.com', ['']), false);
});

test('fileExtension ignores query strings, decodes paths and rejects odd extensions', () => {
  assert.equal(Policy.fileExtension('', 'https://h.test/a/b/file.tar.gz?x=1#y'), 'gz');
  assert.equal(Policy.fileExtension('', 'https://h.test/My%20File.ZIP'), 'zip');
  assert.equal(Policy.fileExtension('C:\\dl\\x.dmg', 'https://h.test/'), 'dmg');
  assert.equal(Policy.fileExtension('.hidden', ''), '');
  assert.equal(Policy.fileExtension('', 'https://h.test/noext'), '');
  assert.equal(Policy.fileExtension('a.verylongextensionname', ''), '');
});

test('filterBatchLinks keeps downloadable http(s) links, de-duplicated and bounded', () => {
  const links = [
    'https://h.test/a.zip', 'https://h.test/a.zip#frag', 'http://h.test/b.pdf', 'https://h.test/page.html',
    'javascript:alert(1)', 'mailto:x@y.z', 'ftp://h.test/c.zip', 'https://h.test/setup.exe', 'not a url',
  ];
  assert.deepEqual(Policy.filterBatchLinks(links, baseConfig), ['https://h.test/a.zip', 'http://h.test/b.pdf']);
  const many = Array.from({ length: 50 }, (_, i) => `https://h.test/f${i}.zip`);
  assert.equal(Policy.filterBatchLinks(many, baseConfig, 10).length, 10);
  const anyType = Object.assign({}, baseConfig, { capturedExtensions: [] });
  assert.deepEqual(Policy.filterBatchLinks(['https://h.test/x.mkv', 'https://h.test/y.html'], anyType), ['https://h.test/x.mkv']);
});

test('media classification', () => {
  assert.equal(Policy.mediaKind('https://h.test/live/index.m3u8', ''), 'hls');
  assert.equal(Policy.mediaKind('https://h.test/v', 'application/vnd.apple.mpegurl'), 'hls');
  assert.equal(Policy.mediaKind('https://h.test/manifest.mpd', null), 'dash');
  assert.equal(Policy.mediaKind('https://h.test/v', 'video/mp4; codecs="avc1"'), 'directVideo');
  assert.equal(Policy.mediaKind('https://h.test/a', 'audio/mpeg'), 'directAudio');
  assert.equal(Policy.mediaKind('https://h.test/a.mp3', 'application/octet-stream'), 'directAudio');
  assert.equal(Policy.mediaKind('https://h.test/page', 'text/html'), '');
  assert.equal(Policy.isMediaResponse('https://h.test/clip.webm', ''), true);
  assert.equal(Policy.isMediaResponse('blob:https://h.test/1', 'video/mp4'), false);
  assert.equal(Policy.isMediaResponse('https://h.test/app.js', 'text/javascript'), false);
});

test('originPattern for optional host permissions', () => {
  assert.equal(Policy.originPattern('https://a.b.test:8443/x?y'), 'https://a.b.test/*');
  assert.equal(Policy.originPattern('ftp://a.test/x'), '');
  assert.equal(Policy.originPattern('garbage'), '');
});
