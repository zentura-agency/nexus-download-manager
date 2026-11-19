/* Nexus Download Manager — Chrome/Chromium MV3 service worker entry. */
/* global importScripts, NexusBackground, NexusProtocol, chrome */
importScripts('protocol.js', 'policy.js', 'background-core.js');

NexusBackground.createBackground({
  api: chrome,
  browserKind: 'chrome',
  nativeAppId: NexusProtocol.HOST_NAME,
  features: { downloads: true, cookies: true, webRequest: true },
}).start();
