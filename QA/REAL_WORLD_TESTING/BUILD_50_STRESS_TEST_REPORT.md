# Build 50 stress test report

15 × 100.7 MB (`large-96MB.bin`, reference SHA-256 `113cc431…a6d1`) from the local server, all started together, global speed limit 850 KB/s, Settings and Main Queue at 15.

| | |
|---|---|
| Started / finished | 00:51:30 → 01:20:29 (29 min), all 15 completed |
| Integrity | **15/15 SHA-256 equal**; 15 distinct names, no duplicates; no leftover `.nexuspart`; `PRAGMA integrity_check` ok |
| Monitoring | 56 samples (every 30 s), 00:51–01:20 |
| CPU | average 17.7 %, max 41.3 % |
| Memory (RSS) | 156–491 MB; 326 MB idle afterwards |
| Open files | 144–183, back down at the end (no leak) |
| Threads | max 17 |
| Disk writes | ≈ 1.5 GB written by downloads (system counter) |
| Fairness | **FAIL → fixed (B35)**: at first the earliest downloads got 106–118 KB/s while later ones got 26–27 KB/s; fixed in build 63+ (test fails on old code, passes on new); this run started before the fix |
| Mac stayed awake | PASS (B26) |
