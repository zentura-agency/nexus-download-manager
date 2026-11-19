# Build 50 browser regression report

| Check | Chrome 157 | Brave 158 | Firefox 160.0.1 | Safari 27.2 |
|---|---|---|---|---|
| Extension loaded, connected | PASS | PASS | PASS (temporary add-on still loaded) | BLOCKED: extension hidden after Safari quit (unsigned) |
| Button on page load (B19/B31) | PASS | PASS | PASS | NOT TESTED |
| Post-title file name (U6) | PASS | NOT TESTED | PASS | NOT TESTED |
| Captured download, SHA-256, no browser copy | PASS (data.7z, archive.zip earlier) | PASS (document.docx) | PASS (data.rar) | NOT TESTED |
| B7 no Save As | PASS (Build 37) | PASS (with "Ask where to save" on) | N/A | N/A |
| HLS / DASH | PASS | PASS (Build 37) | PASS (Build 37) | by URL only (limitation) |
| Survives browser restart | PASS | PASS | FAIL (needs Mozilla signing) | FAIL (needs Developer ID) |

Safari: re-enabling needs the user's authentication for "Allow unsigned extensions" each time Safari restarts; not repeated.
