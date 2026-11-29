// Node tests for the background takeover flow with a fake browser API.
// Run: node --test BrowserExtensions/tests/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import vm from 'node:vm';

const shared = join(dirname(fileURLToPath(import.meta.url)), '..', 'shared');

/** Loads protocol.js, policy.js and background-core.js into a fresh context. */
function loadBackground() {
  const sandbox = { console, setTimeout, clearTimeout, setInterval, clearInterval, URL, Promise };
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  for (const name of ['protocol.js', 'policy.js', 'background-core.js']) {
    vm.runInContext(readFileSync(join(shared, name), 'utf8'), sandbox, { filename: name });
  }
  return sandbox.NexusBackground;
}

const CONFIG = { enabled: true, captureEnabled: true, capturedExtensions: ['zip'], excludedDomains: [], excludedExtensions: [] };

/** A fake Chromium-like API. `answer` is the app's reply type for requests ('accepted' / 'rejected'). */
function fakeAPI({ answer, determiningFilename }) {
  const calls = [];
  const listeners = {};
  const event = (name) => ({ addListener: (fn) => { listeners[name] = fn; } });
  const downloads = {
    onCreated: event('onCreated'),
    pause: async (id) => { calls.push(['pause', id]); },
    resume: async (id) => { calls.push(['resume', id]); },
    cancel: async (id) => { calls.push(['cancel', id]); },
    erase: async (q) => { calls.push(['erase', q.id]); },
    removeFile: async (id) => { calls.push(['removeFile', id]); },
    search: async () => [{ state: 'in_progress' }],
  };
  if (determiningFilename) downloads.onDeterminingFilename = event('onDeterminingFilename');
  const api = {
    downloads,
    runtime: {
      id: 'ext',
      getManifest: () => ({ version: '1.0.0' }),
      onMessage: event('onMessage'),
      sendNativeMessage: async (_host, msg) => {
        if (msg.type === 'getConfig') return { v: 1, type: 'config', requestId: msg.requestId, config: CONFIG };
        return { v: 1, type: answer, requestId: msg.requestId };
      },
    },
    storage: { local: { get: async (d) => (typeof d === 'object' && d ? Object.assign({}, d) : {}), set: async () => {} } },
  };
  return { api, calls, listeners };
}

const item = { id: 7, state: 'in_progress', url: 'http://127.0.0.1:8766/files/archive.zip', filename: 'archive.zip', mime: 'application/zip', fileSize: 12000 };

function waitFor(predicate) {
  return new Promise((resolve, reject) => {
    const started = Date.now();
    const tick = () => {
      if (predicate()) return resolve();
      if (Date.now() - started > 2000) return reject(new Error('timed out'));
      setTimeout(tick, 5);
    };
    tick();
  });
}

test('Chromium: takeover happens in onDeterminingFilename, before the Save As dialog', async () => {
  const NB = loadBackground();
  const { api, calls, listeners } = fakeAPI({ answer: 'accepted', determiningFilename: true });
  NB.createBackground({ api, browserKind: 'chrome', features: { downloads: true }, pollConfig: false }).start();
  assert.ok(listeners.onDeterminingFilename, 'listens to onDeterminingFilename');
  assert.equal(listeners.onCreated, undefined, 'does not also take over in onCreated');

  let suggested = 0;
  const async = listeners.onDeterminingFilename(item, () => { suggested += 1; });
  assert.equal(async, true, 'tells the browser suggest() comes later');
  await waitFor(() => calls.some(([c]) => c === 'erase'));
  assert.deepEqual(calls.map(([c]) => c), ['pause', 'cancel', 'erase']);
  assert.equal(suggested, 0, 'accepted: the browser never continues to its Save As dialog');
});

test('Chromium: a declined download is resumed and continues normally', async () => {
  const NB = loadBackground();
  const { api, calls, listeners } = fakeAPI({ answer: 'rejected', determiningFilename: true });
  NB.createBackground({ api, browserKind: 'chrome', features: { downloads: true }, pollConfig: false }).start();
  let suggested = 0;
  listeners.onDeterminingFilename(item, () => { suggested += 1; });
  await waitFor(() => suggested === 1);
  assert.deepEqual(calls.map(([c]) => c), ['pause', 'resume']);
});

