# Final light mode report

Date: 2026-11-20. Build 75 (QA install) and release build 77. The theme was switched with Nexus's own setting (Settings → General → Theme), not the macOS appearance, which stayed Dark throughout. The Nexus theme was restored to **System** at the end and is saved as `"theme":"system"`.

Statuses used in this report:
- **Fixed and verified**
- **Tested and passed**
- **Partially resolved**
- **Not tested**
- **Blocked**

Contrast was measured on live 2× (Retina) screen captures with a small WCAG 2.x calculator. It takes the most common colour as the background and the pixel with the highest contrast against it as the text colour. Anti-aliasing means thin small text never reaches its full colour, so **measured ratios run 10–20 % below the colour's true ratio**. Plain labels, for example, measure 12.4:1, against 14:1 for their true colour. Both values are given where they differ.

## Add URL dialog (⌘N)
| Check | Light | Dark | Status |
|---|---|---|---|
| Background, sections, borders | white form rows on light gray; separators visible | dark form rows; separators visible | Tested and passed |
| Labels (URL, File name, Save to…) | 12.4:1 measured | 11.0:1 measured | Tested and passed |
| Save-to path, MIME type, hints | **was 3.09:1 measured** (system 50 % gray); now #666666 = 5.5:1 true, 4.2:1 measured | #9E9E9E = 6.3:1 measured | **Fixed and verified** (L3) |
| Error message ("Invalid URL: invalid host") | #C9271B = 5.4:1 true, 4.49:1 measured | 6.4:1 measured | Tested and passed (true colour meets AA; covered by `DesignSystemTests`) |
| Placeholders ("https://example.com/file.zip", "Automatic", "Optional") | 1.6:1 measured | 2.6:1 measured | **Partially resolved**: macOS system placeholder colour, see below |
| Buttons: Cancel, Choose…, Probe, Download | 12.7:1 (Cancel); Download is white on accent blue | readable | Tested and passed |
| Disabled Probe and Download (empty or invalid URL) | dimmed, 1.6:1 | dimmed | Tested and passed (WCAG exempts inactive controls) |
| Focus ring and text cursor | blue ring and cursor in the URL field | same | Tested and passed |
| Switching theme while the dialog is open | Dark → Light → Dark → System, all applied live without closing the dialog | | Tested and passed |
| Invalid URL | red message under the field; Download stays disabled | same | Tested and passed |
| Valid URL | `http://127.0.0.1:8766/files/table.csv`: Probe and Download enabled, category detected (Documents). Download saved `~/Downloads/Documents/table.csv`; SHA-256 equal to the original | | Tested and passed |
| Cancel creates nothing | Cancel button (Light, invalid URL typed): downloads 52 → 52, activity 169 → 169. Escape (Dark): 53 → 53, 172 → 172 | | Tested and passed |

### Placeholders (partially resolved)
macOS draws text-field placeholders in its own placeholder colour. I tried restyling them; SwiftUI on macOS ignores styling on a text field's prompt, so I reverted the change. Every field also has a visible label beside it ("URL", "File name", "Speed limit", …), so the placeholder is an example, not the only information. Meeting 4.5:1 for placeholders would need replacing these SwiftUI fields with AppKit text fields. That was not done in this round.

## Other dialogs checked (Light)
| Dialog | Result | Status |
|---|---|---|
| Batch Download (⌘B) | text, lists, labels and buttons readable; "0 invalid lines" uses the new hint colour; Cancel created nothing | Tested and passed |
| Add Torrent / magnet (⇧⌘M) | readable; empty-state text, Save-to path and toggles visible; Cancel created nothing | Tested and passed |
| Browser download pop-up | already covered in the previous round (L1/L2) | Tested and passed (earlier round) |
| Category editor, Schedule editor, Rename, Trackers | use the same hint colour (code change applies to all sheets); not opened live in Light this round | Not tested (live) |

## Fix (commit `3015b7a`)
- **New colour token** `Palette.dialogSecondaryText` in `Sources/NexusUI/DesignSystem/DesignTokens.swift`: #666666 in Light, #9E9E9E in Dark.
- **True contrast:** at least 4.7:1 on every window and control background:
  - Light: #FFFFFF, #FBFBFB, #F5F5F5, #ECECEC.
  - Dark: #1E1E1E, #282828, #2A2A2A, #323232.
- **Where it's used:** secondary text in all sheets (21 places), for paths, hints, notes, sizes and hashes.
- **Not used in selectable list rows.** There the system colour must stay, because it turns white on the selection highlight.
- **Test:** `DesignSystemTests.dialogSecondaryText` checks the contrast against all eight backgrounds and checks that the colour resolves correctly per appearance.

## Blocked
- **Safari extension popup in Light.** Safari's unsigned extension is switched off after quitting; see `FINAL_SAFARI_EXTENSION_REPORT.md`. Safari signing was excluded from this round.
