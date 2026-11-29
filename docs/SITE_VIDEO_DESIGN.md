# Site video support (YouTube, Dailymotion, Facebook, Instagram, X): design

Status: approved for implementation 2026-11-21 (Phase 1 + extension button from Phase 2).
Owner request: "make sure that this downloader supports youtube downloads… youtube, dailymotion, facebook, instagram, twitter videos and audios… download any how."

## Decisions taken (owner asked for it to work "any how"; recommended defaults applied)
1. yt-dlp (onedir `yt-dlp_macos.zip`), Deno and optional ffmpeg are **downloaded at runtime** from upstream releases into `<AppPaths.root>/Tools`, verified, and run as **separate processes**. Nothing is bundled in Nexus.app; nothing GPL is linked.
2. ADR-11: DRM (Widevine/FairPlay/PlayReady, `has_drm`) is always refused; `--allow-unplayable-formats` is never passed. Clear-key AES-128 HLS handled inside yt-dlp is allowed (not DRM).
3. Channel: stable by default; automatic escalation to nightly on site-changed errors (retry once).
4. Cookies: `askOnLoginErrors` by default; only the user's own browser session for that site; written to a 0600 temp file, never in argv/logs.
5. v1 = delegated mode (yt-dlp transfers the bytes; Nexus owns UI, queue, progress, pause/resume/cancel, naming, quarantine of the output).

## Phase 0 status
- Verified 2026-11-21: yt-dlp 2026.10.26 `yt-dlp_macos.zip` SHA-256 `20d98fa6…e3ef1` matches the GitHub API digest and SHA2-256SUMS; release `immutable: true`. Deno v2.9.8 `deno-aarch64-apple-darwin.zip` SHA-256 `9f0bf660…c98e` matches the API digest. Downloads via curl carry no quarantine attribute.
- NOT yet run: executing the binaries (blocked pending the owner's permission). Assumptions to confirm live: child exec from the hardened app, progress-template field names, comma multi-format download without ffmpeg, stderr strings.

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
     - Implemented in `DownloadManager+SiteLimits.swift`: the lower of the item's own limit and its share of the global limit, or of a schedule's bandwidth override.
     - A running site job restarts with its partial files kept when its limit changes, for example when another site job starts and the shares get smaller.
     - `maxConcurrentSiteJobs` (default 2) is enforced by `QueueSelector`.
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

## Phase 0 spike results (2026-11-21, owner-authorised execution)
Tools: yt-dlp 2026.10.26 onedir (`yt-dlp_macos.zip`, SHA-256 verified three ways), Deno 2.9.8 (Developer ID 2H4KBF436B, hardened runtime), ffmpeg/ffprobe 9.1 from ffmpeg.martin-riedl.de (published SHA-256 matched; Developer ID "Martin Riedl" KU3N25YGLU, hardened runtime; built with --enable-gpl, libmp3lame, libopus, libx264).
- yt-dlp runs as a normal child process (no Gatekeeper prompt; downloaded files carried only com.apple.provenance). `--list-impersonate-targets` shows curl_cffi targets (Chrome-133/136, Safari-17.2).
- `-J` worked for all five sites: YouTube (25 formats incl. avc1/vp9/av01, m4a/opus, itag 18), Dailymotion (HLS 288–1080p H.264/AAC), Facebook (progressive sd/hd + DASH VP9 up to 1080p), Instagram (DASH H.264 up to 1280), X (progressive http-* MP4 up to 1280 + HLS). Several old yt-dlp test URLs were dead (video removed / amplify host gone): choose live samples at test time.
- Progress template fields confirmed: `NXP|%(info.format_id)s|status|downloaded|total|...`, `NXF|"<json path>"`. `NXPP` lines appear for MoveFiles but NOT for audio extraction: treat them as optional hints only.
- **Selector bug in the spec:** `bv*` also matches formats that already contain audio (itag 18), so `bv*+ba` silently picks a progressive format. Merge selectors must use `bv[...]` (video-only).
- YouTube adaptive formats from the tv_samsung client gave an **intermittent HTTP 403**; an immediate re-run succeeded. The handler must retry a 403 once (fresh extraction) before reporting.
- Real downloads verified: itag 18 (H.264 240p + AAC), 133+140 merged by ffmpeg into MP4 (H.264 240p + AAC, 19.06 s), audio 140 m4a, audio → MP3 via ffmpeg (139 kb/s, 48 kHz stereo, 19.0 s).
