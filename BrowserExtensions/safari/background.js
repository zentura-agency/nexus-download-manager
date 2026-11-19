/*
 * Nexus Download Manager — Safari Web Extension background script entry.
 *
 * Safari has no downloads interception, cookie access for this use or webRequest, so the
 * extension offers the context menu, the toolbar popup (send link/page, download all
 * links) and the media list. Messages go to the bundled native handler
 * (SafariWebExtensionHandler), which opens nexusdm://add?… in the app; nothing is
 * reported to the app automatically.
 */
/* global browser, NexusBackground, NexusProtocol */
NexusBackground.createBackground({
  api: browser,
  browserKind: 'safari',
  nativeAppId: NexusProtocol.SAFARI_APP_ID,
  features: { downloads: false, cookies: false, webRequest: false },
  reportMediaToApp: false,
  pollConfig: false, // the Safari handler's config is static; keep the non-persistent page idle
}).start();
