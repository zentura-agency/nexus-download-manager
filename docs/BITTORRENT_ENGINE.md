# BitTorrent engine

BitTorrent support is built on **libtorrent-rasterbar 2.0.15**. It's statically linked and reached from Swift through a small C ABI.

| Part | Location |
|---|---|
| Vendor build (OpenSSL + libtorrent, static) | `scripts/build-vendor.sh` → `Vendor/libtorrent/{include,lib}`, versions in `Vendor/VERSIONS.txt` |
| C ABI over libtorrent (C++17) | `Sources/CLibtorrentBridge/` (`include/nexus_lt.h`, `nx_session.cpp`, `nx_torrent.cpp`, `nx_query.cpp`, `nx_alerts.cpp`, `nx_create.cpp`) |
| Swift engine | `Sources/NexusTorrent/` (`TorrentManager` actor and extensions, `Bridge/`, `Components/`, `Parsing/`) |
| Settings | `TorrentSettings` in `Sources/NexusCore/Models/AppSettings.swift` |

## Why libtorrent

ARCHITECTURE ADR-2 considered librqbit (Rust, Apache-2.0) behind a C ABI and a pure-Swift implementation, and chose **libtorrent-rasterbar 2.0** (BSD-3-Clause). It's the most complete maintained engine: v1, v2 and hybrid torrents, DHT, PEX, LSD, uTP, private torrents and fast-resume. qBittorrent and Deluge use it.

A C ABI keeps C++ exceptions and types out of Swift. The cost is about 25 MB of binary and a one-time vendor build.

## Build and static linking

`scripts/build-vendor.sh` (run once; needs `brew install cmake ninja boost`):

- **OpenSSL 3.5.4** (LTS, Apache-2.0): `no-shared no-tests no-docs no-apps no-module no-legacy`, arm64, macOS 14 minimum, static `libssl.a` and `libcrypto.a`.
- **libtorrent-rasterbar 2.0.15**: CMake/Ninja Release, C++17, `BUILD_SHARED_LIBS=OFF`, `encryption=ON`, `deprecated-functions=OFF`, `logging=OFF`, no Python bindings, tests, examples or tools, linked against the static OpenSSL.
- **Boost**: headers only (BSL-1.0), copied into `Vendor/libtorrent/include/boost`. `VERSIONS.txt` records the version the build used.
- Source tarballs are checked against pinned SHA-256 checksums (`OPENSSL_SHA256`, `LIBTORRENT_SHA256`). A mismatch aborts the build.
- The script skips the build when the libraries already exist. Set `NEXUS_VENDOR_FORCE=1` to rebuild. `NEXUS_ARCH` and `NEXUS_VENDOR_WORK` override the architecture and the work directory.

The `CLibtorrentBridge` target in `Package.swift` compiles with `-std=c++17 -fexceptions -DTORRENT_NO_DEPRECATE -DTORRENT_DISABLE_LOGGING -DTORRENT_USE_OPENSSL -DTORRENT_USE_LIBCRYPTO -DTORRENT_SSL_PEERS` and the `OPENSSL_NO_SSL2/SSL3/TLS1/TLS1_1/DTLS1` defines. It links `torrent-rasterbar`, `ssl` and `crypto` statically, plus the system frameworks CoreFoundation, SystemConfiguration and Security. The app bundle contains no third-party dylibs for BitTorrent. The release verification checks that there are no non-system dylibs.

## C ABI design

`include/nexus_lt.h` is plain C. Swift imports it as the `CLibtorrentBridge` module.

**Errors.**

- Every `int` function returns `NX_OK` (0) or a negative `nx_result`: `INVALID_ARGUMENT`, `NOT_FOUND`, `DUPLICATE`, `PARSE`, `LIBTORRENT`, `NO_METADATA`, `IO`, `INTERNAL`.
- Callers may pass an `err`/`err_len` buffer, which receives a NUL-terminated message.
- Each entry point runs its body inside `nx::guarded`, which catches `lt::system_error`, `std::bad_alloc`, `std::exception` and `...`. **No C++ exception crosses the boundary.**
- On the Swift side, `BridgeError.make` turns the code and message into a `NexusError`.

