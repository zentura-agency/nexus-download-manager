/*
 * Nexus Download Manager — capture policy (pure functions, no browser APIs).
 *
 * Used by the background script to pre-filter downloads before asking the app, and by
 * the Node tests in BrowserExtensions/tests. The app re-checks every request with the
 * same rules (NexusBrowserBridge.CapturePolicy); this copy only avoids needless round
 * trips and keeps the browser in charge of everything Nexus would not take.
 */
(function (root) {
  'use strict';

  /** Config used until the app answers getConfig (capture stays off until then). */
  const DEFAULT_CONFIG = Object.freeze({
    enabled: false,
    captureEnabled: false,
    capturedExtensions: [],
    excludedDomains: [],
    excludedExtensions: [],
    minimumCaptureSize: 0,
    detectMedia: false,
    acceptCookies: false,
  });

  /** Extensions offered by "Download all links" when the app captures any type. */
  const DEFAULT_LINK_EXTENSIONS = Object.freeze([
    'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz', 'dmg', 'pkg', 'iso', 'exe', 'msi', 'apk',
    'mp4', 'mkv', 'avi', 'mov', 'webm', 'mp3', 'flac', 'wav', 'm4a', 'aac', 'ogg',
    'pdf', 'epub', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'torrent',
  ]);

  const MEDIA_EXTENSIONS = Object.freeze([
    'mp4', 'm4v', 'webm', 'mkv', 'mov', 'ogv', 'avi', 'mpeg', 'mpg', '3gp', 'flv',
    'mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'oga', 'opus', 'm3u8', 'mpd',
  ]);
  /** Pieces of a stream, never offered on their own (B13 / Build 37). */
  const SEGMENT_EXTENSIONS = Object.freeze(['ts', 'm4s', 'm4f', 'cmfv', 'cmfa', 'aac_seg']);
  const SEGMENT_MIMES = Object.freeze(['video/mp2t', 'video/iso.segment', 'audio/iso.segment']);
  const AUDIO_EXTENSIONS = Object.freeze(['mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'oga', 'opus']);

  const MAX_LINKS = 1000;

  function normalizeExtension(ext) {
    if (typeof ext !== 'string') return '';
    return ext.trim().toLowerCase().replace(/^[.\s]+|[.\s]+$/g, '');
  }

  function normalizeList(list, normalizer) {
    if (!Array.isArray(list)) return [];
    const out = [];
    for (const item of list) {
      const value = normalizer(item);
      if (value && !out.includes(value)) out.push(value);
    }
    return out;
  }

  function normalizeDomain(domain) {
    if (typeof domain !== 'string') return '';
    return domain.trim().toLowerCase().replace(/^[.*\s]+|[.\s]+$/g, '');
  }

  /** Validates and normalizes a config object received from the app. */
  function normalizeConfig(raw) {
    if (!raw || typeof raw !== 'object') return Object.assign({}, DEFAULT_CONFIG);
    const size = Number(raw.minimumCaptureSize);
    return {
      enabled: raw.enabled === true,
      captureEnabled: raw.captureEnabled === true,
      capturedExtensions: normalizeList(raw.capturedExtensions, normalizeExtension),
      excludedDomains: normalizeList(raw.excludedDomains, normalizeDomain),
      excludedExtensions: normalizeList(raw.excludedExtensions, normalizeExtension),
      minimumCaptureSize: Number.isFinite(size) && size > 0 ? Math.floor(size) : 0,
      detectMedia: raw.detectMedia === true,
      acceptCookies: raw.acceptCookies === true,
    };
  }

  function parseURL(value) {
    if (typeof value !== 'string' || value.length === 0 || value.length > 16384) return null;
    try {
      return new URL(value);
    } catch (_) {
      return null;
    }
  }

  /** True for http(s) URLs (blob:, data:, file:, about: and friends are never captured). */
  function isCapturableURL(value) {
    const u = parseURL(value);
    return !!u && (u.protocol === 'http:' || u.protocol === 'https:') && u.hostname.length > 0;
  }

  function hostOf(value) {
    const u = parseURL(value);
    return u ? u.hostname.toLowerCase() : '';
  }

  /** True if `host` equals or is a subdomain of any entry in `domains`. */
  function hostMatches(host, domains) {
    const h = String(host || '').toLowerCase().replace(/^\.+|\.+$/g, '');
    if (!h || !Array.isArray(domains)) return false;
    return domains.some((d) => {
      const domain = normalizeDomain(d);
      return domain.length > 0 && (h === domain || h.endsWith('.' + domain));
    });
  }

  function basename(path) {
    if (typeof path !== 'string') return '';
    const parts = path.split(/[\\/]/);
    return parts[parts.length - 1] || '';
  }

  function extensionOfName(name) {
    const base = basename(name).toLowerCase();
    const dot = base.lastIndexOf('.');
    if (dot <= 0 || dot === base.length - 1) return '';
    const ext = base.slice(dot + 1);
    return ext.length <= 16 && /^[a-z0-9]+$/.test(ext) ? ext : '';
  }

  /** File extension from a file name (preferred) or the URL path. */
  function fileExtension(filename, url) {
    const fromName = extensionOfName(filename);
    if (fromName) return fromName;
    const u = parseURL(url);
    if (!u) return '';
    let path = u.pathname;
    try { path = decodeURIComponent(path); } catch (_) { /* keep encoded path */ }
    return extensionOfName(path);
  }

  /**
   * Decides whether an automatically started browser download should be offered to Nexus.
   * @param {{url:string, finalUrl?:string, filename?:string, mime?:string, fileSize?:number,
   *          referrer?:string, pageURL?:string, incognito?:boolean}} item
   * @param {object} config normalized app config
   * @param {{enabled?:boolean}} prefs extension preferences (popup toggle)
   * @returns {{eligible:boolean, reason:string}}
   */
  function evaluateDownload(item, config, prefs) {
    if (!item || typeof item !== 'object') return { eligible: false, reason: 'invalid' };
    if (prefs && prefs.enabled === false) return { eligible: false, reason: 'paused' };
    const cfg = config || DEFAULT_CONFIG;
    if (!cfg.enabled) return { eligible: false, reason: 'disabled' };
    if (!cfg.captureEnabled) return { eligible: false, reason: 'capture-off' };
    if (item.incognito) return { eligible: false, reason: 'incognito' };
    const url = item.finalUrl || item.url;
    if (!isCapturableURL(url)) return { eligible: false, reason: 'scheme' };
    const hosts = [hostOf(url), hostOf(item.pageURL), hostOf(item.referrer)].filter(Boolean);
    if (hosts.some((h) => hostMatches(h, cfg.excludedDomains))) return { eligible: false, reason: 'excluded-domain' };
    const ext = fileExtension(item.filename, url);
    if (ext && cfg.excludedExtensions.includes(ext)) return { eligible: false, reason: 'excluded-extension' };
    if (cfg.capturedExtensions.length > 0 && !(ext && cfg.capturedExtensions.includes(ext))) {
      return { eligible: false, reason: 'extension-not-captured' };
    }
    // null/undefined/negative sizes are unknown (Chrome reports -1) and never filtered out.
    const size = item.fileSize === null || item.fileSize === undefined || item.fileSize === '' ? NaN : Number(item.fileSize);
    if (cfg.minimumCaptureSize > 0 && Number.isFinite(size) && size >= 0 && size < cfg.minimumCaptureSize) {
      return { eligible: false, reason: 'too-small' };
    }
    return { eligible: true, reason: 'ok' };
  }

  function isEligibleDownload(item, config, prefs) {
    return evaluateDownload(item, config, prefs).eligible;
  }

  /**
   * Filters links collected from a page for "Download all links": http(s) only,
   * de-duplicated (fragment ignored), downloadable-looking extension, not excluded.
   */
  function filterBatchLinks(links, config, limit) {
    const cfg = config || DEFAULT_CONFIG;
    const max = Math.min(Number(limit) > 0 ? Number(limit) : MAX_LINKS, MAX_LINKS);
    const wanted = cfg.capturedExtensions && cfg.capturedExtensions.length > 0 ? cfg.capturedExtensions : DEFAULT_LINK_EXTENSIONS;
    const seen = new Set();
    const out = [];
    for (const link of Array.isArray(links) ? links : []) {
      if (out.length >= max) break;
      if (!isCapturableURL(link)) continue;
      const u = new URL(link);
      u.hash = '';
      const key = u.href;
      if (seen.has(key)) continue;
      seen.add(key);
      const ext = fileExtension('', key);
      if (!ext || !wanted.includes(ext) || (cfg.excludedExtensions || []).includes(ext)) continue;
      out.push(key);
    }
    return out;
  }

  function mimeEssence(mime) {
    if (typeof mime !== 'string') return '';
    return mime.split(';')[0].trim().toLowerCase();
  }

  /** Classifies a media URL: 'hls' | 'dash' | 'directAudio' | 'directVideo' | '' (not media). */
  function mediaKind(url, mime, disposition) {
    const m = mimeEssence(mime);
    let ext = fileExtension('', url);
    // A generic type with an attachment file name: trust the file name (Content-Disposition).
    if ((!m || m === 'application/octet-stream' || m === 'binary/octet-stream') && disposition) {
      const name = dispositionFileName(disposition);
      if (name) ext = fileExtension(name, '');
    }
    if (SEGMENT_MIMES.includes(m) || SEGMENT_EXTENSIONS.includes(ext)) return 'segment';
    if (m.includes('mpegurl') || ext === 'm3u8') return 'hls';
    if (m === 'application/dash+xml' || ext === 'mpd') return 'dash';
    if (m.startsWith('audio/')) return 'directAudio';
    if (m.startsWith('video/')) return 'directVideo';
    if (!m || m === 'application/octet-stream' || m === 'binary/octet-stream') {
      if (AUDIO_EXTENSIONS.includes(ext)) return 'directAudio';
      if (MEDIA_EXTENSIONS.includes(ext)) return 'directVideo';
    }
    return '';
  }

  /** File name from a Content-Disposition header (filename* or filename), or ''. */
  function dispositionFileName(value) {
    if (typeof value !== 'string' || value.length > 2048) return '';
    let m = /filename\*\s*=\s*(?:UTF-8|utf-8)?''([^;]+)/.exec(value);
    if (m) { try { return basename(decodeURIComponent(m[1].trim())); } catch (_) { /* fall through */ } }
    m = /filename\s*=\s*"([^"]*)"|filename\s*=\s*([^;\s]+)/.exec(value);
    return m ? basename((m[1] || m[2] || '').trim()) : '';
  }

  /** Advertising and ad-measurement hosts: their media is never offered as page media. */
  const AD_HOSTS = Object.freeze([
    'doubleclick.net', 'googlesyndication.com', 'googleadservices.com', 'imasdk.googleapis.com',
    'adnxs.com', 'amazon-adsystem.com', 'moatads.com', 'scorecardresearch.com', 'adsrvr.org',
    'taboola.com', 'outbrain.com', 'innovid.com', 'serving-sys.com', 'springserve.com', 'spotxchange.com',
  ]);
  function isAdOrTracking(url) {
    const host = hostOf(url);
    return !!host && hostMatches(host, AD_HOSTS);
  }

  /** True when a network response looks like downloadable media (observational detection). */
  function isMediaResponse(url, contentType) {
    if (!isCapturableURL(url)) return false;
    const kind = mediaKind(url, contentType);
    return kind !== '' && kind !== 'segment';
  }

  /** Match pattern for the optional host permission needed to read cookies of `url`. */
  function originPattern(url) {
    const u = parseURL(url);
    if (!u || (u.protocol !== 'http:' && u.protocol !== 'https:')) return '';
    return u.protocol + '//' + u.hostname + '/*';
  }


  // ---------------------------------------------------------------- in-page overlay helpers

  /** Minimum on-screen video size for the "Download this video" button. */
  const OVERLAY_MIN_WIDTH = 200;
  const OVERLAY_MIN_HEIGHT = 112;

  /** Minimum size of a visible <audio> player that gets an anchored button. */
  const OVERLAY_AUDIO_MIN_WIDTH = 160;
  const OVERLAY_AUDIO_MIN_HEIGHT = 24;

  /**
   * True when a media element's bounding rect is big enough and at least partly visible.
   * `kind` is 'video' (default) or 'audio'; audio players are much smaller than videos.
   */
  function overlayEligible(rect, viewportWidth, viewportHeight, kind) {
    if (!rect) return false;
    const audio = kind === 'audio';
    const minW = audio ? OVERLAY_AUDIO_MIN_WIDTH : OVERLAY_MIN_WIDTH;
    const minH = audio ? OVERLAY_AUDIO_MIN_HEIGHT : OVERLAY_MIN_HEIGHT;
    if (rect.width < minW || rect.height < minH) return false;
    return rect.bottom > 0 && rect.right > 0 && rect.top < viewportHeight && rect.left < viewportWidth;
  }

  /**
   * Button position: inside the video's top-right corner, kept on screen. `width` is the button's
   * rendered width (170 when unknown), so its right edge sits 10 px inside the video's.
   */
  function overlayButtonPosition(rect, viewportWidth, kind, width) {
    width = Number(width) > 0 ? Number(width) : 170;
    const left = Math.max(8, Math.min(viewportWidth - width - 8, rect.right - width - 10));
    // Audio players are short: put the button just above the player instead of inside it.
    const top = kind === 'audio' ? Math.max(8, rect.top - 38) : Math.max(8, rect.top + 10);
    return { left: Math.round(left), top: Math.round(top) };
  }

  /**
   * The rectangle the button should sit on. Some players hide the real <video> outside a clipping
   * frame (YouTube moves a paused one to top:-611px inside #movie_player). Use the part the frame
   * shows; when most of the media is clipped away, use the frame itself. Tiny frames are ignored.
   */
  function overlayAnchorRect(media, frame) {
    if (!media || !frame || frame.width < 120 || frame.height < 68) return media;
    const left = Math.max(media.left, frame.left);
    const right = Math.min(media.right, frame.right);
    const top = Math.max(media.top, frame.top);
    const bottom = Math.min(media.bottom, frame.bottom);
    const w = Math.max(0, right - left);
    const h = Math.max(0, bottom - top);
    const area = media.width * media.height;
    if (area > 0 && w * h >= 0.5 * area) return { left, top, right, bottom, width: w, height: h };
    return { left: frame.left, top: frame.top, right: frame.right, bottom: frame.bottom, width: frame.width, height: frame.height };
  }

  /**
   * Final button position after the user dragged it: the default anchor plus the drag offset,
   * kept fully on screen (B19).
   */
  function clampOverlayPosition(anchor, offset, viewportWidth, viewportHeight, width, height) {
    const w = Number(width) > 0 ? Number(width) : 200;
    const h = Number(height) > 0 ? Number(height) : 32;
    const dx = offset && Number.isFinite(offset.dx) ? offset.dx : 0;
    const dy = offset && Number.isFinite(offset.dy) ? offset.dy : 0;
    const left = Math.max(4, Math.min(viewportWidth - w - 4, anchor.left + dx));
    const top = Math.max(4, Math.min(viewportHeight - h - 4, anchor.top + dy));
    return { left: Math.round(left), top: Math.round(top) };
  }

  /** The page's main player: the largest eligible video (audio only if there is no video). */
  function primaryMediaIndex(rects, kinds, vw, vh) {
    let best = -1;
    let bestScore = 0;
    for (let i = 0; i < rects.length; i += 1) {
      if (!overlayEligible(rects[i], vw, vh, kinds[i])) continue;
      const score = rects[i].width * rects[i].height * (kinds[i] === 'audio' ? 0.01 : 1);
      if (score > bestScore) { bestScore = score; best = i; }
    }
    return best;
  }

  /**
   * Items for the overlay panel: detected media for the tab (streams first, then larger files),
   * plus the video's own direct source when it is a plain http(s) URL not already listed.
   */
  function overlayItems(items, directSource, targetKind) {
    const list = Array.isArray(items) ? items.filter((i) => i && typeof i.url === 'string' && /^https?:/i.test(i.url)) : [];
    if (directSource && /^https?:/i.test(directSource)) {
      const fallback = targetKind === 'audio' ? 'directAudio' : 'directVideo';
      const own = { url: directSource, kind: mediaKind(directSource, '') || fallback, size: null, source: 'element' };
      // The player's own source may be a stable link to a file already listed via its mirror (B10).
      if (!list.some((i) => i.url === directSource || sameMediaResource(Object.assign({ kind: mediaKind(i.url, i.mime) }, i), own))) list.push(own);
    }
    // Audio targets list audio first; video targets list streams, then video, then audio.
    const rank = targetKind === 'audio'
      ? { directAudio: 0, hls: 1, dash: 2, directVideo: 3 }
      : { hls: 0, dash: 1, directVideo: 2, directAudio: 3 };
    const ranked = collapseStreamVariants(list
      .map((i) => Object.assign({}, i, { kind: i.kind || mediaKind(i.url, i.mime) || 'directVideo' })))
      .sort((a, b) => (rank[a.kind] ?? 9) - (rank[b.kind] ?? 9) || (b.size || 0) - (a.size || 0))
      .slice(0, 20);
    // U8: the clicked player's own file first, so the obvious choice is on top (streams, which
    // offer every quality, still lead when present).
    if (directSource && !ranked.some((r) => r.kind === 'hls' || r.kind === 'dash')) {
      const own = ranked.findIndex((r) => r.url === directSource
        || sameMediaResource(r, { url: directSource, kind: r.kind, size: null }));
      if (own > 0) ranked.unshift(ranked.splice(own, 1)[0]);
    }
    return ranked;
  }

  function mediaKindLabel(kind) {
    switch (kind) {
      case 'hls': return 'HLS';
      case 'dash': return 'DASH';
      case 'directAudio': return 'AUDIO';
      default: return 'VIDEO';
    }
  }

  /** Human-friendly name for an overlay item (file name from the URL, without query). */
  function overlayItemName(item) {
    let path = item && item.url;
    try { path = new URL(item.url).pathname; } catch (_) { /* keep raw */ }
    let name = basename(path);
    try { name = decodeURIComponent(name); } catch (_) { /* keep encoded */ }
    return name || (item && item.url) || 'media';
  }

  function formatBytes(bytes) {
    if (typeof bytes !== 'number' || !isFinite(bytes) || bytes <= 0) return '';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    let v = bytes;
    let u = 0;
    while (v >= 1024 && u < units.length - 1) { v /= 1024; u += 1; }
    return (u === 0 ? String(Math.round(v)) : v.toFixed(v >= 10 ? 0 : 1)) + ' ' + units[u];
  }

  /**
   * Media seen only on the network that is this small is interface noise (click/beep sounds,
   * tracking pixels), not something a user wants to download. Media attached to a page's
   * <video>/<audio> element is always kept, whatever its size.
   */
  const MIN_NETWORK_MEDIA_BYTES = 32 * 1024;

  /**
   * Whether a network response carries the media itself. A 304 revalidation has no size or type
   * (Firefox reports it before the cached copy, which has both), and errors and redirects are not
   * the file. Unknown status: assume it is.
   */
  function isMediaResponseStatus(statusCode) {
    const code = Number(statusCode);
    if (!Number.isFinite(code) || code === 0) return true;
    return code >= 200 && code < 300;
  }

  function isMediaNoise(candidate, kind) {
    if (!candidate || candidate.source === 'element') return false;
    // Manifests are always small (a few KB) and are exactly what Nexus downloads streams from.
    const k = kind || mediaKind(candidate.url, candidate.mime);
    if (k !== 'directVideo' && k !== 'directAudio') return false;
    const size = Number(candidate.size);
    return Number.isFinite(size) && size > 0 && size < MIN_NETWORK_MEDIA_BYTES;
  }

  /**
   * Video sites Nexus reads through its site engine after the user sends the page: YouTube,
   * Dailymotion, Facebook, Instagram and X. Their players stream through MediaSource, so network
   * sniffing finds nothing usable; what Nexus needs is the video's own page (permalink).
   */
  // Which supported site a page belongs to (any subdomain): for the "open the video itself" hint.
  // Whether a page is one video is decided by siteVideoMatch below.
  const SITE_VIDEO_SITES = Object.freeze([
    { name: 'YouTube', domains: ['youtube.com', 'youtu.be', 'youtube-nocookie.com'] },
    { name: 'Dailymotion', domains: ['dailymotion.com', 'dai.ly'] },
    { name: 'Facebook', domains: ['facebook.com', 'fb.watch'] },
    { name: 'Instagram', domains: ['instagram.com'] },
    { name: 'X', domains: ['x.com', 'twitter.com'] },
    { name: 'LinkedIn', domains: ['linkedin.com'] },
  ]);

  function siteVideoSite(url) {
    const host = hostOf(url);
    if (!host) return null;
    return SITE_VIDEO_SITES.find((s) => hostMatches(host, s.domains)) || null;
  }

  /*
   * The app's SitePageClassifier (Sources/NexusCore/Utilities/SitePageClassifier.swift), rule for
   * rule: exact hosts, known video paths with well-formed IDs, and the same canonical address. A
   * page the app would refuse never gets a "Download this video" button (it would end up as a
   * download of the site's HTML). BrowserExtensions/tests/site-video-urls.json is checked by both
   * the extension's and the app's tests, so the two can't drift apart.
   */
  const SITE_VIDEO_HOSTS = Object.freeze({
    'youtube.com': 'YouTube', 'www.youtube.com': 'YouTube', 'm.youtube.com': 'YouTube', 'music.youtube.com': 'YouTube',
    'youtu.be': 'YouTube', 'youtube-nocookie.com': 'YouTube', 'www.youtube-nocookie.com': 'YouTube',
    'dailymotion.com': 'Dailymotion', 'www.dailymotion.com': 'Dailymotion', 'dai.ly': 'Dailymotion', 'geo.dailymotion.com': 'Dailymotion',
    'facebook.com': 'Facebook', 'www.facebook.com': 'Facebook', 'm.facebook.com': 'Facebook', 'web.facebook.com': 'Facebook',
    'fb.watch': 'Facebook',
    'instagram.com': 'Instagram', 'www.instagram.com': 'Instagram',
    'x.com': 'X', 'www.x.com': 'X', 'mobile.x.com': 'X', 'twitter.com': 'X', 'www.twitter.com': 'X', 'mobile.twitter.com': 'X',
    'linkedin.com': 'LinkedIn', 'www.linkedin.com': 'LinkedIn',
  });
  const SITE_URL_MAX = 4096;
  const isYouTubeID = (s) => /^[A-Za-z0-9_-]{11}$/.test(s);
  const isDailymotionID = (s) => /^[A-Za-z0-9]{5,12}$/.test(s);
  const isNumericID = (s) => /^[0-9]{5,25}$/.test(s);
  const isToken = (s, min, max) => s.length >= min && s.length <= max && /^[A-Za-z0-9_-]+$/.test(s);
  // Instagram user names and Facebook page names may contain dots ("nasa.gov", "john.smith").
  const isName = (s, min, max) => s.length >= min && s.length <= max && /^[A-Za-z0-9_.-]+$/.test(s) && !/^\.+$/.test(s);
  const isXUser = (s) => /^[A-Za-z0-9_]{1,15}$/.test(s);

  /** `{ name, id, url }` for the page of one video on a supported site (canonical https URL), else null. */
  function siteVideoMatch(value) {
    if (typeof value !== 'string') return null;
    const raw = value.trim();
    if (!raw || raw.length > SITE_URL_MAX || /[\u0000- \u007f]/.test(raw)) return null;
    const u = parseURL(raw);
    if (!u || (u.protocol !== 'http:' && u.protocol !== 'https:') || u.username || u.password) return null;
    if (u.port && u.port !== '80' && u.port !== '443') return null;
    const host = u.hostname.toLowerCase().replace(/\.$/, '');
    const name = SITE_VIDEO_HOSTS[host];
    if (!name) return null;
    const seg = u.pathname.split('/').filter(Boolean);
    const q = (key) => u.searchParams.get(key);
    const make = (url, id) => ({ name, id, url });
    if (name === 'YouTube') {
      if (host === 'youtu.be') return seg.length === 1 && isYouTubeID(seg[0]) ? make('https://www.youtube.com/watch?v=' + seg[0], seg[0]) : null;
      if (host.endsWith('youtube-nocookie.com')) {
        return seg.length === 2 && seg[0] === 'embed' && isYouTubeID(seg[1]) ? make('https://www.youtube.com/watch?v=' + seg[1], seg[1]) : null;
      }
      const base = host === 'music.youtube.com' ? 'https://music.youtube.com' : 'https://www.youtube.com';
      if (seg.length === 1 && seg[0] === 'watch') { const v = q('v'); return v && isYouTubeID(v) ? make(base + '/watch?v=' + v, v) : null; }
      if (seg.length !== 2 || !isYouTubeID(seg[1])) return null;
      if (seg[0] === 'shorts') return make('https://www.youtube.com/shorts/' + seg[1], seg[1]);
      if (['live', 'embed', 'v'].includes(seg[0])) return make(base + '/watch?v=' + seg[1], seg[1]);
      return null;
    }
    if (name === 'Dailymotion') {
      const canonical = (rawID) => {
        const id = String(rawID).split('_')[0]; // old addresses append "_title-slug"
        return isDailymotionID(id) ? make('https://www.dailymotion.com/video/' + id, id) : null;
      };
      if (host === 'dai.ly') return seg.length === 1 ? canonical(seg[0]) : null;
      if (host === 'geo.dailymotion.com') return (seg[0] === 'player.html' || seg[0] === 'player') && q('video') ? canonical(q('video')) : null;
      if (seg.length === 2 && seg[0] === 'video') return canonical(seg[1]);
      if (seg.length === 3 && seg[0] === 'embed' && seg[1] === 'video') return canonical(seg[2]);
      return null;
    }
    if (name === 'Facebook') {
      const watch = (id) => (id && isNumericID(id) ? make('https://www.facebook.com/watch/?v=' + id, id) : null);
      if (host === 'fb.watch') return seg.length === 1 && isToken(seg[0], 4, 32) ? make('https://fb.watch/' + seg[0] + '/', seg[0]) : null;
      switch (seg[0]) {
        case undefined: return null;
        case 'watch': case 'video.php': return seg.length === 1 ? watch(q('v')) : null;
        case 'reel': return seg.length === 2 && isNumericID(seg[1]) ? make('https://www.facebook.com/reel/' + seg[1], seg[1]) : null;
        case 'share':
          return seg.length === 3 && (seg[1] === 'v' || seg[1] === 'r') && isToken(seg[2], 6, 32)
            ? make('https://www.facebook.com/share/' + seg[1] + '/' + seg[2] + '/', seg[2]) : null;
        case 'videos': return seg.length === 2 ? watch(seg[1]) : null;
        default:
          // /<page>/videos/<id> and /<page>/videos/<slug>/<id>
          return seg.length >= 3 && seg.length <= 4 && seg[1] === 'videos' && isName(seg[0], 1, 80) ? watch(seg[seg.length - 1]) : null;
      }
    }
    if (name === 'Instagram') {
      const kinds = ['p', 'reel', 'reels', 'tv'];
      const post = (kind, code) => (isToken(code, 5, 64)
        ? make('https://www.instagram.com/' + (kind === 'reels' ? 'reel' : kind) + '/' + code + '/', code) : null);
      if (seg.length === 2 && kinds.includes(seg[0])) return post(seg[0], seg[1]);
      if (seg.length === 3 && seg[0] === 'stories') {
        return isName(seg[1], 1, 30) && isNumericID(seg[2]) ? make('https://www.instagram.com/stories/' + seg[1] + '/' + seg[2] + '/', seg[2]) : null;
      }
      if (seg.length === 3 && kinds.includes(seg[1]) && isName(seg[0], 1, 30)) return post(seg[1], seg[2]); // /<user>/reel/<code>
      return null;
    }
    if (name === 'LinkedIn') {
      // A post: /posts/<slug>-<id>-<4 characters>/ or /feed/update/urn:li:activity:<id>/ (yt-dlp's LinkedIn extractor).
      if (seg.length === 2 && seg[0] === 'posts') {
        const m = /^[A-Za-z0-9_%.-]+-([0-9]{10,25})-[A-Za-z0-9_]{4}$/.exec(seg[1]);
        return m ? make('https://www.linkedin.com/posts/' + seg[1] + '/', m[1]) : null;
      }
      if (seg.length === 3 && seg[0] === 'feed' && seg[1] === 'update') {
        const m = /^urn:li:activity:([0-9]{10,25})$/.exec(decodeSafe(seg[2]));
        return m ? make('https://www.linkedin.com/feed/update/urn:li:activity:' + m[1] + '/', m[1]) : null;
      }
      return null;
    }
    // X: /<user>/status/<id>, /i/status/<id>, /i/web/status/<id> (optionally /video/<n> or /photo/<n>), /i/spaces/<id>
    const status = (user, id, rest) => {
      if (!isNumericID(id)) return null;
      let suffix = '';
      if (rest.length) {
        if (rest.length !== 2 || (rest[0] !== 'video' && rest[0] !== 'photo') || !/^[0-9]{1,2}$/.test(rest[1])) return null;
        if (rest[0] === 'video' && Number(rest[1]) >= 1) suffix = '/video/' + Number(rest[1]);
      }
      return make('https://x.com/' + user + '/status/' + id + suffix, id);
    };
    if (seg.length < 3) return null;
    if (seg[0] === 'i') {
      if (seg[1] === 'status') return status('i', seg[2], seg.slice(3));
      if (seg[1] === 'web') return seg.length >= 4 && seg[2] === 'status' ? status('i', seg[3], seg.slice(4)) : null;
      if (seg[1] === 'spaces') {
        return seg.length === 3 && isToken(seg[2], 10, 20) && /^[A-Za-z0-9]+$/.test(seg[2]) ? make('https://x.com/i/spaces/' + seg[2], seg[2]) : null;
      }
      return null;
    }
    return seg[1] === 'status' && isXUser(seg[0]) ? status(seg[0], seg[2], seg.slice(3)) : null;
  }

  /**
   * A playlist, channel or album page (the app's SitePageClassifier.playlist, rule for rule):
   * YouTube /playlist?list=, a watch address naming a list (not a mix), /@handle[/videos|shorts|streams],
   * /channel|c|user/<name>[/tab]; Dailymotion /playlist/<id>. `{ name, url }` (canonical) or null.
   */
  function sitePlaylistMatch(value) {
    if (typeof value !== 'string' || value.length > SITE_URL_MAX) return null;
    const u = parseURL(value.trim());
    if (!u || (u.protocol !== 'http:' && u.protocol !== 'https:') || u.username || u.password) return null;
    if (u.port && u.port !== '80' && u.port !== '443') return null;
    const host = u.hostname.toLowerCase().replace(/\.$/, '');
    const name = SITE_VIDEO_HOSTS[host];
    const seg = u.pathname.split('/').filter(Boolean);
    const listID = (s) => typeof s === 'string' && isToken(s, 10, 64);
    if (name === 'YouTube' && host !== 'youtu.be' && !host.endsWith('youtube-nocookie.com')) {
      const list = u.searchParams.get('list');
      if (seg.length === 1 && (seg[0] === 'playlist' || seg[0] === 'watch') && listID(list) && !/^(RD|UL)/.test(list)) {
        return { name, url: 'https://www.youtube.com/playlist?list=' + list };
      }
      const tabs = ['videos', 'shorts', 'streams'];
      if (seg.length >= 1 && seg[0].startsWith('@') && isName(seg[0].slice(1), 3, 100) && seg.length <= 2) {
        const tab = seg.length === 2 ? seg[1] : 'videos';
        return tabs.includes(tab) ? { name, url: 'https://www.youtube.com/' + seg[0] + '/' + tab } : null;
      }
      if (['channel', 'c', 'user'].includes(seg[0]) && seg.length >= 2 && seg.length <= 3 && isName(seg[1], 2, 100)) {
        const tab = seg.length === 3 ? seg[2] : 'videos';
        return tabs.includes(tab) ? { name, url: 'https://www.youtube.com/' + seg[0] + '/' + seg[1] + '/' + tab } : null;
      }
      return null;
    }
    if (name === 'Dailymotion' && host !== 'dai.ly' && seg.length === 2 && seg[0] === 'playlist' && isDailymotionID(seg[1])) {
      return { name, url: 'https://www.dailymotion.com/playlist/' + seg[1] };
    }
    return null;
  }

  /** True when `url` is the page of one video or post on a supported video site. */
  function isSiteVideoPage(url) {
    return siteVideoMatch(url) !== null;
  }

  /**
   * A web page on any other site, which Nexus's site engine (yt-dlp: about 1,800 sites plus
   * common players) may read: http(s), no user name or password, not one of the sites handled
   * above, and not a media file itself.
   */
  function isWebVideoPage(url) {
    const u = parseURL(url);
    if (!u || (u.protocol !== 'http:' && u.protocol !== 'https:') || !u.hostname || u.username || u.password) return false;
    if (String(url).length > SITE_URL_MAX || siteVideoSite(u.href)) return false;
    return !/\.(mp4|m4v|mov|webm|mkv|avi|m3u8|mpd|mp3|m4a|aac|wav|flac|ogg|opus|ts)$/i.test(u.pathname);
  }

  /**
   * The video the user is looking at on a supported site, as `{ name, url }` (canonical), or null.
   * `nearbyLinks` are links around the player: feed posts (X, Instagram, Facebook) carry their own
   * permalink there, while the page URL is the feed. A link to the page's own post gives the
   * page's address (which may carry X's "/video/<n>"). `options.preferPage`: the player is the
   * page's main player, so on YouTube and Dailymotion (one video per page) the page itself is the
   * video, whatever end-screen or "next" links sit near the player.
   */
  function siteVideoTarget(pageURL, nearbyLinks, options) {
    const site = siteVideoSite(pageURL);
    if (!site) return null;
    const page = siteVideoMatch(pageURL);
    if (page && options && options.preferPage && (page.name === 'YouTube' || page.name === 'Dailymotion')) {
      return { name: page.name, url: page.url };
    }
    for (const href of Array.isArray(nearbyLinks) ? nearbyLinks.slice(0, 200) : []) {
      const m = siteVideoMatch(href);
      if (!m || m.name !== site.name) continue;
      if (page && m.id === page.id) return { name: page.name, url: page.url };
      return { name: m.name, url: m.url };
    }
    return page ? { name: page.name, url: page.url } : null;
  }

  /**
   * True when two addresses show the same video page (same site video id), or for other pages the
   * same host and path. Used to tell a stale Open Graph tag (left from the first page load of a
   * site that changes videos in place) from the current page's.
   */
  function sameSitePage(a, b) {
    const ma = siteVideoMatch(a);
    const mb = siteVideoMatch(b);
    if (ma || mb) return !!(ma && mb && ma.name === mb.name && ma.id === mb.id);
    const ua = parseURL(a);
    const ub = parseURL(b);
    if (!ua || !ub) return true;
    const key = (u) => u.hostname.replace(/^www\./, '') + u.pathname.replace(/\/+$/, '');
    return key(ua) === key(ub);
  }

  /** A hint for supported sites when no single video is in view (home page, search…), else ''. */
  function siteVideoHint(pageURL) {
    const site = siteVideoSite(pageURL);
    if (!site || isSiteVideoPage(pageURL) || sitePlaylistMatch(pageURL)) return '';
    return 'Open the ' + site.name + ' video itself (its own page), then use Download with Nexus there.';
  }

  /**
   * querySelectorAll that also searches open shadow roots (web-component players such as the
   * Internet Archive's keep their <video> inside one). Bounded so huge pages stay cheap.
   */
  const MAX_SHADOW_ROOTS = 500;
  function queryAllDeep(root, selector, limit) {
    const max = Number(limit) > 0 ? Number(limit) : 200;
    const out = [];
    const roots = [root];
    let visited = 0;
    while (roots.length > 0 && out.length < max && visited < MAX_SHADOW_ROOTS) {
      const r = roots.shift();
      visited += 1;
      if (!r || typeof r.querySelectorAll !== 'function') continue;
      for (const el of r.querySelectorAll(selector)) {
        out.push(el);
        if (out.length >= max) break;
      }
      for (const el of r.querySelectorAll('*')) {
        if (el.shadowRoot) roots.push(el.shadowRoot);
      }
    }
    return out;
  }

  /** Last two host labels ("ia800300.us.archive.org" → "archive.org"); good enough to group mirrors. */
  function siteOf(url) {
    const host = hostOf(url);
    if (!host) return '';
    if (/^[0-9.]+$/.test(host) || host.includes(':')) return host;
    return host.split('.').slice(-2).join('.');
  }

  /** Decoded last path segment, lower-cased ("Content%2Fclip.mp4" → "clip.mp4"). */
  function mediaFileName(url) {
    const u = parseURL(url);
    if (!u) return '';
    let path = u.pathname;
    try { path = decodeURIComponent(path); } catch (_) { /* keep raw */ }
    const parts = path.split('/').filter(Boolean);
    return parts.length ? parts[parts.length - 1].toLowerCase() : '';
  }

  /**
   * True when two direct media candidates are the same file reached through different URLs
   * (a site's stable link and the mirror it redirects to). Streaming manifests never merge:
   * different qualities often share names such as index.m3u8.
   */
  function sameMediaResource(a, b) {
    if (!a || !b || a.url === b.url) return !!a && !!b;
    const direct = (k) => k === 'directVideo' || k === 'directAudio';
    if (!direct(a.kind) || a.kind !== b.kind) return false;
    const name = mediaFileName(a.url);
    if (!name || !/\.[a-z0-9]{2,5}$/.test(name) || name !== mediaFileName(b.url)) return false;
    if (siteOf(a.url) !== siteOf(b.url)) return false;
    const sa = Number(a.size) || 0;
    const sb = Number(b.size) || 0;
    return sa === 0 || sb === 0 || sa === sb;
  }

  /**
   * MediaSource players (dash.js, hls.js, YouTube…) fetch each media segment with XHR/fetch and
   * the response is labelled video/* or audio/*. A segment is a few seconds of one track, not a
   * downloadable file, so it is never listed (B13). Progressive files are requested by the
   * <video>/<audio> element itself (webRequest type "media") and manifests stay eligible.
   */
  function isStreamSegment(candidate, kind) {
    if (kind === 'segment') return true;
    if (!candidate || (candidate.source !== 'network' && candidate.source !== 'performance')) return false;
    return (kind === 'directVideo' || kind === 'directAudio') && candidate.requestType === 'xmlhttprequest';
  }

  /** Trims a tab's media list to `max`, dropping the oldest direct files before any manifest. */
  function trimMediaItems(items, max) {
    if (!Array.isArray(items) || items.length <= max) return items;
    const out = items.slice();
    for (let i = out.length - 1; i >= 0 && out.length > max; i -= 1) {
      if (out[i].kind !== 'hls' && out[i].kind !== 'dash') out.splice(i, 1);
    }
    if (out.length > max) out.length = max;
    return out;
  }

  /** Result line for "Download all media": never claims more than were accepted (B16 rule). */
  function mediaBatchSummary(accepted, total, firstReason) {
    if (total <= 0) return { ok: false, text: 'No media to send.' };
    if (accepted === total) return { ok: true, text: 'Sent ' + total + ' item' + (total === 1 ? '' : 's') + ' to Nexus.' };
    const failed = total - accepted;
    return { ok: false, text: 'Sent ' + accepted + ' of ' + total + ' to Nexus; ' + failed + ' failed'
      + (firstReason ? ' (' + firstReason + ')' : '') + '.' };
  }

  // ---------------------------------------------------------------- user-facing media labels (B18)

  /** "1080p" from names such as hls-1080p-8cb25.m3u8, 1920x1080/index.m3u8, bbb_720p.mp4; else ''. */
  function qualityHint(url) {
    const u = parseURL(url);
    const path = u ? decodeSafe(u.pathname) : String(url || '');
    let m = /(?:^|[^0-9a-z])(\d{3,4})p(?=[^a-z0-9]|$)/i.exec(path);
    if (m) return m[1] + 'p';
    m = /(?:^|[^0-9])\d{3,4}x(\d{3,4})(?=[^0-9]|$)/i.exec(path);
    return m ? m[1] + 'p' : '';
  }
  function decodeSafe(s) { try { return decodeURIComponent(s); } catch (_) { return s; } }

  const GENERIC_MEDIA_NAMES = /^(hls|master|index|playlist|manifest|stream|chunklist|media|video|audio|play|videoplayback|main|output|file|download|source|mp4|default|prog_index)$/i;

  /** True for URL file names that say nothing about the content (hls.m3u8, master, 8f3a…e1.mp4). */
  function isGenericMediaName(name) {
    const stem = String(name || '').replace(/\.[a-z0-9]{2,5}$/i, '');
    if (!stem || GENERIC_MEDIA_NAMES.test(stem)) return true;
    if (/^[a-f0-9_-]{16,}$/i.test(stem)) return true; // hashes and ids
    if (/^[A-Za-z0-9_=-]{24,}$/.test(stem) && /\d/.test(stem) && !/[_ -]/.test(stem)) return true; // opaque tokens
    // "hls-1080p-8cb25": generic word + quality + short hash
    return /^(hls|master|index|playlist|stream|chunklist|video|audio|media)[-_]?\d{3,4}p?([-_][a-z0-9]{3,12})?$/i.test(stem);
  }

  /**
   * What the user sees for a detected media item: a badge (VIDEO / AUDIO), a title in plain words
   * and a detail line. Streams never show their playlist's size (a few KB), which is not the video's.
   */
  function mediaItemLabel(item) {
    const kind = (item && item.kind) || 'directVideo';
    const audio = kind === 'directAudio';
    const badge = audio ? 'AUDIO' : 'VIDEO';
    const quality = qualityHint(item && item.url);
    if (kind === 'hls' && item.hlsRole === 'media' && !quality) {
      return { badge, title: 'Video stream (one quality)', detail: 'Streaming video \u00b7 ' + overlayItemName(item) };
    }
    if (kind === 'hls' || kind === 'dash') {
      return { badge, title: quality ? quality + ' video' : 'Video – choose quality',
        detail: quality ? 'Streaming video, this quality only' : 'Streaming video · all qualities' };
    }
    const fileName = (item && item.fileName) || overlayItemName(item);
    const name = isGenericMediaName(fileName) ? (audio ? 'Audio file' : 'Video file') + (quality ? ' (' + quality + ')' : '') : fileName;
    const ext = (fileExtension(fileName, item && item.url) || '').toUpperCase();
    return { badge, title: name, detail: [ext && ext.length <= 5 ? ext + ' file' : (audio ? 'Audio file' : 'Video file'), formatBytes(item && item.size)].filter(Boolean).join(' · ') };
  }

  /**
   * Folds per-quality HLS playlists into their master: when a stream without a quality in its
   * name (the master) is listed, the "-1080p" / "-360p" playlists next to it are the same video.
   */
  /** 'master' when an HLS playlist lists qualities (#EXT-X-STREAM-INF), 'media' for one quality, '' if unknown. */
  function hlsPlaylistRole(text) {
    if (typeof text !== 'string' || !/^\s*#EXTM3U/.test(text)) return '';
    if (/#EXT-X-STREAM-INF/.test(text)) return 'master';
    return /#EXTINF/.test(text) ? 'media' : '';
  }

  /*
   * Query parameters that only sign or time-limit a media address (CDN tokens, expiry stamps,
   * cache busters): the same video fetched again gets new values (LinkedIn's e=…&t=…, CloudFront's
   * Policy/Signature, Akamai's hdnts, S3/GCS signatures).
   */
  const VOLATILE_QUERY = /^(e|t|exp|expires|expiry|expire|token|tok|sig|signature|policy|key-pair-id|hdnts|hdntl|hmac|auth|acl|st|ttl|nonce|ts|timestamp|cb|rand|_|x-amz-[a-z-]+|x-goog-[a-z-]+|se|sp|sv|sr|ske|skoid|sktid|skt|sks|skv)$/i;

  /** Address of a media resource without its signing parameters: equal for the same stream or file. */
  function streamIdentity(url) {
    const u = parseURL(url);
    if (!u) return String(url || '');
    const kept = [];
    for (const [k, v] of u.searchParams) if (!VOLATILE_QUERY.test(k)) kept.push(k + '=' + v);
    kept.sort();
    return u.host.toLowerCase() + u.pathname + (kept.length ? '?' + kept.join('&') : '');
  }

  /**
   * One row per stream or file: the same address fetched again with fresh tokens is listed once
   * (the newest, whose token is still valid).
   */
  function dedupeMediaItems(items) {
    const seen = new Set();
    const out = [];
    for (let i = items.length - 1; i >= 0; i -= 1) {
      const it = items[i];
      if (!it) continue;
      const key = (it.kind || '') + '|' + streamIdentity(it.url);
      if (seen.has(key)) continue;
      seen.add(key);
      out.push(it);
    }
    return out.reverse();
  }

  /** Distinct rows that would read the same get a number ("Video 1 – choose quality", "Video 2 – …"). */
  function numberDuplicateTitles(titles) {
    const counts = new Map();
    for (const t of titles) counts.set(t, (counts.get(t) || 0) + 1);
    const seen = new Map();
    return titles.map((t) => {
      if (counts.get(t) < 2) return t;
      const n = (seen.get(t) || 0) + 1;
      seen.set(t, n);
      const m = /^(Video|Audio)(\b.*)$/.exec(t);
      return m ? m[1] + ' ' + n + m[2] : t + ' (' + n + ')';
    });
  }

  /**
   * Where the panel opens: below the button when there is room, else above; right edges aligned;
   * always fully inside the viewport (8 px margin), and never wider or taller than it.
   */
  function overlayPanelPosition(anchor, viewportWidth, viewportHeight, preferredWidth, preferredHeight) {
    const margin = 8;
    const width = Math.max(220, Math.min(preferredWidth || 360, viewportWidth - margin * 2));
    const maxHeight = Math.max(160, Math.min(preferredHeight || 420, viewportHeight - margin * 2));
    let left = anchor.right - width;
    left = Math.max(margin, Math.min(viewportWidth - width - margin, left));
    const below = anchor.bottom + 6;
    const above = anchor.top - 6 - maxHeight;
    let top;
    if (below + maxHeight <= viewportHeight - margin) top = below;
    else if (above >= margin) top = above;
    else top = Math.max(margin, viewportHeight - margin - maxHeight);
    return { left: Math.round(left), top: Math.round(top), width: Math.round(width), maxHeight: Math.round(maxHeight) };
  }

  function collapseStreamVariants(items) {
    let list = dedupeMediaItems(Array.isArray(items) ? items : []);
    // U12: MP4 pieces fetched by a stream player (X: /amplify_video/…/vid/…/<id>.mp4 next to an
    // HLS playlist on the same host) are parts of that stream, not separate videos.
    const streamHosts = new Set(list.filter((i) => i && (i.kind === 'hls' || i.kind === 'dash')).map((i) => hostOf(i.url)));
    if (streamHosts.size > 0) {
      list = list.filter((i) => !(i && i.kind === 'directVideo' && (i.source === 'network' || i.source === 'performance') && streamHosts.has(hostOf(i.url))
        && Number(i.size) > 0 && Number(i.size) < 2 * 1024 * 1024));
    }
    // Known roles (the playlist was read): a master lists every quality, so its single-quality
    // playlists are the same video and are not listed again.
    if (list.some((i) => i && i.hlsRole === 'master')) list = list.filter((i) => !(i && i.hlsRole === 'media'));
    const dir = (url) => { const u = parseURL(url); return u ? u.host + u.pathname.replace(/[^/]*$/, '') : ''; };
    const masters = new Set(list.filter((i) => i && i.kind === 'hls' && !qualityHint(i.url)).map((i) => dir(i.url)));
    return list.filter((i) => !(i && i.kind === 'hls' && qualityHint(i.url) && masters.has(dir(i.url))));
  }

  // ---------------------------------------------------------------- media titles (U6)

  function cleanTitle(value) {
    if (typeof value !== 'string') return '';
    const t = value.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim();
    return t.length > 300 ? t.slice(0, 300) : t;
  }

  /**
   * Best title for a media file, most specific first:
   *   1. the post or card the player sits in (Reddit post title, article heading),
   *   2. Open Graph title, 3. structured data (schema.org VideoObject name), 4. the tab title.
   * A source equal to the site's own name is skipped. Returns '' when nothing qualifies
   * (the app then falls back to the URL's file name).
   */
  function pickMediaTitle(sources, pageURL) {
    const site = (siteOf(pageURL) || '').split('.')[0].toLowerCase();
    for (const key of ['post', 'openGraph', 'structured', 'document']) {
      const t = cleanTitle(sources && sources[key]);
      if (!t) continue;
      if (site && t.toLowerCase().replace(/[^a-z0-9]/g, '') === site) continue;
      return t;
    }
    return '';
  }

  /**
   * True when `sendNativeMessage` failed because the browser can't start Nexus's helper at all:
   * its registration (host manifest) is missing for this browser or doesn't allow this extension.
   * Chromium: "Specified native messaging host not found." / "Access to the specified native
   * messaging host is forbidden."; Firefox: "No such native application com.nexusdm.native_host".
   */
  function isNativeHostMissingError(error) {
    const text = String((error && (error.message || error)) || '');
    return /native messaging host not found|no such native application|native messaging host is forbidden/i.test(text);
  }

  /** True for MediaSource players (blob:/mediasource: sources): the browser only receives pieces. */
  function isStreamPlayer(src) {
    return typeof src === 'string' && /^(blob|mediasource):/i.test(src);
  }

  /** In-page panel text when nothing downloadable is listed (U11). */
  function emptyMediaMessage(what, state) {
    const s = state || {};
    if (s.blobStream && s.playing) {
      return 'This player streams the ' + what + ' in small pieces and doesn\u2019t offer a file or a standard stream, so Nexus can\u2019t save it here.';
    }
    if (s.blobStream) return 'No downloadable stream found yet. Play the ' + what + ' for a few seconds, then try again. DRM-protected media can\u2019t be downloaded.';
    return 'No downloadable media found on this page yet. Play the ' + what + ', then try again.';
  }

  const NexusPolicy = Object.freeze({
    DEFAULT_CONFIG,
    DEFAULT_LINK_EXTENSIONS,
    MAX_LINKS,
    normalizeExtension,
    normalizeDomain,
    normalizeConfig,
    isCapturableURL,
    hostOf,
    hostMatches,
    basename,
    fileExtension,
    evaluateDownload,
    isEligibleDownload,
    filterBatchLinks,
    mimeEssence,
    mediaKind,
    isMediaResponse,
    originPattern,
    overlayEligible,
    overlayButtonPosition,
    overlayAnchorRect,
    clampOverlayPosition,
    primaryMediaIndex,
    overlayItems,
    mediaKindLabel,
    overlayItemName,
    formatBytes,
    MIN_NETWORK_MEDIA_BYTES,
    isMediaNoise,
    isMediaResponseStatus,
    isNativeHostMissingError,
    streamIdentity,
    dedupeMediaItems,
    numberDuplicateTitles,
    overlayPanelPosition,
    isSiteVideoPage,
    sitePlaylistMatch,
    isWebVideoPage,
    siteVideoMatch,
    siteVideoTarget,
    sameSitePage,
    siteVideoHint,
    queryAllDeep,
    mediaFileName,
    sameMediaResource,
    isStreamSegment,
    trimMediaItems,
    dispositionFileName,
    isAdOrTracking,
    mediaBatchSummary,
    qualityHint,
    isGenericMediaName,
    mediaItemLabel,
    collapseStreamVariants,
    hlsPlaylistRole,
    pickMediaTitle,
    isStreamPlayer,
    emptyMediaMessage,
    SEGMENT_EXTENSIONS,
  });

  if (typeof module !== 'undefined' && module.exports) {
    module.exports = NexusPolicy;
  } else {
    root.NexusPolicy = NexusPolicy;
  }
})(typeof globalThis !== 'undefined' ? globalThis : this);
