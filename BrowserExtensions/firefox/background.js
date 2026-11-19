/* Nexus Download Manager — Firefox MV3 background script entry (loaded after the shared scripts). */
/* global browser, NexusBackground, NexusProtocol */
NexusBackground.createBackground({
  api: browser,
  browserKind: 'firefox',
  nativeAppId: NexusProtocol.HOST_NAME,
  features: { downloads: true, cookies: true, webRequest: true },
}).start();
