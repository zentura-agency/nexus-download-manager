// Node tests for the shared capture policy. Run: node --test BrowserExtensions/tests/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';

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

// ---------------------------------------------------------------- in-page overlay helpers
import { test as overlayTest } from 'node:test';
import overlayAssert from 'node:assert/strict';
import { createRequire as overlayRequire } from 'node:module';
const OverlayPolicy = overlayRequire(import.meta.url)('../shared/policy.js');

overlayTest('overlay only for large, visible videos', () => {
  const vw = 1280, vh = 800;
  overlayAssert.equal(OverlayPolicy.overlayEligible({ width: 640, height: 360, top: 100, left: 100, bottom: 460, right: 740 }, vw, vh), true);
  overlayAssert.equal(OverlayPolicy.overlayEligible({ width: 120, height: 80, top: 0, left: 0, bottom: 80, right: 120 }, vw, vh), false);
  overlayAssert.equal(OverlayPolicy.overlayEligible({ width: 640, height: 360, top: 900, left: 0, bottom: 1260, right: 640 }, vw, vh), false);
  overlayAssert.equal(OverlayPolicy.overlayEligible(null, vw, vh), false);
});

overlayTest('overlay button stays inside the video and on screen', () => {
  const pos = OverlayPolicy.overlayButtonPosition({ top: -50, right: 1300, left: 0, bottom: 400 }, 1280);
  overlayAssert.ok(pos.left + 170 <= 1280 - 8);
  overlayAssert.equal(pos.top, 8);
});

overlayTest('overlay anchors on what the player frame shows, not a hidden <video>', () => {
  const R = (left, top, width, height) => ({ left, top, width, height, right: left + width, bottom: top + height });
  const frame = R(16, 68, 815, 611);
  // YouTube parks a paused <video> at top:-611px inside #movie_player: anchor on the frame.
  overlayAssert.deepEqual(OverlayPolicy.overlayAnchorRect(R(16, -543, 815, 611), frame), frame);
  overlayAssert.equal(OverlayPolicy.overlayButtonPosition(OverlayPolicy.overlayAnchorRect(R(16, -543, 815, 611), frame), 1200, 'video', 200).top, 78);
  // A video fully inside its frame keeps its own rectangle.
  const inside = R(100, 100, 400, 300);
  overlayAssert.deepEqual(OverlayPolicy.overlayAnchorRect(inside, R(0, 0, 1000, 800)), inside);
  // Mostly visible: the visible part (top edge cut by the frame).
  overlayAssert.deepEqual(OverlayPolicy.overlayAnchorRect(R(0, 0, 400, 300), R(0, 100, 400, 400)), R(0, 100, 400, 200));
  // No frame, or a tiny one (an icon-sized wrapper): the media itself.
  overlayAssert.deepEqual(OverlayPolicy.overlayAnchorRect(inside, null), inside);
  overlayAssert.deepEqual(OverlayPolicy.overlayAnchorRect(inside, R(0, 0, 100, 50)), inside);
});

overlayTest('overlay items: streams first, direct source added once, non-http dropped', () => {
  const items = OverlayPolicy.overlayItems([
    { url: 'https://cdn.example/clip.mp4', size: 1000 },
    { url: 'https://cdn.example/master.m3u8' },
    { url: 'blob:https://x/123' },
    { url: 'https://cdn.example/manifest.mpd' },
  ], 'https://cdn.example/clip.mp4');
  overlayAssert.deepEqual(items.map((i) => i.kind), ['hls', 'dash', 'directVideo']);
  const withDirect = OverlayPolicy.overlayItems([], 'https://cdn.example/own.webm');
  overlayAssert.equal(withDirect.length, 1);
  overlayAssert.equal(withDirect[0].source, 'element');
  overlayAssert.equal(OverlayPolicy.overlayItems(null, 'blob:https://x/1').length, 0);
});

overlayTest('labels and sizes', () => {
  overlayAssert.equal(OverlayPolicy.mediaKindLabel('hls'), 'HLS');
  overlayAssert.equal(OverlayPolicy.mediaKindLabel('directAudio'), 'AUDIO');
  overlayAssert.equal(OverlayPolicy.overlayItemName({ url: 'https://a.example/v/movie.mp4?token=1' }), 'movie.mp4');
  overlayAssert.equal(OverlayPolicy.formatBytes(0), '');
  overlayAssert.equal(OverlayPolicy.formatBytes(1536), '1.5 KB');
  overlayAssert.equal(OverlayPolicy.formatBytes(10 * 1024 * 1024), '10 MB');
});