test('Chromium: ineligible downloads continue at once', async () => {
  const NB = loadBackground();
  const { api, calls, listeners } = fakeAPI({ answer: 'accepted', determiningFilename: true });
  NB.createBackground({ api, browserKind: 'chrome', features: { downloads: true }, pollConfig: false }).start();
  let suggested = 0;
  listeners.onDeterminingFilename(Object.assign({}, item, { byExtensionId: 'ext' }), () => { suggested += 1; });
  await waitFor(() => suggested === 1);
  assert.deepEqual(calls, []);
});

test('Firefox (no onDeterminingFilename): takeover stays on onCreated', async () => {
  const NB = loadBackground();
  const { api, calls, listeners } = fakeAPI({ answer: 'accepted', determiningFilename: false });
  NB.createBackground({ api, browserKind: 'firefox', features: { downloads: true }, pollConfig: false }).start();
  assert.ok(listeners.onCreated);
  listeners.onCreated(item);
  await waitFor(() => calls.some(([c]) => c === 'erase'));
  assert.deepEqual(calls.map(([c]) => c), ['pause', 'cancel', 'erase']);
});

/** A fake API for explicit commands: records native messages; cookie forwarding is allowed. */
function commandAPI({ nativeError } = {}) {
  const sent = [];
  const listeners = {};
  const event = (name) => ({ addListener: (fn) => { listeners[name] = fn; } });
  const api = {
    runtime: {
      id: 'ext',
      getManifest: () => ({ version: '1.0.0' }),
      onMessage: event('onMessage'),
      sendNativeMessage: async (_host, msg) => {
        if (nativeError) throw new Error(nativeError);
        sent.push(msg);
        if (msg.type === 'getConfig') return { v: 1, type: 'config', requestId: msg.requestId, config: Object.assign({ acceptCookies: true }, CONFIG) };
        if (msg.type === 'ping') return { v: 1, type: 'pong', requestId: msg.requestId, appVersion: '1.0.0' };
        return { v: 1, type: 'accepted', requestId: msg.requestId, downloadIDs: ['d1'] };
      },
    },
    cookies: { getAll: async () => [{ name: 'SID', value: 'normal-profile-session' }] },
    permissions: { contains: async () => true },
    tabs: { get: async (id) => ({ id, url: 'https://www.youtube.com/watch?v=jNQXAC9IVRw', title: 'Video', incognito: id === 2 }) },
    storage: { local: { get: async (d) => (typeof d === 'object' && d ? Object.assign({}, d) : {}), set: async () => {} } },
  };
  return { api, sent, listeners };
}

function command(listeners, msg, sender) {
  return new Promise((resolve) => { listeners.onMessage(msg, sender || { id: 'ext' }, resolve); });
}

test('Private windows: requests never carry cookies (they would be the normal profile’s)', async () => {
  const NB = loadBackground();
  const { api, sent, listeners } = commandAPI();
  NB.createBackground({ api, browserKind: 'chrome', features: { downloads: false, cookies: true }, pollConfig: false }).start();
  const url = 'https://files.example.com/report.pdf';
  assert.equal((await command(listeners, { cmd: 'nexus:sendUrl', url, incognito: true })).ok, true);
  const privateRequest = sent.find((m) => m.type === 'download');
  assert.ok(privateRequest);
  assert.ok(!JSON.stringify(privateRequest).includes('normal-profile-session'), 'no cookies from a private window');
  sent.length = 0;
  assert.equal((await command(listeners, { cmd: 'nexus:sendUrl', url, incognito: false })).ok, true);
  assert.ok(JSON.stringify(sent.find((m) => m.type === 'download')).includes('normal-profile-session'), 'normal windows still forward them when allowed');
  // The site video button in a private tab: flagged private, no cookies.
  sent.length = 0;
  await command(listeners, { cmd: 'nexus:sendSiteVideo', url: 'https://www.youtube.com/watch?v=jNQXAC9IVRw', tabId: 2 });
  const site = sent.find((m) => m.type === 'download');
  assert.ok(site && JSON.stringify(site).includes('"incognito":true'));
  assert.ok(!JSON.stringify(site).includes('normal-profile-session'));
});

