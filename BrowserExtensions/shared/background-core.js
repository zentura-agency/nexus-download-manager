/*
 * Nexus Download Manager — background logic shared by Chrome, Firefox and Safari.
 *
 * createBackground(options).start() registers every listener synchronously (required for
 * MV3 service workers / event pages). Feature flags select what each browser supports:
 *   downloads  — takeover via downloads.onDeterminingFilename (Chromium: before the browser's
 *                own Save As dialog) or downloads.onCreated (Firefox)
 *   cookies    — optional cookie forwarding (Chrome, Firefox)
 *   webRequest — observational media detection from response headers (Chrome, Firefox)
 * Options: reportMediaToApp (default true), pollConfig (default true; refresh every 60 s).
 *
 * Takeover rules: only when the user's toggle is on, the app's config enables capture for
 * this browser, the download is http(s) (never blob:/data:), not incognito and passes the
 * extension/domain/size filters. The browser download is cancelled and erased only after
 * the app answers "accepted"; on rejection, error or a 5 s timeout it keeps running.
 */
(function (root) {
  'use strict';

  const P = root.NexusProtocol;
  const Pol = root.NexusPolicy;

  const CONFIG_KEY = 'nexusConfig';
  const PREFS_DEFAULTS = Object.freeze({ nexusEnabled: true, nexusShowBadge: true, nexusShowOverlay: true });
  const CONFIG_MAX_AGE_MS = 60 * 1000;
  const AUTO_TIMEOUT_MS = 5000;
  const EXPLICIT_TIMEOUT_MS = 20000;
  const MEDIA_PER_TAB = 50;
  const MEDIA_REPORT_DELAY_MS = 2000;
  const ALARM_NAME = 'nexus-config-refresh';
  const MENU_DOWNLOAD = 'nexus-download';
  const MENU_DOWNLOAD_ALL = 'nexus-download-all';

  function createBackground(options) {
    const api = options.api;
    const features = Object.assign({ downloads: false, cookies: false, webRequest: false }, options.features || {});
    const nativeTarget = options.nativeAppId || P.HOST_NAME;
    const ctx = { browser: options.browserKind, extensionVersion: safeManifestVersion() };
    const action = api.action || api.browserAction;
    const menus = api.contextMenus || api.menus;

    const state = {
      config: null,
      configFetchedAt: 0,
      configPromise: null,
      appVersion: null,
      lastContactOk: false,
      hostMissing: false,
      media: new Map(), // tabId -> { pageURL, pageTitle, blobStream, items: [{url, mime, size, kind, source}] }
      mediaTimers: new Map(),
    };

    function safeManifestVersion() {
      try { return api.runtime.getManifest().version; } catch (_) { return undefined; }
    }

    // ---------------------------------------------------------------- native messaging

    function withTimeout(promise, ms) {
      let timer;
      const timeout = new Promise((resolve) => { timer = setTimeout(() => resolve(null), ms); });
      return Promise.race([promise, timeout]).finally(() => clearTimeout(timer));
    }

    /** Sends one message to the app; resolves to a protocol response or null (unreachable/timeout). */
    async function sendNative(message, timeoutMs) {
      if (!message) return null;
      try {
        const response = await withTimeout(Promise.resolve(api.runtime.sendNativeMessage(nativeTarget, message)), timeoutMs);
        const ok = P.isResponse(response) && (!response.requestId || response.requestId === message.requestId);
        state.lastContactOk = ok && response.reason !== 'app-unavailable';
        state.hostMissing = false;
        return ok ? response : null;
      } catch (error) {
        state.lastContactOk = false;
        // The browser couldn't start Nexus's helper at all (its registration is missing, e.g. a
        // browser installed after Nexus last set up browser integration): not "Nexus isn't running".
        state.hostMissing = Pol.isNativeHostMissingError(error);
        return null;
      }
    }

    /** Why the app couldn't be reached, for a request that got no answer. */
    function unreachableReason() {
      return state.hostMissing ? 'host-missing' : 'app-unavailable';
    }

    // ---------------------------------------------------------------- config & prefs

    async function getPrefs() {
      try {
        return await api.storage.local.get(PREFS_DEFAULTS);
      } catch (_) {
        return Object.assign({}, PREFS_DEFAULTS);
      }
    }

    async function refreshConfig() {
      if (state.configPromise) return state.configPromise;
      state.configPromise = (async () => {
        const response = await sendNative(P.getConfig(ctx), AUTO_TIMEOUT_MS);
        if (response && response.type === 'config') {
          state.config = Pol.normalizeConfig(response.config);
          state.configFetchedAt = Date.now();
          try { await api.storage.local.set({ [CONFIG_KEY]: { config: state.config, fetchedAt: state.configFetchedAt } }); } catch (_) { /* storage optional */ }
        } else if (!state.config) {
          state.config = Pol.normalizeConfig(null);
        }
        return state.config;
      })().finally(() => { state.configPromise = null; });
      return state.configPromise;
    }

    /** Cached config; restored from storage after a service-worker restart, refreshed when stale. */
    async function getConfig() {
      if (!state.config) {
        try {
          const stored = (await api.storage.local.get(CONFIG_KEY))[CONFIG_KEY];
          if (stored && stored.config) {
            state.config = Pol.normalizeConfig(stored.config);
            state.configFetchedAt = Number(stored.fetchedAt) || 0;
          }
        } catch (_) { /* storage optional */ }
      }
      if (!state.config || Date.now() - state.configFetchedAt > CONFIG_MAX_AGE_MS) {
        if (state.config) {
          refreshConfig();
        } else {
          await refreshConfig();
        }
      }
      return state.config || Pol.normalizeConfig(null);
    }

    // ---------------------------------------------------------------- badge

    async function flashBadge(text, color) {
      if (!action || !action.setBadgeText) return;
      const prefs = await getPrefs();
      if (!prefs.nexusShowBadge) return;
      try {
        if (action.setBadgeBackgroundColor) await action.setBadgeBackgroundColor({ color: color || '#2563eb' });
        await action.setBadgeText({ text });
        setTimeout(() => { Promise.resolve(action.setBadgeText({ text: '' })).catch(() => {}); }, 2500);
      } catch (_) { /* badge is cosmetic */ }
    }

    // ---------------------------------------------------------------- cookies

    async function hasCookieAccess(url) {
      if (!features.cookies || !api.permissions || !api.cookies) return false;
      const origin = Pol.originPattern(url);
      if (!origin) return false;
      try {
        return await api.permissions.contains({ permissions: ['cookies'], origins: [origin] });
      } catch (_) {
        return false;
      }
    }

    async function cookiesFor(url, config, incognito) {
      // Never for a private window: cookies.getAll() without a store reads the normal profile's
      // cookies, and a private session's own cookies must not outlive the window (Nexus keeps a
      // download's cookies in the Keychain).
      if (incognito === true) return null;
      if (!config.acceptCookies || !(await hasCookieAccess(url))) return null;
      try {
        return P.cookieHeader(await api.cookies.getAll({ url }));
      } catch (_) {
        return null;
      }
    }

    // ---------------------------------------------------------------- requests to the app

    function userAgentHeaders() {
      const headers = {};
      if (root.navigator && typeof root.navigator.userAgent === 'string') headers['User-Agent'] = root.navigator.userAgent;
      if (root.navigator && typeof root.navigator.language === 'string') headers['Accept-Language'] = root.navigator.language;
      return headers;
    }

    async function requestDownload(info, explicit) {
      const config = await getConfig();
      const headers = userAgentHeaders();
      if (info.referrer) headers.Referer = info.referrer;
      const message = P.download(ctx, {
        url: info.url,
        referrer: info.referrer,
        pageURL: info.pageURL,
        pageTitle: info.pageTitle || null,
        filename: info.filename ? Pol.basename(info.filename) : null,
        mimeType: info.mime,
        fileSize: info.fileSize,
        headers,
        cookies: await cookiesFor(info.url, config, info.incognito === true),
        incognito: info.incognito === true,
        explicit,
        siteEngine: info.siteEngine === true,
      });
      return sendNative(message, explicit ? EXPLICIT_TIMEOUT_MS : AUTO_TIMEOUT_MS);
    }

    async function requestBatch(urls, tab) {
      const message = P.downloadBatch(ctx, {
        urls,
        referrer: tab && tab.url,
        pageURL: tab && tab.url,
        incognito: !!(tab && tab.incognito),
      });
      return sendNative(message, EXPLICIT_TIMEOUT_MS);
    }

    // ---------------------------------------------------------------- download takeover

    /**
     * Chromium: takeover runs while the browser is still choosing the file name, before its own
     * "Save As" dialog (when "Ask where to save each file" is on). The browser waits for
     * suggest(); it is withheld only when Nexus accepted and the browser download was cancelled,
     * so no stale Save As sheet is left behind. In every other case suggest() lets it continue.
     */
    function onDeterminingFilename(item, suggest) {
      let suggested = false;
      const proceed = () => {
        if (suggested) return;
        suggested = true;
        try { suggest(); } catch (_) { /* download already gone */ }
      };
      takeOver(item).then((cancelled) => { if (!cancelled) proceed(); }, proceed);
      return true; // suggest() is called asynchronously
    }

    async function onDownloadCreated(item) {
      // With onDeterminingFilename available, takeover happens there (see above).
      if (usesDeterminingFilename()) return;
      await takeOver(item);
    }

    function usesDeterminingFilename() {
      return !!(features.downloads && api.downloads && api.downloads.onDeterminingFilename);
    }

    /** Hands an eligible browser download to Nexus. Resolves true when the browser copy was cancelled. */
    async function takeOver(item) {
      try {
        if (!item || item.state !== 'in_progress' || item.byExtensionId) return false;
        const prefs = await getPrefs();
        if (!prefs.nexusEnabled) return false;
        const config = await getConfig();
        const info = {
          url: item.finalUrl || item.url,
          filename: item.filename,
          mime: item.mime,
          fileSize: Number(item.fileSize) > 0 ? item.fileSize : (Number(item.totalBytes) > 0 ? item.totalBytes : null),
          referrer: item.referrer,
          pageURL: item.referrer,
          incognito: item.incognito === true,
        };
        if (!Pol.isEligibleDownload(info, config, { enabled: prefs.nexusEnabled })) return false;
        // Hold the browser's download while Nexus decides, so it can't finish (and leave a
        // duplicate) during the round trip. Declined → resumed; accepted → cancelled.
        let paused = false;
        try { await api.downloads.pause(item.id); paused = true; } catch (_) { /* already finished or not pausable */ }
        const response = await requestDownload(info, false);
        if (!P.isAccepted(response)) {
          // Rejected / error / timeout: give the download back to the browser.
          if (paused) { try { await api.downloads.resume(item.id); } catch (_) { /* best effort */ } }
          return false;
        }
        let state = null;
        let cancelled = false;
        try { state = ((await api.downloads.search({ id: item.id })) || [])[0]; } catch (_) { /* ignore */ }
        if (state && state.state === 'complete') {
          // Finished before it could be paused: remove the browser's copy so there is no duplicate.
          try { await api.downloads.removeFile(item.id); } catch (_) { /* best effort */ }
        } else {
          try { await api.downloads.cancel(item.id); cancelled = true; } catch (_) { /* may already be gone */ }
        }
        try { await api.downloads.erase({ id: item.id }); } catch (_) { /* best effort */ }
        flashBadge('✓', '#16a34a');
        return cancelled;
      } catch (_) {
        // Never break the browser's own download on unexpected errors.
        return false;
      }
    }

    // ---------------------------------------------------------------- context menus

    function registerContextMenus() {
      if (!menus) return;
      // The callback consumes runtime.lastError (e.g. a duplicate id after a restart).
      const ignoreError = () => { void (api.runtime && api.runtime.lastError); };
      const create = () => {
        try {
          menus.create({ id: MENU_DOWNLOAD, title: 'Download with Nexus', contexts: ['link', 'image', 'video', 'audio', 'page'] }, ignoreError);
          menus.create({ id: MENU_DOWNLOAD_ALL, title: 'Download all links with Nexus', contexts: ['page', 'selection'] }, ignoreError);
        } catch (_) { /* menus unavailable */ }
      };
      try {
        const removed = menus.removeAll();
        if (removed && typeof removed.then === 'function') removed.then(create, create); else create();
      } catch (_) {
        create();
      }
    }

    async function collectLinks(tab) {
      if (!tab || typeof tab.id !== 'number') return [];
      try {
        const reply = await api.tabs.sendMessage(tab.id, { cmd: 'nexus:collectLinks' });
        return reply && Array.isArray(reply.links) ? reply.links : [];
      } catch (_) {
        return [];
      }
    }

    async function downloadAllLinks(tab) {
      const config = await getConfig();
      const urls = Pol.filterBatchLinks(await collectLinks(tab), config);
      if (urls.length === 0) {
        flashBadge('0', '#6b7280');
        return { ok: false, count: 0, reason: 'no-links' };
      }
      const response = await requestBatch(urls, tab);
      const ok = P.isAccepted(response);
      flashBadge(ok ? String(urls.length) : '!', ok ? '#16a34a' : '#dc2626');
      return { ok, count: urls.length, reason: response ? response.reason || response.type : unreachableReason() };
    }

    async function onContextMenuClicked(info, tab) {
      if (info.menuItemId === MENU_DOWNLOAD_ALL) {
        await downloadAllLinks(tab);
        return;
      }
      if (info.menuItemId !== MENU_DOWNLOAD) return;
      const url = info.linkUrl || info.srcUrl || info.pageUrl;
      if (!Pol.isCapturableURL(url)) {
        flashBadge('!', '#dc2626');
        return;
      }
      const response = await requestDownload({
        url,
        referrer: info.pageUrl,
        pageURL: info.pageUrl,
        incognito: !!(tab && tab.incognito),
      }, true);
      const ok = P.isAccepted(response);
      flashBadge(ok ? '✓' : '!', ok ? '#16a34a' : '#dc2626');
    }

    // ---------------------------------------------------------------- media detection

    // Detected media is mirrored to storage.session: MV3 service workers are suspended after ~30 s
    // idle and lose in-memory state (B5); storage.session survives that for the browser session.
    const sessionStore = api.storage && api.storage.session ? api.storage.session : null;
    const mediaKey = (tabId) => 'nexusMedia:' + tabId;

    async function restoreMedia(tabId) {
      if (state.media.has(tabId) || !sessionStore || typeof tabId !== 'number' || tabId < 0) return state.media.get(tabId);
      try {
        const stored = await sessionStore.get(mediaKey(tabId));
        const entry = stored && stored[mediaKey(tabId)];
        if (entry && Array.isArray(entry.items) && !state.media.has(tabId)) state.media.set(tabId, entry);
      } catch (_) { /* storage unavailable: in-memory only */ }
      return state.media.get(tabId);
    }

    function persistMedia(tabId) {
      if (!sessionStore) return;
      const entry = state.media.get(tabId);
      try {
        const p = entry ? sessionStore.set({ [mediaKey(tabId)]: entry }) : sessionStore.remove(mediaKey(tabId));
        if (p && typeof p.catch === 'function') p.catch(() => {});
      } catch (_) { /* best effort */ }
    }

    function mediaEntry(tabId) {
      let entry = state.media.get(tabId);
      if (!entry) {
        entry = { pageURL: null, pageTitle: null, blobStream: false, items: [] };
        state.media.set(tabId, entry);
      }
      return entry;
    }

    /**
     * Reads an HLS playlist the page already loaded (same URL, the user's own session) to learn
     * whether it is a master (lists qualities) or a single-quality playlist (B20). Bounded: one
     * attempt, 4 s, 256 KB. Never follows into segments; never retried.
     */
    async function classifyPlaylist(tabId, item) {
      item.hlsRole = '';
      let role = '';
      try {
        const ctrl = typeof AbortController !== 'undefined' ? new AbortController() : null;
        const timer = setTimeout(() => ctrl && ctrl.abort(), 4000);
        const res = await fetch(item.url, { credentials: 'include', cache: 'force-cache', signal: ctrl ? ctrl.signal : undefined });
        clearTimeout(timer);
        if (res && res.ok) {
          const text = await res.text();
          role = Pol.hlsPlaylistRole(text.length > 262144 ? text.slice(0, 262144) : text);
        }
      } catch (_) { /* unknown role: keep listing it */ }
      item.hlsRole = role;
      if (role) persistMedia(tabId);
    }

    async function addMediaCandidates(tabId, candidates, page) {
      if (typeof tabId !== 'number' || tabId < 0) return;
      const config = await getConfig();
      if (!config.detectMedia) return;
      await restoreMedia(tabId);
      const entry = mediaEntry(tabId);
      if (page) {
        if (page.pageURL) entry.pageURL = page.pageURL;
        if (page.pageTitle) entry.pageTitle = page.pageTitle;
        if (page.blobStream) entry.blobStream = true;
      }
      let added = 0;
      for (const c of candidates || []) {
        if (!c || !Pol.isCapturableURL(c.url) || Pol.isAdOrTracking(c.url)) continue;
        const kind = c.kind || Pol.mediaKind(c.url, c.mime) || (c.source === 'element' ? 'directVideo' : '');
        if (!kind || Pol.isStreamSegment(c, kind) || Pol.isMediaNoise(c, kind)) continue;
        const candidate = { url: c.url, kind, size: c.size };
        const existing = entry.items.find((m) => m.url === c.url || Pol.sameMediaResource(m, candidate));
        if (existing) {
          if (!existing.size && c.size) existing.size = c.size;
          continue;
        }
        entry.items.unshift({ url: c.url, mime: c.mime || null, size: Number(c.size) > 0 ? Number(c.size) : null, kind, source: c.source || 'network', fileName: c.fileName || null });
        added += 1;
      }
      if (entry.items.length > MEDIA_PER_TAB) entry.items = Pol.trimMediaItems(entry.items, MEDIA_PER_TAB);
      for (const item of entry.items) if (item.kind === 'hls' && item.hlsRole === undefined) classifyPlaylist(tabId, item);
      if (added > 0 || page) persistMedia(tabId);
      if (added > 0) {
        updateMediaBadge(tabId, entry.items.length);
        scheduleMediaReport(tabId);
      }
    }

    function updateMediaBadge(tabId, count) {
      if (!action || !action.setBadgeText) return;
      try {
        Promise.resolve(action.setBadgeText({ tabId, text: count > 0 ? String(count) : '' })).catch(() => {});
      } catch (_) { /* cosmetic */ }
    }

    /** Reports a tab's candidates to the app (debounced) so they appear in its media list. */
    function scheduleMediaReport(tabId) {
      if (options.reportMediaToApp === false) return;
      clearTimeout(state.mediaTimers.get(tabId));
      state.mediaTimers.set(tabId, setTimeout(async () => {
        state.mediaTimers.delete(tabId);
        const entry = state.media.get(tabId);
        if (!entry || entry.items.length === 0) return;
        await sendNative(P.media(ctx, {
          pageURL: entry.pageURL,
          pageTitle: entry.pageTitle,
          candidates: entry.items.map((m) => ({ url: m.url, mime: m.mime, size: m.size })),
        }), AUTO_TIMEOUT_MS);
      }, MEDIA_REPORT_DELAY_MS));
    }

    function clearTabMedia(tabId) {
      state.media.delete(tabId);
      persistMedia(tabId);
      clearTimeout(state.mediaTimers.get(tabId));
      state.mediaTimers.delete(tabId);
      updateMediaBadge(tabId, 0);
    }

    function onHeadersReceived(details) {
      if (!details || details.tabId < 0) return;
      if (!Pol.isMediaResponseStatus(details.statusCode)) return;
      let contentType = '';
      let size = null;
      let disposition = '';
      for (const h of details.responseHeaders || []) {
        const name = (h.name || '').toLowerCase();
        if (name === 'content-type') contentType = h.value || '';
        if (name === 'content-length') size = Number(h.value) || null;
        if (name === 'content-disposition') disposition = h.value || '';
      }
      if (!Pol.isCapturableURL(details.url) || Pol.isAdOrTracking(details.url)) return;
      const kind = Pol.mediaKind(details.url, contentType, disposition);
      if (!kind || kind === 'segment') return;
      addMediaCandidates(details.tabId, [{ url: details.url, mime: Pol.mimeEssence(contentType) || null, size, source: 'network',
        requestType: details.type, kind, fileName: Pol.dispositionFileName(disposition) || null }], null);
    }

    // ---------------------------------------------------------------- runtime messages

    async function activeTab() {
      try {
        const tabs = await api.tabs.query({ active: true, currentWindow: true });
        return tabs && tabs[0];
      } catch (_) {
        return null;
      }
    }

    async function handleCommand(msg, sender) {
      switch (msg.cmd) {
        case 'nexus:contentHello': {
          const config = await getConfig();
          return { detectMedia: config.detectMedia === true };
        }
        case 'nexus:mediaFound': {
          const tabId = sender && sender.tab ? sender.tab.id : -1;
          // Elements report as 'element'; resource-timing entries keep 'performance' (and their request type).
          const topFrame = !sender || typeof sender.frameId !== 'number' || sender.frameId === 0;
          await addMediaCandidates(tabId, (msg.candidates || []).map((c) => Object.assign({}, c, {
            source: c && c.source === 'performance' ? 'performance' : 'element' })), {
            pageURL: sender && sender.tab ? sender.tab.url : null,
            // An embedded player's frame must not rename the page (title from the top frame only).
            pageTitle: topFrame && typeof msg.pageTitle === 'string' ? msg.pageTitle.slice(0, 300) : null,
            blobStream: msg.blobStream === true,
          });
          return { ok: true };
        }
        case 'nexus:status': {
          const prefs = await getPrefs();
          const pong = await sendNative(P.ping(ctx), AUTO_TIMEOUT_MS);
          const connected = !!pong && pong.type === 'pong';
          if (connected) state.appVersion = pong.appVersion;
          const config = connected ? await refreshConfig() : await getConfig();
          return {
            connected,
            hostMissing: !connected && state.hostMissing,
            appVersion: connected ? pong.appVersion : null,
            config,
            prefs,
            browser: ctx.browser,
            features,
          };
        }
        case 'nexus:setEnabled': {
          await api.storage.local.set({ nexusEnabled: msg.enabled === true });
          return { ok: true };
        }
        case 'nexus:setShowOverlay': {
          await api.storage.local.set({ nexusShowOverlay: msg.enabled === true });
          return { ok: true };
        }
        case 'nexus:setShowBadge': {
          await api.storage.local.set({ nexusShowBadge: msg.enabled === true });
          return { ok: true };
        }
        case 'nexus:getMedia': {
          // The in-page overlay asks for its own tab; the popup passes tabId or uses the active tab.
          const tabId = typeof msg.tabId === 'number' ? msg.tabId
            : (sender && sender.tab ? sender.tab.id : ((await activeTab()) || {}).id);
          const entry = await restoreMedia(tabId);
          return entry ? { items: entry.items.slice(), blobStream: entry.blobStream, pageTitle: entry.pageTitle } : { items: [], blobStream: false };
        }
        case 'nexus:downloadMedia': {
          const tabId = typeof msg.tabId === 'number' ? msg.tabId : (sender && sender.tab ? sender.tab.id : -1);
          const entry = await restoreMedia(tabId);
          let item = entry && entry.items.find((m) => m.url === msg.url);
          if (!item && msg.direct === true && sender && sender.tab && Pol.isCapturableURL(msg.url)) {
            // The overlay's video element source, chosen by the user on that page.
            item = { url: msg.url, mime: null, size: null };
            const page = sender.tab.url || null;
            const title = (typeof msg.mediaTitle === 'string' && msg.mediaTitle.trim() ? msg.mediaTitle.slice(0, 300) : null) || sender.tab.title || null;
            const response = await requestDownload({ url: item.url, referrer: page, pageURL: page, pageTitle: title, incognito: !!sender.tab.incognito }, true);
            return { ok: P.isAccepted(response), reason: response ? response.reason || response.type : unreachableReason() };
          }
          if (!item) return { ok: false, reason: 'unknown-media' };
          // Media files are named after the page (B17): content-script title, else the tab's title.
          let pageTitle = (typeof msg.mediaTitle === 'string' && msg.mediaTitle.trim() ? msg.mediaTitle.slice(0, 300) : null)
            || entry.pageTitle || (sender && sender.tab && sender.tab.title) || null;
          if (!pageTitle && api.tabs && api.tabs.get) {
            try { const tab = await api.tabs.get(tabId); pageTitle = (tab && tab.title) || null; } catch (_) { /* tab gone */ }
          }
          let incognito = !!(sender && sender.tab && sender.tab.incognito);
          if (!(sender && sender.tab) && tabId >= 0 && api.tabs && api.tabs.get) {
            try { const tab = await api.tabs.get(tabId); incognito = !!(tab && tab.incognito); } catch (_) { /* tab gone */ }
          }
          const response = await requestDownload({ url: item.url, mime: item.mime, fileSize: item.size, filename: item.fileName || undefined, referrer: entry.pageURL, pageURL: entry.pageURL, pageTitle, incognito }, true);
          return { ok: P.isAccepted(response), reason: response ? response.reason || response.type : unreachableReason() };
        }
        case 'nexus:sendSiteVideo': {
          // "Download this video with Nexus" on YouTube, Dailymotion, Facebook, Instagram, X,
          // LinkedIn: the video's own page goes to Nexus, which reads its qualities. Only real video
          // permalinks. `generic`: a page on any other site, read by Nexus's site engine; only the
          // tab's own page (never an address the page put somewhere).
          const tab = sender && sender.tab ? sender.tab
            : (typeof msg.tabId === 'number' ? await api.tabs.get(msg.tabId) : await activeTab());
          const generic = msg.generic === true;
          if (generic) {
            if (!Pol.isWebVideoPage(msg.url) || !tab || tab.url !== msg.url) return { ok: false, reason: 'invalid' };
          } else if (!Pol.isSiteVideoPage(msg.url)) {
            return { ok: false, reason: 'invalid' };
          }
          const page = (tab && tab.url) || null;
          const title = (typeof msg.mediaTitle === 'string' && msg.mediaTitle.trim() ? msg.mediaTitle.slice(0, 300) : null)
            || (tab && tab.title) || null;
          const response = await requestDownload({ url: msg.url, referrer: page, pageURL: page, pageTitle: title,
            incognito: !!(tab && tab.incognito), siteEngine: generic }, true);
          return { ok: P.isAccepted(response), reason: response ? response.reason || response.type : unreachableReason() };
        }
        case 'nexus:sendPlaylist': {
          // "Download this playlist" in the popup: the tab's own playlist or channel page.
          const tab = typeof msg.tabId === 'number' ? await api.tabs.get(msg.tabId) : await activeTab();
          const list = tab ? Pol.sitePlaylistMatch(tab.url) : null;
          if (!list || list.url !== msg.url) return { ok: false, reason: 'invalid' };
          const response = await requestDownload({ url: list.url, referrer: tab.url, pageURL: tab.url,
            pageTitle: tab.title || null, incognito: !!tab.incognito }, true);
          return { ok: P.isAccepted(response), reason: response ? response.reason || response.type : unreachableReason() };
        }
        case 'nexus:sendUrl': {
          if (!Pol.isCapturableURL(msg.url)) return { ok: false, reason: 'invalid' };
          const response = await requestDownload({ url: msg.url, referrer: msg.referrer, pageURL: msg.pageURL, incognito: msg.incognito === true }, true);
          return { ok: P.isAccepted(response), reason: response ? response.reason || response.type : unreachableReason() };
        }
        case 'nexus:downloadAllLinks': {
          const tab = typeof msg.tabId === 'number' ? await api.tabs.get(msg.tabId) : await activeTab();
          return downloadAllLinks(tab);
        }
        case 'nexus:openApp': {
          const response = await sendNative(P.openApp(ctx), EXPLICIT_TIMEOUT_MS);
          return { ok: P.isAccepted(response) };
        }
        default:
          return { ok: false, reason: 'unknown-command' };
      }
    }

    function onRuntimeMessage(msg, sender, sendResponse) {
      if (!msg || typeof msg.cmd !== 'string' || !msg.cmd.startsWith('nexus:')) return false;
      if (sender && sender.id && api.runtime.id && sender.id !== api.runtime.id) return false;
      handleCommand(msg, sender).then(sendResponse, () => sendResponse({ ok: false, reason: 'error' }));
      return true; // keep the channel open for the async response
    }

    // ---------------------------------------------------------------- start

    function start() {
      if (usesDeterminingFilename()) {
        api.downloads.onDeterminingFilename.addListener(onDeterminingFilename);
      } else if (features.downloads && api.downloads && api.downloads.onCreated) {
        api.downloads.onCreated.addListener(onDownloadCreated);
      }
      if (menus && menus.onClicked) menus.onClicked.addListener((info, tab) => { onContextMenuClicked(info, tab); });
      api.runtime.onMessage.addListener(onRuntimeMessage);
      if (api.runtime.onStartup) api.runtime.onStartup.addListener(() => { refreshConfig(); });
      if (api.tabs && api.tabs.onRemoved) api.tabs.onRemoved.addListener((tabId) => clearTabMedia(tabId));
      if (api.tabs && api.tabs.onUpdated) {
        api.tabs.onUpdated.addListener((tabId, change) => { if (change && change.status === 'loading' && change.url) clearTabMedia(tabId); });
      }
      if (features.webRequest && api.webRequest && api.webRequest.onHeadersReceived) {
        try {
          const filter = { urls: ['http://*/*', 'https://*/*'], types: ['media', 'xmlhttprequest', 'other'] };
          api.webRequest.onHeadersReceived.addListener(onHeadersReceived, filter, ['responseHeaders']);
          // Cache hits never fire onHeadersReceived; onResponseStarted does (duplicates are de-duplicated).
          if (api.webRequest.onResponseStarted) {
            api.webRequest.onResponseStarted.addListener(onHeadersReceived, filter, ['responseHeaders']);
          }
        } catch (_) { /* host permission not granted: network detection stays off */ }
      }
      if (api.alarms) {
        api.alarms.onAlarm.addListener((alarm) => { if (alarm && alarm.name === ALARM_NAME) refreshConfig(); });
        try { api.alarms.create(ALARM_NAME, { periodInMinutes: 1 }); } catch (_) { /* alarms optional */ }
      } else if (options.pollConfig !== false) {
        setInterval(refreshConfig, CONFIG_MAX_AGE_MS);
      }
      // Runs on install, browser startup and every service-worker/event-page wake-up;
      // removeAll() + create() keeps exactly one copy of each menu item.
      registerContextMenus();
      getConfig(); // cached across wake-ups; refreshed when older than 60 s
    }

    return { start, handleCommand, onDownloadCreated, onDeterminingFilename, getConfig, refreshConfig, sendNative };
  }

  root.NexusBackground = Object.freeze({ createBackground });
})(typeof globalThis !== 'undefined' ? globalThis : this);
