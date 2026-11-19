# Browser integration — real profiles on this Mac

All tests used the user's existing browser profiles. Nothing was reset, no extension was removed, and no history, cookies, passwords or sessions were touched. The only profile changes were the ones the user approved:

| Browser | Version | Change made | How to undo |
|---|---|---|---|
| Chrome | 157 | Developer mode on; "Load unpacked" from `/Applications/NexusDownloadManager.app/Contents/Resources/BrowserExtensions/chrome` | chrome://extensions → Remove Nexus; turn Developer mode off |
| Brave | 158.1.100.58 | Same as Chrome (brave://extensions); pinned to the toolbar automatically by Brave's "Pin new extensions" setting | brave://extensions → Remove; Developer mode off |
| Firefox | 160.0.1 | Temporary add-on from `…/BrowserExtensions/firefox/manifest.json` | Disappears on Firefox restart |
| Safari | 27.2 | Developer features; "Allow unsigned extensions" (user authenticated); Nexus enabled; site access "Always Allow on This Website" for 127.0.0.1 only | Safari Settings → Extensions / Websites; Safari also resets unsigned extensions on quit |

Native messaging host manifests (`com.nexusdm.native_host.json`) were written by Nexus's automatic integration into each Chromium/Firefox browser's `NativeMessagingHosts` folder. Existing third-party host manifests (e.g. another download manager's) were left in place.

## Hand-off paths per browser

| Path | Chrome | Brave | Firefox | Safari |
|---|---|---|---|---|
| Automatic capture of clicked downloads | ✅ | ✅ (B7 fix pending retest) | ✅ | n/a — Safari gives extensions no download API |
| Context menu "Download with Nexus" | ✅ | not run | not run | ✅ |
| Toolbar popup: media list | ✅ 5 items | ✅ 5 items | ✅ 5 items | ✅ 3 items (no HLS/DASH: no webRequest) |
| In-page video/audio button | ✅ | not run | ✅ | ✅ |
| HLS variant pick → download | ✅ byte-identical | not run | not run | n/a |
| DASH → muxed MP4 | not run | not run | ✅ 1 video + 1 audio | n/a |
| "Download all links" with confirmation | not run | not run | not run | ✅ (18 links, Cancel adds nothing) |
| Survives browser restart | not run | not run | ❌ temporary add-on (needs Mozilla signing) | ❌ unsigned (needs Developer ID) |

## Known platform limits
- **Firefox:** a permanent install needs an AMO-signed `.xpi`; the developer-loaded add-on is removed when Firefox quits.
- **Safari:** extensions in an ad-hoc-signed app are "unsigned"; Safari disables them on every quit. Distribution needs Developer ID signing and notarization, which were **not** done in this environment. This build is **not notarized**.
- **Chromium "Ask where to save each file":** handled by B7 (takeover before the browser's Save As dialog).
