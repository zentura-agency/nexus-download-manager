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
  const COMPACT_BELOW = 300;  // px: players narrower than this get the icon-only button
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

  // Icons: inline SVG on a 16 × 16 grid, drawn in the current text colour (built with DOM calls,
  // no markup parsing).
  const ICON_SHAPES = Object.freeze({
    download: [['path', { d: 'M8 2.25v8.5M4.5 7.25 8 10.75l3.5-3.5M3 13.75h10' }]],
    close: [['path', { d: 'M4.25 4.25l7.5 7.5M11.75 4.25l-7.5 7.5' }]],
    video: [['rect', { x: '1.75', y: '3.25', width: '12.5', height: '9.5', rx: '2.25' }],
      ['path', { d: 'M6.75 6.1v3.8L9.9 8z', fill: 'currentColor' }]],
    stream: [['path', { d: 'M8 2 14 5 8 8 2 5z' }], ['path', { d: 'M2 8l6 3 6-3M2 11l6 3 6-3' }]],
    audio: [['path', { d: 'M6 12V3.6l7-1.35v8.4' }], ['circle', { cx: '4.25', cy: '12', r: '1.75' }],
      ['circle', { cx: '11.25', cy: '10.65', r: '1.75' }]],
  });
  function icon(name) {
    const ns = 'http://www.w3.org/2000/svg';
    const svg = document.createElementNS(ns, 'svg');
    for (const [k, v] of Object.entries({ viewBox: '0 0 16 16', fill: 'none', stroke: 'currentColor', 'stroke-width': '1.6',
      'stroke-linecap': 'round', 'stroke-linejoin': 'round', 'aria-hidden': 'true', focusable: 'false' })) svg.setAttribute(k, v);
    for (const [tag, attrs] of ICON_SHAPES[name]) {
      const shape = document.createElementNS(ns, tag);
      for (const [k, v] of Object.entries(attrs)) shape.setAttribute(k, v);
      svg.append(shape);
    }
    return svg;
  }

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
    // One self-contained design: nothing from the page can reach it (closed shadow root, and the
    // chip and panel start from `all: initial`, so even text styles a page sets on every element
    // stop at the host). Sizes are in px so page zoom and fonts can't misalign it.
    // Every reset sits inside :where(), which has zero specificity, so a component rule such as
    // `.x { width: 26px }` always wins over a reset whatever the order. (`.chip button { all: unset }`
    // used to outrank `.btn` and `.x`: the label ran into the separator and the × was squeezed.)
    // The chip is a light card over any video: dark text, the blue download arrow, a hairline ring
    // and a soft shadow so it stands out on bright frames as well as dark ones. It stays light in
    // dark mode too, since it sits on the video, not on the page. The panel follows the system
    // appearance.
    style.textContent = `
      :host { all: initial; }
      :where(.chip, .panel) { all: initial; }
      :where(button) { all: unset; }
      *, *::before, *::after { box-sizing: border-box; }
      :where(svg) { display: block; flex: none; }
      .chip { position: fixed; display: none; pointer-events: auto; align-items: center; height: 32px;
        max-width: calc(100vw - 8px); padding: 3px; border-radius: 10px; direction: ltr; color-scheme: light;
        color: #1d1d1f; background: rgba(255, 255, 255, .97);
        -webkit-backdrop-filter: blur(12px); backdrop-filter: blur(12px);
        box-shadow: 0 0 0 1px rgba(0, 0, 0, .1), 0 1px 2px rgba(0, 0, 0, .1), 0 4px 16px rgba(0, 0, 0, .16);
        font: 600 13px/16px -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
        letter-spacing: -.003em; white-space: nowrap; cursor: default; -webkit-font-smoothing: antialiased;
        -moz-osx-font-smoothing: grayscale; touch-action: none; user-select: none; -webkit-user-select: none;
        animation: nexus-in .12s ease-out; }
      .chip.dragging { box-shadow: 0 0 0 1px rgba(0, 0, 0, .1), 0 2px 4px rgba(0, 0, 0, .12), 0 10px 28px rgba(0, 0, 0, .24); }
      .btn { display: inline-flex; align-items: center; gap: 7px; min-width: 0; height: 26px; padding: 0 11px 0 8px;
        border-radius: 7px; cursor: grab; }
      .btn svg { width: 16px; height: 16px; color: #2563eb; stroke-width: 1.8; }
      .btn .label { min-width: 0; overflow: hidden; text-overflow: ellipsis; }
      .chip.dragging .btn { cursor: grabbing; }
      .chip.compact .btn { width: 26px; padding: 0; gap: 0; justify-content: center; }
      .chip.compact .btn .label { display: none; }
      .sep { flex: none; width: 1px; height: 16px; margin: 0 3px; background: rgba(0, 0, 0, .12); }
      .x { flex: none; display: grid; place-items: center; width: 26px; height: 26px; border-radius: 7px;
        color: #6e6e73; cursor: pointer; }
      .x svg { width: 12px; height: 12px; }
      .btn, .x { transition: background-color .12s ease, color .12s ease; }
      .btn:hover, .x:hover { background: rgba(0, 0, 0, .055); }
      .x:hover { color: #1d1d1f; }
      .btn:active, .x:active, .chip.dragging .btn { background: rgba(0, 0, 0, .09); }
      .btn:focus-visible, .x:focus-visible { outline: 2px solid #2563eb; outline-offset: -2px; }
      .panel { --bg: rgba(255, 255, 255, .98); --fg: #1d1d1f; --muted: #5f5f66; --line: rgba(0, 0, 0, .08);
        --hover: rgba(0, 0, 0, .05); --press: rgba(0, 0, 0, .085); --focus: #2563eb; --primary: rgba(37, 99, 235, .07);
        --primary-hover: rgba(37, 99, 235, .12); --tile: rgba(37, 99, 235, .1); --tile-fg: #1d4ed8;
        --audio: rgba(13, 148, 136, .12); --audio-fg: #0f766e; --ok: #166534; --ok-bg: rgba(22, 163, 74, .1);
        --err: #b91c1c; --err-bg: rgba(220, 38, 38, .08); --on-status: #ffffff;
        --ring: 0 0 0 1px rgba(0, 0, 0, .1), 0 10px 24px rgba(0, 0, 0, .14), 0 24px 56px rgba(0, 0, 0, .16);
        position: fixed; display: none; pointer-events: auto; overflow: auto; overscroll-behavior: contain;
        padding: 6px; border-radius: 12px; direction: ltr; color-scheme: light; color: var(--fg); background: var(--bg);
        -webkit-backdrop-filter: blur(24px); backdrop-filter: blur(24px); box-shadow: var(--ring);
        font: 400 13px/18px -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
        letter-spacing: -.003em; text-align: left; cursor: default; scrollbar-width: thin;
        -webkit-font-smoothing: antialiased; -moz-osx-font-smoothing: grayscale; animation: nexus-in .14s ease-out; }
      .head { margin: 0 4px 6px; padding: 6px 0 12px 4px; border-bottom: 1px solid var(--line); }
      .top { display: flex; align-items: center; gap: 8px; min-height: 26px; }
      .mark { flex: none; display: grid; place-items: center; width: 18px; height: 18px; border-radius: 5px; color: #fff;
        background: linear-gradient(180deg, #3b82f6, #2563eb); }
      .mark svg { width: 12px; height: 12px; stroke-width: 2.2; }
      .eyebrow { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;
        font-size: 12px; line-height: 16px; font-weight: 500; color: var(--muted); }
      .title { display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; overflow: hidden;
        margin: 6px 4px 0 0; font-size: 15px; line-height: 20px; font-weight: 600; letter-spacing: -.01em; overflow-wrap: anywhere; }
      .top .title { display: block; flex: 1; min-width: 0; margin: 0; overflow: hidden; text-overflow: ellipsis;
        white-space: nowrap; font-size: 14px; line-height: 19px; }
      .close { flex: none; display: grid; place-items: center; width: 26px; height: 26px; border-radius: 50%;
        color: var(--muted); background: var(--hover); cursor: pointer; }
      .close svg { width: 12px; height: 12px; }
      .close:hover { background: var(--press); color: var(--fg); }
      .item { display: flex; align-items: center; gap: 12px; width: 100%; min-height: 48px; padding: 8px 10px 8px 8px;
        border-radius: 8px; color: var(--fg); cursor: pointer; }
      .item + .item { margin-top: 2px; }
      .close, .item { transition: background-color .12s ease, color .12s ease; }
      .item:hover { background: var(--hover); }
      .item.primary { background: var(--primary); }
      .item.primary:hover { background: var(--primary-hover); }
      .item.primary:active { background: var(--press); }
      .title, .name { text-align: start; }
      @media (forced-colors: active) { .chip, .panel { outline: 1px solid CanvasText; } }
      .item:active, .close:active { background: var(--press); }
      .item:focus-visible, .close:focus-visible { outline: 2px solid var(--focus); outline-offset: -2px; }
      .kind { position: relative; flex: none; display: grid; place-items: center; width: 30px; height: 30px;
        border-radius: 8px; color: var(--tile-fg); background: var(--tile); }
      .kind svg { width: 16px; height: 16px; }
      .kind.site { color: #fff; background: linear-gradient(180deg, #3b82f6, #2563eb); }
      .kind.audio { color: var(--audio-fg); background: var(--audio); }
      .tag { position: absolute; width: 1px; height: 1px; overflow: hidden; clip-path: inset(50%); white-space: nowrap; }
      .item .label { display: block; flex: 1; min-width: 0; }
      .name { display: block; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: 500; }
      .sub { display: block; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; margin-top: 1px;
        font-size: 12px; line-height: 16px; color: var(--muted); }
      .divider { height: 1px; margin: 6px 4px; background: var(--line); }
      .note { padding: 8px 8px 6px; font-size: 12px; line-height: 16px; color: var(--muted); }
      .status { position: relative; margin: 6px 2px 2px; padding: 9px 12px 9px 36px; border-radius: 8px;
        font-size: 12.5px; line-height: 17px; font-weight: 500; }
      .status::before { content: ""; position: absolute; left: 11px; top: 9px; width: 17px; height: 17px;
        border-radius: 50%; background: currentColor; }
      .status.ok { color: var(--ok); background: var(--ok-bg); }
      .status.ok::after { content: ""; position: absolute; left: 17px; top: 12px; width: 5px; height: 9px;
        border: solid var(--on-status); border-width: 0 2px 2px 0; transform: rotate(45deg); }
      .status.err { color: var(--err); background: var(--err-bg); }
      .status.err::after { content: "!"; position: absolute; left: 11px; top: 9px; width: 17px; text-align: center;
        font: 700 12px/17px -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Arial, sans-serif; color: var(--on-status); }
      @keyframes nexus-in { from { opacity: 0; } }
      @media (prefers-color-scheme: dark) {
        .panel { --bg: rgba(36, 36, 38, .97); --fg: #f5f5f7; --muted: #aeaeb5; --line: rgba(255, 255, 255, .1);
          --hover: rgba(255, 255, 255, .07); --press: rgba(255, 255, 255, .11); --focus: #60a5fa; --primary: rgba(59, 130, 246, .16);
          --primary-hover: rgba(59, 130, 246, .24); --tile: rgba(96, 165, 250, .16); --tile-fg: #93c5fd;
          --audio: rgba(45, 212, 191, .14); --audio-fg: #5eead4; --ok: #4ade80; --ok-bg: rgba(74, 222, 128, .1);
          --err: #fca5a5; --err-bg: rgba(248, 113, 113, .12); --on-status: #1d1d1f;
          --ring: 0 0 0 1px rgba(0, 0, 0, .5), inset 0 0 0 1px rgba(255, 255, 255, .08), 0 10px 24px rgba(0, 0, 0, .32), 0 24px 56px rgba(0, 0, 0, .36);
          color-scheme: dark; }
      }
      @media (prefers-reduced-motion: reduce) {
        .chip, .panel { animation: none; }
        .btn, .x, .close, .item { transition: none; }
      }`;
    button = document.createElement('button');
    button.className = 'btn';
    button.type = 'button';
    button.setAttribute('aria-label', 'Download this video with Nexus');
    const buttonLabel = document.createElement('span');
    buttonLabel.className = 'label';
    buttonLabel.textContent = 'Download this video';
    button.append(icon('download'), buttonLabel);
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
    closeButton.append(icon('close'));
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

  /** The nearest clipping ancestor's rectangle (within a few levels), or null. */
  function clipFrameRect(el) {
    let node = el.parentElement;
    for (let i = 0; node && i < 6; i += 1, node = node.parentElement) {
      const s = getComputedStyle(node);
      if (s.overflowX === 'visible' && s.overflowY === 'visible') continue;
      return node.getBoundingClientRect();
    }
    return null;
  }

  function mediaRect(el) {
    const r = el.getBoundingClientRect();
    return el instanceof Element ? Pol.overlayAnchorRect(r, clipFrameRect(el)) : r;
  }

  let deepCache = { at: 0, els: [] };
  function mediaElements() {
    const list = [];
    // Includes players inside open shadow roots; re-scanned at most once a second.
    if (Date.now() - deepCache.at > 1000) deepCache = { at: Date.now(), els: Pol.queryAllDeep(document, 'video, audio', 100) };
    for (const el of deepCache.els) {
      if (!el.isConnected) continue;
      const r = mediaRect(el);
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
    let r = null;
    if (!docked) {
      r = mediaRect(target);
      if (!Pol.overlayEligible(r, window.innerWidth, window.innerHeight, targetKind)) { hide(); return; }
    }
    // Small players (and small windows) get the icon-only button: the label would cover most of
    // the video. Its accessible name and tooltip stay the same. Set before measuring the chip.
    chip.classList.toggle('compact', (r ? r.width : window.innerWidth) < COMPACT_BELOW);
    const box = chip.getBoundingClientRect();
    let pos;
    if (docked) {
      // Hidden/custom audio player: dock to the bottom-right corner of the viewport.
      pos = { left: Math.max(8, window.innerWidth - box.width - 16), top: Math.max(8, window.innerHeight - box.height - 16) };
    } else {
      pos = Pol.overlayButtonPosition(r, window.innerWidth, targetKind, box.width);
    }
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
    watchLayout();
    clearTimeout(hideTimer);
    // The main player keeps its button; another player's button fades after a pause and the
    // button goes back to the main player. A docked audio button stays while it plays.
    if (!docked && el !== primary) {
      hideTimer = setTimeout(() => {
        // Never move the button out from under a pointer resting on it.
        if (panel.style.display === 'block' || drag || chip.matches(':hover')) return;
        if (primary && primary.isConnected) show(primary); else hide();
      }, HIDE_DELAY_MS);
    }
  }

  // Players resize and move after load without a scroll or window resize (YouTube sizes its
  // player late): while the button shows, re-place it whenever its anchor moves.
  let layoutTimer = null;
  let lastAnchor = '';
  function watchLayout() {
    if (layoutTimer) return;
    layoutTimer = setInterval(() => {
      if (!target || !chip || chip.style.display === 'none') { clearInterval(layoutTimer); layoutTimer = null; lastAnchor = ''; return; }
      if (docked || drag) return;
      const r = mediaRect(target);
      const key = [r.left, r.top, r.width, r.height].map(Math.round).join(',');
      if (key !== lastAnchor) { lastAnchor = key; place(); }
    }, 400);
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
    const rects = list.map((el) => mediaRect(el));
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
    // Top line: Nexus's mark (the list comes from the download manager, not from the page),
    // "Download with Nexus" and the close button. The video's title gets the full width under it.
    const top = document.createElement('div');
    top.className = 'top';
    const mark = document.createElement('span');
    mark.className = 'mark';
    mark.append(icon('download'));
    const brand = document.createElement('span');
    brand.className = title ? 'eyebrow' : 'title';
    brand.textContent = 'Download with Nexus';
    const close = document.createElement('button');
    close.className = 'close';
    close.type = 'button';
    close.setAttribute('aria-label', 'Close');
    close.append(icon('close'));
    close.addEventListener('click', (e) => { e.stopPropagation(); panel.style.display = 'none'; });
    top.append(mark, brand, close);
    div.append(top);
    if (title) {
      const main = document.createElement('div');
      main.className = 'title';
      main.dir = 'auto';  // page titles can be right-to-left
      main.textContent = title;
      main.title = title;
      div.append(main);
    }
    return div;
  }

  function divider() {
    const div = document.createElement('div');
    div.className = 'divider';
    return div;
  }

  /**
   * One row: an icon for the kind of media, then a name with a detail line under it. The badge
   * text ("YouTube", "VIDEO", "AUDIO") stays in the row's accessible name; on screen the icon
   * stands for it, so every name lines up in one column.
   * `badgeClass`: 'site' (the page's own video), 'stream' (HLS/DASH), 'audio', or '' (a video file).
   */
  function row(badge, badgeClass, name, sub) {
    const b = document.createElement('button');
    b.className = 'item';
    b.type = 'button';
    const kind = document.createElement('span');
    kind.className = 'kind' + (badgeClass ? ' ' + badgeClass : '');
    const tag = document.createElement('span');
    tag.className = 'tag';
    tag.textContent = badge;
    kind.append(icon(badgeClass === 'stream' ? 'stream' : badgeClass === 'audio' ? 'audio' : 'video'), tag);
    const label = document.createElement('span');
    label.className = 'label';
    const n = document.createElement('span');
    n.className = 'name';
    n.dir = 'auto';
    n.textContent = name;
    label.append(n);
    if (sub) {
      const d = document.createElement('span');
      d.className = 'sub';
      d.textContent = sub;
      label.append(d);
    }
    b.append(kind, label);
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
    // The detail line already carries a file's size ("MP4 file · 46 MB"); streams show none,
    // since the playlist's own size is not the video's.
    const stream = item.kind === 'hls' || item.kind === 'dash';
    const b = row(label.badge, label.badge === 'AUDIO' ? 'audio' : stream ? 'stream' : '', name || label.title, label.detail);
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
