/*
 * Nexus Download Manager — in-page "Download this video" button (IDM-style).
 *
 * When the pointer is over a large enough <video> (or a video is playing), a small floating
 * button appears at the video's top-right corner. Clicking it opens a panel listing the media
 * Nexus detected on this tab (HLS/DASH manifests and direct files found by the background
 * script, plus the video's own direct source). Choosing an item hands it to the Nexus app, which
 * shows its download pop-up with the available qualities.
 *
 * Nothing is downloaded without a click. DRM-protected media cannot be detected or downloaded.
 * The UI lives in a closed shadow root so page styles can't affect it and it can't read the page.
 */
(function () {
  'use strict';

  const api = (typeof browser !== 'undefined' && browser.runtime) ? browser : chrome;
  const Pol = globalThis.NexusPolicy;
  if (!api || !api.runtime || !Pol) return;
  if (window.__nexusOverlayLoaded) return;
  window.__nexusOverlayLoaded = true;

  const HIDE_DELAY_MS = 1800;
  let enabled = false;
  let host = null;
  let shadow = null;
  let button = null;
  let panel = null;
  let target = null;          // the <video>/<audio> the button is attached to
  let targetKind = 'video';   // 'video' | 'audio'
  let docked = false;         // button docked to the viewport corner (hidden audio player)
  let hideTimer = null;
  let rafPending = false;
  let lastPointer = { x: -1, y: -1 };

  function send(message) {
    return new Promise((resolve) => {
      try {
        const result = api.runtime.sendMessage(message, (reply) => {
          void (api.runtime.lastError);
          resolve(reply);
        });
        if (result && typeof result.then === 'function') result.then(resolve, () => resolve(null));
      } catch (_) { resolve(null); }
    });
  }

  // ---------------------------------------------------------------- UI construction

  function build() {
    if (host) return;
    host = document.createElement('nexus-download-overlay');
    host.style.cssText = 'position:fixed;top:0;left:0;width:0;height:0;z-index:2147483647;pointer-events:none;';
    shadow = host.attachShadow({ mode: 'closed' });
    const style = document.createElement('style');
    style.textContent = `
      :host { all: initial; }
      .btn { position: fixed; pointer-events: auto; display: none; align-items: center; gap: 6px;
        font: 600 12px/1 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
        color: #fff; background: linear-gradient(135deg, #4c1d95, #2563eb); border: 0; border-radius: 8px;
        padding: 7px 10px; cursor: pointer; box-shadow: 0 4px 14px rgba(0,0,0,.35); opacity: .96; }
      .btn:hover { opacity: 1; filter: brightness(1.08); }
      .btn:focus-visible { outline: 2px solid #7dd3fc; outline-offset: 2px; }
      .btn svg { width: 14px; height: 14px; }
      .btn.audio { background: linear-gradient(135deg, #0f766e, #2563eb); }
      .panel { position: fixed; pointer-events: auto; display: none; width: 340px; max-height: 320px; overflow: auto;
        font: 13px/1.35 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
        background: #fff; color: #111827; border-radius: 12px; box-shadow: 0 12px 32px rgba(0,0,0,.35); padding: 8px; }
      .title { font-weight: 700; padding: 6px 8px 8px; display: flex; justify-content: space-between; align-items: center; }
      .close { border: 0; background: transparent; font-size: 16px; cursor: pointer; color: inherit; }
      .item { display: flex; width: 100%; text-align: left; gap: 8px; align-items: center; border: 0; background: transparent;
        color: inherit; padding: 8px; border-radius: 8px; cursor: pointer; font: inherit; }
      .item:hover, .item:focus-visible { background: rgba(37,99,235,.12); outline: none; }
      .kind { font: 700 10px/1 -apple-system, sans-serif; padding: 4px 6px; border-radius: 5px; background: #2563eb; color: #fff; flex: none; }
      .name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; flex: 1; }
      .size { color: #6b7280; flex: none; font-variant-numeric: tabular-nums; }
      .note { color: #6b7280; padding: 6px 8px 8px; font-size: 12px; }
      .status { padding: 6px 8px; font-size: 12px; font-weight: 600; }
      .ok { color: #15803d; } .err { color: #b91c1c; }
      @media (prefers-color-scheme: dark) {
        .panel { background: #1f2937; color: #f3f4f6; }
        .note, .size { color: #9ca3af; }
        .ok { color: #4ade80; } .err { color: #f87171; }
      }`;
    button = document.createElement('button');
    button.className = 'btn';
    button.type = 'button';
    button.setAttribute('aria-label', 'Download this video with Nexus');
    button.innerHTML = '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"'
      + ' stroke-linejoin="round" aria-hidden="true"><path d="M8 2v9M4 7l4 4 4-4M3 14h10"/></svg><span class="label">Download this video</span>';
    button.addEventListener('click', (e) => { e.preventDefault(); e.stopPropagation(); togglePanel(); }, true);
    button.addEventListener('mouseenter', () => clearTimeout(hideTimer));
    panel = document.createElement('div');
    panel.className = 'panel';
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-label', 'Nexus media downloads');
    panel.addEventListener('mouseenter', () => clearTimeout(hideTimer));
    shadow.append(style, button, panel);
    (document.body || document.documentElement).appendChild(host);
  }

  // ---------------------------------------------------------------- positioning

  function kindOf(el) {
    if (el && el.__nexusKind) return el.__nexusKind;
    return el instanceof HTMLAudioElement ? 'audio' : 'video';
  }

  let deepCache = { at: 0, els: [] };
  function mediaElements() {
    const list = [];
    // Includes players inside open shadow roots; re-scanned at most once a second.
    if (Date.now() - deepCache.at > 1000) deepCache = { at: Date.now(), els: Pol.queryAllDeep(document, 'video, audio', 100) };
    for (const el of deepCache.els) {
      if (!el.isConnected) continue;
      const r = el.getBoundingClientRect();
      if (Pol.overlayEligible(r, window.innerWidth, window.innerHeight, kindOf(el))) list.push({ el, rect: r });
    }
    return list;
  }

  function videoUnderPointer() {
    const { x, y } = lastPointer;
    let best = null;
    for (const v of mediaElements()) {
      const r = v.rect;
      if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) {
        if (!best || r.width * r.height > best.rect.width * best.rect.height) best = v;
      }
    }
    return best;
  }

  function place() {
    if (!target || !button) return;
    let pos;
    if (docked) {
      // Hidden/custom audio player: dock to the bottom-right corner of the viewport.
      pos = { left: Math.max(8, window.innerWidth - 190), top: Math.max(8, window.innerHeight - 52) };
    } else {
      const r = target.getBoundingClientRect();
      if (!Pol.overlayEligible(r, window.innerWidth, window.innerHeight, targetKind)) { hide(); return; }
      pos = Pol.overlayButtonPosition(r, window.innerWidth, targetKind);
    }
    button.style.left = pos.left + 'px';
    button.style.top = pos.top + 'px';
    if (panel.style.display === 'block') {
      panel.style.left = Math.max(8, Math.min(window.innerWidth - 348, pos.left - 200)) + 'px';
      const below = pos.top + 36;
      panel.style.top = (below + 320 > window.innerHeight ? Math.max(8, pos.top - 330) : below) + 'px';
    }
  }

  function show(el, options) {
    build();
    target = el;
    targetKind = kindOf(el);
    docked = !!(options && options.docked);
    const audio = targetKind === 'audio';
    button.classList.toggle('audio', audio);
    button.querySelector('.label').textContent = audio ? 'Download this audio' : 'Download this video';
    button.setAttribute('aria-label', audio ? 'Download this audio with Nexus' : 'Download this video with Nexus');
    button.style.display = 'inline-flex';
    place();
    clearTimeout(hideTimer);
    // A docked button for playing audio stays while it plays; anchored buttons fade after a pause.
    if (!docked) hideTimer = setTimeout(() => { if (panel.style.display !== 'block') hide(); }, HIDE_DELAY_MS);
  }

  function hide() {
    clearTimeout(hideTimer);
    if (button) button.style.display = 'none';
    if (panel) panel.style.display = 'none';
    target = null;
    docked = false;
  }

  function onPointerMove(e) {
    lastPointer = { x: e.clientX, y: e.clientY };
    // While the panel is open, the user is choosing from it: never retarget or move it because
    // the pointer passes over another player on the way to the panel.
    if (panel && panel.style.display === 'block') return;
    if (rafPending || !enabled) return;
    rafPending = true;
    requestAnimationFrame(() => {
      rafPending = false;
      const hit = videoUnderPointer();
      if (hit && !(docked && hit.el === target)) show(hit.el);
    });
  }

  // ---------------------------------------------------------------- panel

  async function togglePanel() {
    if (panel.style.display === 'block') { panel.style.display = 'none'; return; }
    panel.style.display = 'block';
    place();
    panel.replaceChildren(header('Download with Nexus'), note('Looking for media on this page…'));
    const reply = await send({ cmd: 'nexus:getMedia' });
    const items = Pol.overlayItems(reply && reply.items, directSource(target), targetKind);
    panel.replaceChildren(header('Download with Nexus'));
    const siteNotice = Pol.protectedStreamNotice(location.href);
    if (siteNotice) {
      panel.append(note(siteNotice));
      if (items.length === 0) return;
    }
    if (items.length === 0) {
      const what = targetKind === 'audio' ? 'audio' : 'video';
      panel.append(note(reply && reply.blobStream
        ? 'No downloadable stream found yet. Play the ' + what + ' for a few seconds, then try again. DRM-protected media can’t be downloaded.'
        : 'No downloadable media found on this page yet. Play the ' + what + ', then try again.'));
      return;
    }
    for (const item of items) panel.append(itemButton(item));
    panel.append(note('Next, you choose the quality and where to save it.'));
  }

  function header(text) {
    const div = document.createElement('div');
    div.className = 'title';
    const span = document.createElement('span');
    span.textContent = text;
    const close = document.createElement('button');
    close.className = 'close';
    close.type = 'button';
    close.setAttribute('aria-label', 'Close');
    close.textContent = '×';
    close.addEventListener('click', (e) => { e.stopPropagation(); panel.style.display = 'none'; });
    div.append(span, close);
    return div;
  }

  function note(text) {
    const div = document.createElement('div');
    div.className = 'note';
    div.textContent = text;
    return div;
  }

  function itemButton(item) {
    const b = document.createElement('button');
    b.className = 'item';
    b.type = 'button';
    const kind = document.createElement('span');
    kind.className = 'kind';
    const label = Pol.mediaItemLabel(item);
    kind.textContent = label.badge;
    const name = document.createElement('span');
    name.className = 'name';
    name.textContent = label.title;
    name.title = label.detail + '\n' + item.url;
    const size = document.createElement('span');
    size.className = 'size';
    // Streams: the playlist's own size is not the video's, so none is shown.
    size.textContent = item.kind === 'hls' || item.kind === 'dash' ? '' : Pol.formatBytes(item.size);
    b.append(kind, name, size);
    b.addEventListener('click', async (e) => {
      e.stopPropagation();
      const status = document.createElement('div');
      status.className = 'status';
      status.textContent = 'Sending to Nexus…';
      panel.append(status);
      const reply = await send({ cmd: 'nexus:downloadMedia', url: item.url, direct: item.source === 'element' });
      if (reply && reply.ok) {
        status.className = 'status ok';
        status.textContent = 'Opened in Nexus \u2013 choose the quality there.';
        setTimeout(hide, 1500);
      } else {
        status.className = 'status err';
        status.textContent = reply && reply.reason === 'app-unavailable'
          ? 'Nexus isn’t running or isn’t connected to this browser.'
          : 'Nexus couldn’t take this media (' + ((reply && reply.reason) || 'error') + ').';
      }
    });
    return b;
  }

  function directSource(video) {
    if (!video) return null;
    const src = video.currentSrc || video.src || '';
    return /^https?:/i.test(src) ? src : null;
  }

  /** Stand-in target for media that plays without being attached to the page (new Audio()). */
  function detachedTarget(src, kind) {
    return { currentSrc: src, src, __nexusKind: kind, getBoundingClientRect: () => ({ width: 0, height: 0, top: 0, left: 0, bottom: 0, right: 0 }) };
  }

  // ---------------------------------------------------------------- start

  function enable() {
    if (enabled) return;
    enabled = true;
    document.addEventListener('pointermove', onPointerMove, { passive: true, capture: true });
    document.addEventListener('play', (e) => {
      const el = e.target;
      if (!(el instanceof HTMLMediaElement)) return;
      const kind = kindOf(el);
      if (panel && panel.style.display === 'block') return; // keep the open panel where it is
      if (Pol.overlayEligible(el.getBoundingClientRect(), window.innerWidth, window.innerHeight, kind)) {
        show(el);
      } else if (kind === 'audio') {
        // Audio without a visible player (custom UI or created in script): dock the button.
        show(el, { docked: true });
      }
    }, true);
    document.addEventListener('ended', (e) => { if (docked && e.target === target) hide(); }, true);
    // Playback reported by the page-world hook (content-main.js), including detached media.
    window.addEventListener('nexus:media-play', (e) => {
      const d = e && e.detail;
      if (!d || typeof d.src !== 'string' || d.attached === true) return; // attached media uses the DOM 'play' event
      if (panel && panel.style.display === 'block') return;
      if (d.kind === 'audio') show(detachedTarget(/^https?:/i.test(d.src) ? d.src : '', 'audio'), { docked: true });
    });
    window.addEventListener('scroll', () => { if (target) place(); }, { passive: true, capture: true });
    window.addEventListener('resize', () => { if (target) place(); }, { passive: true });
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape') hide(); }, true);
    document.addEventListener('fullscreenchange', () => {
      // Re-parent into the fullscreen element so the button stays visible in fullscreen video.
      if (!host) return;
      const parent = document.fullscreenElement || document.body || document.documentElement;
      if (host.parentNode !== parent) parent.appendChild(host);
    });
  }

  Promise.all([
    send({ cmd: 'nexus:contentHello' }),
    new Promise((resolve) => {
      const fallback = { nexusShowOverlay: true };
      try {
        // Promise-based in Firefox/Safari (`browser`), callback-based in Chrome.
        const result = api.storage.local.get(fallback, (v) => resolve(v || fallback));
        if (result && typeof result.then === 'function') result.then((v) => resolve(v || fallback), () => resolve(fallback));
      } catch (_) { resolve(fallback); }
    }),
  ]).then(([hello, prefs]) => {
    if (hello && hello.detectMedia && prefs && prefs.nexusShowOverlay !== false) enable();
  });
})();