**Addressing.** Torrents are identified by their canonical info-hash: lowercase hex of the v1 SHA-1 hash when present, otherwise of the v2 SHA-256 hash. The bridge keeps hash → `torrent_handle` and handle → hash maps, guarded by a mutex. Torrents are added with `duplicate_is_error`, so adding one twice returns `NX_ERR_DUPLICATE`.

**Memory.** Strings and arrays returned through out-pointers are allocated with malloc by the bridge. They must be released with the matching function: `nx_torrent_status_free_fields`, `nx_*_array_free`, `nx_metadata_free_fields`, `nx_piece_info_free_fields`, or `nx_free` for raw buffers. On the Swift side, `CStringBag` owns `strdup`'ed strings only for the duration of a call.

**Threading.**

- libtorrent owns its own network and disk threads.
- All bridge functions are thread-safe with respect to each other, except two rules: `nx_session_destroy` must not run concurrently with anything else on that session, and `nx_session_wait_for_alert` / `nx_session_pop_alerts` need a single consumer thread.
- `TorrentSession` (Swift, `@unchecked Sendable`) enforces both. Every call holds the read side of a `pthread_rwlock`, and `close()` takes the write lock before destroying the session.
- One dedicated thread (`nexus.torrent.alerts`, utility QoS) blocks in `nx_session_wait_for_alert` with a 250 ms timeout. It isn't a busy loop, and the read lock is released between waits so `close()` never waits long. It copies each alert batch into Swift values and yields them to an `AsyncStream` that `TorrentManager` consumes on its actor.

**Alerts.** The session's alert mask is error, status, storage, tracker, performance_warning, port_mapping and dht, with an alert queue size of 10,000. The bridge converts these alerts into `nx_alert`:

- metadata received, torrent finished, state changed
- save resume data (with the bencoded data) and its failure
- torrent error, file error
- tracker error, warning, reply and announce
- listen succeeded and failed
- torrent removed, deleted and delete failed
- add torrent failed, hash failed, performance warning
- DHT bootstrap, paused, resumed, checked, session stats

## Session configuration

`SessionConfig.make` maps `TorrentSettings` and runtime overrides onto `nx_session_config`.

| Setting (`TorrentSettings`) | Default | Effect |
|---|---|---|
| `listenPort` | 0 | 0 means "pick a random port between 49152 and 65000 at first start and persist it". Listens on `0.0.0.0:<port>,[::]:<port>`. |
| `enableDHT` | on | DHT. When on, it also bootstraps from `dht.libtorrent.org:25401`, `router.bittorrent.com:6881`, `router.utorrent.com:6881` and `dht.transmissionbt.com:6881`. |
| `enablePEX` | on | `ut_pex` plugin. Only read when the session is created, so a change takes effect after the next app start. |
| `enableLSD` | on | Local Service Discovery (LAN multicast) |
| `enableUPnP` | **off** | UPnP port mapping |
| `enableNATPMP` | **off** | NAT-PMP port mapping |
| `encryption` | `enabled` | `enabled`: prefer encryption, accept plaintext (`pe_enabled`, both levels). `forced`: require RC4 in and out. `disabled`: plaintext only. |
| `globalDownloadLimit` | 0 (unlimited) | session `download_rate_limit` (bytes/s) |
| `globalUploadLimit` | **1 MiB/s** | session `upload_rate_limit`, so seeding doesn't saturate the uplink |
| `maxConnections` | 300 (10–5000) | `connections_limit` |
| `maxConnectionsPerTorrent` | 80 (2–1000) | per-torrent `max_connections`, unless the torrent has its own |
| `maxUploadSlotsPerTorrent` | 8 | `max_uploads` at normal upload priority |
| `maxActiveDownloads` | 3 (1–100) | `active_downloads` |
| `maxActiveSeeds` | 3 (0–100) | `active_seeds` |
| `maxActiveTorrents` | 6 (1–200) | `active_limit` |
| `seedRatioLimit` | 1.0 | global seeding ratio (nil = no limit) |
| `seedTimeLimitMinutes` | 1440 (24 h) | global seeding time (nil = no limit) |
| `seedIndefinitely` | off | overrides both limits |
| `defaultSavePath` | empty | empty means the general default download directory |
| `anonymousMode` | off | libtorrent `anonymous_mode` |
| `askForFileSelection` | on | default for "select files after metadata" on magnets |
| `preallocateFiles` | off | **Not wired.** The toggle is saved, but nothing passes it to libtorrent. |

