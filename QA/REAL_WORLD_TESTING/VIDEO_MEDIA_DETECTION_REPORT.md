# Video and media detection report

Date: 2026-11-19. Builds: 30 → 32 → 33. Real browser profiles. All evidence below was observed on screen or in DevTools on this Mac. No signed URLs, IP addresses, cookies or tokens are recorded here.

## How Nexus finds media

| Source | Chrome / Brave | Firefox | Safari |
|---|---|---|---|
| Network responses with `video/*`, `audio/*`, HLS or DASH content types (`webRequest.onHeadersReceived` and `onResponseStarted`) | yes | yes | **no**: Safari gives extensions no webRequest |
| `<video>` / `<audio>` / `<source>` elements in the page | yes | yes | yes |
| …including elements inside open shadow roots (web-component players) | yes, from build 33 (B12) | yes, from build 33 | yes, from build 33 |
| Players fed by MediaSource (`blob:` URLs) | flagged as a stream; nothing downloadable unless a manifest or file is also seen | same | same |

Nexus downloads only what the browser was actually given: a direct file, an HLS playlist, or a DASH manifest. It never reconstructs URLs, decrypts content, or imitates a site's player.

## YouTube: investigation and result

**Setup:** Chrome 157, real profile; `https://www.youtube.com/watch?v=aqz-KE-bpKQ` (Big Buck Bunny, Blender Foundation, CC-BY); playing.

**What Nexus showed (build 30):** "Media on this page: 4", which were `open.mp3`, `success.mp3`, `no_input.mp3` and `failure.mp3` (6–7 KB each). These are YouTube's voice-search interface sounds, not the video. **Bug B8.**

**What YouTube actually sends (DevTools → Network):**
- The video arrives as `googlevideo.com/videoplayback` requests made with `fetch` by YouTube's player script (`base.js`).
- Method **POST**, response type **`application/vnd.yt-ump`**. All four requests were confirmed with the filter `mime-type:application/vnd.yt-ump`.
- The URLs carry signatures (`sig`, `lsig`) and an expiry, and they are bound to the viewer's IP address.
- UMP is YouTube's own container format: protobuf-framed pieces of separate audio and video tracks, fed into a `blob:` MediaSource player.

**Root cause:** YouTube never gives the browser a downloadable file or a standard HLS/DASH manifest. Getting a file would mean imitating YouTube's player protocol and its protections (signatures, session- and IP-bound POST bodies). That is circumvention of a platform access control, so Nexus does not do it. This is a platform restriction, not a fixable download bug.

**What was fixed:**
- **B8:** media seen only on the network and smaller than 32 KB is treated as interface noise and is no longer listed. Real `<video>`/`<audio>` elements are always listed.
- **B9:** on YouTube pages the popup and the in-page panel now say: "YouTube streams video in its own protected format, so Nexus can't download it. Use YouTube's own Download button where your account offers it." The contradictory "start playback and try again" hint is hidden.

**Status:** YouTube video download is **BLOCKED (platform restriction)**. Detection behaviour and messaging are **PASSED** on build 32 (the notice was shown; the media list was 0 instead of 4 sound effects).

## Internet Archive (Brave): direct MP4 in a web-component player

**Page:** `archive.org/details/BigBuckBunny_124`.

- **Detected:** `big_buck_bunny_720p_surround.mp4`, 61.9 MB. This matches the Archive's published size of 61,878,609 bytes.
- **B10:** the file was listed 3 times. The page uses a stable `archive.org/serve/…` URL, which redirects to mirror hosts (`ia…us.archive.org`). Fix: direct files with the same decoded file name, the same site and a compatible size are merged. Manifests are never merged.
- **B11:** long names pushed the Download button outside the popup. A flexbox `min-width: 0` fix gives an ellipsis instead.
- **B12:** no in-page button over the player. Console evidence: `document.querySelectorAll('video')` found 0, and the `<video>` is 3 shadow roots deep. Fix: a bounded shadow-DOM-aware search in both content scripts.
