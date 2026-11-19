# Final minimum window size report

**Declared:** main window `minWidth 900, minHeight 560` (NexusMainScenes.swift:22), default 1240×780. Macos rounds the measured minimum to **900 × 612** (toolbar and title bar included). Settings window: fixed 620 × 560.

| Screen at 900 × 612 | Before | After | Status |
|---|---|---|---|
| All Downloads list | **FAIL**: sideways scroller; Category and Date Added cut off (columns needed about 776 pt of 670 pt) | **W3**: column widths now follow the available width, between each column's minimum and its preferred width; all 8 columns visible, Date shortened with "…" | PASS (live) |
| Torrents list | columns needed 790 pt (code audit) | **W1**: minimums lowered | PASS (empty state seen live; columns fixed in code) |
| Dashboard | 3 cards per row, scrolls vertically | — | PASS (live) |
| Statistics | 2 columns instead of 3 (code audit) | **W2**: same grid as the Dashboard | Fixed (not seen live) |
| Scheduler | queue and schedule panes fit | — | PASS (live, earlier screenshot) |
| Details panel open at 900 pt | list gets about 330 pt | widths shrink to their minimums; the Name column takes the rest | PARTIAL: below about 670 pt a scroller remains (a design limit, not hidden) |
| Resize small → large | columns grow back to preferred widths | — | PASS (live) |
| Settings window | fixed size | — | PASS |
| Sheets taller than 560 pt (Add Torrent, batch) | the auditor's reviewer refuted this: sheets are separate windows and are not clipped | — | N/A |

Regression tests: `MinimumWindowListTests` (fits at 670 pt; widths stay between minimum and preferred at 670–1400 pt). The window was set back to 1240 × 780.
