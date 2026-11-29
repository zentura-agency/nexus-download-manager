# Final minimum window layout report

Date: 2026-11-20. Builds 74–76 (QA installs) and release build 77. macOS Dark, Nexus theme System.

Statuses used in this report:
- **Fixed and verified:** a bug was found, fixed, and then checked live.
- **Tested and passed:** checked live; no change was needed.
- **Partially resolved**
- **Not tested**
- **Blocked**

## Summary
At 900 × 612, with the Details panel open, the download list showed only the Name column. Size, Progress and Status were pushed off to the right behind a sideways scroller. At 900 × 612 with the panel closed, a 12 pt sideways scroller remained, even though the earlier W3 fix had claimed a fit. At 1440 × 880, Name stayed about 115 pt wide with about 320 pt empty beside it, so names were cut short for no reason.

All three are now fixed and verified live at 900 × 612, 1240 × 780 (default) and 1440 × 880, each with the Details panel open and closed.

## Root causes
1. **The width calculation ignored the table's own padding.** It reserved 16 pt for the vertical scroller but nothing for the table's padding on each side. The live overflow was 12 pt; the total non-column width measures about 28–31 pt.
2. **Only four columns could hide.** The list could hide Date Added, Category, ETA and Speed. With the Details panel open in the minimum window the list is about 330 pt wide. Name, Size, Progress and Status together need about 396 pt, so the table scrolled sideways.
3. **Name only had a minimum width.** The table did not reliably give spare width to Name after a resize. It kept whatever width Name had before.

## Fix (`Sources/NexusUI/Views/Downloads/DownloadsScreen.swift`, commit `448f107`)
- **Table padding:** 36 pt is now reserved for the scroller and the table padding (`listChrome`), measured live plus a few points of slack.
- **Minimum widths:** Speed is 50 pt, Category 54 pt and Date Added 58 pt. All eight columns still fit the minimum window: 662 of 670 pt.
- **Hiding order:** columns now hide in this order when they don't fit: Date Added, Category, ETA, Speed, Size, Status. Name and Progress always stay.
- **Name width:** Name gets an exact width, which is whatever the other columns leave (`nameWidth`). It also grows towards a 220 pt ideal together with the other columns, so it isn't stuck at its minimum while the others are at full width.
- **Tests:** these are in `Tests/NexusUITests/DownloadPromptTests.swift`:
  - `MinimumWindowListTests` checks all columns at 900 pt and that the list always fits.
  - `nameTakesTheRestWithoutOverflow` covers 250, 330, 670, 1010, 1210 and 1800 pt. It checks for no overflow and no unused width, and that Name is wider than 300 pt at 1210 and wider than 150 pt at 855.
  - `DetailsPanelLayoutTests` checks the 330 pt case: Progress and Status shown, Size hidden. It also checks that at 250 pt only Name and Progress remain.
  - The existing expectations were made stricter, not looser. The fit checks now include the real padding.

## Live results (download list, 52–53 downloads)
For each case, a sideways scroll gesture was sent to the list. "No sideways scroll" means the list did not move and no horizontal scroll bar appeared.

| Window | Details panel | Columns shown | Sideways scroll | Name width | Status |
|---|---|---|---|---|---|
| 900 × 612 | closed | all 8 | none | about 115 pt | Fixed and verified (was a 12 pt scroller) |
| 900 × 612 | open (list about 330 pt) | Name, Progress | none | rest of the list | Fixed and verified (was Name only, others off-screen). Status is in the Details panel; failed rows keep a red progress bar. |
| 1240 × 780 | closed | all 8 | none | about 225 pt | Tested and passed |
| 1240 × 780 | open | all 8 (narrower) | none | about 115 pt | Tested and passed |
| 1440 × 880 | closed | all 8 at ideal width | none | rest of the list (about 420 pt) | Fixed and verified (was about 115 pt with about 320 pt empty) |
| 1440 × 880 | open | all 8 | none | about 180 pt | Fixed and verified (was 100 pt minimum) |

## Other screens at 900 × 612
| Screen | Result | Status |
|---|---|---|
| Dashboard (cards, Network Activity) | fits, no clipping | Tested and passed |
| Recent Activity (Dashboard) | list scrolls inside its own frame; Clear All visible | Tested and passed |
| All Downloads | see table above | Fixed and verified |
| Details panel | opens and closes with ⌘I and the toolbar button; content scrolls | Tested and passed |
| All Torrents (empty state) | fits | Tested and passed |
| Scheduler (queues, queue contents, schedules) | fits; three panes readable | Tested and passed |
| Statistics | cards and chart fit | Tested and passed |
| Browser Integration | fits | Tested and passed |
| Settings | separate fixed-size window (620 × 640); not affected by the main window size | Tested and passed |

## Not tested
- **Torrent list with torrents in it.** No torrents exist in this library. The column fix from the previous round (W1) is unchanged.
- **Sizes between the three tested ones.** Covered by the unit tests over the 250–1800 pt range.

## Restored
The main window is back to 1240 × 780 at its usual position.
