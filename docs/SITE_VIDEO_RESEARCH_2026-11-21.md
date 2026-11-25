==================== research:sites
- [verified] yt-dlp release state: The latest stable yt-dlp is 2026.10.26 (released 26 Oct 2026). It needs Python 3.11 or newer, because 3.10 support was dropped. It added support for curl_cffi 0.17.x, and the bundled executables carry brotli 1.2.1 and curl-cffi 0.17.0. The release before it was 2026.10.21, which made tv_samsung a default YouTube client (#17723, #17805). Other 2026 releases: 2026.08.19, 2026.07.04, 2026.06.09, and 2026.03.17/13/03. Stable releases come out roughly monthly. The README recommends the nightly channel for regular users and says `yt-dlp -U` / `--update-to` update the release binaries. <https://github.com/yt-dlp/yt-dlp/releases/tag/2026.10.26> 2026-10-26
- [verified] yt-dlp on this Mac: pyproject.toml sets requires-python >=3.11, so the system python3 3.9.6 cannot run a pip install of current yt-dlp. The standalone `yt-dlp_macos` release binary is a universal PyInstaller executable for macOS 10.15+ with its own Python. It bundles yt-dlp-ejs and curl_cffi (curl_cffi is in all builds except the zipimport and Win x86 builds) and updates itself with `-U`. The PyInstaller binaries include GPLv3+ code, so the combined binary is GPLv3+. yt-dlp's own source is Unlicense, and yt-dlp-ejs is Unlicense plus MIT/ISC parts. `brew install yt-dlp` also works. <https://raw.githubusercontent.com/yt-dlp/yt-dlp/master/pyproject.toml> 2026-11-21 (master)
- [verified] YouTube: JS runtime (EJS) requirement: Full YouTube support needs yt-dlp-ejs (pinned ==0.8.0) and an external JS runtime to solve the n/sig challenges. Deno (>=2.3.0) is the recommended runtime and the only one enabled by default. Node (>=22) works with `--js-runtimes node`. Bun is deprecated and supported only from 1.2.11 to 1.3.14. QuickJS is also supported. Per the README, without a JS runtime the `web` and `tv_samsung` clients are left out, so only `visionos` is tried. Community reports say YouTube then returns only storyboard images or 403s. The node v24 at /opt/homebrew/bin/node on this Mac qualifies via `--js-runtimes node:/opt/homebrew/bin/node`. <https://github.com/yt-dlp/yt-dlp/wiki/EJS> wiki last edited 2026-07-12
- [verified] YouTube: default clients: The README says: 'By default, `tv_samsung,visionos,web` is used.' With logged-in cookies it uses `tv_samsung,web_embedded,web` for free accounts and `web_creator,tv_samsung,web` for Premium. `web_music` is added for music.youtube.com URLs when logged in. The `formats` extractor-arg accepts dashy, duplicate, incomplete, and missing_pot. The `po_token` arg takes the form CLIENT.CONTEXT+TOKEN, where the context is gvs, player, or subs. <https://raw.githubusercontent.com/yt-dlp/yt-dlp/master/README.md> 2026-11-21 (master)
- [verified] YouTube: PO tokens and SABR: Per the PO Token Guide (edited 2026-07-12): web needs a token for GVS and subs and offers SABR-only formats; web_safari needs GVS, though its HLS formats currently do not; mweb, web_music and tv_simply need GVS; web_creator needs GVS plus account cookies; tv, web_embedded and android_vr need no token. tv formats are DRM-protected without cookies, web_embedded covers only embeddable videos, and android_vr lacks 'made for kids' videos. Missing tokens can cause HTTP 403s and account or IP blocks. Recommended providers are the bgutil-ytdlp-pot-provider plugin and yt-dlp-getpot-wpc. Issue #12482 (open since 2025-02-26) says the web client returns only a SABR URL. The SABR downloader PR #13515 (opened 2025-06-21) was still unmerged as of Oct 2026, with an Oct 2026 comment saying some countries get only SABR formats. <https://github.com/yt-dlp/yt-dlp/wiki/PO-Token-Guide> 2026-07-12; PR #13515 checked 2026-11-21
- [likely] YouTube: why Nexus sees application/vnd.yt-ump: The browser's web player streams YouTube media over SABR, a proprietary POST-based protocol whose responses use YouTube's UMP container (application/vnd.yt-ump), and feeds it into MediaSource. A page-sniffing extension therefore never sees plain, replayable media URLs. Working YouTube downloads need an extractor that calls the player API with non-SABR clients (tv_samsung, visionos, web_embedded, android_vr, mweb+PO token) and solves the JS challenges. This is what yt-dlp, JDownloader and IDM-style tools do: they extract rather than sniff the page's MSE traffic. <https://github.com/yt-dlp/yt-dlp/issues/12482> 
- [verified] YouTube: bot checks and DRM warnings (open issues): 'Sign in to confirm you're not a bot' comes from IP or session reputation. #15865 (2026-02-07) was closed with no code fix; suggested workarounds were a different IP, no VPN, or cookies exported from a fresh private window. #17812 (opened 2026-10-12, high-priority, cant-reproduce) reports 'Some tv_samsung client https formats have been skipped as they are DRM protected', mainly with logged-in cookies or paywalled and members-only videos. In some logged-in runs only storyboards were left, while runs without cookies listed full formats. A contributor suspects a YouTube DRM experiment on that client. <https://github.com/yt-dlp/yt-dlp/issues/17812> 2026-10-12 to 2026-10-28
- [likely] YouTube: formats, Shorts, audio-only, merging: YouTube serves adaptive DASH-style https formats as separate video and audio tracks. Video comes as H.264 avc1 in MP4, VP9 in WebM, or AV1. Audio comes as AAC m4a (itag 140, about 128k) or Opus in WebM (itag 251). The best quality therefore needs a merge. Progressive muxed format 18 (360p H.264/AAC) is often the only single-file option. Shorts and music.youtube.com go through the same extractor. Audio-only means picking the bestaudio track: m4a can be saved as-is, Opus needs a container or transcode. Nexus' AVFoundation muxer can only handle H.264/HEVC + AAC, so it should request `bv*[vcodec^=avc1]+ba[ext=m4a]` or bundle or download an ffmpeg to handle VP9/AV1/Opus. yt-dlp needs ffmpeg/ffprobe for merging, and yt-dlp/FFmpeg-Builds has no macOS builds. <https://github.com/yt-dlp/FFmpeg-Builds> 
- [verified] Dailymotion: The extractor reads https://www.dailymotion.com/player/metadata/video/<xid> (app=com.dailymotion.neon) with an anonymous OAuth client_credentials token. Formats are mostly HLS (application/x-mpegURL, H.264/AAC, 380-1080p) plus some direct http-<quality> files. The HLS manifest fetch tries randomized headers, then Chrome impersonation, then Firefox impersonation (curl_cffi). In Jan 2026 the manifest returned 403 / 'No video formats found' (#15526, dups #15677 #15715). This was fixed in 2026.01.29 with the impersonation fallback (#15682, #15697) and fixed again in 2026.02.21 (#15995). No upstream Dailymotion breakage was found for Oct-Nov 2026. A third-party Rust port (aagedal/yt-dlp-rs #74, 2026-11-03) got 403s until it used Firefox impersonation, which points to TLS/HTTP fingerprinting. Geo-bypass is disabled (error DM007). The extractor skips vnd.lumberjack manifests. No login is needed for public videos. <https://github.com/yt-dlp/yt-dlp/issues/15526> 2026-01 to 2026-02; yt-dlp-rs 2026-11-03
- [likely] Dailymotion: implication for Nexus: Dailymotion rejects the HLS manifest based on the TLS fingerprint. If Nexus fetches the m3u8 with URLSession it may get 403 or a manifest missing the top variants, even with correct cookies and Referer. Getting reliable access needs curl_cffi-style impersonation, i.e. letting yt-dlp resolve the formats or download them.
- [verified] Facebook (public videos/reels): Formats come from GraphQL/relay data: playable_url, playable_url_quality_hd, browser_native_sd/hd_url (progressive MP4 with audio), inline DASH manifests (separate H.264 video and AAC audio, which need a merge), and hls_playlist_urls. There is no login flow, and the extractor raises login-required for login walls and age-gated videos. Main open bug #15161, '[facebook] Cannot parse data (impersonation needed)' (opened 2025-11-24, still open, about a dozen duplicates through Aug 2026): with cookies, Facebook's Tahoe API rejects requests unless browser impersonation is used (`--impersonate chrome`). #17720 (opened 2026-09-23, open) reports intermittent 'Cannot parse data' on reels on 2026.08.19; a fork commit 64804b6 '[ie/facebook] Fix extraction with logged-in cookies' is pending (2026-11-16). #18003 (opened 2026-11-06) is also open. Status as of 2026-11-21: public reels work intermittently, and logged-in or age-restricted reels are broken. <https://github.com/yt-dlp/yt-dlp/issues/15161> 2025-11-24 to 2026-11-16
- [verified] Instagram (reels/posts/stories): The extractor was reworked in PR #17075 (merged 2026-06-28, released in 2026.07.04). Logged-out extraction now uses a new GraphQL endpoint (doc_id based, LSD token from the homepage) with browser impersonation, and #17113 adds a fallback when impersonation is unavailable. With a sessionid cookie it uses /api/v1/media/{pk}/info/. 2026.07.04 also detects invalidated cookies (#17126), and 2026.08.19 fixed logged-in extraction. Formats are video_versions (progressive MP4, H.264/AAC) plus video_dash_manifest (separate tracks, merge needed for the best quality). Public reels and posts work without login until Instagram's anonymous rate limit redirects to login ('Requested content is not available, rate-limit reached or login required'; #16311 on 2026-03-22, closed as dup of #7165; the maintainer advised changing IP or VPN, or using cookies). Stories and highlights in practice require login cookies. <https://github.com/yt-dlp/yt-dlp/pull/17075> 2026-06-28
- [verified] X/Twitter (posts and Spaces): Public posts use a guest token (guest/activate.json) plus GraphQL TweetResultByRestId. The `api` extractor-arg can switch to legacy or syndication, and on HTTP 429 it falls back to the syndication endpoint. Formats are progressive MP4 variants (H.264/AAC, single file) and HLS with separate audio renditions. NSFW or age-restricted posts, protected accounts and 'not authorized' posts need an auth_token/ct0 cookie: #17058 (2026-06-25) was closed as invalid because the post was age-restricted, and #17563 (Aug 2026) is NSFW. Spaces: X began issuing 14-character Space IDs around 2026-11-02, which broke the extractor (#17955, #18044). PR #17962 fixed _VALID_URL and query_id and was merged 2026-11-17, so it is in nightly/master but not yet in stable 2026.10.26. Spaces audio is m4a/AAC over HLS (m3u8). Replays work only if the host enabled them, and live Spaces download as live HLS. <https://github.com/yt-dlp/yt-dlp/pull/17962> 2026-11-17
- [verified] Cookies and impersonation as cross-cutting requirements: In 2026, Dailymotion (HLS manifest), Instagram (logged-out GraphQL) and Facebook-with-cookies all depend on curl_cffi browser impersonation (TLS/HTTP2 fingerprint). yt-dlp's `--cookies-from-browser` supports brave, chrome, chromium, edge, firefox, opera, safari, vivaldi and whale. Cookies can also be passed as a Netscape cookies.txt via `--cookies`. The Nexus extension already collects page cookies, so it could write a per-job temporary cookies.txt scoped to the site's domain, give it to yt-dlp, and delete it afterwards. <https://raw.githubusercontent.com/yt-dlp/yt-dlp/master/README.md> 
- [verified] IDM (Windows only): There is no official IDM for macOS. IDM 6.43 builds from Jun-Nov 2026 (latest 6.43 Build 18, 2026-11-04) keep repeating 'Fixed 403 Forbidden errors', 'Fixed missing download panel on some videos', and MP4/TS/MKV muxing fixes. IDM's browser extension detects streams and IDM muxes the separate audio and video into MP4. Fixes arrive as frequent app builds plus browser-extension updates, which must be approved by the web stores. The release notes do not name YouTube, Facebook, Instagram or X. <https://www.internetdownloadmanager.com/news.html> 2026-11-04
- [likely] Other macOS download managers: Downie 4.13.5 (macOS 13+, $19.99) claims support for over 1,000 sites including YouTube and Dailymotion and ships updates every 1-2 weeks to fix broken sites. Its page does not say whether it uses yt-dlp internally, which is often assumed but unverified here. Pulltube is a yt-dlp-style YouTube/Vimeo downloader (engine unverified). JDownloader 2 is Java with per-site host plugins, updated independently of the app through its built-in updater. Users report YouTube outages that are fixed by a plugin update within days (forum and anecdotal sources only). Motrix 2.4.5 (MIT) is a front end for an aria2 fork covering HTTP/FTP/BitTorrent/magnet, with 'URL resolver plugins' but no named site extractors, so it has no special YouTube support. The common pattern among tools that keep working: a site-extractor layer that updates separately from the app (yt-dlp `-U`/nightly, JDownloader plugin updates, Downie's frequent releases). <https://software.charliemonroe.net/downie/> 2026-11-21
- [likely] DRM that remains impossible: Widevine/FairPlay-protected content cannot be downloaded without circumventing DRM, which is out of scope and illegal under DMCA 1201 and its equivalents. This covers YouTube purchased or rented movies, some YouTube Premium/TV content, YouTube formats served only with DRM (tv client without cookies per the PO Token Guide; the tv_samsung DRM experiment in #17812), Netflix/Prime/Disney+-type services, and any Dailymotion or Meta content shipped with encrypted manifests. yt-dlp itself refuses DRM formats ('This video is drm protected'). Normal user-generated content on YouTube, Dailymotion, Facebook, Instagram and X is not DRM-protected. <https://github.com/yt-dlp/yt-dlp/issues/17812> 
- [verified] Legal/ToS: YouTube's Terms forbid downloading content unless the service expressly allows it or YouTube gives permission, and forbid access 'using any automated means (such as robots, botnets or scrapers)'. Meta and X terms similarly restrict automated collection (not fetched here; inference). Download managers like IDM, Downie and JDownloader operate in this gray zone. The usual mitigations: download only content the user may lawfully save, never circumvent DRM, use only the user's own cookies locally, and show a ToS/copyright notice. <https://www.youtube.com/static?template=terms> fetched 2026-11-21
- [likely] Licensing for bundling: Calling yt-dlp as a separate executable keeps GPL code out of the Nexus binary (inference: mere aggregation, but have this reviewed). The PyInstaller `yt-dlp_macos` binary is GPLv3+ as a combined work. Downloading it on first use, or installing it via Homebrew, avoids redistributing it. yt-dlp-ejs is Unlicense/MIT/ISC. Deno is MIT. ffmpeg's licence depends on the build (an LGPL build is possible without --enable-gpl, losing libx264 and similar, which a remux-only setup does not need). <https://raw.githubusercontent.com/yt-dlp/yt-dlp/master/README.md> 
REC:
  * Add a separately updated 'extractor backend' that runs yt-dlp as a subprocess instead of sniffing page traffic for these five sites. On first use (with user consent), download the official universal `yt-dlp_macos` from github.com/yt-dlp/yt-dlp/releases, verify it against the release's SHA2-256SUMS, store it in Application Support, and run `yt-dlp_macos -U` (or `--update-to nightly`) on a schedule. This keeps the GPL binary out of the app and lets site fixes arrive without shipping a new app build. Do not use the system python3 3.9.6: current yt-dlp requires 3.11 or newer.
  * Provide a JS runtime for YouTube. Pass `--js-runtimes node:/opt/homebrew/bin/node` when node 22 or newer is present (node v24 is on this machine). Otherwise download Deno (MIT, >=2.3.0, yt-dlp pins 2.9.8) into Application Support. Without a runtime, YouTube falls back to the visionos client only, which in practice often gives storyboards or 403s.
  * Use yt-dlp for resolving only, and download with the Nexus engine where possible: `yt-dlp -J --no-playlist` (or `--print-json`), then download each chosen format URL with its `http_headers` and cookies through Nexus' segmented, HLS or DASH engine, and mux with the AVFoundation muxer. Fall back to letting yt-dlp download (`-o`, `--newline`, `--progress-template`) when a format needs impersonation (Dailymotion HLS, Facebook with cookies, Instagram logged-out) or uses a protocol Nexus lacks.
  * Make the format selection fit the AVFoundation muxer (H.264/AAC only). For video use `-f "bv*[vcodec^=avc1]+ba[ext=m4a]/b[ext=mp4]/b"`. For audio-only use `-f "ba[ext=m4a]/ba"` and save as .m4a. For VP9/AV1/Opus (YouTube above 1080p, Opus audio), either offer an optional user-installed or downloaded LGPL ffmpeg or show those qualities as unavailable.
  * Pass cookies only on demand and only locally. When a job fails with login-required or bot-check errors, or the user opts in, write the extension's cookies for that site's domain only (youtube.com/google.com, facebook.com, instagram.com, x.com/twitter.com, dailymotion.com) to a 0600 temp Netscape cookies.txt in the app container, pass `--cookies <file>`, and delete it when the job ends. Never log cookies or send them anywhere else. Avoid `--cookies-from-browser`, which needs Keychain access, unless the user enables it.
  * Map yt-dlp errors to plain messages: 'Sign in to confirm you're not a bot' (IP reputation: suggest disabling the VPN or using your own YouTube session), 'rate-limit reached or login required' (Instagram anonymous limit: use your session), 'NSFW tweet requires authentication' / 'No video could be found' (age-gated: log in), 'Cannot parse data' (Facebook extractor bug #15161/#17720: retry with impersonation, then update yt-dlp), 'DRM protected' (cannot be downloaded, by design).
  * Pass `--impersonate chrome` (or let yt-dlp choose; curl_cffi is bundled in yt-dlp_macos) for Facebook-with-cookies, and leave the default impersonation fallbacks on for Dailymotion and Instagram. Do not try to replicate TLS impersonation in URLSession.
  * For X Spaces, the 14-character-ID fix (PR #17962, merged 2026-11-17) is only in nightly/master builds until the next stable release, so default the updater to the nightly channel (which the README recommends for regular users) or show 'update extractor' when Spaces fail.
  * Leave PO-token providers (bgutil-ytdlp-pot-provider, which is Node-based) as an optional advanced setting. Default clients tv_samsung, visionos and web with a JS runtime cover most public videos without PO tokens.
  * Keep the extension's existing detection, but have it send just the page URL plus a cookie-availability flag for YouTube, Facebook, Instagram, X and Dailymotion, and let the app resolve the media through yt-dlp. Sniffed SABR/UMP, byte-range DASH fragments and fingerprint-gated manifests cannot be replayed reliably.
  * Show a short notice that downloads must respect the site's terms and copyright, that DRM content will not be downloaded, and that the user's session cookies stay on the machine.
OPEN:
  ? Will the user accept a one-time download of yt-dlp_macos (GPLv3+ combined binary) and Deno or Node at runtime, or must everything work offline from the app bundle? This decides first-use consent UX and licensing review.
  ? Should an optional ffmpeg be supported for VP9/AV1/Opus (YouTube above 1080p, Opus audio)? No official macOS ffmpeg builds come from yt-dlp/FFmpeg-Builds, and an LGPL static build would have to come from another source.
  ? Does Hardened Runtime without the sandbox allow spawning a downloaded, quarantined executable? The app may need to clear com.apple.quarantine or prompt via Gatekeeper, since yt-dlp_macos is not notarised for this app. Verify on macOS 27.
  ? The Facebook 'Cannot parse data' bugs (#15161, #17720, #18003) are open as of 2026-11-21. Recheck whether fork commit 64804b6 lands upstream before promising Facebook reliability.
  ? #17812 (tv_samsung DRM-only formats with logged-in cookies) is unresolved. If Nexus passes YouTube cookies by default, some videos may show only storyboards, so it should try without cookies first.
  ? Not verified from primary sources: whether Downie and Pulltube embed yt-dlp internally, and JDownloader's exact plugin-update cadence. The search result's claim about a Cloudflare acquisition of Deno is also unverified.
  ? Instagram's anonymous rate limit and YouTube's bot check depend on IP reputation, and their thresholds cannot be measured without live testing on the user's network.
==================== research:prior-art
- [verified] yt-dlp release binary for macOS: Latest stable is 2026.10.26 (published 2026-10-26T22:25Z); latest nightly is 2026.11.20.232656 (2026-11-20). macOS assets: `yt-dlp_macos`, a 'Universal MacOS (10.15+) standalone executable (recommended for MacOS)' that is a PyInstaller onefile and self-updates, and `yt-dlp_macos.zip`, an 'Unpackaged MacOS (10.15+) executable (no auto-update)' that is a onedir build. I downloaded `yt-dlp_macos` to the scratchpad without running it. It is a Mach-O universal binary (x86_64+arm64) with an ad-hoc signature (`Signature=adhoc`, no TeamIdentifier), so it is not notarized. Its SHA-256 0f922c15… matched SHA2-256SUMS. <https://github.com/yt-dlp/yt-dlp/blob/master/README.md#release-files> 2026-11-21 (checked against releases API, stable tag 2026.10.26)
- [verified] yt-dlp verification options: Each release ships SHA2-256SUMS / SHA2-512SUMS and GPG `.sig` files, with the public key at github.com/yt-dlp/yt-dlp/raw/master/public.key. The GitHub releases API also gives each asset a `digest` field (sha256:…). Stable 2026.10.26 and the latest nightly both report `immutable: true`. `gh release verify 2026.10.26 -R yt-dlp/yt-dlp` and `gh release verify-asset … yt-dlp_macos` both passed, using Sigstore release attestations of predicate type in-toto release v0.2. macOS has no gpg installed by default, and none is installed on this machine. <https://github.com/yt-dlp/yt-dlp/releases/tag/2026.10.26> 2026-11-21
- [verified] yt-dlp built-in self-update (-U) security: In yt_dlp/update.py the updater downloads SHA2-256SUMS from the same GitHub release and compares the SHA-256 of the new binary. It does not check the GPG signature. If no checksum is found it still writes the binary but blocks the automatic restart ('Automatically restarting into unverified builds is disabled for security reasons'). It replaces the binary in place via `.new`/`.old` renames, which needs write access to the binary's directory. The onedir build (darwin_dir, from yt-dlp_macos.zip) cannot self-update. `--update-to <owner>/<repo>` does no verification for binaries from other repositories. The `_update_spec` lockfile pins the zipimport build to 2025.10.14 for Python 3.9 and to 2026.10.21 for Python 3.10, so the system python3 3.9.6 here cannot run current yt-dlp. <https://github.com/yt-dlp/yt-dlp/blob/master/yt_dlp/update.py> 2026-11-21 (master); _update_spec from release 2026.10.26
- [verified] Update channels: The README says stable releases come out roughly monthly and are 'often "stale" and prone to external breakage'. It calls nightly 'the recommended channel for regular users'. Master builds come from every push. Releases older than 90 days show a warning. <https://github.com/yt-dlp/yt-dlp/blob/master/README.md#update> 2026-11-21
- [verified] Licensing of the macOS binary: The README says the PyInstaller-bundled executables (including yt-dlp_macos) 'include GPLv3+ licensed code, and as such the combined work is licensed under GPLv3+'. The zipimport `yt-dlp`, the tarball, and the PyPI wheel contain only Unlicense, ISC (meriyah) and MIT (astring) code. The zipimport build needs Python 3.11+ ('Python versions 3.11+ … are supported') and leaves out curl_cffi, so browser impersonation is unavailable with it. <https://github.com/yt-dlp/yt-dlp/blob/master/README.md#licensing> 2026-11-21
- [verified] JS runtime / EJS needed for YouTube: 'yt-dlp-ejs – Required for full YouTube support', and a JS runtime is needed to run it. Supported runtimes and minimums: Deno 2.3.0 (recommended, the only one enabled by default), Node 22.0.0 (only with an explicit `--js-runtimes node[:PATH]`), Bun (deprecated, last supported 1.3.14), and QuickJS. The official PyInstaller and zipimport executables bundle yt-dlp-ejs, so `--remote-components` is not needed, and by default no remote components are allowed. On sandboxing, the wiki says Deno runs code with 'no file system or network access', Node with 'some permissions restricted', and Bun with full access. QuickJS writes temp files, which the wiki notes could allow TOCTOU attacks. The latest Deno is v2.9.8 (2026-10-21, immutable release) and ships `deno-aarch64-apple-darwin.zip` plus `.sha256sum`. The local /opt/homebrew/bin/node v24 meets the minimum but yt-dlp ignores it unless passed `--js-runtimes node:/opt/homebrew/bin/node`. <https://github.com/yt-dlp/yt-dlp/wiki/EJS> wiki edited 2026-07-12; Deno release 2026-10-21
- [verified] ffmpeg sources for Apple Silicon: yt-dlp/FFmpeg-Builds publishes no macOS assets (latest 2026-11-16 has only Linux and Windows). Usable macOS arm64 sources: (1) ffmpeg.martin-riedl.de, with release 9.1 built 2026-11-20 and snapshots, signed zips (installers also notarized), SHA-256 per file, and a stable redirect URL pattern `/redirect/latest/macos/arm64/release/ffmpeg.zip`; (2) eugeneware/ffmpeg-static b6.1.1 (2025-11-14), with ffmpeg-darwin-arm64 and ffprobe-darwin-arm64, which Open Video Downloader uses; (3) Homebrew. These builds are GPL (OVD's license table lists ffmpeg as GPL-3.0-or-later). <https://ffmpeg.martin-riedl.de/> 2026-11-21
- [verified] Config-file pitfall: Without --ignore-config, yt-dlp loads, in addition to user and system config: a 'Portable Configuration' (`yt-dlp.conf` next to the binary), a 'Home Configuration' (`yt-dlp.conf` in the -P home path, or the current directory if -P is not given), user config (~/.config/yt-dlp/config, ~/yt-dlp.conf, ~/.yt-dlp/config, …), and /etc/yt-dlp.conf. A yt-dlp.conf sitting in the user's Downloads folder (the -P path) would therefore be applied. The aria2c advisory GHSA-vx4q-3cr2-7cg2 (CVE-2026-50574) shows the exploit: an arbitrary file write drops a `yt-dlp.conf` with a malicious `--exec` into the working directory, which gives RCE on the next run. <https://github.com/yt-dlp/yt-dlp/security/advisories/GHSA-vx4q-3cr2-7cg2> advisory 2026-06-09; README 2026-11-21
- [verified] Plugin-loading pitfall: The README says 'all plugins are imported even if not invoked' and 'there are no checks performed on plugin code'. Plugins load from ~/.config/yt-dlp/plugins, ~/.yt-dlp/plugins, ~/yt-dlp-plugins, /etc/yt-dlp(-plugins)/plugins, and a `yt-dlp-plugins` directory next to the executable. Extractor plugins take priority over built-in extractors. Loading can be disabled with `--no-plugin-dirs` or with the environment variable `YTDLP_NO_PLUGINS` set to any non-empty value. <https://github.com/yt-dlp/yt-dlp/blob/master/README.md#plugins> 2026-11-21
- [verified] yt-dlp security advisories relevant to a wrapper: Advisories relevant to a wrapper: `--exec` command injection through untrusted metadata with %()s (GHSA-69qj-pvh9-c5wg, fixed 2026.06.09); on Windows, CVE-2023-40581, CVE-2024-22423 and CVE-2025-54072; `--netrc-cmd` injection via crafted URL (CVE-2026-26331, fixed 2026.02.21); `--write-link` shortcut injection (CVE-2026-50023/55404, fixed 2026.06.09 and 2026.07.04); file-extension sanitization bypass for .desktop/.url/.webloc (CVE-2026-50023, fixed 2026.06.09); cookie leak on redirect or cross-host fragments, native downloader and info JSON (CVE-2023-35934); same leak with curl (CVE-2026-50019, fixed 2026.06.09); aria2c input-file injection leading to arbitrary write and RCE (CVE-2026-50574, fixed 2026.06.09). The README's `--exec` help now permits only i/d/f/q conversions 'for security reasons'. <https://github.com/yt-dlp/yt-dlp/security/advisories> 2026-11-21 (advisories dated 2023-09 … 2026-07)
- [verified] Machine-readable output and exit codes: The README (EMBEDDING YT-DLP) says: 'Your program should avoid parsing the normal stdout … Instead, they should use options such as -J, --print, --progress-template, --exec'. `--progress-template [download:|postprocess:]TEMPLATE` exposes the `progress.*` and `info.*` fields. `--progress-delta SECONDS` throttles output, and `--print after_move:filepath` gives the final path after merging. Exit codes from yt_dlp/__init__.py: 0 success; 1 for DownloadError, CookieLoadError or UnsafeExecExpansionError; 2 for option errors; 100 when a self-update needs a restart or fails; 101 when downloads are cancelled (max-downloads). KeyboardInterrupt exits with 'ERROR: Interrupted by user'. <https://github.com/yt-dlp/yt-dlp/blob/master/yt_dlp/__init__.py> 2026-11-21 (master)
- [verified] Signal for 'site changed, update yt-dlp': Unexpected ExtractorErrors (expected=False) end with bug_reports_message(): 'please report this issue on https://github.com/yt-dlp/yt-dlp/issues?q= , filling out the appropriate issue template. Confirm you are on the latest version using  yt-dlp -U' (note the two spaces before 'yt-dlp -U'). Expected errors such as login required, private video or unsupported URL do not include this suffix. A wrapper can match this string to decide when to update and retry. <https://github.com/yt-dlp/yt-dlp/blob/master/yt_dlp/utils/_utils.py> 2026-11-21 (master)
- [verified] --cookies semantics: `--cookies FILE` is a 'Netscape formatted file to read cookies from and dump cookie jar in', so yt-dlp writes updated cookies back into that file. `--cookies-from-browser BROWSER[+KEYRING][:PROFILE][::CONTAINER]` supports brave, chrome, chromium, edge, firefox, opera, safari, vivaldi and whale. The YouTube section of the Extractors wiki warns that YouTube 'rotates account cookies frequently on open YouTube browser tabs'. It recommends exporting from a private window and gives guest rate limits of ~300 videos/hour (accounts ~2000/hour), with a 5–10 s delay (e.g. `-t sleep`). <https://github.com/yt-dlp/yt-dlp/wiki/Extractors> README 2026-11-21; wiki page header showed 'edited Jun 11, 2025'
- [verified] IINA (official plugin-online-media): The official IINA plugin (repo pushed 2026-08-19) downloads `https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos.zip` (the onedir build) and `deno-<arch>-apple-darwin.zip` into the plugin's @data dir. It unzips them and runs `xattr -cr`, and it does no checksum verification. It looks for binaries in this order: user path, then @data/yt-dlp/yt-dlp_macos, then PATH. It passes `--js-runtimes name:path`, deriving the name from the file name, because yt-dlp ignores a bare path. Downloads use `--progress-template "!!%(progress.downloaded_bytes)s-%(progress.total_bytes)s-%(progress.eta)s"` and always end with `"--", url`. Playback resolution uses `--dump-single-json --flat-playlist`. <https://github.com/iina/plugin-online-media/blob/main/src/binary.ts> 2026-08-19 (repo push)
- [verified] mpv ytdl_hook (resolve-then-play pattern): mpv runs `yt-dlp --no-warnings -J --flat-playlist --sub-format ass/srt/best [--format …] -- <url>` as an argv array, with `--` before the URL. It then fetches the resolved format URLs itself, using the per-format http_headers and cookies from the JSON, which it turns into an in-memory Netscape cookie file (`memory://`). Nexus could use the same pattern: yt-dlp resolves, and Nexus's own segmented/HLS engine downloads. <https://github.com/mpv-player/mpv/blob/master/player/lua/ytdl_hook.lua> 2026-11-21 (master)
- [verified] Open Video Downloader v3 (Tauri, AGPL): Open Video Downloader v3 (Tauri, AGPL, repo pushed 2026-10-31) gets its tools from a manifest at jely2002.github.io/…/manifest.json. The manifest is Ed25519-signed (verified in-app with ed25519_dalek) and lists the URL and sha256 of each tool: yt-dlp_macos.zip, ffmpeg/ffprobe from eugeneware/ffmpeg-static, deno, and AtomicParsley. Each download is checked against its sha256 ('sha256 mismatch'). The app bin dir is prepended to PATH, and yt-dlp runs with `--encoding utf-8 --newline --progress --no-color --progress-template "RAW|%(progress.percent|)s|…|%(progress.fragment_count|)s" --progress-delta 0.5`. Cookies come from `--cookies-from-browser` or `--cookies` (file). Logs show only booleans (has_cookies, has_auth), never the arguments themselves. On Unix each child gets its own process group (`setpgid(0,0)` in pre_exec), and cancel sends `killpg(pgid, SIGTERM)`. A dedicated stderr parser classifies errors and skips. <https://github.com/jely2002/youtube-dl-gui/blob/main/src-tauri/src/binaries/binaries_manager.rs> 2026-10-31 (repo push)
- [verified] Parabolic (MIT, .NET): Parabolic (MIT, .NET, repo pushed 2026-11-15) bundles yt-dlp 2026.03.17 and can update it from yt-dlp/yt-dlp or yt-dlp-nightly-builds; its macOS asset is `yt-dlp_macos`. Every run passes `--ignore-config`, `--ffmpeg-location`, `--js-runtimes deno:<path>`, `--progress --newline --progress-template "[Parabolic] Progress;%(progress.status)s;…" --progress-delta .75`, `-t sleep`, `--no-mtime`, `--paths <dir> --paths temp:<dir>`, and `--print after_move:filepath`. It only adds `--plugin-dir` for its own plugins folder. After a cancel it cleans up partial files matching `*.part*`, `*.vtt`, `*.srt`, `*.ass` and `*.lrc`. Cookies come from `--cookies-from-browser` or a `--cookies` file. <https://github.com/NickvisionApps/Parabolic/blob/main/Nickvision.Parabolic.Shared/Services/YtdlpExecutableService.cs> 2026-11-15 (repo push)
- [verified] Seal / youtubedl-android (Android): youtubedl-android, the library Seal and YTDLnis are built on, updates yt-dlp from the GitHub API 'releases/latest' for the stable, nightly or master repos, with no checksum check in YoutubeDLUpdater.kt. It always adds `--no-cache-dir` unless a cache dir is set, `--ffmpeg-location`, and `--js-runtimes quickjs:<bundled path>`. It sets HOME and PYTHONHOME to its private directory and destroys child processes on cancel. Progress is parsed from the human-readable '[download] xx.x% … ETA mm:ss' text with a regex, which breaks easily. Seal gets cookies by letting the user log in through an in-app WebView, reading the WebView cookie DB, writing a Netscape cookies.txt, and passing `--cookies <file>` together with `--add-header User-Agent:<WebView UA>` so the cookies and the UA match. <https://github.com/JunkFood02/Seal/blob/main/app/src/main/java/com/junkfood/seal/util/DownloadUtil.kt> Seal pushed 2026-09-25; youtubedl-android pushed 2025-11-16
- [verified] MacYTDL: MacYTDL (AppleScript, v1.32, repo pushed 2026-11-07) says 'The key external components, yt-dlp, FFmpeg and Deno, are installed by MacYTDL'. Updates are user-triggered from Utilities, with a stable/nightly switch, and Homebrew/MacPorts installs are also supported. The README does not say which yt-dlp variant, ffmpeg source or verification it uses. <https://github.com/section83/MacYTDL> 2026-11-07 (repo push)
- [uncertain] Stacher and Downie: Stacher7 and Downie are closed source, and neither site documents how yt-dlp or ffmpeg is obtained. Downie's site claims '1,000+ Sites Supported' and 'updates every week or two adding new sites, fixing broken ones'. It has Safari/Chrome/Firefox extensions and a built-in browser that detects media. I could not confirm whether Downie uses yt-dlp. <https://software.charliemonroe.net/downie/> 2026-11-21
- [likely] Nexus repo interaction: quarantine: The download path in Nexus tags every finished download with `com.apple.quarantine` (flags 0081) through QuarantineMarker.mark() in Sources/NexusDownloadEngine/DownloadManager+Execution.swift:321. yt-dlp_macos is only ad-hoc signed and not notarized. If Nexus fetched it through its normal download path, Gatekeeper would block it from running. Helper tools must therefore be fetched by a separate path that does not quarantine them. A curl download carried only `com.apple.provenance`; I am inferring that URLSession in this non-sandboxed app also adds no quarantine flag. <file:///Users/joysarkar/Nexus%20Donwload%20Manager/Sources/NexusFileSystem/QuarantineMarker.swift> 2026-11-21
- [likely] PyInstaller onefile vs onedir: Inference: the onefile `yt-dlp_macos` unpacks itself into a temporary _MEI folder every time it starts. That adds startup delay to each call, and a SIGKILL can leave the folder behind. The onedir `yt-dlp_macos.zip`, which IINA and Open Video Downloader use, avoids this but cannot self-update, which is fine when the app handles updates. PyInstaller documents this mechanism. I did not benchmark startup time on this machine. <https://pyinstaller.org/en/stable/operating-mode.html> 2026-11-21
REC:
  * Recommended setup for Nexus (not sandboxed, ad-hoc signed, Hardened Runtime): don't put yt-dlp, ffmpeg or Deno in the app bundle. On first use (or when a media page needs them), download them from upstream into ~/Library/Application Support/Nexus/Tools/<tool>/<version>/ and point a `current` symlink at the active version. Keep the previous version so you can roll back. Writing into the .app would break its signature seal. Nexus also never redistributes the GPLv3+ yt-dlp_macos or GPL ffmpeg, and each tool runs as a separate process.
  * Use `yt-dlp_macos.zip` (onedir) from yt-dlp/yt-dlp, or from yt-dlp-nightly-builds for the nightly channel. Never run yt-dlp's own `-U`; Nexus owns updates. Verification steps: (1) fetch release JSON from api.github.com over TLS and require `immutable == true`; (2) check the asset's SHA-256 against both the API `digest` field and the line in that release's SHA2-256SUMS; (3) optionally verify SHA2-256SUMS.sig with the embedded yt-dlp public.key, if a permissively licensed OpenPGP verifier is acceptable; (4) unzip into a fresh temp dir, check `lipo -archs` includes arm64, run `yt-dlp_macos --version` with --ignore-config and require it to equal the tag, then swap the symlink atomically. Use this tool-fetch path, not the download engine path that applies QuarantineMarker.
  * Channel policy: default to stable for the first install. Each day, and on demand, check for a newer stable. When a job fails with an unexpected extractor error (stderr contains 'Confirm you are on the latest version using  yt-dlp -U') or a known site-breakage signature (Unable to extract / nsig / Signature extraction failed / HTTP Error 403 on googlevideo), update to the newest stable. If stable is already current, offer a one-tap or automatic switch to nightly, which yt-dlp recommends for regular users. Then retry the job once. Do not auto-update on expected errors such as login required, private, geo-blocked or Unsupported URL; send those to the cookie/login UI instead.
  * JS runtime: download Deno (MIT; yt-dlp's recommended and sandboxed runtime, minimum 2.3.0) from denoland/deno immutable releases (`deno-aarch64-apple-darwin.zip` plus `.sha256sum`) and pass `--js-runtimes deno:<abs path>`. As a fallback when Deno is missing, pass `--no-js-runtimes --js-runtimes node:/opt/homebrew/bin/node` if node is 22 or newer. Never pass `--remote-components`, because the official executable already bundles yt-dlp-ejs. Never use bun or quickjs.
  * ffmpeg: download the arm64 release zips for ffmpeg and ffprobe from ffmpeg.martin-riedl.de (signed, SHA-256 published, stable redirect URLs), or detect Homebrew's ffmpeg. Pass `--ffmpeg-location <dir>`. Without ffmpeg, choose formats Nexus's AVFoundation muxer can handle, for example `-f "bv*[vcodec^=avc1]+ba[acodec^=mp4a]/b[ext=mp4]/b"`. Use `--merge-output-format mp4` only when ffmpeg is present, and say in the UI that VP9/AV1/Opus best quality needs ffmpeg.
  * Hardened invocation, every run: use posix_spawn with an argv array (never /bin/sh) and POSIX_SPAWN_SETPGROUP. Set cwd to a fresh empty private temp dir. Use a minimal env: PATH=/usr/bin:/bin plus the tools dir, YTDLP_NO_PLUGINS=1, XDG_CONFIG_HOME and XDG_CACHE_HOME pointing at Nexus-private dirs. Fixed args: `--ignore-config --no-plugin-dirs --no-remote-components --no-batch-file --no-exec --no-cookies-from-browser --cache-dir <private> --encoding utf-8 --no-color --newline --progress --progress-delta 0.5 --no-mtime --no-write-link --no-write-url-link --no-write-desktop-link -P home:<dest> -P temp:<private tmp> -o "%(title).180B [%(id)s].%(ext)s"`. Always pass the URL last, after `--`. Never use --exec, --netrc-cmd, --downloader aria2c/curl, or --enable-file-urls. Accept only http(s) URLs. Never put page-supplied titles straight into -o; let yt-dlp sanitize them, or escape `%` as `%%` and remove `/` and `..` yourself.
  * Two-phase jobs: (1) `-J --no-playlist -- <url>` (or `--flat-playlist` for playlists) to build the quality/audio picker. That gives formats, filesize estimates, and audio-only entries for MP3/M4A. (2) Download with `-f <chosen ids>` plus, for audio, `-x --audio-format m4a|mp3`, which needs ffmpeg. Optionally pass `--load-info-json <phase-1 file>` if the download starts right away, to skip a second extraction. Expired URLs should send the job back to phase 1.
  * Progress and results: add `--progress-template "download:NXP|%(progress.status)s|%(progress.downloaded_bytes|)s|%(progress.total_bytes|)s|%(progress.total_bytes_estimate|)s|%(progress.speed|)s|%(progress.eta|)s|%(progress.fragment_index|)s|%(progress.fragment_count|)s"`, `--progress-template "postprocess:NXPP|%(progress.status)s|%(progress.postprocessor)s"` and `--print "after_move:NXF|%(filepath)j"`. Parse only lines with these prefixes on stdout. Read stderr separately for ERROR:/WARNING: lines and classify them. Map exit codes: 0 ok, 1 download/cookie error, 2 bad options (a Nexus bug), 100/101 special cases.
  * Cancel and pause: pause = SIGINT to the process group, wait about 3 s, then SIGTERM, then SIGKILL. Keep `.part`, `.part-Frag*` and `.ytdl` files in the private temp dir. Resume = run the exact same command again (`--continue` is the default) with the same -P and -o. Cancel = the same signals, then delete the job's temp dir (Parabolic cleans `*.part*`, `*.vtt`, `*.srt`, …). Run one yt-dlp process per job, and limit how many YouTube jobs run at once with `-t sleep` or a --sleep-requests style delay so you stay under the ~300 videos/hour guest limit.
  * Cookies from the extension: for each job, write a Netscape cookies.txt filtered to the target site's domains (youtube.com/google.com, facebook.com, instagram.com, x.com/twitter.com, dailymotion.com). Create it with mode 0600 in a Nexus-private temp dir and pass `--cookies <file>` together with `--user-agent` set to the exact browser UA the extension reports (Seal's approach). Delete the file when the job ends, since yt-dlp writes the jar back into it. Never pass cookies via `--add-header Cookie:` and never log argv. Log only flags such as has_cookies, as Open Video Downloader does. Offer `--cookies-from-browser` only as an opt-in advanced setting. Use cookies only for content the user's own session can see, and never touch DRM formats; yt-dlp already skips Widevine/FairPlay formats.
  * Hybrid with Nexus's engine (mpv pattern): for progressive https and plain HLS formats returned by -J, Nexus can download with its segmented engine using each format's `http_headers` and scoped `cookies`. It must apply the cookie domain/path scope itself and must not forward cookies across redirects or to a different fragment host (the lesson of CVE-2023-35934/CVE-2026-50019). For YouTube, and for any format whose protocol is not http/https/m3u8_native, or that needs ffmpeg merging or http chunking, let yt-dlp do the download itself.
  * GPL-free alternative if bundling is ever required: the zipimport `yt-dlp` (Unlicense + ISC/MIT) on a separately downloaded Python 3.11+ runtime (e.g. python-build-standalone, PSF license). This loses curl_cffi impersonation and adds a Python runtime to maintain. With download-at-runtime, yt-dlp_macos.zip is simpler and is what IINA and Open Video Downloader use.
  * Testing: add unit tests for the argv builder. Cover a URL starting with '-', a title containing '%(', '../' and newlines, and assert that `--`, `--ignore-config` and `--no-plugin-dirs` are always present. Add parser tests using recorded stderr samples (bot check, login required, unexpected extractor error with the bug-report suffix). Add an integration test that plants a malicious yt-dlp.conf in the destination dir and in ~/.config/yt-dlp in a temp HOME, and checks that it is ignored.
OPEN:
  ? Should Nexus default to the stable or the nightly yt-dlp channel? yt-dlp recommends nightly for regular users. Nightly fixes site breakage faster but can regress, so the owner needs to choose.
  ? Is a small permissively licensed OpenPGP verifier acceptable for checking SHA2-256SUMS.sig, or are TLS plus the immutable-release check plus the double SHA-256 match (API digest and SUMS) enough?
  ? Should Nexus download ffmpeg (GPL, separate process, fetched from upstream), or rely on the user's Homebrew ffmpeg plus the in-app AVFoundation muxer limited to H.264/AAC? The answer decides whether VP9/AV1 best quality and MP3 extraction are available by default.
  ? Whether yt-dlp's current YouTube default clients still give full formats without a PO Token, and whether SABR-only responses break Nexus's own-engine download path. That belongs to the per-site research tracks; this track did not verify it.
  ? I did not confirm on this machine that a binary downloaded with URLSession by the non-sandboxed Nexus app gets no com.apple.quarantine attribute, or that a Hardened-Runtime parent can posix_spawn the ad-hoc-signed PyInstaller child with only the apple-events entitlement. This needs one manual test, which I did not run because I was told not to execute or install anything.
  ? How Downie and Stacher manage yt-dlp: both are closed source and their docs say nothing on it.
==================== DESIGN
# Nexus Site Video design: YouTube, Dailymotion, Facebook, Instagram and X (video and audio)

Design lead synthesis, 2026-11-21. It is based on the four research tracks (ytdlp-runtime, sites, codebase, prior-art) and a spot-check of the codebase. No files were modified and nothing was installed.

## 0. Bottom line

Page sniffing cannot work for these five sites, for verified reasons:
- **YouTube** streams media over SABR/UMP into MediaSource (issue #12482).
- **Dailymotion's HLS** is gated on the TLS fingerprint (#15526/#15682/#15995).
- **Facebook and Instagram** need GraphQL extraction plus curl_cffi impersonation (#15161, PR #17075).
- **X** needs a guest token and GraphQL.

Every tool that keeps working (yt-dlp front-ends, JDownloader, Downie) uses an extractor layer that is updated separately from the app. Nexus should do the same. The plan:
- Run the official yt-dlp as a separately downloaded child process. It is not linked or bundled, which keeps GPL code out of the binary.
- Add Deno as the JS runtime that YouTube needs.
- Add ffmpeg as an optional, recommended separate tool, needed for best quality, MP3, and Dailymotion/X HLS remux.
- Nexus owns the UI, the quality picker, the queue, progress, pause, resume and cancel, cookies (opt-in), updates and integrity checks.
- In v1, yt-dlp performs the transfer ("delegated mode"). Nexus's own engines take over only later, and only for plain progressive formats (Phase 3).

---

## 1. Cross-check of the four reports

### Agreed and verified (all tracks)
- **yt-dlp version:** stable is 2026.10.26 and nightly is 2026.11.20.232656.
- **Python:** yt-dlp needs Python ≥3.11, so the system python3 3.9.6 cannot run it. Use the standalone macOS build.
- **yt-dlp_macos signing:** universal binary, ad-hoc signed, not notarized. Its SHA-256 matches SHA2-256SUMS.
- **Licensing:** the PyInstaller builds are GPLv3+ as a combined work. yt-dlp's own code is Unlicense.
- **JS runtime (EJS wiki):** YouTube needs EJS plus a runtime. Deno ≥2.3 is the default; Node ≥22 works only with an explicit `--js-runtimes node:PATH`. The official executables bundle yt-dlp-ejs 0.8.0.
- **ffmpeg:** needed to merge, to run `-x`, and for fixups. yt-dlp/FFmpeg-Builds has no macOS build. ffmpeg.martin-riedl.de has arm64 builds that are signed and published with SHA-256.
- **Config and plugins:** config files and plugins load implicitly unless disabled. The aria2c advisory GHSA-vx4q-3cr2-7cg2 shows a `yt-dlp.conf` RCE path.
- **Quarantine:** Nexus's engine quarantines every finished download (QuarantineMarker, called at DownloadManager+Execution.swift:321). So tools must be fetched outside the engine.

### Contradictions and how they are resolved
1. **Onefile `yt-dlp_macos` vs onedir `yt-dlp_macos.zip`.** ytdlp-runtime and sites recommend onefile; prior-art recommends onedir.
   - Decision: **onedir zip.** Nexus owns updates, and onedir cannot self-update anyway. Onedir avoids unpacking to `_MEI` in $TMPDIR on every run, which costs startup time on each -J and leaves folders behind after SIGKILL. IINA and Open Video Downloader both use it.
   - Fallback is onefile, but only if the Phase 0 spike finds a problem with onedir (for example, how its dylibs are signed).
2. **`yt-dlp -U` (sites track) vs Nexus-managed updates (runtime and prior-art).** -U verifies the SHA only, not GPG, and was the subject of the 2026.10.21 MITM advisory; onedir cannot self-update.
   - Decision: **never pass -U or --update-to.** Nexus replaces the tool itself, with verification (section 3).
3. **Stable vs nightly default.** The README recommends nightly. The X Spaces fix (PR #17962, merged 2026-11-17) is only in nightly.
   - Decision: **install stable by default.** Escalate automatically to the newest nightly when an unexpected-extractor-error signature appears (section 9). Users can pin a channel in Settings.
4. **Who downloads the bytes.** ytdlp-runtime says yt-dlp should only extract and Nexus downloads, falling back on 403. Sites and prior-art say to delegate when impersonation, chunking or merging is needed.
   - Decision: **delegate by default** for all five sites. The verified constraints are:
     - curl_cffi impersonation: Dailymotion, Instagram logged-out, Facebook with cookies.
     - YouTube: 10 MiB `range=` chunking, `available_at`, client/IP-bound URLs and PO-token behaviour.
     - Cookie scoping on redirects (CVE-2023-35934, CVE-2026-50019).
   - A native path for progressive https formats is Phase 3, behind a flag and measured first.
5. **Without a JS runtime.** Runtime says YouTube falls back to the visionos client with reduced formats (verified from source). Sites cites community reports of only storyboards or 403s.
   - Not a real conflict. Treat the runtime as **required** for YouTube.
6. **Tools location.** Tracks said `~/Library/Application Support/Nexus/...`, but the real root is `AppPaths` = `~/Library/Application Support/NexusDownloadManager` (AppPaths.swift:30-38).
   - Use `<root>/Tools/`.
7. **Prior-art's flag list.** It includes `--no-write-link`, `--no-write-url-link`, `--no-write-desktop-link` and `--no-remote-components`. I could not confirm all of these exist.
   - Decision: rely on `--ignore-config` and on never passing those features. An install-time `--help` capability check asserts that every flag Nexus does pass exists.
8. **License of martin-riedl ffmpeg.** It is inferred to be GPL (x264/x265); an LGPL variant was not confirmed.
   - Irrelevant here, because ffmpeg runs as a separate downloaded process and is never linked.
9. **Spawning an ad-hoc child from a Hardened Runtime parent.** Runtime and codebase tracks both rate this "likely OK". Nobody executed it.
   - This is the **#1 Phase 0 spike item**.
10. **What the extension's cookies actually are.** Verified in background-core.js:151-158: `cookiesFor()` returns a **Cookie header string** for the request URL origin only (`P.cookieHeader(api.cookies.getAll({url}))`). It is not a structured jar.
    - So v1 must synthesize Netscape entries from name=value pairs scoped to the site's registrable domain. Phase 2 adds a structured `cookieJar` field to the protocol.
11. **ADR-10** (docs/ARCHITECTURE.md:93) refuses all encryption, including clear-key AES-128, and says "no ffmpeg". yt-dlp will download clear-key AES-128 HLS, which is not DRM, and the plan needs ffmpeg.
    - Write **ADR-11** (owner decision required):
      - The site engine excludes `has_drm` formats, never passes `--allow-unplayable-formats`, and refuses Widevine/FairPlay/PlayReady.
      - Clear-key AES-128 HLS handled inside yt-dlp is permitted (no license server, key served in the clear). Alternative: keep ADR-10 strict and drop formats whose JSON carries `hls_aes`.
      - ffmpeg is allowed as an optional external process and is never linked.

---

## 2. Architecture overview

```
Extension button / popup / ⌘N paste / clipboard / nexusdm://
        │  (page URL, optional cookie header, UA)
        ▼
SitePageClassifier (NexusCore, pure) ──no──► existing HTTP/media paths (unchanged)
        │yes
        ▼
MediaSheet (.sitePage) ── SiteMediaResolving.resolve() ── YtDlpRunner(-J) ── ChildProcess
        │ user picks Video quality / Audio format
        ▼
NewDownloadRequest(kind: .site, url: pageURL, mediaVariantJSON: SiteSelection, cookies → Keychain)
        ▼
DownloadManager.execute → runMedia → SiteMediaDownloadHandler (delegated yt-dlp download)
        │  progress lines → progress(done,total); pause=SIGINT group; cancel=kill+rm workdir
        ▼
(optional AVFoundation MediaMuxer when ffmpeg absent) → complete() (finalize, conflict policy, quarantine output)
```

**New module:** `Sources/NexusSiteMedia` (depends on NexusCore only), plus the test target `Tests/NexusSiteMediaTests`. Register both in Package.swift next to NexusMedia (Package.swift:78). It contains:
- `ChildProcess.swift`: posix_spawn runner.
- `ToolInstaller.swift`, `ToolManifest.swift`, `ToolVerifier.swift`.
- `YtDlpArgumentBuilder.swift`, `YtDlpRunner.swift`.
- `ProgressLineParser.swift`, `StderrClassifier.swift`.
- `SiteFormatPlanner.swift`, `NetscapeCookieWriter.swift`.
- `SiteMediaResolver.swift` (implements the protocol below).
- `SiteMediaDownloadHandler.swift` (implements `MediaDownloadHandling`).

**NexusCore additions:**
- `Protocols/Services.swift`: `SiteMediaResolving` (`resolve(pageURL: URL, cookieHeader: String?, userAgent: String?) async throws -> SiteMediaInfo`) and `SiteToolStatusProviding`.
- `MediaKind.sitePage`.
- Optional `MediaVariant` fields (below).
- `Utilities/SitePageClassifier.swift`.
- `DownloadKind.site`.

---

## 3. Engine acquisition, updates and integrity

### Layout
Everything lives under `AppPaths.root`. Add the folders to `createDirectories()`, all mode 0700, and check owner equals the current uid and that nothing is group- or world-writable.

```
Tools/yt-dlp/<tag>/…            (onedir contents)
Tools/yt-dlp/current -> <tag>   (symlink, swapped atomically via rename of a temp symlink)
Tools/deno/<ver>/deno, Tools/deno/current
Tools/ffmpeg/<ver>/{ffmpeg,ffprobe}, Tools/ffmpeg/current
Tools/state.json                (tool, version, channel, sha256, installedAt, source URL)
ToolsRuntime/{home,cache,tmp}   (HOME/XDG/--cache-dir/TMPDIR for children)
```

Keep the previous version of each tool (N-1) for rollback and delete older ones.

### Download path
`ToolInstaller` uses its **own `URLSession`** (ephemeral, no cookies, TLS default). It **never goes through DownloadManager or QuarantineMarker**.

The app is not sandboxed. Unless Info.plist sets `LSFileQuarantineEnabled`, and a grep found no plist that does, URLSession writes no quarantine. After verification, also remove `com.apple.quarantine` recursively with `removexattr`, defensively. `com.apple.provenance` is harmless.

### yt-dlp verification (each install or update)
1. GET `https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest`, or for nightly `.../yt-dlp/yt-dlp-nightly-builds/releases/latest`. Require `immutable == true` (prior-art verified this for both).
2. Take the `yt-dlp_macos.zip` asset. Download `SHA2-256SUMS` from the same release. Require **all three** to match: the computed SHA-256, the API asset `digest` (`sha256:…`), and the SUMS line.
   - Optional Phase 4: verify `SHA2-256SUMS.sig` against an embedded copy of yt-dlp `public.key`, if a permissive OpenPGP verifier is acceptable. Sigstore attestations (`gh release verify`) were verified by hand but are not practical in Swift.
3. Extract with `/usr/bin/ditto -x -k` into `Tools/yt-dlp/.staging-<uuid>`. Before extracting, enumerate the zip and reject absolute paths, `..` and symlinks pointing outside the staging dir.
4. Run `lipo -archs`, or read the Mach-O header, and require arm64.
5. Smoke test with the hardened argv (section 6):
   - `--version` must equal the tag.
   - `--help` must contain every flag the ArgumentBuilder uses.
   - `--list-impersonate-targets` must list `curl_cffi` targets. Without it Dailymotion, Instagram and Facebook-with-cookies degrade; show a warning.
6. Write state.json, then swap the `current` symlink atomically.

### Deno
- Source: `github.com/denoland/deno/releases` latest 2.x, asset `deno-aarch64-apple-darwin.zip` plus `.sha256sum` (v2.9.8 verified 2026-10-21).
- Checks: SHA-256 must match. Then run `SecStaticCodeCheckValidity` with the requirement `anchor apple generic and certificate leaf[subject.OU] = "2H4KBF436B"` (Developer ID Deno Land Inc., hardened runtime, verified by the runtime track).
- Update monthly, or when yt-dlp warns that the runtime is too old.
- Alternative: if Node ≥22 is found at `/opt/homebrew/bin/node` or `/usr/local/bin/node`, offer "Use installed Node" (passed as `--no-js-runtimes --js-runtimes node:<path>`).
- Deno stays the default because the EJS wiki says Deno runs the solver with no filesystem or network access, while Node has only some permissions restricted.

### ffmpeg
- Sources: `https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/ffmpeg.zip` and `.../ffprobe.zip`, each with its `.sha256`.
- Checks:
  - SHA-256 must match. The checksum comes from the same origin, so it is weaker; it is backed by the code-signature check.
  - `SecStaticCodeCheckValidity` must pass. Record the signing Team ID on first install and require the same Team ID on every update (trust on first use).
- Alternative: detect Homebrew `/opt/homebrew/bin/ffmpeg` and `ffprobe`, with a "Use Homebrew ffmpeg" option.
- Phase 4 hardening: Nexus publishes a small **Ed25519-signed tool manifest** (pinned URL plus SHA-256 per tool, the Open Video Downloader pattern) with the public key embedded in the app. This removes the trust-on-first-use step for ffmpeg.

### Per-launch integrity
Never re-hash 37 MB on every spawn. Once per app session, before the first spawn, re-hash the `current` executables against state.json and check permissions. On mismatch, quarantine the tool dir (rename it to `.bad-<ts>`) and ask to reinstall.

### Update policy
- Daily background check (or "Check now").
- Downloads replace the tool only when no site job is running. Otherwise they stage and swap on idle.
- GitHub's unauthenticated limit is 60 requests per hour, which is fine for daily checks.
- The "Releases older than 90 days" warning in stderr also triggers a check.

### Consent and licensing UX
On first use, show an "Install site video support" sheet:
- Lists yt-dlp (~35 MB, GPLv3+ combined binary, from github.com/yt-dlp), Deno (~39 MB zip, MIT) and ffmpeg/ffprobe (GPL, from ffmpeg.martin-riedl.de). ffmpeg's checkbox is **on by default**; it is labelled "needed for best quality, MP3 and some sites".
- Explains: "downloaded from the projects' official releases and run as separate programs; they are not part of Nexus".
- Copyright and ToS notice: download only what you may lawfully save; DRM content is never downloaded; your cookies stay on this Mac.

---

## 4. JS runtime and ffmpeg strategy

**JS runtime.** YouTube requires `--js-runtimes deno:<abs path>`, or node per the option above. Never pass `--remote-components`: ejs is bundled. If no runtime is installed, YouTube jobs still run (the visionos fallback) but the picker shows a banner: "Install the JavaScript component for full YouTube quality."

**Mux and convert matrix**

| Need | ffmpeg present | ffmpeg absent ("Compatible mode") |
|---|---|---|
| YouTube ≤1080p | `-f <v>+<a> --merge-output-format mp4` (avc1, or av01/hevc with aac) | `-f <avc1 v>,<m4a a>` (comma means separate files, no merge needed), then Nexus `MediaMuxer` passthrough to .mp4 |
| YouTube >1080p (VP9/AV1 + Opus) | merge to `mkv` (or `webm` when both are VP9/Opus); offer "MP4 (H.264) max 1080p" as the compatible alternative | not offered; shown greyed: "needs ffmpeg" |
| Audio M4A | `-f ba[ext=m4a]` (FixupM4a runs) | same; save the .m4a as-is. Phase 0 must confirm AVFoundation and players accept the un-fixed DASH m4a |
| Audio MP3 / Opus | `-x --audio-format mp3 --audio-quality 0`, or `-x --audio-format opus` | MP3 not offered |
| Dailymotion / X HLS | yt-dlp `m3u8_native` plus FixupM3u8 gives .mp4 | output would be MPEG-TS; prefer progressive `http-*` (Dailymotion) or `http-<bitrate>` (X) formats; otherwise keep it as `.ts` and label the row "TS file" |
| FB / IG DASH best | merge mp4 | comma download, then MediaMuxer (H.264/AAC) |

MediaMuxer integration is already in-process (`Sources/NexusMedia/Download/MediaMuxer.swift`). `SiteMediaDownloadHandler` calls it after yt-dlp finishes when the plan's `mux == .avfoundation`. On mux failure it keeps both files and throws, matching the DASH behaviour in MediaDownloadSupport.swift:46-70.

---

## 5. Extraction vs download split

### Phase A: resolve (picker)
Command: `yt-dlp <hardening> -J --no-playlist --no-simulate? (no) -- <pageURL>`
- Timeout: 90 s. stdout capped at 64 MiB; stderr kept in a 256 KiB ring buffer.
- Run without cookies first for YouTube (#17812: logged-in runs hit the tv_samsung DRM experiment).
- Run with cookies first for Instagram and Facebook only when the user has opted in for that site.

`SiteFormatPlanner` (pure, fixture-tested) turns `formats[]` into picker rows:
- **Drop** formats where:
  - `has_drm` is truthy (True or "maybe");
  - `vcodec == acodec == "none"`, or the format is a storyboard or `mhtml`;
  - `protocol` is not in {`https`, `http`, `m3u8_native`, `m3u8`, `http_dash_segments`};
  - (YouTube) `format_note` contains "storyboard".
- **Video rows:** one per height (2160…144). Choose the best format per codec preference: compatible mode → avc1 then hvc1; ffmpeg mode → avc1 for MP4, else av01/vp9. Pair with the best audio (m4a for MP4, Opus for MKV). Show size from `filesize`, `filesize_approx` or `tbr*duration`.
- **Audio rows:** "M4A (AAC ~128k)", "MP3 (best, converted)" (ffmpeg only), "Opus (original)" (ffmpeg only).
- **If every format was dropped for DRM** → state `.protected` with "This video is DRM-protected and can't be downloaded". The existing `protected` state in MediaSheetViewModel is reused.
- **If the result is a playlist** (Instagram carousel, X multi-video post): Phase 1 shows the first entry and the line "N more items, coming soon". Phase 2 adds an item list.
- **Live** (`is_live` or `live_status in {is_live, is_upcoming}`) → the existing live `friendlyFailure` (BatchAndMediaSheets.swift:149-156).

### Phase B: download (delegated, v1 default)
- yt-dlp re-extracts internally on every run. That is required anyway, because googlevideo and fbcdn URLs expire and are IP/client bound.
- Selections are stored as **exact IDs plus a semantic fallback**, so resume survives format-ID churn. Example: `137+140/bv*[height<=1080][vcodec^=avc1]+ba[ext=m4a]/b[height<=1080][ext=mp4]`, or for compatible mode `137,140`.
- Optimisation (Phase 2): if the download starts within 5 minutes of resolve, pass `--load-info-json <nexus-written file in workdir>`. That file was written by Nexus itself, so it is trusted. This skips one extraction.

### Phase 3: native path (flag `useNexusEngineForProgressive`, default off until measured)
Eligible only when **all** of these hold:
- extractor is twitter, facebook or instagram;
- chosen format `protocol` is `https`;
- there is no `impersonate` key, no `has_drm`, no `available_at`, and no `fragments`.

In that case Nexus's segmented HTTP engine downloads the URL with every `http_headers` entry. It sends the format's `cookies` only to the exact host and domain scope, and never across redirects to another registrable domain (the lesson of CVE-2023-35934 and CVE-2026-50019). This needs a cookie-aware variant of `HTTPFetching` (Services.swift:5-11 has no cookie parameter today). On 403, fall back to delegated mode. YouTube and Dailymotion always stay delegated.

---

## 6. Child-process hardening (`ChildProcess` + `YtDlpArgumentBuilder`)

### Spawn
Do not use Foundation `Process`, which cannot set a process group. Use `posix_spawn` with:
- `POSIX_SPAWN_SETPGROUP` (pgid 0, so the child gets its own group);
- `POSIX_SPAWN_CLOEXEC_DEFAULT` (Darwin): only fds 0/1/2 are inherited, mapped to pipes and /dev/null for stdin;
- cwd set to the job's private workdir (`Temp/media-<uuid>`, mode 0700, already created by runMedia at DownloadManager.swift:542-544).

Read stdout and stderr with `DispatchIO`, split lines, and cap the length of any single line at 64 KiB.

### Environment (exhaustive, nothing inherited)
```
PATH=<Tools/ffmpeg/current>:/usr/bin:/bin
HOME=<ToolsRuntime/home>   XDG_CONFIG_HOME=<ToolsRuntime/home/.config>
XDG_CACHE_HOME=<ToolsRuntime/cache>   TMPDIR=<workdir>/tmp
YTDLP_NO_PLUGINS=1   PYTHONIOENCODING=utf-8   LANG=en_US.UTF-8   LC_ALL=en_US.UTF-8
(+ HTTPS_PROXY/HTTP_PROXY only if Nexus proxy settings say so; prefer --proxy)
```
No `DYLD_*` or `PYTHON*` variables beyond these.

### Fixed argv prefix (every invocation, built only by the builder, as `[String]`, never through a shell)
```
--ignore-config --no-plugin-dirs --no-exec --no-batch-file --no-cookies-from-browser
--cache-dir <ToolsRuntime/cache/yt-dlp> --encoding utf-8 --no-color --newline
--js-runtimes deno:<abs>   (or --no-js-runtimes --js-runtimes node:<abs>)
[--ffmpeg-location <Tools/ffmpeg/current>]   (else nothing; yt-dlp sees no ffmpeg because PATH lacks it)
--no-playlist --socket-timeout 30 --retries 10 --fragment-retries 10
--abort-on-unavailable-fragments --no-mtime
[--cookies <workdir>/c/cookies.txt --user-agent <exact browser UA>]   (only when opted-in)
[--proxy <url>] [--limit-rate <bytes>]   (from Nexus settings / global limiter share)
```

Download invocation adds:
```
-f <selector> [--merge-output-format mp4|mkv] [-x --audio-format mp3|opus --audio-quality 0]
-N 4                                      (concurrent fragments for HLS/DASH)
-P home:<workdir>/out -P temp:<workdir>/tmp -o "nexus.%(format_id)s.%(ext)s"
--progress --progress-delta 0.5
--progress-template "download:NXP|%(info.format_id|)s|%(progress.status|)s|%(progress.downloaded_bytes|)s|%(progress.total_bytes|)s|%(progress.total_bytes_estimate|)s|%(progress.speed|)s|%(progress.eta|)s|%(progress.fragment_index|)s|%(progress.fragment_count|)s"
--progress-template "postprocess:NXPP|%(progress.status|)s|%(progress.postprocessor|)s"
--print "after_move:NXF|%(filepath)j" --no-simulate
-- <validated pageURL>
```
(`--print` implies `--quiet`, so the explicit `--progress` is required. This is Parabolic's pattern.)

### Builder invariants (unit-tested)
- The URL is always the last argument, after `--`.
- The URL must pass `SitePageClassifier`: https or http only, a host from the allow-list (exact or proper subdomain match, so `youtube.com.evil.tld` is rejected), no userinfo, at most 4 KiB.
- The output template is constant. **No titles or metadata ever go into `-o`.** Nexus names the final file with `MediaTitle.clean` plus its own conflict policy in `complete()`.
- A denylist must never appear in argv: `--exec*`, `--netrc*`, `--downloader`/`--external-downloader*`, `--enable-file-urls`, `--allow-unplayable-formats`, `--update*`/`-U`, `--config-locations`, `--batch-file`/`-a`, `--plugin-dirs` (except a Phase 4 Nexus-owned dir), `--remote-components`, `--print-to-file`, `--write-*link`, `--load-info-json` (except the Nexus-written path), `--cookies-from-browser` (except the opt-in setting).
- Before moving any reported `NXF` filepath, `realpath` it and require it to be inside `<workdir>/out`.
- Logs record booleans only (`hasCookies`, channel, version, exit code, error class), never argv, URLs with tokens, or cookie contents.

Concurrency: at most 2 simultaneous site jobs (setting), which is gentler on YouTube's guest limit of about 300 videos/hour. For future playlist jobs add `--sleep-requests 0.75`.

---

## 7. Cookies (opt-in, the user's own session only)

**Current state (verified):**
- The extension sends a Cookie *header* for the request origin, only when the app's `acceptCookies` is on and the optional cookies permission is granted for that origin (background-core.js:151-158, 182). The size limit is 8 KiB (protocol.js:15).
- The media path drops cookies at BrowserRequestRouting.swift:28-31, MediaSheetViewModel.makeRequest:116-124 and DownloadManager+Execution.swift:272-293.

**Design:**
1. **Settings:** `siteCookiesMode`, one of:
   - `off` (default);
   - `askOnLoginErrors` (recommended): after a login, bot-check or rate-limit error, offer "Retry using my browser session for <site>";
   - `always` for listed sites.
2. **Routing:** add `cookieHeader: String?` and `userAgent: String?` as **non-persisted runtime fields** on `MediaCandidate` (Services.swift:20-39; exclude them from Codable). Fill them in `BrowserRequestRouting.decide` from `request.cookies` and the allow-listed `User-Agent`. Pass them through `MediaSheetViewModel.makeRequest` into `NewDownloadRequest.cookies`. That stores them in the Keychain through the existing path (DownloadManager.swift:147-150), so resume works without the browser.
3. **At spawn time:** `SiteMediaDownloadHandler` loads `CookieManager(store:).cookies(for: id)`. `runMedia` must pass them; extend the `MediaDownloadHandling.download` signature with `cookies: String?`, or add a `SiteMediaDownloadHandling` sub-protocol. `NetscapeCookieWriter` then writes `<workdir>/c/cookies.txt`:
   - directory mode 0700, file mode 0600, created `O_EXCL`;
   - one line per cookie: domain = the **site's registrable domain with a leading dot** (`.youtube.com`, `.instagram.com`, `.facebook.com`, `.x.com`, `.dailymotion.com`), path `/`, secure TRUE, expiry now+2h;
   - reject names or values containing TAB, CR, LF or NUL.
   - Cookies from twitter.com pages map to `.x.com` and `.twitter.com`.
   - After the run, and in pause, cancel and every error path, delete the file. yt-dlp writes the jar back into it.
4. **Cookies never go in argv** (visible in `ps`), never in `--add-header`, and never in logs.
5. **User-Agent:** always pass `--user-agent` with the browser's exact UA when cookies are used, so session and UA match (Seal's approach).
6. **Phase 2 protocol upgrade:** for site requests the extension sends `cookieJar: [{domain, path, secure, httpOnly, expirationDate, name, value}]` from `api.cookies.getAll({domain: <site domain>})`. This needs the site's host permission, requested at the moment the user clicks "Use my session". Raise the limit to 32 KiB for this message type only; YouTube's logged-in jars are large. Validate it in `BrowserMessageValidator`.
7. **Never use `--cookies-from-browser` by default.** It reads the whole store and can prompt for the Keychain. It is offered only as an advanced opt-in for users who did not install the extension.
8. **Incognito requests** (`incognito: true`): never persist cookies. Use them for that run only.

---

## 8. DRM refusal (ADR-11)
- The planner drops `has_drm` formats. `--allow-unplayable-formats` is denylisted.
- yt-dlp's own "This video is DRM protected" is mapped to "Protected (DRM): Nexus doesn't download DRM content", with no retry and no "use cookies" suggestion.
- The extension's notice for YouTube Movies, purchases and Premium-only DRM is unchanged in spirit.
- The clear-key AES-128 decision is in contradiction 11 above.

---

## 9. Progress, pause, resume, cancel, errors

### Progress
`ProgressLineParser` handles only lines starting with `NXP|`, `NXPP|` or `NXF|`; everything else on stdout is ignored. Values of `NA` or empty map to nil.

Overall total = the sum, over the formats being downloaded, of `filesize`, `filesize_approx` or `total_bytes_estimate` from the -J plan, corrected live by `total_bytes`. done = sum of the per-format `downloaded_bytes` maxima. Feed `progress(done,total)`; ProgressBox caps emission at 4 Hz.

During post-processing (merge, extract audio, fixup), report the "Processing…" sub-status. `NXPP` lines map to a `DownloadEvent` status text; add a case if needed.

### Pause
`DownloadManager.pause` (DownloadManager.swift:239-254) already cancels the run task. The handler's cancellation handler sends `kill(-pgid, SIGINT)`, waits 3 s, sends `SIGTERM`, waits 2 s, then sends `SIGKILL`. Keep `<workdir>/tmp/*.part`, `*.part-Frag*` and `*.ytdl` (the workdir must survive a pause, as with HLS resume). Delete the cookie file.

### Resume
Re-run the same command; `--continue` is the default. The constant `-o` and `-P` let yt-dlp pick up the `.part` files. If the exact IDs are gone, the fallback selector applies; a different format restarts that track.

The `plan.sig` mechanism in WorkingDirectory.swift does not apply to `.site`. Skip it for this kind. Also make sure recovery (DownloadManager+Progress.swift:154 resets bytes only for `.http`) treats `.site` like `.http`: downloadedBytes is re-derived from progress.

### Cancel
Same signals, then the existing `discardPartialData` (DownloadManager.swift:524-540) removes the workdir. Add a startup sweep for orphaned `Temp/media-*` dirs with no item.

### Exit codes
- 0: success.
- 1: classify stderr.
- 2: internal bug in Nexus's arguments; show "Internal error", include it in the diagnostics bundle, and do not retry.
- 100 or 101: unexpected; treat as an error.
- Killed by a signal while pausing: not an error.

### `StderrClassifier` → user message → automatic action

Match on substrings, case-insensitive, with curly and straight apostrophes normalized. Every string must be confirmed against fixtures recorded in Phase 0.

| Signature (substring) | Class | User message | Auto action |
|---|---|---|---|
| `Confirm you are on the latest version using` (two spaces before `yt-dlp -U`), `Unable to extract`, `nsig extraction failed`, `Signature extraction failed`, `Cannot parse data` | siteChanged | "The site changed; updating the site engine…" | Update to the newest stable. If already current, switch to the newest nightly (if auto-escalate is on). Retry once. Offer "Roll back engine" if it still fails. |
| `Sign in to confirm you're not a bot` | botCheck | "YouTube wants to confirm you're not a bot. Turn off VPN/proxy or use your YouTube browser session." | Offer "Retry with my session" (cookie opt-in) |
| `Sign in to confirm your age`, `age-restricted`, `NSFW tweet requires authentication`, `login required`, `rate-limit reached or login required`, `This video is only available for registered users` | loginRequired | "<Site> requires you to be signed in to view this." | Offer cookie retry |
| `members-only`, `available to this channel's members`, `Private video` | noAccess | "This video is private or members-only." | Cookie retry only if not already tried |
| `DRM protected`, all formats had_drm | drm | "DRM-protected; can't be downloaded." | none |
| `not available in your country`, `geo restriction`, `DM007` | geo | "Not available in your region." | none (no geo-bypass) |
| `Unsupported URL` | unsupported | "Nexus can't find a video at this address." | none |
| `HTTP Error 403` | forbidden | "The site refused the download." | 1) re-run (fresh URLs); 2) siteChanged path; 3) suggest session |
| `HTTP Error 429`, `Too Many Requests` | rateLimited | "The site is rate-limiting; retrying later." | back off 60 s, ×2, max 3 |
| `ffmpeg is not installed`, `ffprobe and ffmpeg not found` | needsFFmpeg | "This quality needs the ffmpeg component." | Offer install |
| `without a JS runtime`, `No supported JavaScript runtime` | needsJS | "Install the JavaScript component for full YouTube support." | Offer install |
| `Only images are available`, no formats left except storyboards, `Requested format is not available` | noFormats | "YouTube returned no downloadable formats for this video right now." | Retry without cookies if cookies were used (#17812), then siteChanged path |
| `This live event will begin`, `is_live` | live | the existing live message | none |

`WARNING:` lines go to the per-download log. SABR and PO-token warnings (`forcing SABR streaming`, `missing_pot`) show as an info line in the picker: "Some qualities may be missing (YouTube restriction)."

---

## 10. Data model, persistence and routing changes (file level)

1. **DownloadKind.site** (DownloadModels.swift:4-9).
   - Add a `V2SiteKind` table-rebuild migration in `Sources/NexusPersistence/Migrations/V2SiteKind.swift`. It recreates `downloads` with CHECK `kind IN ('http','ftp','hls','dash','site')`, copies rows, and recreates indexes and triggers (copy them from V1InitialSchema.swift around lines 56-57).
   - Register it in `DatabaseMigrations.makeMigrator` (DatabaseMigrations.swift:12-17) and in `DatabaseSchema.migrationIdentifiers`.
   - The exhaustive switch in DownloadManager+Execution.swift:13-17 routes `.site` to `runMedia`.
2. **MediaVariant** (Services.swift:42-86). New optional fields, which old rows decode safely through synthesized Codable: `pageURL`, `extractorKey`, `formatSelector`, `fallbackSelector`, `videoFormatID`, `audioFormatID`, `mux` (`ffmpeg|avfoundation|none`), `audioOnly`, `audioConvert`, `mergeFormat`, `engineVersion`.
   - `MediaKind.sitePage` (Services.swift:15-17).
3. **SiteMediaDownloadHandler** (`canHandle(.site)`). Register it in DependencyContainer.swift:81 next to HLS and DASH.
   - It does not use MediaThrottle; the rate limit is applied with `--limit-rate` = global limit ÷ active jobs.
   - The online check uses the existing scheduler pause.
   - Output is written to `outputURL` (.partial) by moving the NXF file. Then `complete()` (Execution.swift:301-341) does finalize, conflict handling and quarantining of the *output media*, which is correct.
4. **SitePageClassifier** (NexusCore, pure).
   - Hosts: `youtube.com`, `m.youtube.com`, `music.youtube.com`, `youtu.be`, `youtube-nocookie.com`, `dailymotion.com`, `dai.ly`, `geo.dailymotion.com`, `facebook.com`, `m.facebook.com`, `fb.watch`, `instagram.com`, `x.com`, `twitter.com`, `mobile.twitter.com`.
   - Path patterns: `/watch`, `/shorts/`, `/live/`, `/video/<xid>`, `/reel/`, `/reels/`, `/videos/`, `/watch/?v=`, `/share/v/`, `/p/`, `/tv/`, `/stories/`, `/<user>/status/<id>`, `/i/spaces/`.
   - Returns `(site, canonicalURL)`.
5. **⌘N / Add URL.**
   - In `AddDownloadViewModel.probe()` (AddDownloadViewModel.swift:137-155), classify before `downloads.probe`. Also in `AppModel.route` / `presentAddDownload` (AppModel+Open.swift:86-104) and the clipboard monitor (AppModel+Clipboard.swift:8-38).
   - On a match, present `.media(MediaCandidate(kind: .sitePage…))`. If tools are missing, show the install sheet first, then continue.
6. **MediaSheet.**
   - `MediaSheetViewModel.load()` (MediaSheetViewModel.swift:56-82): branch on `.sitePage` to `SiteMediaResolving.resolve`.
   - `makeRequest` (116-124) builds `kind: .site`, passes cookies, and sets the file name from the title.
   - Fold the duplicate `MediaDownloadRequestBuilder.makeRequest` (NexusMedia/MediaDownloadRequestBuilder.swift:21-47) into a single builder used by both.
   - UI (BatchAndMediaSheets.swift:92-247): segmented "Video | Audio", a quality list with size and codec badge, a container note, a "needs ffmpeg" disabled-row tooltip, and a SABR/PO info line.
7. **Browser routing.**
   - `BrowserRequestRouting.decide` gets a new branch, before the stream checks: if `request.explicit` and `SitePageClassifier` matches `request.url` or `request.pageURL`, return `.mediaPrompt(candidate(kind: .sitePage, cookieHeader, userAgent))`. A separate `.sitePagePrompt` case is possible but unnecessary.
   - Not explicit (passive) → unchanged.
8. **Extension** (edit `BrowserExtensions/shared/` only; run build-extensions.sh to regenerate dist).
   - Replace `protectedStreamNotice` and `PROTECTED_STREAM_SITES` (policy.js:386-403) with `siteVideoTarget(location, videoEl)`. It returns a permalink:
     - YouTube: the canonical watch or shorts URL.
     - X: the nearest `article a[href*="/status/"]`.
     - Instagram: the nearest `a[href*="/reel/"], a[href*="/p/"]`.
     - Facebook: the nearest `/reel/`, `/videos/` or `/watch/?v=` link, falling back to `location.href`.
     - Dailymotion: `/video/<xid>`, or the `video=` parameter of geo.dailymotion.com embeds.
   - content-overlay.js:303-307 shows a "Download with Nexus" button over each `<video>` on supported sites, even with zero candidates.
   - popup.js:125-130 shows "Download this page's video".
   - Both send the existing `nexus:sendUrl` (background-core.js:563-567) with `explicit: true`.
   - Keep network sniffing for all other sites. On supported sites, suppress MSE-segment candidates so users don't see broken items.
9. **AppPaths.** Add `tools` and `toolsRuntime` (AppPaths.swift:30-58).
10. **build-release.sh.** No change; nothing is bundled. Add a check that the bundle contains no `yt-dlp`, `ffmpeg` or `deno` files, guarding the licensing decision.

---

## 11. Settings

New section `MediaEngineSettings`, settings key `siteVideo`:
- In `AppSettings.swift:164-170`, with a tolerant `decodeIfPresent` init like the other sections.
- Register it in `DatabaseSchema.SettingsKey` (+`.all`, DatabaseSchema.swift:74-82) and in load() and save() of GRDBSettingsRepository.swift:21-57. No SQL migration is needed.

Fields:
- `enabled` (false until installed)
- `channel` (`stable|nightly`, default stable)
- `autoUpdate` (true)
- `autoEscalateToNightly` (true)
- `jsRuntime` (`managedDeno|systemNode(path)|none`)
- `ffmpegSource` (`managed|homebrew|none`)
- `defaultMode` (`video|audio`)
- `defaultVideoQuality` (`best|2160|1440|1080|720|480`, default 1080)
- `preferCompatibleMP4` (true)
- `defaultAudioFormat` (`m4a|mp3`)
- `cookiesMode` (`off|askOnLoginErrors|always`) plus a per-site allow-list
- `maxConcurrentSiteJobs` (2)
- `customYtDlpPath` (advanced, for a user's Homebrew yt-dlp; integrity is the user's responsibility, and the same hardening still applies)
- `allowBrowserCookieStore` (advanced, off)
- `noticeAcknowledged`

UI: a new `SiteVideoSettingsTab` in `Sources/NexusUI/Views/Settings/`, registered in the TabView in SettingsView.swift:48. It contains:
- a component table (name, version, channel, last check, status) with Install, Update, Roll back and Remove buttons;
- "Check for updates now" and "Reveal Tools folder";
- a "Copy diagnostics" button that copies a redacted log;
- the cookie mode with explanatory text;
- the quality defaults.

Keep a short link row in BrowserSettingsTab "Extensions" (TorrentBrowserTabs.swift:112-119).

---

## 12. Tests

### Unit tests (Swift Testing, no network)
- **NexusCoreTests/SitePageClassifierTests:** every host and path pattern. Rejects: lookalikes (`youtube.com.evil.tld`, `xn--` homographs), userinfo, `file:`, `javascript:`, and over-length input.
- **NexusSiteMediaTests:**
  - **ArgumentBuilderTests:** the fixed prefix is always present; `--` comes just before the URL; a URL beginning with `-` is rejected by validation; titles containing `%(`, `../` or `\n` never appear in argv. A property test over every option combination asserts no denylisted flag appears and no cookie value or path is logged.
  - **ProgressLineParserTests:** NA and empty values, partial and oversized lines, multi-format aggregation, NXPP and NXF handling.
  - **StderrClassifierTests:** fixtures recorded in Phase 0 for each signature in the table, with both apostrophe forms.
  - **SiteFormatPlannerTests:** recorded `-J` fixtures for all 5 sites, scrubbed (URLs replaced, no cookies), each with ffmpeg on and off. Checks: DRM filtering (synthetic `has_drm: "maybe"`), storyboard filtering, playlist handling, live handling, selector and fallback strings.
  - **NetscapeCookieWriterTests:** 0600 mode, domain mapping, rejection of TAB/LF injection, deletion on every exit path.
  - **ToolInstallerTests:** a fake GitHub served by LocalHTTPServer from EngineHarness. Rejects: `immutable:false`, digest/SUMS/computed-hash mismatch, a zip-slip entry, a symlink escape, a version mismatch, a missing required flag in `--help`. Also covers the atomic `current` swap, rollback, and the per-launch re-hash.
  - **ChildProcessTests:** a fake `yt-dlp` shell script in `Tests/NexusSiteMediaTests/Fixtures/` that:
    - prints canned progress;
    - dumps its env and open fds, so the test can assert only the allow-listed env and fds 0-2;
    - traps SIGINT to write a marker, so pause sends SIGINT to the group;
    - spawns a grandchild `sleep`, which must also die;
    - and covers timeout and exit-code mapping.
  - **SiteMediaDownloadHandlerTests:** fake script plus EngineHarness. Covers: progress reaching DownloadEvent; pause keeping `.part`; resume re-invoking with identical `-o`; cancel removing the workdir; cookie file created and then deleted; NXF paths outside the workdir rejected; the AVFoundation mux path using `TestMediaFactory` H.264/AAC files.
- **NexusPersistenceTests:** v2 migration (old rows preserved; `site` accepted; invalid kind still rejected) and the settings round-trip.
- **NexusBrowserBridgeTests:** `decide` for page URLs, explicit vs passive, and that cookies and UA are carried in the candidate but not persisted in the encoded MediaCandidate.
- **NexusUITests:** MediaSheetViewModel with a `FakeSiteResolver` injected via TestEnvironment (line 21). Covers the loaded, protected and failed states, the "needs ffmpeg" rows, and that makeRequest builds `.site` with cookies.
- **Extension** (`node --test BrowserExtensions/tests/*.test.mjs`): replace B9 (policy.test.mjs:194-199) with `siteVideoTarget` permalink tests per site, using DOM snippets. Check MSE segments are suppressed on supported hosts and that non-supported sites are unchanged.

### Security integration tests (real yt-dlp, gated by `NEXUS_LIVE_TESTS=1`)
- Plant `yt-dlp.conf` containing `--exec "touch /tmp/pwned"` in the destination dir, in `<HOME>/.config/yt-dlp/config`, and next to the binary. Assert the marker is never created and the config is not applied.
- Plant a plugin dir next to the binary and in `~/yt-dlp-plugins`. Assert it is not imported (the plugin writes a marker on import).
- Verify `ps -o args` for the running child contains no cookie value.

### Live test plan (manual or `NEXUS_LIVE_TESTS=1`, run from the owner's home network, never in CI)
Per site, run this matrix:
- resolve;
- video best ≤1080 in compatible mode (no ffmpeg);
- video best with ffmpeg;
- audio M4A;
- audio MP3;
- pause at about 40% and resume;
- cancel cleanup;
- a cookie-required item;
- an engine-update-and-retry path, forced by pinning an old version in a temp Tools dir.

Sample URLs. The licensing status is stated honestly for each:
- **Most reliable and fully licensed: owner-controlled fixtures.** The owner uploads a short CC-BY clip (for example a cut of Blender's *Big Buck Bunny* or *Sintel*, both CC-BY Blender Foundation) to his **own** YouTube, Dailymotion, Facebook, Instagram and X accounts, once public and once private, unlisted or friends-only. This covers every site, gives stable URLs, avoids licensing ambiguity, and tests the cookie path with his own session.
- **YouTube:**
  - `https://www.youtube.com/watch?v=BaW_jenozKc`: the yt-dlp project's canonical extractor test video, used throughout `yt_dlp/extractor/youtube` tests. I am confident it is yt-dlp's test video; its licence is not confirmed.
  - `https://www.youtube.com/watch?v=aqz-KE-bpKQ`: Blender Foundation's "Big Buck Bunny 60fps 4K". The film is CC-BY 3.0. The ID is from memory, so verify before use. It exercises the >1080p VP9/AV1 path.
  - A Shorts URL taken from the pinned version's `_TESTS`.
- **Dailymotion, Facebook, Instagram, X:** I did not verify specific freely licensed public URLs. Procedure: take the `_TESTS` entries with `info_dict` and no `skip` from the pinned yt-dlp version's `yt_dlp/extractor/{dailymotion,facebook,instagram,twitter}.py`, store them in `Tests/Live/site-urls.json`, and refresh them on each engine update. For durable public-domain content, pick current posts from US-government accounts such as NASA (generally public domain, but check each post for third-party material).
- **X Spaces:** test only on the nightly channel until the stable release after 2026-11-17.
- **DRM refusal:** a YouTube Movies "free with ads" or rental title. Expect the planner's `.protected` state. Pick a title at test time.

Record the stderr and `-J` fixtures from these runs; they feed the unit tests.

---

## 13. Phased rollout

**Phase 0: spike (1-2 days; needs the owner to allow running binaries).** All of these must pass before Phase 1:
1. Download the onedir zip with the verification steps by hand into a temp `Tools/`. Spawn it from a **built Nexus.app** (Hardened Runtime, ad-hoc signed) via posix_spawn. Confirm there is no Gatekeeper or library-validation block, with and without a quarantine xattr. Measure cold and warm start times of `--version` and `-J`.
2. Confirm `--list-impersonate-targets` shows curl_cffi in the onedir build.
3. Run `-J` for each site with Deno, and again with `/opt/homebrew/bin/node`. Record fixtures, including the format lists actually available today and any SABR or PO warnings.
4. Confirm the `--progress-template` field names (`info.format_id` inside progress), `--print after_move` behaviour with `--progress`, and comma (`,`) multi-format downloads without ffmpeg.
5. Feed MediaMuxer yt-dlp's un-fixed YouTube DASH m4a plus avc1 mp4 and check passthrough. Confirm the m4a plays in QuickTime.
6. Confirm the exact stderr strings for the classifier.
7. Separately: the "Dailymotion page stayed blank" symptom is probably unrelated to downloading. Test with the Nexus extension disabled. If the page renders, investigate the content script or overlay injection on dailymotion.com.

**Phase 1: MVP (paste URL or ⌘N, plus the extension "sendUrl" path).**
- ToolInstaller (yt-dlp + Deno + ffmpeg checkbox), ChildProcess, ArgumentBuilder, Resolver, FormatPlanner, `.site` kind plus v2 migration, SiteMediaDownloadHandler (delegated mode), MediaSheet `.sitePage`, StderrClassifier, DRM filter, Settings tab, consent sheet, ADR-11.
- Cookies: Keychain path plus the Netscape writer, with the `askOnLoginErrors` flow.
- Daily update checks on stable, plus the siteChanged → update → nightly escalation → retry-once path.

**Phase 2: IDM feel.**
- Per-video "Download with Nexus" overlay buttons with permalink detection; popup entry.
- Structured `cookieJar` protocol message (32 KiB).
- Playlist, carousel and multi-video post item pickers.
- `--load-info-json` reuse; rollback button; diagnostics bundle.
- Audio-only from the extension button (a long-press or menu choosing "Audio").

**Phase 3: performance.**
- Native segmented-engine path for eligible progressive formats (X, FB, IG), with a cookie-aware HTTPFetching. A/B it against delegated mode for speed and failure rate, and default it on only if better.

**Phase 4: advanced (opt-in).**
- bgutil PO-token provider plugin in a Nexus-owned `--plugin-dirs` (Node-based; it needs a running provider, so it is opt-in).
- Live streams and premieres; subtitles; Spaces live.
- Signed Nexus tool manifest (Ed25519); optional GPG verification of SUMS.

---

## 14. What will likely still fail, and why

**YouTube**
- Videos that are SABR-only for the available clients. SABR downloader PR #13515 is unmerged, and an October 2026 comment says some countries get only SABR.
- Formats that need a PO token: they are hidden or return 403 without the Phase 4 provider.
- "Sign in to confirm you're not a bot" on VPN, datacenter or shared IPs. #15865 was closed with no code fix.
- Logged-in runs where the tv_samsung DRM experiment (#17812, open) leaves only storyboards. Mitigation: no cookies first.
- Members-only, private and age-gated videos without the user's session.
- Purchased, rented or Premium DRM content: refused by design.
- >1080p and Opus without ffmpeg.
- Breakage windows of hours to days after YouTube player changes, until yt-dlp nightly ships a fix.

**Dailymotion**
- Works only while yt-dlp's curl_cffi impersonation satisfies the TLS-fingerprint gate (fixed in 2026.01.29 and 2026.02.21; the risk recurs).
- Geo-blocked videos (DM007, no geo-bypass).
- Without ffmpeg, HLS-only videos come out as .ts.

**Facebook**
- "Cannot parse data" is open as of 2026-11-21 (#15161, #17720, #18003). A fork commit is pending.
- Expect intermittent failures on public reels and broken logged-in or age-restricted extraction until upstream merges a fix. Nightly escalation is the only remedy.
- Private group content depends on the same fix plus cookies.

**Instagram**
- The anonymous rate limit redirects to login (IP-reputation dependent), so cookies are needed.
- Stories and highlights effectively require cookies.
- Carousels need the Phase 2 item picker.

**X**
- Protected accounts, NSFW and age-restricted posts need auth_token/ct0 cookies.
- Guest-token 429s (yt-dlp falls back to syndication).
- New 14-character Space IDs are unsupported on stable until the next release (#17955/#18044, fix in nightly).
- Live Spaces are Phase 4.

**Cross-cutting**
- Any of the five sites can break overnight. The design limits this to engine-update latency; a Nexus app release is never needed.
- Heavy use of personal-session cookies risks account flags.
- Downloading may violate site ToS (YouTube's terms forbid it except where expressly permitted). Nexus shows a notice and stays out of DRM.
- Two assumptions are unverified until Phase 0: child-process exec under Hardened Runtime on macOS 27, and AVFoundation's handling of un-fixed yt-dlp m4a output.

## 15. Owner decisions needed
1. Approve downloading GPL tools at runtime (yt-dlp_macos.zip and ffmpeg) as separate processes, never bundled.
2. ADR-11: clear-key AES-128 HLS via yt-dlp allowed, or kept strict.
3. Default channel stable, with automatic nightly escalation (recommended), or nightly from the start.
4. Default cookie mode `askOnLoginErrors` (recommended).
5. Run the Phase 0 spike, which requires allowing execution of the downloaded binaries.
6. Upload owner-controlled CC-BY test clips to his own accounts for the live test matrix.

Key repo paths referenced:
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusCore/Protocols/Services.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusDownloadEngine/DownloadManager+Execution.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusPersistence/Migrations/V1InitialSchema.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusPersistence/Migrations/DatabaseMigrations.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusBrowserBridge/Integration/BrowserRequestRouting.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusUI/ViewModels/MediaSheetViewModel.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusUI/ViewModels/AddDownloadViewModel.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusUI/Views/Settings/SettingsView.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusCore/Support/AppPaths.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusDownloadManager/DependencyContainer.swift
- /Users/joysarkar/Nexus Donwload Manager/Sources/NexusMedia/Download/MediaMuxer.swift
- /Users/joysarkar/Nexus Donwload Manager/BrowserExtensions/shared/policy.js
- /Users/joysarkar/Nexus Donwload Manager/BrowserExtensions/shared/background-core.js
- /Users/joysarkar/Nexus Donwload Manager/docs/ARCHITECTURE.md
