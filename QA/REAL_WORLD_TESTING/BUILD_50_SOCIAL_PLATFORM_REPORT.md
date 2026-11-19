# Build 50 social platform report

Chrome 157, the user's existing signed-in sessions. Nothing private was downloaded. Screenshots showing personal information were deleted.

| Platform | Detected | Downloadable | Download tested | Notes |
|---|---|---|---|---|
| X (NASA post 2123435938848067841) | PASS: standard HLS (`video.twimg.com/…/pl/…m3u8`), 720p/360p/270p | yes | PASS: 270p, 664,946 bytes, H.264 + AAC, 36 s, quarantined | found B36 (name at 255-byte limit → failed), U10 (whole post as file name), U12 (stream pieces listed as videos) |
| Facebook (public Reel) | player found | **no** | N/A | MediaSource player; no file or standard stream exposed (0 items); message improved (U11) |
| Instagram (NASA reel) | player found | **no** | N/A | same as Facebook |
| Reddit (Build 37: real post) | PASS | yes | PASS (Build 37) | Build 50 live re-check BLOCKED by DNS (redditstatic.com) |
