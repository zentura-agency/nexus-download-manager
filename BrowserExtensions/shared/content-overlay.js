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
    // One self-contained design: nothing from the page can reach it (closed shadow root, every
    // control reset with `all: unset`), sizes in px so page zoom and fonts can't misalign it.
    style.textContent = `
      :host { all: initial; }
      *, *::before, *::after { box-sizing: border-box; }
      .chip { position: fixed; pointer-events: auto; display: none; align-items: stretch; height: 34px;
        border-radius: 999px; overflow: hidden; touch-action: none; user-select: none; -webkit-user-select: none;
        color: #fff; background: linear-gradient(135deg, #5b21b6 0%, #2563eb 100%);
        box-shadow: 0 6px 20px rgba(15, 23, 42, .35), inset 0 0 0 1px rgba(255, 255, 255, .16);
        font: 600 13px/1 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
        letter-spacing: .01em; -webkit-font-smoothing: antialiased; }
      .chip.audio { background: linear-gradient(135deg, #0f766e 0%, #2563eb 100%); }
      .chip button { all: unset; box-sizing: border-box; display: inline-flex; align-items: center; justify-content: center;
        height: 100%; color: inherit; cursor: pointer; font: inherit; }
      .btn { gap: 7px; padding: 0 12px; cursor: grab; white-space: nowrap; }
      .chip.dragging .btn { cursor: grabbing; }
      .btn svg { width: 15px; height: 15px; flex: none; }
      .sep { width: 1px; margin: 8px 0; background: rgba(255, 255, 255, .3); flex: none; }
      .x { width: 32px; font-size: 16px; }
      .btn:hover, .x:hover { background: rgba(255, 255, 255, .15); }
      .btn:focus-visible, .x:focus-visible { box-shadow: inset 0 0 0 2px #bae6fd; }
      .panel { --bg: #ffffff; --fg: #0f172a; --muted: #64748b; --line: rgba(15, 23, 42, .10);
        --hover: rgba(37, 99, 235, .08); --accent: #2563eb; --primary: rgba(37, 99, 235, .07); --ok: #15803d; --err: #b91c1c;
        position: fixed; pointer-events: auto; display: none; overflow: auto; overscroll-behavior: contain;
        background: var(--bg); color: var(--fg); border: 1px solid var(--line); border-radius: 14px; padding: 6px;
        box-shadow: 0 18px 48px rgba(2, 6, 23, .35);
        font: 400 13px/1.4 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
        -webkit-font-smoothing: antialiased; text-align: left; }
      .head { display: flex; align-items: flex-start; gap: 10px; padding: 10px 8px 8px 10px; }
      .head .t { flex: 1; min-width: 0; }
      .eyebrow { display: block; font-size: 11px; font-weight: 600; letter-spacing: .06em; text-transform: uppercase; color: var(--muted); }
      .title { display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden;
        font-size: 14px; font-weight: 650; line-height: 1.3; word-break: break-word; }
      .eyebrow + .title { margin-top: 3px; }
      .close { all: unset; flex: none; width: 26px; height: 26px; border-radius: 999px; display: grid; place-items: center;
        color: var(--muted); cursor: pointer; font-size: 16px; line-height: 1; }
      .close:hover { background: var(--hover); color: var(--fg); }
      .close:focus-visible { box-shadow: 0 0 0 2px var(--accent); }
      .item { all: unset; box-sizing: border-box; display: flex; width: 100%; align-items: center; gap: 10px;
        padding: 9px 10px; border-radius: 10px; cursor: pointer; color: var(--fg); font: inherit; }
      .item:hover { background: var(--hover); }
      .item:focus-visible { background: var(--hover); box-shadow: inset 0 0 0 2px var(--accent); }
      .item.primary { background: var(--primary); }
      .item.primary:hover { background: var(--hover); }
      .kind { flex: none; font-size: 10px; font-weight: 700; letter-spacing: .04em; line-height: 1; padding: 5px 7px;
        border-radius: 6px; background: var(--accent); color: #fff; max-width: 96px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
      .kind.audio { background: #0f766e; }
      .kind.site { background: linear-gradient(135deg, #5b21b6, #2563eb); }
      .label { flex: 1; min-width: 0; }
      .name { display: block; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: 550; }
      .sub { display: block; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 11.5px; color: var(--muted); margin-top: 1px; }
      .size { flex: none; color: var(--muted); font-size: 12px; font-variant-numeric: tabular-nums; }
      .divider { height: 1px; background: var(--line); margin: 4px 8px; }
      .note { color: var(--muted); padding: 6px 10px 8px; font-size: 12px; }
      .status { margin: 4px 6px 6px; padding: 8px 10px; border-radius: 8px; font-size: 12.5px; font-weight: 600; background: var(--hover); }
      .status.ok { color: var(--ok); } .status.err { color: var(--err); }
      @media (prefers-color-scheme: dark) {
        .panel { --bg: #0f172a; --fg: #f1f5f9; --muted: #94a3b8; --line: rgba(255, 255, 255, .10);
          --hover: rgba(255, 255, 255, .07); --accent: #3b82f6; --primary: rgba(99, 102, 241, .16); --ok: #4ade80; --err: #f87171; }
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
    const separator = document.createElement('span');
    separator.className = 'sep';
    separator.setAttribute('aria-hidden', 'true');
    chip.append(button, separator, closeButton);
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
    if (panel.style.display === 'block') placePanel();
  }

  /** Opens the panel next to the button, fully inside the window whatever its size. */
  function placePanel() {
    const p = Pol.overlayPanelPosition(chip.getBoundingClientRect(), window.innerWidth, window.innerHeight, 360, 440);
    panel.style.left = p.left + 'px';
    panel.style.top = p.top + 'px';
    panel.style.width = p.width + 'px';
    panel.style.maxHeight = p.maxHeight + 'px';
  }

  function show(el, options) {
    if (dismissed) return;
    build();
    target = el;
    targetKind = kindOf(el);
    docked = !!(options && options.docked);
    const audio = targetKind === 'audio';
    chip.classList.toggle('audio', audio);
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
    // The video's own title heads the panel; "Download with Nexus" when the page doesn't say.
    const title = Pol.pickMediaTitle(titleSources(target), location.href);
    panel.style.display = 'block';
    panel.replaceChildren(header(title), note('Looking for media on this page\u2026'));
    placePanel();
    const reply = await send({ cmd: 'nexus:getMedia' });
    const items = Pol.overlayItems(reply && reply.items, directSource(target), targetKind);
    const streaming = !!(reply && reply.blobStream) || Pol.isStreamPlayer(target && (target.currentSrc || target.src));
    panel.replaceChildren(header(title));
    // YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn: Nexus reads the video's own page.
    const site = currentSiteTarget();
    const hint = site ? '' : Pol.siteVideoHint(location.href);
    let primary = false;
    if (site) {
      panel.append(siteButton(site, title));
      primary = true;
    } else if (!hint && targetKind === 'video' && (streaming || items.length === 0) && Pol.isWebVideoPage(location.href)) {
      // Any other site whose player streams in pieces: Nexus's site engine reads the page itself.
      panel.append(webButton(title));
      primary = true;
    }
    if (items.length > 0) {
      if (primary) panel.append(divider());
      const names = Pol.numberDuplicateTitles(items.map((i) => Pol.mediaItemLabel(i).title));
      items.forEach((item, i) => panel.append(itemButton(item, names[i])));
    }
    if (hint && items.length === 0) {
      panel.append(note(hint));
    } else if (!primary && items.length === 0) {
      const what = targetKind === 'audio' ? 'audio' : 'video';
      panel.append(note(Pol.emptyMediaMessage(what, {
        blobStream: streaming,
        playing: !!(target && target.paused === false && target.currentTime > 1),
      })));
    } else {
      panel.append(note(primary ? 'Next, you choose video or audio and the quality in Nexus.'
        : 'Next, you choose the quality and where to save it.'));
    }
    placePanel();
  }

  function header(title) {
    const div = document.createElement('div');
    div.className = 'head';
    const text = document.createElement('div');
    text.className = 't';
    const main = document.createElement('div');
    main.className = 'title';
    if (title) {
      const eyebrow = document.createElement('span');
      eyebrow.className = 'eyebrow';
      eyebrow.textContent = 'Download with Nexus';
      main.textContent = title;
      main.title = title;
      text.append(eyebrow, main);
    } else {
      main.textContent = 'Download with Nexus';
      text.append(main);
    }
    const close = document.createElement('button');
    close.className = 'close';
    close.type = 'button';
    close.setAttribute('aria-label', 'Close');
    close.textContent = '\u00d7';
    close.addEventListener('click', (e) => { e.stopPropagation(); panel.style.display = 'none'; });
    div.append(text, close);
    return div;
  }

  function divider() {
    const div = document.createElement('div');
    div.className = 'divider';
    return div;
  }

  /** One row: a badge, a name with a detail line under it, and an optional size. */
  function row(badge, badgeClass, name, sub, size) {
    const b = document.createElement('button');
    b.className = 'item';
    b.type = 'button';
    const kind = document.createElement('span');
    kind.className = 'kind' + (badgeClass ? ' ' + badgeClass : '');
    kind.textContent = badge;
    const label = document.createElement('span');
    label.className = 'label';
    const n = document.createElement('span');
    n.className = 'name';
    n.textContent = name;
    label.append(n);
    if (sub) {
      const d = document.createElement('span');
      d.className = 'sub';
      d.textContent = sub;
      label.append(d);
    }
    b.append(kind, label);
    if (size) {
      const sz = document.createElement('span');
      sz.className = 'size';
      sz.textContent = size;
      b.append(sz);
    }
    return b;
  }

  /** Shows the result of a click under the list. */
  function showStatus(reply, okText) {
    panel.querySelectorAll('.status').forEach((el) => el.remove());
    const status = document.createElement('div');
    status.className = 'status';
    panel.append(status);
    if (reply && reply.ok) {
      status.className = 'status ok';
      status.textContent = okText;
      setTimeout(hide, 1500);
      return;
    }
    const reason = reply && reply.reason;
    status.className = 'status err';
    status.textContent = reason === 'host-missing'
      ? 'Nexus isn\u2019t set up for this browser yet: in Nexus, open Tools \u2192 Browser Integration.'
      : reason === 'app-unavailable'
        ? 'Nexus isn\u2019t running. Open Nexus, then try again.'
        : 'Nexus couldn\u2019t take this video (' + (reason || 'error') + ').';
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
      // LinkedIn feed posts carry their id on the post element (data-urn), not in a link.
      const urn = node.getAttribute ? (node.getAttribute('data-urn') || node.getAttribute('data-id') || '') : '';
      const activity = /^urn:li:activity:([0-9]{10,25})$/.exec(urn);
      if (activity) {
        const permalink = 'https://www.linkedin.com/feed/update/urn:li:activity:' + activity[1] + '/';
        if (!links.includes(permalink)) links.push(permalink);
      }
      for (const a of node.querySelectorAll('a[href]')) {
        if (links.length >= 200) break;
        if (a.href && !links.includes(a.href)) links.push(a.href);
      }
      if (node.tagName === 'ARTICLE') break;
    }
    return links;
  }

  function siteButton(site, title) {
    const b = row(site.name, 'site', 'Download this video', 'Video or audio, any quality \u00b7 ' + site.name);
    b.classList.add('primary');
    b.title = site.url;
    b.addEventListener('click', async (e) => {
      e.stopPropagation();
      // Worked out again now: the page may have moved on to another video since the list opened.
      const now = currentSiteTarget() || site;
      const reply = await send({ cmd: 'nexus:sendSiteVideo', url: now.url, mediaTitle: title || Pol.pickMediaTitle(titleSources(target), location.href) });
      showStatus(reply, 'Opened in Nexus \u2013 choose video or audio there.');
    });
    return b;
  }

  /** A detected stream or file; `name` is its numbered title when two would read the same. */
  function itemButton(item, name) {
    const label = Pol.mediaItemLabel(item);
    // Streams: the playlist's own size is not the video's, so none is shown.
    const size = item.kind === 'hls' || item.kind === 'dash' ? '' : Pol.formatBytes(item.size);
    const b = row(label.badge, label.badge === 'AUDIO' ? 'audio' : '', name || label.title, label.detail, size);
    b.title = label.detail + '\n' + item.url;
    b.addEventListener('click', async (e) => {
      e.stopPropagation();
      const mediaTitle = Pol.pickMediaTitle(titleSources(target), location.href);
      const reply = await send({ cmd: 'nexus:downloadMedia', url: item.url, direct: item.source === 'element', mediaTitle });
      showStatus(reply, 'Opened in Nexus – choose the quality there.');
    });
    return b;
  }

  /** Any other site: the page itself goes to Nexus's site engine (yt-dlp reads about 1,800 sites). */
  function webButton(title) {
    let host = '';
    try { host = new URL(location.href).hostname.replace(/^www\./, ''); } catch (_) { /* keep empty */ }
    const b = row('VIDEO', 'site', 'Download this video', 'Read by Nexus\u2019s site engine' + (host ? ' \u00b7 ' + host : ''));
    b.classList.add('primary');
    b.title = location.href;
    b.addEventListener('click', async (e) => {
      e.stopPropagation();
      const reply = await send({ cmd: 'nexus:sendSiteVideo', url: location.href, generic: true, mediaTitle: title || '' });
      showStatus(reply, 'Opened in Nexus \u2013 choose video or audio there.');
    });
    return b;
  }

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