test('A missing native host is reported as such, not as "Nexus is not running"; refused X sub-pages are not sent', async () => {
  const NB = loadBackground();
  const missing = commandAPI({ nativeError: 'Specified native messaging host not found.' });
  NB.createBackground({ api: missing.api, browserKind: 'chrome', features: {}, pollConfig: false }).start();
  const reply = await command(missing.listeners, { cmd: 'nexus:sendSiteVideo', url: 'https://www.youtube.com/watch?v=jNQXAC9IVRw', tabId: 1 });
  assert.deepEqual([reply.ok, reply.reason], [false, 'host-missing']);
  const status = await command(missing.listeners, { cmd: 'nexus:status' });
  assert.equal(status.connected, false);
  assert.equal(status.hostMissing, true);

  const NB2 = loadBackground();
  const ok = commandAPI();
  NB2.createBackground({ api: ok.api, browserKind: 'chrome', features: {}, pollConfig: false }).start();
  const likes = await command(ok.listeners, { cmd: 'nexus:sendSiteVideo', url: 'https://x.com/user/status/1600649710662213632/likes', tabId: 1 });
  assert.deepEqual([likes.ok, likes.reason], [false, 'invalid']);
  assert.equal(ok.sent.filter((m) => m.type === 'download').length, 0);
});

test('Site engine button: only the tab’s own page goes to Nexus, flagged for the site engine', async () => {
  const NB = loadBackground();
  const { api, sent, listeners } = commandAPI();
  api.tabs.get = async (id) => ({ id, url: 'https://www.ted.com/talks/some_talk', title: 'A talk', incognito: false });
  NB.createBackground({ api, browserKind: 'chrome', features: {}, pollConfig: false }).start();
  const ok = await command(listeners, { cmd: 'nexus:sendSiteVideo', url: 'https://www.ted.com/talks/some_talk', generic: true, tabId: 3 });
  assert.equal(ok.ok, true);
  const msg = sent.find((m) => m.type === 'download');
  assert.ok(msg && JSON.stringify(msg).includes('"siteEngine":true') && JSON.stringify(msg).includes('"explicit":true'));
  sent.length = 0;
  const other = await command(listeners, { cmd: 'nexus:sendSiteVideo', url: 'https://evil.example/elsewhere', generic: true, tabId: 3 });
  assert.deepEqual([other.ok, other.reason], [false, 'invalid'], 'an address other than the tab’s page is refused');
  assert.equal(sent.filter((m) => m.type === 'download').length, 0);
});

test('Download this playlist: the tab’s own playlist page only, explicit', async () => {
  const NB = loadBackground();
  const { api, sent, listeners } = commandAPI();
  api.tabs.get = async (id) => ({ id, url: 'https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf', title: 'Talks', incognito: false });
  NB.createBackground({ api, browserKind: 'chrome', features: {}, pollConfig: false }).start();
  const ok = await command(listeners, { cmd: 'nexus:sendPlaylist', tabId: 4, url: 'https://www.youtube.com/playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf' });
  assert.equal(ok.ok, true);
  const msg = sent.find((m) => m.type === 'download');
  assert.ok(msg && JSON.stringify(msg).includes('playlist?list=PLrAXtmErZgOeiKm4sgNOknGvNjby9efdf') && JSON.stringify(msg).includes('"explicit":true'));
  const other = await command(listeners, { cmd: 'nexus:sendPlaylist', tabId: 4, url: 'https://www.youtube.com/playlist?list=PLzzzzzzzzzzzzzzzzzz' });
  assert.deepEqual([other.ok, other.reason], [false, 'invalid']);
});
