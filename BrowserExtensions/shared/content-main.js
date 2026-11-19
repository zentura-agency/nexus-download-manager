/*
 * Nexus Download Manager — page-world playback hook (MV3 content script, world: MAIN).
 *
 * Many players create media with `new Audio()` and never attach it to the page, so its `play`
 * event never reaches the document. This hook wraps HTMLMediaElement.prototype.play and tells
 * the isolated overlay script (content-overlay.js) that playback started, via a window event.
 *
 * It only reports *that* something started playing and its source URL; it sends nothing to Nexus
 * and downloads nothing. A page could fake the event, which at most shows the download button —
 * downloading still needs the user's click, and the URL is validated again by the extension
 * and by the app.
 */
(function () {
  'use strict';
  if (window.__nexusPlayHook) return;
  window.__nexusPlayHook = true;
  const proto = window.HTMLMediaElement && window.HTMLMediaElement.prototype;
  if (!proto || typeof proto.play !== 'function') return;
  const original = proto.play;
  proto.play = function () {
    try {
      const src = this.currentSrc || this.src || '';
      window.dispatchEvent(new CustomEvent('nexus:media-play', {
        detail: {
          src: typeof src === 'string' ? src.slice(0, 4096) : '',
          kind: this instanceof HTMLAudioElement ? 'audio' : 'video',
          attached: this.isConnected === true,
        },
      }));
    } catch (_) { /* never break playback */ }
    return original.apply(this, arguments);
  };
})();
