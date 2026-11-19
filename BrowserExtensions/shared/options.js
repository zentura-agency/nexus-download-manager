/* Nexus Download Manager — options page. */
(function () {
  'use strict';

  const api = (typeof browser !== 'undefined' && browser.runtime) ? browser : chrome;
  const COOKIE_PERMISSIONS = { permissions: ['cookies'] }; // host access is already required (media detection)
  const $ = (id) => document.getElementById(id);

  function command(cmd, extra) {
    return Promise.resolve(api.runtime.sendMessage(Object.assign({ cmd }, extra || {})))
      .catch(() => ({ ok: false }));
  }

  function describeFilters(config) {
    if (!config) return '';
    const parts = [];
    if (config.capturedExtensions && config.capturedExtensions.length) {
      parts.push('Captured types: ' + config.capturedExtensions.slice(0, 20).join(', ') + (config.capturedExtensions.length > 20 ? '…' : ''));
    } else {
      parts.push('Captured types: any');
    }
    if (config.excludedDomains && config.excludedDomains.length) parts.push('Excluded sites: ' + config.excludedDomains.join(', '));
    if (config.minimumCaptureSize > 0) parts.push('Minimum size: ' + Math.round(config.minimumCaptureSize / 1024) + ' KB');
    return parts.join(' · ');
  }

  async function refresh() {
    $('connection').textContent = 'Checking…';
    $('connection').className = 'status';
    const status = await command('nexus:status');
    if (status && status.connected) {
      $('connection').textContent = 'Connected to Nexus' + (status.appVersion ? ' ' + status.appVersion : '');
      $('connection').className = 'status ok';
    } else {
      $('connection').textContent = 'Nexus is not running';
      $('connection').className = 'status bad';
    }
    const prefs = (status && status.prefs) || {};
    const features = (status && status.features) || {};
    $('enabled').checked = prefs.nexusEnabled !== false;
    $('enabled').disabled = !features.downloads;
    $('badge').checked = prefs.nexusShowBadge !== false;
    if (!features.downloads) {
      $('capture-note').textContent = 'This browser does not let extensions take over downloads. Use the context menu or the toolbar popup.';
    }
    $('filters').textContent = describeFilters(status && status.config);
    $('cookie-section').hidden = !(features.cookies && api.permissions);
    await renderCookies();
  }

  async function renderCookies() {
    if ($('cookie-section').hidden) return;
    let granted = false;
    try { granted = await api.permissions.contains(COOKIE_PERMISSIONS); } catch (_) { granted = false; }
    $('cookie-button').dataset.granted = granted ? '1' : '0';
    $('cookie-button').textContent = granted ? 'Revoke' : 'Allow';
    $('cookie-state').textContent = granted
      ? 'On. Cookies of the download site are sent with downloads you hand to Nexus.'
      : 'Off. Downloads that need your login may fail in Nexus.';
  }

  $('enabled').addEventListener('change', (e) => { command('nexus:setEnabled', { enabled: e.target.checked }); });
  $('badge').addEventListener('change', (e) => { command('nexus:setShowBadge', { enabled: e.target.checked }); });
  $('test').addEventListener('click', refresh);
  $('cookie-button').addEventListener('click', () => {
    const granted = $('cookie-button').dataset.granted === '1';
    const request = granted ? api.permissions.remove(COOKIE_PERMISSIONS) : api.permissions.request(COOKIE_PERMISSIONS);
    Promise.resolve(request).then(renderCookies, renderCookies);
  });

  refresh();
})();