Fixed values:

- `user_agent "Nexus/1.0"` and peer fingerprint `-NX1000-`
- TCP and uTP enabled
- `allow_multiple_connections_per_ip` off
- plugins: `ut_metadata`, `ut_pex` (when enabled) and `smart_ban`
- LAN and loopback peers are put in libtorrent's local peer class, which is **exempt from the global rate limits** (`ignoreLimitsOnLocalNetwork = true`, libtorrent's usual behavior)

**Proxy.** Torrent traffic uses a proxy only when `downloads.proxy.applyToTorrents` is on and a host and valid port are set:

| Proxy kind | Used as |
|---|---|
| `http` or `https` | libtorrent HTTP proxy |
| `socks5` | SOCKS5 proxy |
| `system` or `none` | no proxy for torrents |

When a proxy is used, peer and tracker connections both go through it. The password comes from the Keychain.

**Live changes.** Settings changes are pushed with `TorrentManager.apply(settings:)` → `nx_session_apply_config` (except PEX). `TorrentSessionOverrides` holds non-user knobs. Production uses the defaults; tests and the smoke test use `.loopback()` or explicit overrides.

| Override | Default |
|---|---|
| stats tick | 1 s |
| stats persistence | 10 s |
| resume-data sweep | 300 s |
| piece-map persistence | 60 s |
| shutdown resume timeout | 10 s |

## Features

| Feature | Status |
|---|---|
| v1, v2 and hybrid torrents | Supported for adding (`.torrent` and magnet). `protocol_version` is recorded. |
| Magnet links | `xt=urn:btih:` (40-hex or 32-char base32) and `xt=urn:btmh:1220…` (v2). The magnet string is passed to libtorrent's `parse_magnet_uri`, which handles `dn`, `tr`, `ws`, `so` and `x.pe`. `x.pe` peers are also dialed explicitly and re-dialed after a file selection. |
| Metadata fetch | `ut_metadata`. On `metadata_received` the metadata is exported and validated with `TorrentParser`. If it fails (for example an unsafe path), the torrent is **removed from the session** and marked as an error. If it passes, the `.torrent` is stored and the files and trackers are persisted. |
| File selection | "Select files after metadata" adds the magnet with `default_dont_download`, so all files start at priority 0. Nothing downloads until files are chosen. After the choice, stale peers are cleared, known peers are re-dialed and trackers re-announced. `.torrent` files can be added with per-file priorities. |
| File priorities | Mapped to libtorrent priorities: skip = 0, low = 1, normal = 4, high = 7. |
| Trackers | HTTP, HTTPS and UDP announce URLs (handled by libtorrent). Status, messages and next-announce time are tracked. *Add trackers* creates a new tier. |
| DHT, PEX, LSD | On by default (see the table above). |
| UPnP, NAT-PMP | Off by default. |
| Encryption | Enabled, forced or disabled (MSE/PE, RC4). |
| Sequential download | Per torrent (`sequential_download` flag), at add time and later. |
| Download priority | High moves the torrent to the top of libtorrent's queue, low to the bottom; normal leaves it in place. |
| Upload priority | Sets unchoke slots (`max_uploads`): low = 2, normal = `maxUploadSlotsPerTorrent`, high = unlimited. |
| Rate limits | Global download and upload in the session settings. Per-torrent download and upload on the handle (0 = unlimited). The scheduler doesn't apply its bandwidth limit to torrents (see [DOWNLOAD_ENGINE.md](DOWNLOAD_ENGINE.md#scheduler)). |
| Connection limits | Global `connections_limit`. Per torrent: the torrent's own value, else `maxConnectionsPerTorrent`. |
| Active limits | libtorrent auto-management (`active_downloads`, `active_seeds`, `active_limit`). A manual pause clears `auto_managed`, so the queue doesn't restart the torrent. Resume sets it again. |
| Seeding policy | Enforced in Swift every stats tick (see below). |
| Recheck, re-announce, export .torrent, connect peer | Supported. Re-announce also announces to the DHT unless the torrent is private. |
| Remove | `remove(deleteFiles:)` removes the torrent from the session (optionally deleting its data), deletes the blobs and the database row, and records history. |
| Torrent creation | `TorrentCreator` (hybrid, v1-only or v2-only) exists and is used by the tests. It's **not exposed** through `TorrentEngine` or the UI. |