overlayTest('audio players get smaller thresholds, a button above them, and audio-first lists', () => {
  const player = { width: 300, height: 40, top: 500, left: 100, bottom: 540, right: 400 };
  overlayAssert.equal(OverlayPolicy.overlayEligible(player, 1280, 800, 'audio'), true);
  overlayAssert.equal(OverlayPolicy.overlayEligible(player, 1280, 800, 'video'), false);
  overlayAssert.equal(OverlayPolicy.overlayButtonPosition(player, 1280, 'audio').top, 462);
  const items = OverlayPolicy.overlayItems([
    { url: 'https://cdn.example/show.m3u8' },
    { url: 'https://cdn.example/episode.mp3', mime: 'audio/mpeg' },
  ], 'https://cdn.example/stream.ogg', 'audio');
  overlayAssert.deepEqual(items.map((i) => i.kind), ['directAudio', 'directAudio', 'hls']);
  overlayAssert.equal(OverlayPolicy.overlayItems([], 'https://cdn.example/noext', 'audio')[0].kind, 'directAudio');
});

test('Network capture: only 2xx responses are media (Firefox reports a size-less 304 first)', () => {
  // Firefox, YouTube revisit: no_input.mp3 arrives as 304 (no Content-Length, no Content-Type),
  // then as a cached 206 with content-length 6953. Only the 206 may be judged, and it is noise.
  assert.equal(Policy.isMediaResponseStatus(304), false);
  assert.equal(Policy.isMediaResponseStatus(404), false);
  assert.equal(Policy.isMediaResponseStatus(302), false);
  assert.equal(Policy.isMediaResponseStatus(200), true);
  assert.equal(Policy.isMediaResponseStatus(206), true);
  assert.equal(Policy.isMediaResponseStatus(undefined), true);
  assert.equal(Policy.isMediaNoise({ url: 'https://www.youtube.com/s/search/audio/no_input.mp3', size: 6953, source: 'network' }), true);
});

test('B8: tiny network-only media (UI sounds) is noise; page media elements never are', () => {
  // YouTube's voice-search sounds: open.mp3 ~6 KB, seen only on the network.
  assert.equal(Policy.isMediaNoise({ url: 'https://www.gstatic.com/s/search/open.mp3', size: 6349, source: 'network' }), true);
  assert.equal(Policy.isMediaNoise({ url: 'https://example.com/a.mp3', size: 32 * 1024, source: 'network' }), false);
  assert.equal(Policy.isMediaNoise({ url: 'https://example.com/a.mp3', size: null, source: 'network' }), false, 'unknown size is kept');
  assert.equal(Policy.isMediaNoise({ url: 'https://example.com/song.m4a', size: 15729, source: 'element' }), false, '<audio> source kept');
});

test('Site videos: video permalinks on YouTube, Dailymotion, Facebook, Instagram and X are recognised', () => {
  const pages = [
    'https://www.youtube.com/watch?v=jNQXAC9IVRw', 'https://m.youtube.com/watch?v=jNQXAC9IVRw', 'https://youtu.be/jNQXAC9IVRw',
    'https://www.youtube.com/shorts/abc_DEF-123', 'https://www.youtube-nocookie.com/embed/jNQXAC9IVRw',
    'https://www.dailymotion.com/video/x5kesuj', 'https://dai.ly/x5kesuj', 'https://geo.dailymotion.com/player.html?video=x89eyek',
    'https://www.facebook.com/cnn/videos/10155529876156509/', 'https://www.facebook.com/reel/1234567890',
    'https://www.facebook.com/watch/?v=274175099429670', 'https://fb.watch/abcDEF/',
    'https://www.instagram.com/reel/Chunk8-jurw/', 'https://www.instagram.com/p/BQ0eAlwhDrw/', 'https://www.instagram.com/marvelskies.fc/reel/CWqAgUZgCku/',
    'https://x.com/CTVJLaidlaw/status/1600649710662213632', 'https://twitter.com/starwars/status/665052190608723968/video/1',
  ];
  for (const url of pages) {
    assert.equal(Policy.isSiteVideoPage(url), true, url);
    const target = Policy.siteVideoTarget(url, []);
    assert.ok(target && target.url.startsWith('https://'), url);
    assert.equal(Policy.siteVideoHint(url), '', url);
  }
  for (const url of ['https://www.youtube.com/', 'https://www.youtube.com/watch', 'https://www.youtube.com/watch?v=x', 'https://www.youtube.com/results?search_query=x',
    'https://www.facebook.com/', 'https://www.facebook.com/watch/', 'https://www.instagram.com/', 'https://x.com/home', 'https://www.dailymotion.com/']) {
    assert.equal(Policy.isSiteVideoPage(url), false, url);
    assert.equal(Policy.siteVideoTarget(url, []), null, url);
    assert.match(Policy.siteVideoHint(url), /Open the .* video itself/, url);
  }
  for (const url of ['https://youtube.com.evil.example/watch?v=x', 'https://notyoutube.com/watch?v=x', 'https://archive.org/details/x',
    'http://127.0.0.1:8766/', 'javascript:alert(1)', 'file:///etc/passwd', '', null]) {
    assert.equal(Policy.isSiteVideoPage(url), false, String(url));
    assert.equal(Policy.siteVideoTarget(url, []), null, String(url));
    assert.equal(Policy.siteVideoHint(url), '', String(url));
  }
});

