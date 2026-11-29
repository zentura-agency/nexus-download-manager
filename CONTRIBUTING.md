# Contributing to Nexus Download Manager

Thank you for helping. Bug reports, ideas and pull requests are all welcome.

## Reporting a bug or asking for a feature

Open an [issue](https://github.com/zentura-agency/nexus-download-manager/issues/new/choose) and pick a template. For a bug, include:

- your macOS version and Mac model;
- the Nexus version, from the app menu → About;
- the steps to reproduce, what you expected, and what happened;
- logs if you have them: Console.app, subsystem `com.nexusdm.NexusDownloadManager`. Remove anything private first.

**Security problems** go to the maintainers privately, not into issues. See [SECURITY.md](SECURITY.md).

## How changes get in

Every change, including the maintainers' own, goes through a pull request into `main`.

- **Branch protection:** `main` can't be pushed to directly.
- **Review:** each pull request needs approval from a code owner (see `.github/CODEOWNERS`).
- **CI:** the checks must pass before merging.
- **Workflow:**
  1. Fork the repository, or create a branch if you have access.
  2. Make the change in small, focused commits.
  3. Run the tests (below).
  4. Open a pull request and fill in the template.
  5. The maintainers review it, may ask for changes, and merge it when it's ready.

## Setting up

You need Xcode 26 or its Command Line Tools (Swift 6.3 or later) and Homebrew. CI builds with Xcode 26.6 (Swift 6.3); releases are built with Swift 6.4.

```bash
brew install cmake ninja boost node
scripts/build-vendor.sh                  # once: static OpenSSL + libtorrent
swift build
```

Xcode isn't required. The project layout is described in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Tests

Run these before opening a pull request:

```bash
swift test                               # all Swift suites (about 3 minutes)
node --test BrowserExtensions/tests/     # browser extension tests
BrowserExtensions/build-extensions.sh --check
scripts/tests/install-latest/run.sh      # only if you changed scripts/install-latest.sh
```

- New behaviour needs a test.
- A bug fix needs a test that fails without the fix.
- Never weaken an existing test to make a change pass. If an expectation really must change, explain why in the pull request.
- Tests that use the real video sites are off by default: `NEXUS_LIVE_TESTS=1 swift test --filter LiveSiteTests`. They work in a throwaway folder.

## Rules that protect users

Pull requests that break any of these won't be merged:

- **No DRM circumvention:** DRM-protected or encrypted media is never downloaded.
- **No bypassing access controls:** no logins, paywalls or private content, unless the user explicitly uses their own session.
- **Cookies and sessions:** they stay on the user's Mac. They are never logged, never sent anywhere but the site they belong to, never put on a command line, and never taken from private windows.
- **Tools must be verified:** downloaded tools (yt-dlp, Deno, ffmpeg) are verified against published checksums before use. Verification may never be skipped or weakened.
- **No telemetry or tracking.** New network connections must be listed in `docs/SECURITY.md` and in Settings → Privacy.
- **Downloads are never executed** by Nexus.

## Style

- Swift 6 with strict concurrency, following the existing code. Keep comments short: say why, not what.
- User-facing text is plain, friendly English without jargon.
- Keep each pull request to one topic. Don't reformat unrelated code.
- Update the docs and `CHANGELOG.md` (under *Unreleased*) when behaviour changes.

## Releases

Maintainers publish releases. See [docs/BUILD_AND_RELEASE.md](docs/BUILD_AND_RELEASE.md).

## Code of conduct

Be kind and constructive. See [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
