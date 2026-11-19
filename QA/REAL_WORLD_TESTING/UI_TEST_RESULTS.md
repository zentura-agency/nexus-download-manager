# UI test results

Date: 2026-11-19. Installed build 35. The theme was switched with Nexus's own Settings → General → Theme control and restored to "System" afterwards.

| Screen / element | Dark | Light | Notes |
|---|---|---|---|
| Main window: sidebar, counts, categories | PASSED | PASSED | readable, correct counts |
| All Downloads / Downloading / Paused lists | PASSED | PASSED | the list scrolls sideways slightly and the last column clips ("Documents"): **U1, Low, open** |
| Dashboard (stats, network chart, recent activity) | PASSED | NOT TESTED | |
| Settings → General | PASSED | PASSED | theme applies live |
| Download File Info pop-up | PASSED | NOT TESTED | on top of full-screen Chrome and Brave (B1) |
| Download Media pop-up | PASSED, with defects | NOT TESTED | B4 (scroller; fixed widths in build 34, not re-checked), B15 (number formatting; fixed in final build) |
| Batch Download pop-up | PASSED | NOT TESTED | B16: partial-failure banner fixed in the final build |
| Failed state (500, 503) | PASSED | PASSED | red "Failed" with the HTTP reason in the database |
| Toolbar pause / resume | PASSED | NOT TESTED | |
| Extension popup (Chrome, Brave, Safari) | PASSED | NOT TESTED | B2 and B11 fixed |
| Keyboard navigation / accessibility audit | NOT TESTED | NOT TESTED | |
