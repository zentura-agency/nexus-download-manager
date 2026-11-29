/*
 * Nexus Download Manager — extension <-> app message protocol (version 1).
 *
 * Messages are plain JSON objects with "v": 1 and a "type". The native host frames them
 * (4-byte length + JSON) and forwards them to the app, which validates everything again.
 * Only the User-Agent, Referer and Accept-Language headers are ever sent; cookies travel
 * in the separate "cookies" field and only when the user granted the cookie permission.
 */
(function (root) {
  'use strict';

  const PROTOCOL_VERSION = 1;
  const HOST_NAME = 'com.nexusdm.native_host';
  const SAFARI_APP_ID = 'com.nexusdm.NexusDownloadManager.SafariExtension';
  const MAX_COOKIE_BYTES = 8192;
  const MAX_URL_LENGTH = 16384;
  const MAX_BATCH = 1000;
  const MAX_MEDIA = 100;
  const MAX_TITLE_LENGTH = 300;
  const ALLOWED_HEADERS = Object.freeze(['User-Agent', 'Referer', 'Accept-Language']);
  const RESPONSE_TYPES = Object.freeze(['pong', 'config', 'accepted', 'rejected', 'error']);

  let sequence = 0;

  function newRequestId() {
    sequence = (sequence + 1) % 1000000000;
    return 'r' + Date.now().toString(36) + '-' + sequence.toString(36);
  }

  function utf8Length(text) {
    if (typeof text !== 'string') return 0;
    if (typeof TextEncoder !== 'undefined') return new TextEncoder().encode(text).length;
    return unescape(encodeURIComponent(text)).length;
  }

  function cleanString(value, maxLength) {
    if (typeof value !== 'string') return null;
    // eslint-disable-next-line no-control-regex
    const cleaned = value.replace(/[\u0000-\u001f\u007f]/g, '').trim();
    if (!cleaned) return null;
    return cleaned.length > maxLength ? cleaned.slice(0, maxLength) : cleaned;
  }

  function cleanURL(value) {
    if (typeof value !== 'string' || value.length === 0 || value.length > MAX_URL_LENGTH) return null;
    try {
      const u = new URL(value);
      return u.protocol === 'http:' || u.protocol === 'https:' || u.protocol === 'ftp:' ? u.href : null;
    } catch (_) {
      return null;
    }
  }

  /** Returns the lower-cased MIME essence ("type/subtype") or null when malformed. */
  function cleanMime(value) {
    if (typeof value !== 'string') return null;
    const essence = value.split(';')[0].trim().toLowerCase();
    return /^[a-z0-9!#$&^_.+-]+\/[a-z0-9!#$&^_.+-]+$/.test(essence) && essence.length <= 255 ? essence : null;
  }

  function cleanSize(value) {
    const n = Number(value);
    return Number.isFinite(n) && n >= 0 && Number.isInteger(n) ? n : null;
  }

  /** Keeps only allow-listed headers with clean values. */
  function sanitizeHeaders(headers) {
    const out = {};
    if (!headers || typeof headers !== 'object') return out;
    for (const allowed of ALLOWED_HEADERS) {
      const key = Object.keys(headers).find((k) => k.toLowerCase() === allowed.toLowerCase());
      if (!key) continue;
      const value = headers[key];
      // eslint-disable-next-line no-control-regex
      if (typeof value === 'string' && value.length > 0 && value.length <= 2048 && !/[\u0000-\u001f\u007f]/.test(value)) {
        out[allowed] = value;
      }
    }
    return out;
  }

  /** Builds a Cookie header from cookies.getAll() results; null when empty or over 8 KiB. */
  function cookieHeader(cookies) {
    if (!Array.isArray(cookies) || cookies.length === 0) return null;
    const parts = [];
    for (const c of cookies) {
      if (!c || typeof c.name !== 'string' || typeof c.value !== 'string') continue;
      // eslint-disable-next-line no-control-regex
      if (/[\u0000-\u001f\u007f;]/.test(c.name) || /[\u0000-\u001f\u007f]/.test(c.value)) continue;
      parts.push(c.name + '=' + c.value);
    }
    if (parts.length === 0) return null;
    const header = parts.join('; ');
    return utf8Length(header) <= MAX_COOKIE_BYTES ? header : null;
  }

  function envelope(type, ctx, fields) {
    return Object.assign({
      v: PROTOCOL_VERSION,
      type,
      requestId: newRequestId(),
      browser: ctx.browser,
      extensionVersion: ctx.extensionVersion,
    }, fields || {});
  }

  function ping(ctx) { return envelope('ping', ctx); }
  function getConfig(ctx) { return envelope('getConfig', ctx); }
  function openApp(ctx) { return envelope('openApp', ctx); }

  /**
   * @param {object} ctx {browser, extensionVersion}
   * @param {object} d {url, referrer, pageURL, filename, mimeType, fileSize, headers, cookies, incognito, explicit}
   */
  function download(ctx, d) {
    const url = cleanURL(d && d.url);
    if (!url) return null;
    const msg = envelope('download', ctx, {
      url,
      referrer: cleanURL(d.referrer),
      pageURL: cleanURL(d.pageURL),
      pageTitle: cleanString(d.pageTitle, 300),
      filename: cleanString(d.filename, 255),
      mimeType: cleanMime(d.mimeType),
      fileSize: cleanSize(d.fileSize),
      headers: sanitizeHeaders(d.headers),
      cookies: typeof d.cookies === 'string' && utf8Length(d.cookies) <= MAX_COOKIE_BYTES ? d.cookies : null,
      incognito: d.incognito === true,
      explicit: d.explicit === true,
      // The user asked Nexus's site engine to read this page (a video page on any site).
      siteEngine: d.siteEngine === true && d.explicit === true,
    });
    return msg;
  }

  function downloadBatch(ctx, b) {
    const urls = (Array.isArray(b && b.urls) ? b.urls : []).map(cleanURL).filter(Boolean).slice(0, MAX_BATCH);
    if (urls.length === 0) return null;
    return envelope('downloadBatch', ctx, {
      urls,
      referrer: cleanURL(b.referrer),
      pageURL: cleanURL(b.pageURL),
      incognito: b.incognito === true,
    });
  }

  function media(ctx, m) {
    const candidates = (Array.isArray(m && m.candidates) ? m.candidates : [])
      .map((c) => ({ url: cleanURL(c && c.url), mime: cleanMime(c && c.mime), size: cleanSize(c && c.size) }))
      .filter((c) => c.url)
      .slice(0, MAX_MEDIA);
    if (candidates.length === 0) return null;
    return envelope('media', ctx, {
      pageURL: cleanURL(m.pageURL),
      pageTitle: cleanString(m.pageTitle, MAX_TITLE_LENGTH),
      candidates,
    });
  }

  /** True when `resp` is a well-formed protocol response. */
  function isResponse(resp) {
    return !!resp && typeof resp === 'object' && resp.v === PROTOCOL_VERSION && RESPONSE_TYPES.includes(resp.type);
  }

  function isAccepted(resp) {
    return isResponse(resp) && resp.type === 'accepted';
  }

  const NexusProtocol = Object.freeze({
    PROTOCOL_VERSION,
    HOST_NAME,
    SAFARI_APP_ID,
    MAX_COOKIE_BYTES,
    ALLOWED_HEADERS,
    newRequestId,
    utf8Length,
    sanitizeHeaders,
    cookieHeader,
    cleanMime,
    ping,
    getConfig,
    openApp,
    download,
    downloadBatch,
    media,
    isResponse,
    isAccepted,
  });

  if (typeof module !== 'undefined' && module.exports) {
    module.exports = NexusProtocol;
  } else {
    root.NexusProtocol = NexusProtocol;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this);
