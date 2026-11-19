/*
 * Nexus Download Manager — content script.
 *
 * - Media detection: scans <video>, <audio> and <source> elements (and re-scans on DOM
 *   changes / media events, throttled). blob: sources are not downloadable; the script
 *   only notes that a stream exists so the popup can say so. Nothing is ever downloaded
 *   automatically — candidates are listed in the popup and the app.
 * - "Download all links": answers { cmd: 'nexus:collectLinks' } with the page's anchors.
 */
(function () {
  'use strict';

  const api = (typeof browser !== 'undefined' && browser.runtime) ? browser : chrome;
  if (!api || !api.runtime || window.__nexusContentLoaded) return;
  window.__nexusContentLoaded = true;

  const MAX_LINKS = 2000;
  const MAX_CANDIDATES = 50;
  const SCAN_INTERVAL_MS = 1500;

  const reported = new Set();
  let detectMedia = false;
  let scanTimer = null;
  let lastScan = 0;

  function absolute(url) {
    try {
      return new URL(url, document.baseURI).href;
    } catch (_) {
      return null;
    }
  }

  function send(message) {
    try {
      const result = api.runtime.sendMessage(message);
      if (result && typeof result.catch === 'function') result.catch(() => {});
    } catch (_) { /* extension reloaded */ }
  }

  function scanMedia() {
    lastScan = Date.now();
    scanTimer = null;
    const found = [];
    let blobStream = false;
    const elements = globalThis.NexusPolicy.queryAllDeep(document, 'video, audio, video source, audio source', 400);
    for (const el of elements) {
      const sources = [el.currentSrc, el.src, el.getAttribute && el.getAttribute('src')];
      for (const raw of sources) {
        if (!raw || typeof raw !== 'string') continue;
        if (raw.startsWith('blob:') || raw.startsWith('mediasource:')) { blobStream = true; continue; }
        const url = absolute(raw);
        if (!url || !/^https?:/i.test(url) || reported.has(url)) continue;
        reported.add(url);
        found.push({ url, mime: el.type || el.getAttribute('type') || null });
        if (found.length >= MAX_CANDIDATES) break;
      }
    }
    if (found.length > 0 || blobStream) {
      send({ cmd: 'nexus:mediaFound', candidates: found, pageTitle: document.title || null, blobStream });
    }
  }

  function scheduleScan() {
    if (!detectMedia || scanTimer) return;
    const wait = Math.max(0, SCAN_INTERVAL_MS - (Date.now() - lastScan));
    scanTimer = setTimeout(scanMedia, wait);
  }

  function startMediaDetection() {
    scheduleScan();
    const observer = new MutationObserver((mutations) => {
      for (const m of mutations) {
        if (m.type === 'attributes' || m.addedNodes.length > 0) { scheduleScan(); return; }
      }
    });
    observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['src'] });
    document.addEventListener('loadedmetadata', scheduleScan, true);
    document.addEventListener('play', scheduleScan, true);
  }

  function collectLinks() {
    const links = [];
    const seen = new Set();
    for (const a of document.querySelectorAll('a[href]')) {
      const url = absolute(a.getAttribute('href'));
      if (!url || !/^https?:/i.test(url) || seen.has(url)) continue;
      seen.add(url);
      links.push(url);
      if (links.length >= MAX_LINKS) break;
    }
    return { links, pageURL: location.href };
  }

  api.runtime.onMessage.addListener((msg, _sender, sendResponse) => {
    if (msg && msg.cmd === 'nexus:collectLinks') {
      sendResponse(collectLinks());
      return false;
    }
    return false;
  });

  try {
    const hello = api.runtime.sendMessage({ cmd: 'nexus:contentHello' });
    Promise.resolve(hello).then((reply) => {
      detectMedia = !!(reply && reply.detectMedia);
      if (detectMedia) startMediaDetection();
    }, () => {});
  } catch (_) { /* extension context invalidated */ }
})();
