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