test('Site videos: in a feed the post\'s own permalink near the player wins; links to other sites are ignored', () => {
  const feed = 'https://x.com/home';
  const links = ['https://evil.example/x/status/1', 'https://x.com/someone', 'https://x.com/someone/status/1600649710662213632#m', 'https://x.com/other/status/2'];
  assert.deepEqual(Policy.siteVideoTarget(feed, links), { name: 'X', url: 'https://x.com/someone/status/1600649710662213632' });
  assert.deepEqual(Policy.siteVideoTarget('https://www.instagram.com/', ['https://www.instagram.com/reel/Chunk8-jurw/']),
    { name: 'Instagram', url: 'https://www.instagram.com/reel/Chunk8-jurw/' });
  assert.equal(Policy.siteVideoTarget('https://archive.org/', ['https://x.com/a/status/1']), null, 'only on supported sites');
});

test('Site videos: the extension and the app classify the same addresses the same way (shared table)', () => {
  const table = JSON.parse(readFileSync(new URL('./site-video-urls.json', import.meta.url), 'utf8'));
  assert.ok(table.cases.length >= 50);
  for (const c of table.cases) {
    const m = Policy.siteVideoMatch(c.url);
    if (c.site === null) {
      assert.equal(m, null, c.url);
      assert.equal(Policy.isSiteVideoPage(c.url), false, c.url);
    } else {
      assert.ok(m, c.url);
      assert.equal(m.name, c.site, c.url);
      assert.equal(m.url, c.canonical, c.url);
    }
  }
});

