# Browser compatibility matrix (Build 37)

Real profiles on this Mac. Build 37 changes were re-checked live in **Chrome** only. Brave, Firefox and Safari run the same shared extension code, and their last live results are from builds 30–35.

| Capability | Chrome 157 | Brave 158 | Firefox 160 | Safari 27.2 |
|---|---|---|---|---|
| Connected to Nexus | PASS (b45) | PASS (b35) | PASS (b35) | PASS (b30) |
| Automatic capture of downloads | PASS | PASS | PASS | N/A (no API) |
| No duplicate / no stale Save As (B7) | PASS (b35, two files) | PASS | PASS | PASS |
| Context menu | PASS | NOT TESTED | NOT TESTED | PASS |
| In-page button on load, drag, × (B19) | PASS (b40) | NOT TESTED | NOT TESTED | NOT TESTED |
| Plain-language list and one entry per video (B18/B20) | PASS (b41) | NOT TESTED | NOT TESTED | NOT TESTED |
| HLS and DASH detection | PASS | PASS | PASS | only by URL extension (Resource Timing) |
| Page-title file names (B17) | PASS (b42) | NOT TESTED | NOT TESTED | NOT TESTED |
| Survives browser restart | PASS | PASS | FAIL (temporary add-on: needs Mozilla signing) | FAIL (unsigned: needs Developer ID) |

Changes to browser settings: Chrome's "Ask where to save" was turned on only for the B7 test and restored to off. Nothing else was changed.
