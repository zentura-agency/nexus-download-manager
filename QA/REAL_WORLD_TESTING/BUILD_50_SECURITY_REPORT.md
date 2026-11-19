# Build 50 security report

| Area | Result |
|---|---|
| Recent Activity removal cannot remove downloads | PASS: separate repository call (`delete(ids:)` on download_history only); live counts unchanged; test |
| Hidden selection (B28) | FIXED: list commands act only on the visible list; multi-remove is confirmed; files were never deleted |
| Filenames from titles | `sanitizeTitle` flattens `/ \ :`, strips control/bidi characters, caps 255 bytes; partial names fit (B36) |
| Title reading in pages | reads text and meta tags only; never paths |
| Database | integrity ok after crashes and reinstalls; no migration added; local only |
| Native helper | signed (checked on the release bundle) |
| Logs | no cookies or tokens in Nexus logs; privacy-sensitive screenshots deleted |
| Settings changed for testing | all restored (folder, limits, speed limit, theme); Chrome/Brave/Firefox/Safari settings unchanged in this build |
