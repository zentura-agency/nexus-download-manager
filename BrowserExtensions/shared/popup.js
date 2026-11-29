/* Nexus Download Manager — toolbar popup. */
(function () {
  'use strict';

  const api = (typeof browser !== 'undefined' && browser.runtime) ? browser : chrome;
  const Pol = globalThis.NexusPolicy;
  const COOKIE_PERMISSIONS = { permissions: ['cookies'] }; // host access is already required (media detection)

  const $ = (id) => document.getElementById(id);
  let currentTab = null;
  let status = null;

  function command(cmd, extra) {
    return Promise.resolve(api.runtime.sendMessage(Object.assign({ cmd }, extra || {})))
      .catch(() => ({ ok: false, reason: 'error' }));
  }

  function showMessage(text, ok) {
    const el = $('message');
    el.textContent = text;
    el.className = 'message ' + (ok ? 'ok' : 'bad');
    el.hidden = false;
  }

  function reasonText(reason, what) {
    switch (reason) {
      // A site video has no browser download to fall back to.
      case 'app-unavailable': return what === 'site' ? 'Nexus is not running. Open Nexus, then try again.'
        : 'Nexus is not running. The browser will handle downloads.';
      case 'host-missing': return 'Nexus isn\u2019t set up for this browser yet. In Nexus, open Tools \u2192 Browser Integration and set up this browser.';
      case 'disabled': return 'Integration is turned off for this browser in Nexus.';
      case 'excluded': return 'This download is excluded by your Nexus filters.';
      case 'invalid': return 'This link cannot be downloaded by Nexus.';
      case 'no-links': return 'No downloadable links found on this page.';
      default: return 'Nexus could not take this download.';
    }
  }

  function formatSize(bytes) {
    const n = Number(bytes);
    if (!Number.isFinite(n) || n <= 0) return '';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    let v = n;
    let i = 0;
    while (v >= 1000 && i < units.length - 1) { v /= 1000; i += 1; }
    return (i === 0 ? v : v.toFixed(1)) + ' ' + units[i];
  }

  function kindLabel(kind) {
    return { hls: 'HLS stream', dash: 'DASH stream', directAudio: 'Audio', directVideo: 'Video' }[kind] || 'Media';
  }

  function mediaName(url) {
    try {
      const u = new URL(url);
      const last = decodeURIComponent(u.pathname.split('/').filter(Boolean).pop() || u.hostname);
      return last.length > 60 ? last.slice(0, 57) + '…' : last;
    } catch (_) {
      return url;
    }
  }

  function renderStatus() {
    const el = $('status');
    if (status && status.connected) {
      el.textContent = 'Connected' + (status.appVersion ? ' · v' + status.appVersion : '');
      el.className = 'status ok';
    } else {
      el.textContent = status && status.hostMissing ? 'Not set up for this browser' : 'Nexus not running';
      el.className = 'status bad';
    }
    const toggle = $('capture-toggle');
    const supportsCapture = !!(status && status.features && status.features.downloads);
    toggle.checked = !!(status && status.prefs && status.prefs.nexusEnabled);
    toggle.disabled = !supportsCapture;
    const overlay = $('overlay-toggle');
    overlay.checked = !(status && status.prefs && status.prefs.nexusShowOverlay === false);
    overlay.disabled = !(status && status.config && status.config.detectMedia);
    if (!supportsCapture) {
      $('capture-hint').textContent = 'This browser cannot hand over downloads. Use the context menu or the buttons below.';
    } else if (status && status.config && status.connected && !status.config.captureEnabled) {
      $('capture-hint').textContent = 'Capture is turned off in Nexus settings.';
    } else if (status && status.config && status.connected && !status.config.enabled) {
      $('capture-hint').textContent = 'This browser is disabled in Nexus settings.';
    }
    $('cookie-card').hidden = !(status && status.features && status.features.cookies && api.permissions);
    try { $('version').textContent = 'Extension ' + api.runtime.getManifest().version; } catch (_) { /* ignore */ }
  }

  async function renderCookieState() {
    if ($('cookie-card').hidden) return;
    let granted = false;
    try { granted = await api.permissions.contains(COOKIE_PERMISSIONS); } catch (_) { granted = false; }
    $('cookie-button').textContent = granted ? 'Revoke' : 'Allow';
    $('cookie-button').dataset.granted = granted ? '1' : '0';
    $('cookie-hint').textContent = granted
      ? 'Nexus uses your sign-in on the download\u2019s website, so members-only files work.'
      : 'Let Nexus use your sign-in on the download\u2019s website, for files that need you to be logged in.';
  }

  async function renderMedia() {
    const reply = currentTab ? await command('nexus:getMedia', { tabId: currentTab.id }) : { items: [] };
    // Per-quality playlists fold into their master stream (one entry per video).
    const items = Pol.collapseStreamVariants((reply && Array.isArray(reply.items)) ? reply.items : []);
    const list = $('media-list');
    list.textContent = '';
    $('media-count').textContent = String(items.length);
    const pageLine = $('media-page');
    const host = Pol.hostOf(currentTab && currentTab.url);
    const title = (reply && reply.pageTitle) || (currentTab && currentTab.title) || '';
    pageLine.textContent = [title, host].filter(Boolean).join(' · ');
    pageLine.title = pageLine.textContent;
    pageLine.hidden = items.length === 0 || !pageLine.textContent;
    const all = $('media-all');
    all.hidden = items.length < 2;
    all.onclick = async () => {
      all.disabled = true;
      let accepted = 0;
      let firstReason = '';
      for (const item of items) {
        const r = await command('nexus:downloadMedia', { tabId: currentTab.id, url: item.url });
        if (r && r.ok) accepted += 1; else if (!firstReason) firstReason = reasonText(r && r.reason);
      }
      const summary = Pol.mediaBatchSummary(accepted, items.length, firstReason);
      showMessage(summary.text, summary.ok);
      all.disabled = false;
    };
    // YouTube, Dailymotion, Facebook, Instagram, X, LinkedIn: send the video's own page to Nexus.
    const pageURL = currentTab && currentTab.url;
    const site = Pol.siteVideoTarget(pageURL, []);
    // A playlist or channel page: Nexus lists its videos to choose from.
    const playlist = site ? null : Pol.sitePlaylistMatch(pageURL);
    const siteNotice = site || playlist ? '' : Pol.siteVideoHint(pageURL);
    const siteRow = $('media-site');
    siteRow.hidden = !site && !playlist;
    if (site || playlist) {
      const siteButton = $('media-site-button');
      siteButton.textContent = site ? 'Download this ' + site.name + ' video' : 'Download this ' + playlist.name + ' playlist';
      siteButton.onclick = async () => {
        siteButton.disabled = true;
        const result = site
          ? await command('nexus:sendSiteVideo', { tabId: currentTab.id, url: site.url })
          : await command('nexus:sendPlaylist', { tabId: currentTab.id, url: playlist.url });
        showMessage(result.ok ? (site ? 'Opened in Nexus \u2013 choose video or audio there.' : 'Opened in Nexus \u2013 choose the videos there.')
          : reasonText(result.reason, 'site'), result.ok);
        siteButton.disabled = false;
      };
    }
    const site_ = site || playlist;
    // A site button or hint replaces the generic "start playback" hint, which would contradict it.
    $('media-empty').hidden = items.length > 0 || !!site_ || !!siteNotice;
    const streamNote = $('media-stream-note');
    if (siteNotice) streamNote.textContent = siteNotice;
    streamNote.hidden = !!site_ || !(siteNotice || (reply && reply.blobStream && items.length === 0));
    for (const item of items) {
      const li = document.createElement('li');
      const text = document.createElement('div');
      text.className = 'name';
      text.title = item.url;
      const label = Pol.mediaItemLabel(item);
      text.textContent = label.title;
      const meta = document.createElement('div');
      meta.className = 'meta';
      meta.textContent = label.detail;
      text.appendChild(meta);
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'small';
      button.textContent = 'Download';
      button.addEventListener('click', async () => {
        button.disabled = true;
        const result = await command('nexus:downloadMedia', { tabId: currentTab.id, url: item.url });
        showMessage(result.ok ? 'Opened in Nexus.' : reasonText(result.reason), result.ok);
        button.disabled = false;
      });
      li.appendChild(text);
      li.appendChild(button);
      list.appendChild(li);
    }
  }

  async function init() {
    try {
      const tabs = await api.tabs.query({ active: true, currentWindow: true });
      currentTab = tabs && tabs[0] ? tabs[0] : null;
    } catch (_) {
      currentTab = null;
    }
    const pageOK = !!(currentTab && Pol.isCapturableURL(currentTab.url));
    $('send-page').disabled = !pageOK;
    $('download-all').disabled = !currentTab;

    status = await command('nexus:status');
    renderStatus();
    renderCookieState();
    renderMedia();
  }

  $('overlay-toggle').addEventListener('change', async (event) => {
    await command('nexus:setShowOverlay', { enabled: event.target.checked });
  });

  $('capture-toggle').addEventListener('change', async (event) => {
    await command('nexus:setEnabled', { enabled: event.target.checked });
  });

  $('send-page').addEventListener('click', async () => {
    if (!currentTab) return;
    const result = await command('nexus:sendUrl', {
      url: currentTab.url, referrer: currentTab.url, pageURL: currentTab.url, incognito: !!currentTab.incognito,
    });
    showMessage(result.ok ? 'Sent to Nexus.' : reasonText(result.reason), result.ok);
  });

  $('download-all').addEventListener('click', async () => {
    if (!currentTab) return;
    const result = await command('nexus:downloadAllLinks', { tabId: currentTab.id });
    showMessage(result.ok ? 'Sent ' + result.count + ' link(s) to Nexus.' : reasonText(result.reason), result.ok);
  });

  $('open-app').addEventListener('click', async () => {
    const result = await command('nexus:openApp');
    if (!result.ok) showMessage(reasonText('app-unavailable'), false);
  });

  // permissions.request must run directly in the click handler (user gesture).
  $('cookie-button').addEventListener('click', () => {
    const granted = $('cookie-button').dataset.granted === '1';
    const request = granted ? api.permissions.remove(COOKIE_PERMISSIONS) : api.permissions.request(COOKIE_PERMISSIONS);
    Promise.resolve(request).then(renderCookieState, renderCookieState);
  });

  $('options-link').addEventListener('click', (event) => {
    event.preventDefault();
    if (api.runtime.openOptionsPage) api.runtime.openOptionsPage();
  });

  init();
})();
