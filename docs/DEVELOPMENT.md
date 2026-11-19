# Development

## Requirements

- An Apple silicon Mac with macOS 14 or newer.
- Swift 6 toolchain: Xcode 16+ **or** the Command Line Tools (`xcode-select --install`). Xcode isn't required.
- Homebrew packages for the one-time vendor build: `brew install cmake ninja boost`.
- Node.js 20+ (optional, only for the browser-extension tests).

## First build

```bash
scripts/build-vendor.sh          # ~2–5 min once: static OpenSSL + libtorrent into Vendor/libtorrent
swift build                      # debug build of all targets
swift test                       # all Swift test suites
node --test BrowserExtensions/tests/
```

Run the app from the command line (debug, without a bundle):

```bash
NEXUS_DATA_DIR=/tmp/nexus-dev swift run NexusDownloadManager
```

`NEXUS_DATA_DIR` keeps development data out of your real `~/Library/Application Support/NexusDownloadManager`. Some features need a real app bundle: notifications, the URL scheme, document types, the Safari extension and launch at login. For those, build one:

```bash
scripts/build-app.sh && open dist/build/NexusDownloadManager.app
```

## Repository layout

```
Package.swift                SwiftPM manifest (all targets)
Sources/
  NexusCore/                 domain models, protocols, validation, algorithms
  NexusPersistence/          GRDB/SQLite schema, migrations, repositories
  NexusNetworking/           HTTPClient, range probing, FTP, Keychain, reachability, proxy
  NexusFileSystem/           sparse writer, locations, hashing, ZIP extraction
  NexusDownloadEngine/       DownloadManager, coordinators, queues, scheduler
  CLibtorrentBridge/         C ABI over libtorrent (C++17)
  NexusTorrent/              TorrentManager, parsers, resume, seeding policies
  NexusMedia/                HLS/DASH parsing and download, AVFoundation muxing
  NexusBrowserBridge/        native messaging, IPC server/client, policy, installers
  NexusUI/                   SwiftUI app UI
  NexusDownloadManager/      executable: composition root and lifecycle
  NexusNativeHost/           executable: browser native-messaging host
  NexusBench/                executable: benchmarks
  NexusTestSupport/          local HTTP server and tracker for tests
Tests/                       Swift Testing suites per module
BrowserExtensions/           Chrome, Firefox and Safari extensions (plain JS)
Resources/                   Info.plist template, entitlements
scripts/                     vendor, app, release and verification scripts
docs/                        documentation
```

## Conventions

- Swift 6 language mode with complete concurrency checking. `ExistentialAny` is enabled, so write `any Protocol`.
- No force unwraps, `try!` or `fatalError` in production code. Throw `NexusError`.
- Mutable shared state lives in actors. Concurrency is always bounded.
- Log with `NexusLog.<category>`. Never log credentials or cookies, and redact URLs with `URLValidator.redacted`.
- Every status change of a download goes through `DownloadStateMachine.validate`.
- Untrusted names and paths go through `FilenameSanitizer` and `PathSafety`.
- Tests use Swift Testing (`import Testing`) and loopback-only servers from `NexusTestSupport`. They never touch the network, the real data folder or real browser profiles.

## Useful commands

```bash
swift test --filter NexusDownloadEngineTests       # one suite
swift run -c release nexus-bench --size 256 --connections 1,4,8,16
swift run -c release nexus-bench --mode db          # database write benchmark
log stream --predicate 'subsystem == "com.nexusdm.NexusDownloadManager"' --level debug
```

Known toolchain glitch: if an incremental build reports `plugin for module 'TestingMacros' not found`, delete `.build/arm64-apple-macosx/debug/<Target>Tests.build` and rebuild.