### Seeding policy

`SeedingPolicyEvaluator` uses qBittorrent semantics. It's evaluated for completed, running torrents on every stats tick.

- **Policy per torrent:** `useGlobal` (default), `unlimited`, `noSeeding` (pause as soon as the download completes), or `custom(ratio:minutes:)`.
- **Global limits:** `seedRatioLimit`, `seedTimeLimitMinutes`, `seedIndefinitely`.
- **Ratio:** uploaded / downloaded. When less than 1 % of the completed data was downloaded in this session (the data was mostly already on disk), the completed size is the denominator instead.
- **Seeding time:** `max(seeding_duration, finished_duration)`.
- When a limit is reached, the torrent is paused and the reason is recorded in history. If the user resumes it afterwards, that limit is no longer enforced for the torrent until its policy is changed.

### Private torrents

- Adding trackers is refused for private torrents (BEP 27). Swift checks `item.isPrivate` and the live status, and the bridge refuses it again.
- Forced re-announce skips the DHT announce for private torrents.
- libtorrent itself doesn't use DHT, PEX or LSD for torrents with the private flag. The test *"private torrent: no extra trackers, no DHT/PEX peers"* covers this.

## Validation and security

Untrusted input is validated **before** libtorrent sees it.

**`TorrentParser`** (pure Swift; BEP 3, 47 and 52):

- Input at most 10 MiB.
- Bencode limits (`BencodeDecoder`): nesting depth 64, 4,000,000 tokens, no trailing data, malformed length prefixes rejected.
- `piece length` must be a power of two between 16 KiB and `Int32.max`. The v1 `pieces` length must be a multiple of 20 and match the total size. `meta version` must be 2 when present.
- The torrent name must be one safe path component. Every file path and symlink target goes through `PathSafety.validatedComponents`, which rejects absolute paths, `..`, `.`, NUL bytes, backslash traversal and drive letters, and sanitizes each component. Pad files keep their `.pad/N` names. Hybrid torrents must have identical v1 and v2 file lists.
- Used for previews (`inspectTorrent`), before adding a `.torrent`, for magnet metadata when it arrives, and before re-adding a stored `.torrent` at restore.

**`MagnetLinkParser`:**

- Input at most 64 KiB and must start with `magnet:?`.
- Percent-encoding must be valid. Conflicting `xt` values are rejected.
- `btmh` must be `1220` + 64 hex digits.
- `tr` values that fail `TrackerURLValidator` are dropped. `ws` must be http or https.
- `so` must be valid indices or ranges (at most 100,000 entries). `x.pe` must be a valid `host:port`.
- Numbered keys (`xt.1`, `tr.2`) are accepted.

**`TrackerURLValidator`:** http, https or udp only, a host is required, at most 2048 characters, no whitespace or control characters, valid port, and udp needs an explicit port.

**Save path:** must be an absolute, writable directory (`PathSafety.validateDestinationDirectory`).

**Blob files:** named only by validated lowercase hex hashes (40 or 64 characters), so a hash can't escape `Torrents/`.

**Logging:** tracker hosts are logged, but not announce paths, because private-tracker passkeys are often in the path. Messages use `privacy: .private`.

## Persistence and resume data

See [DATABASE.md](DATABASE.md) for the tables (`torrents`, `torrent_files`, `torrent_trackers`, `torrent_peers`, `torrent_piece_states`, `torrent_resume_data`).

