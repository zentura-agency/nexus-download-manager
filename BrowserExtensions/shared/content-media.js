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
    for (const c of resourceEntries()) {
      if (found.length >= MAX_CANDIDATES) break;
      if (reported.has(c.url)) continue;
      reported.add(c.url);
      found.push(c);
    }
    if (found.length > 0 || blobStream) {
      send({ cmd: 'nexus:mediaFound', candidates: found, pageTitle: document.title || null, blobStream });
    }
  }

  /**
   * Media the page has already loaded, from the Resource Timing list. This catches manifests
   * fetched before the extension's network listener woke up, and is Safari's only view of
   * script-loaded HLS/DASH (Safari has no webRequest). Entries carry no MIME type, so only URLs
   * with a media/manifest extension qualify; fetch/XHR-loaded files are reported with that
   * request type so the background treats them as stream segments, not videos.
   */
  function resourceEntries() {
    const Pol = globalThis.NexusPolicy;
    const out = [];
    let entries = [];
    try { entries = performance.getEntriesByType('resource'); } catch (_) { return out; }
    for (const e of entries.slice(-500)) {
      const url = e && e.name;
      if (!url || !/^https?:/i.test(url)) continue;
      const kind = Pol.mediaKind(url, '');
      if (!kind || kind === 'segment') continue;
      const viaScript = e.initiatorType === 'fetch' || e.initiatorType === 'xmlhttprequest';
      out.push({ url, mime: null, kind, source: 'performance', requestType: viaScript ? 'xmlhttprequest' : 'media',
        size: Number(e.decodedBodySize) > 0 ? Number(e.decodedBodySize) : null });
    }
    return out;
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
    try {
      new PerformanceObserver(() => scheduleScan()).observe({ type: 'resource', buffered: false });
    } catch (_) { /* Resource Timing observer unavailable */ }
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
    // Every frame runs this script; only the top frame answers so the reply is the page's links.
    if (msg && msg.cmd === 'nexus:collectLinks' && window === window.top) {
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
