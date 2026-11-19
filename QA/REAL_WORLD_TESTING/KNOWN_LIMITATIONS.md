# Known limitations (Build 37)

1. **YouTube video cannot be downloaded.** YouTube sends only a signed, IP-bound proprietary stream (`vnd.yt-ump`). Nexus does not work around it and says so on YouTube pages.
2. **DRM and encrypted streams are refused**, never decrypted.
3. **Live HLS is refused**, as it has no end.
4. **Safari:** there is no network observation, so streams are found only when their URL ends in `.m3u8` or `.mpd`, or a `<video>` element exposes a file. Unsigned extensions are switched off whenever Safari quits.
5. **Firefox:** the developer-loaded add-on is removed on restart; a permanent install needs AMO signing.
6. **Not notarized:** the app is ad-hoc signed, so other Macs block it until it is Developer ID signed and notarized.
7. **Retry-After** is honored for transfers but not for the very first size check (plain backoff there).
8. **Two concurrency limits (U2):** Settings → "Simultaneous downloads" and each queue's "at a time" both apply; the lower one wins and the Settings screen doesn't explain this.
9. **Untested:** Vimeo, Dailymotion, Twitch, Reddit, X, Facebook, Instagram; Brave, Firefox and Safari on the Build 37 detection and labels; light-mode pop-ups; keyboard and VoiceOver.
