# Final light mode pop-ups report

**Method:** Nexus theme set to Light in Settings (and back). For browser UI, macOS was switched to Light for about 2 minutes **with the user's permission**, then back to Dark (confirmed: `AppleInterfaceStyle = Dark`). Nexus theme restored to System.

| Element | Status | Notes |
|---|---|---|
| Download Details panel | PASS | |
| Download row right-click menu | PASS | disabled items clearly greyed out |
| Batch pop-up ("Download Several Links") | PASS | |
| Quality window ("Download Video") | PASS | B15/U9: plain numbers, no cut-off text |
| Clear All confirmation | PASS | the red destructive button is readable |
| Settings → General | PASS | |
| Chrome extension popup + in-page button | PASS | |
| Brave extension popup + in-page button | PASS | |
| Live switch Light → Dark → Light → System | PASS | applied immediately in every window |
| Status text on a **selected** row | FAIL → fixed (**L1**) | "Downloading" and its progress were near-invisible on the blue selection; they now use the system's selected-text colour |
| Extension popup success and error text | FAIL → fixed (**L2**) | green #16a34a was 3.8:1 on the message background → #166534 (6.3:1); red → #b91c1c (5.7:1); automated contrast test |
| Error / warning banners, folder picker | PASS (Build 50) | |
| Safari extension UI | BLOCKED | the extension isn't loaded (see Safari report) |
| Add URL dialog (⌘N) | NOT TESTED | shares the Download File form, which passed |
