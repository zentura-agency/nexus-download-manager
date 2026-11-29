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
  // B19: the button shows on its own for the page's main player, can be dragged, and can be
  // closed. Both the drag offset and "closed" last for this page view only; a reload resets them.
  let chip = null;              // container: [download button][×]
  let closeButton = null;
  let dismissed = false;
  let dragOffset = { dx: 0, dy: 0 };
  let drag = null;              // { startX, startY, baseDx, baseDy, moved }
  let suppressClick = false;
  let primary = null;           // main player shown automatically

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
    // B31: sites such as Reddit hide undefined custom elements (`:not(:defined) { visibility: hidden }`).
    // Inline !important declarations win over any page stylesheet rule.
    for (const [k, v] of [['position', 'fixed'], ['top', '0'], ['left', '0'], ['width', '0'], ['height', '0'],
      ['z-index', '2147483647'], ['pointer-events', 'none'], ['visibility', 'visible'], ['display', 'block'],
      ['opacity', '1'], ['transform', 'none'], ['filter', 'none'], ['contain', 'none']]) {
      host.style.setProperty(k, v, 'important');
    }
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
      .chip { position: fixed; pointer-events: auto; display: none; align-items: center; gap: 2px;
        touch-action: none; user-select: none; -webkit-user-select: none; }
      .chip .btn { position: static; display: inline-flex; cursor: grab; border-radius: 8px 0 0 8px; }
      .chip.dragging .btn { cursor: grabbing; }
      .x { pointer-events: auto; border: 0; border-radius: 0 8px 8px 0; padding: 7px 8px; cursor: pointer;
        font: 700 12px/1 -apple-system, sans-serif; color: #fff; background: rgba(30,27,75,.92);
        box-shadow: 0 4px 14px rgba(0,0,0,.35); }
      .x:hover { background: #b91c1c; }
      .x:focus-visible { outline: 2px solid #7dd3fc; outline-offset: 2px; }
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
    button.title = 'Drag to move \u00b7 click to download';
    button.addEventListener('click', (e) => {
      e.preventDefault(); e.stopPropagation();
      if (suppressClick) { suppressClick = false; return; } // the press was a drag
      togglePanel();
    }, true);
    button.addEventListener('mouseenter', () => clearTimeout(hideTimer));
    closeButton = document.createElement('button');
    closeButton.className = 'x';
    closeButton.type = 'button';
    closeButton.textContent = '\u00d7';
    closeButton.title = 'Hide until this page is loaded again';
    closeButton.setAttribute('aria-label', 'Hide the Nexus download button on this page');
    closeButton.addEventListener('click', (e) => {
      e.preventDefault(); e.stopPropagation();
      dismissed = true;
      hide();
    }, true);
    chip = document.createElement('div');
    chip.className = 'chip';
    chip.append(button, closeButton);
    chip.addEventListener('mouseenter', () => clearTimeout(hideTimer));
    button.addEventListener('pointerdown', onDragStart);
    panel = document.createElement('div');
    panel.className = 'panel';
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-label', 'Nexus media downloads');
    panel.addEventListener('mouseenter', () => clearTimeout(hideTimer));
    shadow.append(style, chip, panel);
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
    const box = chip.getBoundingClientRect();
    pos = Pol.clampOverlayPosition(pos, dragOffset, window.innerWidth, window.innerHeight, box.width, box.height);
    chip.style.left = pos.left + 'px';
    chip.style.top = pos.top + 'px';
    if (panel.style.display === 'block') {
      panel.style.left = Math.max(8, Math.min(window.innerWidth - 348, pos.left - 200)) + 'px';
      const below = pos.top + 36;
      panel.style.top = (below + 320 > window.innerHeight ? Math.max(8, pos.top - 330) : below) + 'px';
    }
  }

  function show(el, options) {
    if (dismissed) return;
    build();
    target = el;
    targetKind = kindOf(el);
    docked = !!(options && options.docked);
    const audio = targetKind === 'audio';
    button.classList.toggle('audio', audio);
    button.querySelector('.label').textContent = audio ? 'Download this audio' : 'Download this video';
    button.setAttribute('aria-label', audio ? 'Download this audio with Nexus' : 'Download this video with Nexus');
    chip.style.display = 'inline-flex';
    place();
    clearTimeout(hideTimer);
    // The main player keeps its button; another player's button fades after a pause and the
    // button goes back to the main player. A docked audio button stays while it plays.
    if (!docked && el !== primary) {
      hideTimer = setTimeout(() => {
        if (panel.style.display === 'block' || drag) return;
        if (primary && primary.isConnected) show(primary); else hide();
      }, HIDE_DELAY_MS);
    }
  }

  function hide() {
    clearTimeout(hideTimer);
    if (chip) chip.style.display = 'none';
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

  // ---------------------------------------------------------------- drag (B19)

  function onDragStart(e) {
    if (e.button !== 0) return;
    drag = { startX: e.clientX, startY: e.clientY, baseDx: dragOffset.dx, baseDy: dragOffset.dy, moved: false };
    try { button.setPointerCapture(e.pointerId); } catch (_) { /* capture optional */ }
    button.addEventListener('pointermove', onDragMove);
    button.addEventListener('pointerup', onDragEnd, { once: true });
    button.addEventListener('pointercancel', onDragEnd, { once: true });
  }

  function onDragMove(e) {
    if (!drag) return;
    const dx = e.clientX - drag.startX;
    const dy = e.clientY - drag.startY;
    if (!drag.moved && Math.hypot(dx, dy) < 4) return; // a click, not a drag
    drag.moved = true;
    chip.classList.add('dragging');
    clearTimeout(hideTimer);
    dragOffset = { dx: drag.baseDx + dx, dy: drag.baseDy + dy };
    place();
  }

  function onDragEnd() {
    button.removeEventListener('pointermove', onDragMove);
    if (drag && drag.moved) suppressClick = true;
    drag = null;
    chip.classList.remove('dragging');
  }

  // ---------------------------------------------------------------- main player on page load (B19)

  function findPrimary() {
    if (dismissed || !enabled) return;
    const list = Pol.queryAllDeep(document, 'video, audio', 100);
    const rects = list.map((el) => el.getBoundingClientRect());
    const kinds = list.map((el) => kindOf(el));
    const i = Pol.primaryMediaIndex(rects, kinds, window.innerWidth, window.innerHeight);
    const found = i >= 0 ? list[i] : null;
    if (found && found !== primary) {
      primary = found;
      if (!(panel && panel.style.display === 'block') && (!target || target === primary || !target.isConnected || docked === false)) show(primary);
    } else if (!found && primary && !primary.isConnected) {
      primary = null;
      if (target && !target.isConnected) hide();
    }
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
    // YouTube, Dailymotion, Facebook, Instagram, X: Nexus reads the video's own page.
    const site = currentSiteTarget();
    if (site) {
      panel.append(siteButton(site));
      if (items.length === 0) {
        panel.append(note('Next, you choose video or audio and the quality.'));
        return;
      }
    } else {
      const hint = Pol.siteVideoHint(location.href);
      if (hint) {
        panel.append(note(hint));
        if (items.length === 0) return;
      }
    }
    if (items.length === 0) {
      const what = targetKind === 'audio' ? 'audio' : 'video';
      panel.append(note(Pol.emptyMediaMessage(what, {
        blobStream: !!(reply && reply.blobStream) || Pol.isStreamPlayer(target && (target.currentSrc || target.src)),
        playing: !!(target && target.paused === false && target.currentTime > 1),
      })));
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

  /** The supported-site video for the player the button is on (the main player is the page's own video). */
  function currentSiteTarget() {
    return Pol.siteVideoTarget(location.href, nearbyLinks(target), { preferPage: !!target && target === primary });
  }

  /** Links around the player (a feed post's own permalink), nearest first, at most 200. */
  function nearbyLinks(el) {
    const links = [];
    let node = el;
    for (let depth = 0; node && depth < 12 && links.length < 200; depth += 1, node = node.parentElement) {
      if (!node.querySelectorAll) continue;
      for (const a of node.querySelectorAll('a[href]')) {
        if (links.length >= 200) break;
        if (a.href && !links.includes(a.href)) links.push(a.href);
      }
      if (node.tagName === 'ARTICLE') break;
    }
    return links;
  }

  function siteButton(site) {
    const b = document.createElement('button');
    b.className = 'item';
    b.type = 'button';
    const kind = document.createElement('span');
    kind.className = 'kind';
    kind.textContent = site.name;
    const name = document.createElement('span');
    name.className = 'name';
    name.textContent = 'Download this video';
    name.title = site.url;
    b.append(kind, name);
    b.addEventListener('click', async (e) => {
      e.stopPropagation();
      const status = document.createElement('div');
      status.className = 'status';
      status.textContent = 'Sending to Nexus…';
      panel.append(status);
      // Worked out again now: the page may have moved on to another video since the list opened.
      const now = currentSiteTarget() || site;
      const mediaTitle = Pol.pickMediaTitle(titleSources(target), location.href);
      const reply = await send({ cmd: 'nexus:sendSiteVideo', url: now.url, mediaTitle });
      if (reply && reply.ok) {
        status.className = 'status ok';
        status.textContent = 'Opened in Nexus \u2013 choose video or audio there.';
        setTimeout(hide, 1500);
      } else {
        status.className = 'status err';
        const reason = reply && reply.reason;
        status.textContent = reason === 'host-missing'
          ? 'Nexus isn’t set up for this browser yet: in Nexus, open Tools → Browser Integration.'
          : reason === 'app-unavailable'
            ? 'Nexus isn’t running. Open Nexus, then try again.'
            : 'Nexus couldn’t take this video (' + (reason || 'error') + ').';
      }
    });
    return b;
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
      const mediaTitle = Pol.pickMediaTitle(titleSources(target), location.href);
      const reply = await send({ cmd: 'nexus:downloadMedia', url: item.url, direct: item.source === 'element', mediaTitle });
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

  /**
   * Title candidates for the player the user clicked (U6). Reads only visible text and meta tags;
   * never paths. Feed pages (Reddit, news sites) have one title per post, not per tab.
   */
  function titleSources(el) {
    const meta = (sel) => { const m = document.querySelector(sel); return m ? m.getAttribute('content') : ''; };
    let post = '';
    if (el && typeof el.closest === 'function') {
      // Walk out of shadow roots: the player may live inside web components.
      let node = el;
      for (let i = 0; i < 12 && node && !post; i += 1) {
        const r = node.closest ? node.closest('shreddit-post, article, [data-testid="post-container"], [role="article"]') : null;
        if (r) {
          post = r.getAttribute('post-title') || r.getAttribute('aria-label') || '';
          if (!post) {
            const h = r.querySelector('[slot="title"], h1, h2, h3');
            post = h ? h.textContent : '';
          }
        }
        const root = node.getRootNode ? node.getRootNode() : null;
        node = root && root.host ? root.host : null;
      }
    }
    let structured = '';
    try {
      for (const s of document.querySelectorAll('script[type="application/ld+json"]')) {
        const data = JSON.parse(s.textContent || 'null');
        const list = Array.isArray(data) ? data : [data];
        const v = list.find((d) => d && /VideoObject|AudioObject/.test(String(d['@type'])));
        if (v && v.name) { structured = String(v.name); break; }
      }
    } catch (_) { /* malformed structured data */ }
    // Video sites that change videos in place (YouTube, Instagram…) keep the first video's Open
    // Graph and structured data: they count only when og:url is still this page.
    const ogURL = meta('meta[property="og:url"]');
    const fresh = !ogURL || !Pol.isSiteVideoPage(location.href) || Pol.sameSitePage(ogURL, location.href);
    return { post, openGraph: fresh ? meta('meta[property="og:title"]') : '', structured: fresh ? structured : '',
      document: document.title };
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
    // Show the button for the main player as soon as the page has one; players often appear late.
    findPrimary();
    let checks = 0;
    const timer = setInterval(() => { findPrimary(); if (++checks >= 20) clearInterval(timer); }, 1000);
    new MutationObserver(() => { if (!primary || !primary.isConnected) findPrimary(); })
      .observe(document.documentElement, { childList: true, subtree: true });
    window.addEventListener('scroll', () => findPrimary(), { passive: true });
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
    // In-page navigation (YouTube, X, Instagram and Facebook change videos without loading a page):
    // the open list and the button belong to the previous video, so they close, and the new page's
    // main player gets its button again.
    // (A docked audio button stays: that audio keeps playing across the navigation.)
    let lastHref = location.href;
    setInterval(() => {
      if (location.href === lastHref) return;
      lastHref = location.href;
      if (docked) {
        if (panel) panel.style.display = 'none';
        return;
      }
      hide();
      primary = null;
      findPrimary();
    }, 500);
    // Esc closes the open list only; the × button hides the download button for this page view.
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && panel && panel.style.display === 'block') panel.style.display = 'none'; }, true);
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
