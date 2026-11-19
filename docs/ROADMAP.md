# Roadmap and known limitations

## Known limitations in 1.0.0

| Area | Limitation | Why | Workaround or plan |
|---|---|---|---|
| Distribution | Builds made on this machine are ad-hoc signed and not notarized. | No Apple Developer ID certificate or notary credentials were available. | One-time "Open" in Finder (see INSTALLATION.md). Set `NEXUS_SIGN_IDENTITY` and `NEXUS_NOTARY_PROFILE` and rerun `scripts/build-release.sh` to produce a notarized DMG. |
| Distribution | Ad-hoc builds relax library validation (`disable-library-validation`). | Hardened Runtime rejects ad-hoc-signed embedded frameworks (Sparkle). | Developer ID builds don't add the exception. |
| Architectures | arm64 only, no Universal binary. | SwiftPM can't build multi-architecture products without Xcode's build system. | Build on a machine with Xcode, or build x86_64 vendor libraries and `lipo` the products. |
| Background downloads | Transfers run while the app runs (including from the menu bar with no window). Quitting pauses them; they resume at the next launch. | No privileged helper or launchd daemon, by design (ADR-8). | Enable "Launch at login" and "Keep running in menu bar". |
| Chrome | The extension is loaded unpacked (Developer mode). | Not published to the Chrome Web Store. | Publish, keeping the fixed extension key so the ID stays the same. |
| Firefox | Loaded as a temporary add-on, which is removed when Firefox restarts. | Release Firefox only installs Mozilla-signed add-ons. | Sign through addons.mozilla.org (AMO), self-distributed is fine. |
| Safari | Can't take over Safari's own downloads. Unsigned builds need **Allow Unsigned Extensions**. | Safari has no download-interception API. Safari requires signed extensions. | Use the context menu or toolbar popup. Ship with a Developer ID. |
| Media | AES-128 "clear key" HLS is refused along with real DRM. Live streams aren't supported. | Policy: never bypass any encryption or protection. Live playlists have no end. | None planned for encryption. Live recording could be added later. |
| FTP | One connection per file. No FTPS. | Kept minimal (ADR-6). | Add segmented FTP via parallel `REST` sessions and explicit TLS. |
| UI testing | No XCUITest automation. | Requires Xcode. | Views are render-tested in light and dark with `NSHostingView`, the bundle is launch-tested, and view models are unit-tested. Add XCUITest when Xcode is available. |
| Browser testing | Extensions are tested with Node unit tests, and the native messaging path end to end through the real host binary. They haven't been run inside live Chrome, Firefox or Safari in CI. | No browser automation in the build environment (Firefox isn't installed). | Manual checklist in BROWSER_INTEGRATION.md. |

## Next steps

1. Developer ID signing and notarization in CI, with a published Sparkle appcast.
2. Chrome Web Store and AMO listings for the extensions.
3. "Create torrent" UI (the C bridge already exposes `nx_create_torrent`).
4. Segmented FTP and FTPS.
5. Optional launchd agent so downloads continue after quitting.
6. RSS feeds for torrents and per-site download rules.
7. Localization (strings are already centralized in the views).