test("Site videos: the page's own post keeps its address; a reel's audio link and end screens are not sent", () => {
  // Instagram reel page: the "Original audio" link near the player is not a video.
  assert.deepEqual(Policy.siteVideoTarget('https://www.instagram.com/reel/Chunk8-jurw/',
    ['https://www.instagram.com/someuser/', 'https://www.instagram.com/reels/audio/290315579897542/', 'https://www.instagram.com/reel/Chunk8-jurw/']),
  { name: 'Instagram', url: 'https://www.instagram.com/reel/Chunk8-jurw/' });
  // X: the post's bare timestamp link must not drop "/video/2" from the page address.
  assert.deepEqual(Policy.siteVideoTarget('https://x.com/user/status/1600649710662213632/video/2',
    ['https://x.com/user', 'https://x.com/user/status/1600649710662213632']),
  { name: 'X', url: 'https://x.com/user/status/1600649710662213632/video/2' });
  // X thread: a reply's own video keeps the reply's address.
  assert.deepEqual(Policy.siteVideoTarget('https://x.com/user/status/1600649710662213632', ['https://x.com/other/status/1700000000000000000']),
    { name: 'X', url: 'https://x.com/other/status/1700000000000000000' });
  // YouTube main player: the page is the video, whatever end-screen links sit in the player.
  assert.deepEqual(Policy.siteVideoTarget('https://www.youtube.com/watch?v=jNQXAC9IVRw', ['https://www.youtube.com/watch?v=dQw4w9WgXcQ'],
    { preferPage: true }), { name: 'YouTube', url: 'https://www.youtube.com/watch?v=jNQXAC9IVRw' });
  // …but a preview in the sidebar (not the main player) is that video.
  assert.deepEqual(Policy.siteVideoTarget('https://www.youtube.com/watch?v=jNQXAC9IVRw', ['https://www.youtube.com/watch?v=dQw4w9WgXcQ']),
    { name: 'YouTube', url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ' });
  // X sub-pages the app refuses get no button.
  assert.equal(Policy.siteVideoTarget('https://x.com/user/status/1600649710662213632/likes', []), null);
});

test('Site videos: a stale Open Graph tag (from the first video of an in-page session) is told apart', () => {
  assert.equal(Policy.sameSitePage('https://www.youtube.com/watch?v=jNQXAC9IVRw', 'https://www.youtube.com/watch?v=jNQXAC9IVRw&t=4'), true);
  assert.equal(Policy.sameSitePage('https://www.youtube.com/watch?v=jNQXAC9IVRw', 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'), false);
  assert.equal(Policy.sameSitePage('https://www.instagram.com/reel/Chunk8-jurw/', 'https://www.instagram.com/reels/Chunk8-jurw/'), true);
  assert.equal(Policy.sameSitePage('https://example.com/a/', 'https://www.example.com/a'), true);
  assert.equal(Policy.sameSitePage('https://example.com/a', 'https://example.com/b'), false);
});

test('B10: one file reached through a stable link and its mirrors is listed once', () => {
  const serve = { url: 'https://archive.org/serve/BigBuckBunny_124/Content%2Fbig_buck_bunny_720p_surround.mp4', kind: 'directVideo', size: null };
  const mirror = { url: 'https://ia800300.us.archive.org/17/items/BigBuckBunny_124/Content/big_buck_bunny_720p_surround.mp4', kind: 'directVideo', size: 61878609 };
  const mirror2 = { url: 'https://ia600300.us.archive.org/17/items/BigBuckBunny_124/Content/big_buck_bunny_720p_surround.mp4', kind: 'directVideo', size: 61878609 };
  assert.equal(Policy.mediaFileName(serve.url), 'big_buck_bunny_720p_surround.mp4');
  assert.equal(Policy.sameMediaResource(serve, mirror), true);
  assert.equal(Policy.sameMediaResource(mirror, mirror2), true);
  // Different size, different site, or a manifest: never merged.
  assert.equal(Policy.sameMediaResource(mirror, Object.assign({}, mirror2, { size: 1000 })), false);
  assert.equal(Policy.sameMediaResource(mirror, Object.assign({}, mirror2, { url: 'https://other.example/x/big_buck_bunny_720p_surround.mp4' })), false);
  assert.equal(Policy.sameMediaResource(
    { url: 'https://cdn.example.com/720/index.m3u8', kind: 'hls' },
    { url: 'https://cdn.example.com/360/index.m3u8', kind: 'hls' }), false);
  assert.equal(Policy.sameMediaResource(
    { url: 'https://cdn.example.com/a/videoplayback', kind: 'directVideo' },
    { url: 'https://cdn.example.com/b/videoplayback', kind: 'directVideo' }), false, 'names without an extension are not trusted');
});

test('B12: media inside open shadow roots is found (web-component players)', () => {
  // Minimal fake DOM: document > player(shadow) > inner(shadow) > video
  const node = (tag, children = [], shadowRoot = null) => ({ tag, children, shadowRoot });
  const all = (n) => n.children.flatMap((c) => [c, ...all(c)]);
  const root = (children) => ({
    children,
    querySelectorAll(sel) {
      const tags = sel.split(',').map((s) => s.trim());
      return all(this).filter((n) => tags.includes('*') || tags.includes(n.tag));
    },
  });
  const video = node('video');
  const inner = node('ia-video', [], root([video]));
  const player = node('play-av', [], root([inner]));
  const doc = root([node('div', [player]), node('audio')]);
  const found = Policy.queryAllDeep(doc, 'video, audio');
  assert.equal(found.length, 2);
  assert.ok(found.includes(video), 'video three shadow levels deep');
  assert.equal(Policy.queryAllDeep(doc, 'video, audio', 1).length, 1, 'limit respected');
});

test('B10: in-page panel does not add the player source again when its mirror is listed', () => {
  const mirror = { url: 'https://ia800300.us.archive.org/17/items/BigBuckBunny_124/Content/big_buck_bunny_720p_surround.mp4', kind: 'directVideo', size: 61878609 };
  const serve = 'https://archive.org/serve/BigBuckBunny_124/Content%2Fbig_buck_bunny_720p_surround.mp4';
  const items = Policy.overlayItems([mirror], serve, 'video');
  assert.equal(items.length, 1);
  assert.equal(items[0].size, 61878609);
  assert.equal(Policy.overlayItems([mirror], 'https://archive.org/serve/x/other.mp4', 'video').length, 2, 'a different file is still added');
});

test('B13: MediaSource segments are not listed; manifests are never pushed out', () => {
  const seg = { url: 'https://dash.akamaized.net/akamai/bbb_30fps/bbb_30fps_3840x2160_12000k/bbb_30fps_3840x2160_12000k_12.m4v', source: 'network', requestType: 'xmlhttprequest' };
  assert.equal(Policy.isStreamSegment(seg, 'directVideo'), true);
  assert.equal(Policy.isStreamSegment(Object.assign({}, seg, { requestType: 'media' }), 'directVideo'), false, 'progressive <video> load kept');
  assert.equal(Policy.isStreamSegment(Object.assign({}, seg, { source: 'element' }), 'directVideo'), false);
  assert.equal(Policy.isStreamSegment({ url: 'https://x/a.mpd', source: 'network', requestType: 'xmlhttprequest' }, 'dash'), false, 'manifest kept');
  const manifest = { url: 'https://x/show.mpd', kind: 'dash' };
  const items = [...Array.from({ length: 60 }, (_, i) => ({ url: 'https://x/' + i + '.mp4', kind: 'directVideo' })), manifest];
  const trimmed = Policy.trimMediaItems(items, 50);
  assert.equal(trimmed.length, 50);
  assert.ok(trimmed.includes(manifest), 'oldest entry is the manifest, and it survives');
});

test('B14: small HLS/DASH manifests are never treated as noise (regression from the B8 filter)', () => {
  assert.equal(Policy.isMediaNoise({ url: 'https://dash.akamaized.net/akamai/bbb_30fps/bbb_30fps.mpd', size: 3060, source: 'network' }, 'dash'), false);
  assert.equal(Policy.isMediaNoise({ url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8', size: 752, source: 'network' }), false, 'kind inferred from URL');
  assert.equal(Policy.isMediaNoise({ url: 'https://www.gstatic.com/s/search/open.mp3', size: 6349, source: 'network' }), true, 'B8 still holds');
});

test('Build 37: header-based detection (MIME, Content-Disposition) without file extensions', () => {
  assert.equal(Policy.mediaKind('http://127.0.0.1:8766/files/play?k=mp4', 'video/mp4'), 'directVideo');
  assert.equal(Policy.mediaKind('http://127.0.0.1:8766/files/play?k=hls', 'application/vnd.apple.mpegurl'), 'hls');
  assert.equal(Policy.mediaKind('https://cdn.example/stream', 'application/x-mpegURL'), 'hls');
  assert.equal(Policy.mediaKind('https://cdn.example/m', 'application/dash+xml; charset=utf-8'), 'dash');
  assert.equal(Policy.mediaKind('https://x/get?id=7', 'application/octet-stream', 'attachment; filename="talk.flac"'), 'directAudio');
  assert.equal(Policy.mediaKind('https://x/get?id=7', 'application/octet-stream', "attachment; filename*=UTF-8''My%20Film.mkv"), 'directVideo');
  assert.equal(Policy.mediaKind('https://x/get?id=7', 'application/octet-stream', 'attachment; filename="notes.txt"'), '');
  assert.equal(Policy.dispositionFileName('attachment; filename="../../evil.mp4"'), 'evil.mp4', 'path parts dropped');
  for (const ext of ['avi', 'mpeg', 'mpg', 'm4v', '3gp', 'flv', 'flac', 'aac', 'ogg']) {
    assert.notEqual(Policy.mediaKind('https://x/file.' + ext, ''), '', ext);
  }
});

test('Build 37: stream segments and ad/tracker media are never offered', () => {
  for (const [url, mime] of [['https://c/seg_12.ts', ''], ['https://c/chunk-3.m4s', ''], ['https://c/x', 'video/mp2t'], ['https://c/y', 'video/iso.segment']]) {
    assert.equal(Policy.mediaKind(url, mime), 'segment', url + ' ' + mime);
    assert.equal(Policy.isMediaResponse(url, mime), false);
    assert.equal(Policy.isStreamSegment({ source: 'element' }, Policy.mediaKind(url, mime)), true);
  }
  assert.equal(Policy.isStreamSegment({ source: 'performance', requestType: 'xmlhttprequest' }, 'directVideo'), true, 'resource-timing fetch of a file = segment');
  assert.equal(Policy.isStreamSegment({ source: 'performance', requestType: 'media' }, 'directVideo'), false);
  assert.equal(Policy.isAdOrTracking('https://pubads.g.doubleclick.net/ad.mp4'), true);
  assert.equal(Policy.isAdOrTracking('https://imasdk.googleapis.com/js/x.mp4'), true);
  assert.equal(Policy.isAdOrTracking('https://archive.org/download/x.mp4'), false);
});

test('Build 37: "Download all media" summary never overstates', () => {
  assert.deepEqual(Policy.mediaBatchSummary(3, 3, ''), { ok: true, text: 'Sent 3 items to Nexus.' });
  const partial = Policy.mediaBatchSummary(2, 5, 'Nexus is not running.');
  assert.equal(partial.ok, false);
  assert.match(partial.text, /^Sent 2 of 5 to Nexus; 3 failed/);
  assert.equal(Policy.mediaBatchSummary(0, 0, '').ok, false);
});

test('Build 37: content scripts run in embedded frames on every browser', () => {
  for (const b of ['chrome', 'firefox', 'safari']) {
    const m = JSON.parse(readFileSync(new URL('../' + b + '/manifest.json', import.meta.url), 'utf8'));
    assert.equal(m.content_scripts[0].all_frames, true, b);
  }
});

test('B18: plain-language labels; per-quality playlists fold into the master; no playlist size', () => {
  const master = { url: 'https://cdn.example/v/9ec84/0/hls.m3u8', kind: 'hls', size: 3700 };
  const v1080 = { url: 'https://cdn.example/v/9ec84/0/hls-1080p-8cb25.m3u8', kind: 'hls', size: 3600 };
  const v360 = { url: 'https://cdn.example/v/9ec84/0/hls-360p-f99a1.m3u8', kind: 'hls' };
  assert.equal(Policy.qualityHint(v1080.url), '1080p');
  assert.equal(Policy.qualityHint('https://x/1920x1080/index.m3u8'), '1080p');
  assert.equal(Policy.qualityHint(master.url), '');
  const folded = Policy.collapseStreamVariants([v1080, v360, master]);
  assert.deepEqual(folded.map((i) => i.url), [master.url]);
  assert.equal(Policy.collapseStreamVariants([v1080, v360]).length, 2, 'without a master both stay');
  const label = Policy.mediaItemLabel(master);
  assert.deepEqual(label, { badge: 'VIDEO', title: 'Video – choose quality', detail: 'Streaming video · all qualities' });
  assert.ok(!/KB|B$/.test(label.detail), 'playlist size not shown');
  assert.equal(Policy.mediaItemLabel(v1080).title, '1080p video');
  for (const generic of ['hls.m3u8', 'master.mp4', 'videoplayback', 'hls-1080p-8cb25.m3u8', '8f3a9c0d1e2b4f5a6b7c8d9e.mp4', 'play']) {
    assert.equal(Policy.isGenericMediaName(generic), true, generic);
  }
  for (const real of ['big_buck_bunny_720p_surround.mp4', 'Lecture 3 - Thermodynamics.mp3', 'song.m4a']) {
    assert.equal(Policy.isGenericMediaName(real), false, real);
  }
  assert.equal(Policy.mediaItemLabel({ url: 'http://127.0.0.1:8766/files/play?k=mp4', kind: 'directVideo', size: 444338 }).title, 'Video file');
  const real = Policy.mediaItemLabel({ url: 'https://ia800300.us.archive.org/x/big_buck_bunny_720p_surround.mp4', kind: 'directVideo', size: 61878609 });
  assert.equal(real.title, 'big_buck_bunny_720p_surround.mp4');
  assert.equal(real.detail, 'MP4 file · 59 MB');
  assert.equal(Policy.mediaItemLabel({ url: 'https://x/t.mp3', kind: 'directAudio' }).badge, 'AUDIO');
});

test('B17: download messages carry the page title for naming media files', () => {
  const P = require('../shared/protocol.js');
  const msg = P.download({ browser: 'chrome', extensionVersion: '1.0.0' }, { url: 'https://cdn.example/hls.m3u8', pageTitle: '(3) My Talk - Example' });
  assert.equal(msg.pageTitle, '(3) My Talk - Example');
});

test('B19: dragged button stays on screen; the main player is the largest video', () => {
  assert.deepEqual(Policy.clampOverlayPosition({ left: 900, top: 20 }, { dx: -300, dy: 150 }, 1400, 900, 200, 32), { left: 600, top: 170 });
  assert.deepEqual(Policy.clampOverlayPosition({ left: 900, top: 20 }, { dx: 5000, dy: -5000 }, 1400, 900, 200, 32), { left: 1196, top: 4 }, 'clamped');
  assert.deepEqual(Policy.clampOverlayPosition({ left: 10, top: 10 }, null, 1400, 900), { left: 10, top: 10 });
  const rects = [{ width: 320, height: 180, top: 10, left: 10, right: 330, bottom: 190 },
                 { width: 1280, height: 720, top: 200, left: 10, right: 1290, bottom: 920 },
                 { width: 300, height: 40, top: 950, left: 10, right: 310, bottom: 990 }];
  assert.equal(Policy.primaryMediaIndex(rects, ['video', 'video', 'audio'], 1400, 1000), 1);
  assert.equal(Policy.primaryMediaIndex([], [], 1400, 1000), -1);
});

test('B20: single-quality playlists are folded into the master by their content, not their names', () => {
  assert.equal(Policy.hlsPlaylistRole('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nurl_0/a.m3u8\n'), 'master');
  assert.equal(Policy.hlsPlaylistRole('#EXTM3U\n#EXTINF:10,\nseg1.ts\n#EXT-X-ENDLIST\n'), 'media');
  assert.equal(Policy.hlsPlaylistRole('<html>'), '');
  const master = { url: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8', kind: 'hls', hlsRole: 'master' };
  const hd = { url: 'https://test-streams.mux.dev/x36xhzz/url_0/193039199_mp4_h264_aac_hd_7.m3u8', kind: 'hls', hlsRole: 'media' };
  const ld = { url: 'https://test-streams.mux.dev/x36xhzz/url_2/193039199_mp4_h264_aac_ld_7.m3u8', kind: 'hls', hlsRole: 'media' };
  assert.deepEqual(Policy.collapseStreamVariants([hd, ld, master]).map((i) => i.url), [master.url]);
  assert.equal(Policy.collapseStreamVariants([hd, ld]).length, 2, 'no master: keep them');
  assert.equal(Policy.mediaItemLabel(hd).title, 'Video stream (one quality)');
  assert.notEqual(Policy.mediaItemLabel(hd).detail, Policy.mediaItemLabel(ld).detail, 'distinguishable');
});

test('U6: media title priority: post > Open Graph > structured data > tab; site name skipped', () => {
  const url = 'https://www.reddit.com/r/funny/top/?t=week';
  assert.equal(Policy.pickMediaTitle({ post: 'Buster gets busted', openGraph: 'r/funny', document: 'funny' }, url), 'Buster gets busted');
  assert.equal(Policy.pickMediaTitle({ post: '', openGraph: 'Big Buck Bunny', structured: 'BBB', document: 'x' }, url), 'Big Buck Bunny');
  assert.equal(Policy.pickMediaTitle({ structured: 'Talk 3', document: 'Events' }, url), 'Talk 3');
  assert.equal(Policy.pickMediaTitle({ document: 'funny' }, url), 'funny');
  assert.equal(Policy.pickMediaTitle({ openGraph: 'Reddit', document: 'My clip' }, url), 'My clip', 'site name skipped');
  assert.equal(Policy.pickMediaTitle({ post: '  Line\n\tbreak\u0007 ' }, url), 'Line break');
  assert.equal(Policy.pickMediaTitle({ post: 'ü日本語 ✓' }, url), 'ü日本語 ✓', 'Unicode kept');
  assert.equal(Policy.pickMediaTitle({ post: 'x'.repeat(500) }, url).length, 300, 'bounded');
  assert.equal(Policy.pickMediaTitle({}, url), '');
});

test('B31: overlay host forces its own visibility with !important (pages that hide undefined elements)', () => {
  const src = readFileSync(new URL('../shared/content-overlay.js', import.meta.url), 'utf8');
  for (const prop of ['visibility', 'display', 'opacity', 'position', 'z-index']) {
    assert.match(src, new RegExp("\\['" + prop + "'"), prop);
  }
  assert.match(src, /setProperty\(k, v, 'important'\)/);
});

test('U8: the clicked player\'s own file is listed first', () => {
  const items = [
    { url: 'http://127.0.0.1:8766/files/clip.mp4?u6=1', kind: 'directVideo', size: 444338 },
    { url: 'http://127.0.0.1:8766/files/clip.webm?u6=2', kind: 'directVideo', size: 200000 },
  ];
  assert.equal(Policy.overlayItems(items, 'http://127.0.0.1:8766/files/clip.webm?u6=2', 'video')[0].url, items[1].url);
  assert.equal(Policy.overlayItems(items, null, 'video')[0].url, items[0].url, 'no player source: largest first');
});

test('U11: a playing MediaSource player gets an honest message, not "play the video"', () => {
  assert.equal(Policy.isStreamPlayer('blob:https://www.facebook.com/5c1e'), true);
  assert.equal(Policy.isStreamPlayer('https://x/clip.mp4'), false);
  assert.match(Policy.emptyMediaMessage('video', { blobStream: true, playing: true }), /streams the video in small pieces/);
  assert.doesNotMatch(Policy.emptyMediaMessage('video', { blobStream: true, playing: true }), /try again/);
  assert.match(Policy.emptyMediaMessage('video', {}), /Play the video, then try again/);
});

test('U12: small stream-piece MP4s on the stream\'s own host are folded into the stream', () => {
  const hls = { url: 'https://video.twimg.com/amplify_video/2123/pl/8MTS.m3u8', kind: 'hls' };
  const piece = { url: 'https://video.twimg.com/amplify_video/2123/vid/avc1/0/0/480x270/HXgGmNkXQAAA0sx.mp4', kind: 'directVideo', size: 169000, source: 'network' };
  const other = { url: 'https://cdn.example.com/full.mp4', kind: 'directVideo', size: 169000, source: 'network' };
  const big = Object.assign({}, piece, { url: piece.url + '?x', size: 50 << 20 });
  assert.deepEqual(Policy.collapseStreamVariants([hls, piece, other, big]).map((i) => i.url), [hls.url, other.url, big.url]);
  assert.equal(Policy.collapseStreamVariants([piece]).length, 1, 'no stream: kept');
});

test('L2: popup light palette meets WCAG AA for ok/bad text', () => {
  const css = readFileSync(new URL('../shared/popup.css', import.meta.url), 'utf8');
  const lum = (hex) => { const c = hex.match(/\w\w/g).map((h) => { const v = parseInt(h, 16) / 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }); return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]; };
  const ratio = (a, b) => { const [x, y] = [lum(a), lum(b)].sort((p, q) => q - p); return (x + 0.05) / (y + 0.05); };
  const light = css.split('@media')[0];
  for (const name of ['--ok', '--bad']) {
    const hex = new RegExp(name + ':\\s*#([0-9a-f]{6})', 'i').exec(light)[1];
    assert.ok(ratio(hex, 'eef1f5') >= 4.5, name + ' ' + ratio(hex, 'eef1f5').toFixed(2));
  }
});

test('Native host errors: a missing or forbidden helper is told apart from other failures', () => {
  assert.equal(Policy.isNativeHostMissingError(new Error('Specified native messaging host not found.')), true);
  assert.equal(Policy.isNativeHostMissingError(new Error('Access to the specified native messaging host is forbidden.')), true);
  assert.equal(Policy.isNativeHostMissingError(new Error('No such native application com.nexusdm.native_host')), true);
  assert.equal(Policy.isNativeHostMissingError(new Error('Native host has exited.')), false);
  assert.equal(Policy.isNativeHostMissingError(null), false);
});

test('Overlay: one row per stream even when it is fetched again with fresh tokens; distinct rows are numbered', () => {
  const a = 'https://dms.licdn.com/playlist/vid/v2/D4E05AQH/mp4-720p/0/1690000000000?e=1701300000&v=beta&t=AAA';
  const b = 'https://dms.licdn.com/playlist/vid/v2/D4E05AQH/mp4-720p/0/1690000000000?e=1701300999&v=beta&t=BBB';
  assert.equal(Policy.streamIdentity(a), Policy.streamIdentity(b), 'tokens and expiry are ignored');
  assert.notEqual(Policy.streamIdentity('https://cdn.example.com/hls/master.m3u8?video=1'),
    Policy.streamIdentity('https://cdn.example.com/hls/master.m3u8?video=2'), 'content ids are kept');
  const items = Policy.overlayItems([
    { url: a, kind: 'hls', size: null, source: 'network' },
    { url: b, kind: 'hls', size: null, source: 'network' },
  ], null, 'video');
  assert.equal(items.length, 1);
  assert.equal(items[0].url, b, 'the newest (valid) token is kept');
  assert.deepEqual(Policy.numberDuplicateTitles(['Video – choose quality', 'Video – choose quality', 'clip.mp4']),
    ['Video 1 – choose quality', 'Video 2 – choose quality', 'clip.mp4']);
  assert.deepEqual(Policy.numberDuplicateTitles(['a.mp4', 'a.mp4']), ['a.mp4 (1)', 'a.mp4 (2)']);
});

test('Overlay: the panel always opens fully inside the window, below the button or above it', () => {
  const below = Policy.overlayPanelPosition({ top: 100, bottom: 134, left: 900, right: 1100 }, 1280, 800, 360, 440);
  assert.deepEqual(below, { left: 740, top: 140, width: 360, maxHeight: 440 });
  const above = Policy.overlayPanelPosition({ top: 700, bottom: 734, left: 900, right: 1100 }, 1280, 800, 360, 440);
  assert.equal(above.top, 254);
  const narrow = Policy.overlayPanelPosition({ top: 10, bottom: 44, left: 10, right: 200 }, 300, 400, 360, 440);
  assert.equal(narrow.width, 284);
  assert.equal(narrow.left, 8);
  assert.ok(narrow.top >= 8 && narrow.top + narrow.maxHeight <= 392);
});

test('Site engine: any other site’s page qualifies, named sites and media files don’t', () => {
  for (const url of ['https://www.ted.com/talks/some_talk', 'https://vimeo.com/76979871', 'http://news.example.org/story?id=7']) {
    assert.equal(Policy.isWebVideoPage(url), true, url);
  }
  for (const url of ['https://www.youtube.com/watch?v=jNQXAC9IVRw', 'https://www.linkedin.com/feed/', 'https://cdn.example.com/a/video.mp4',
    'https://cdn.example.com/master.m3u8', 'ftp://example.com/x', 'https://user:pw@example.com/', 'javascript:alert(1)', null]) {
    assert.equal(Policy.isWebVideoPage(url), false, String(url));
  }
});

test('Playlists: the extension and the app read the same addresses the same way (shared table)', () => {
  const table = JSON.parse(readFileSync(new URL('./site-playlist-urls.json', import.meta.url), 'utf8'));
  for (const c of table.cases) {
    const m = Policy.sitePlaylistMatch(c.url);
    assert.equal(m ? m.url : null, c.canonical, c.url);
  }
  assert.equal(Policy.siteVideoHint('https://www.youtube.com/@NASA'), '', 'a channel page offers its playlist, not the hint');
});