| What | When |
|---|---|
| `<infohash>.torrent` | when a .torrent is added, or when magnet metadata passes validation |
| `<infohash>.resume` (fast-resume) | after every `save_resume_data` alert. Requests are made after add, metadata, pause, completion and file-priority changes, every 300 s for torrents with `need_save_resume`, and at shutdown. |
| `session.state` (DHT routing table) | at shutdown; loaded at start (a corrupt file starts a fresh session) |
| Stats columns | every 10 s for changed torrents (one transaction), and for all torrents at shutdown |
| Piece map and peers | every 60 s while downloading, and on completion |

Blob files are written atomically (temporary file + rename) with mode `0600`.

## Restart recovery

`TorrentManager.start()` creates the session, starts the alert pump and restores every stored torrent (`restoreTorrents`). For each torrent it tries, in order:

1. **Resume data** (`nx_add_resume_data`). Verified pieces are not downloaded again.
2. The stored **`.torrent`** (if it passes `TorrentParser`), with the save path and the persisted file priorities. libtorrent rechecks existing files.
3. The **magnet link** (stored, or rebuilt from the info-hashes).

The paused or running state is preserved, and per-torrent limits, connection caps, upload slots and the sequential flag are applied again. A torrent that can't be restored is marked `error` with "Could not restore: …".

`shutdown()` takes a final stats snapshot, persists all stats, requests resume data for every torrent and waits until all alerts have arrived or `shutdownResumeTimeout` (10 s) passes. It then saves the session state and destroys the session off the actor. If the timeout fires, the torrents without fresh resume data are logged and restart from their previous resume file.

## External connections

With the defaults, starting the app starts a libtorrent session. It listens on all interfaces on the chosen port, and because DHT is on it bootstraps from the public routers listed above even if there are no torrents. Tracker, peer and LSD traffic happens only for torrents the user added. UPnP and NAT-PMP don't run unless the user turns them on. Turn DHT and LSD off in Settings → BitTorrent if this isn't wanted.

## Tests

`Tests/NexusTorrentTests` has 26 tests. They never use the public network:

- **Loopback sessions.** `TestSwarm` builds one complete `TorrentManager` per node, each with its own temporary data root and in-memory repositories, using `TorrentSessionOverrides.loopback()`: `127.0.0.1:0`, DHT, LSD, UPnP and NAT-PMP off, several connections per IP allowed, TCP only, 1 s reconnect delay. Test torrents are created with `TorrentCreator` from deterministic data.
- **Tracker.** `LocalTracker` (`Sources/NexusTestSupport/LocalTracker.swift`) is a minimal HTTP tracker on `127.0.0.1` with `/announce` (compact peers, never including the requester) and `/scrape`.

| Suite | Covers |
|---|---|
| `TorrentParser` | agreement with libtorrent on created torrents, `../../etc/passwd` and absolute paths rejected (also by `TorrentManager` before libtorrent), deep nesting, malformed lengths, piece-size validation, pad and symlink flags |
| `MagnetLinkParser` | hex and base32 btih, btmh v2 and hybrid, numbered keys, invalid input, tracker URL validation |
| `Local swarm (loopback)` | single-file and multi-file transfers that are byte-identical, recheck detecting a corrupted piece, duplicate add rejected, removal with file deletion |
| `Magnet metadata retrieval` | select files after metadata (nothing downloads until chosen, then only the chosen file), `x.pe` peers contacted automatically |
| `Pause, resume and restart recovery` | a partial download survives an engine restart through resume data and completes |
| `Seeding policy and rate limits` | a finished leecher seeds to a third peer and stops at its ratio limit, `noSeeding`, a 256 KiB/s per-torrent limit enforced on loopback (with local-network exemption turned off), policy evaluation |
| `Tracker announces` | peers discover each other through `LocalTracker` only; private torrents refuse extra trackers and get no DHT or PEX peers |

Run them with `swift test --filter NexusTorrentTests`. UDP trackers, DHT, UPnP and NAT-PMP aren't exercised by the tests, because they would need the network.
