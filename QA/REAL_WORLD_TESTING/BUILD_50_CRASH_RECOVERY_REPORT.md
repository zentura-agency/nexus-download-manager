# Build 50 crash recovery report

Method: `kill -9` of the NexusDownloadManager process only (PID checked first). Nothing else was stopped.

| Test | Result | Evidence |
|---|---|---|
| Crash with 8 large direct downloads in progress (4 running, 4 queued; 44–73 MB each) | PASS | after relaunch states restored (4 downloading, 4 queued); bytes kept; `PRAGMA integrity_check` ok; 8 `.nexuspart` files intact; all 8 finished; **8/8 SHA-256 equal** to the reference |
| Restart with active downloads (normal quit, several times; reinstall builds 53–65) | PASS | auto-resume every time; no corruption |
| Lowered limit while running (B30) | PASS | requeued downloads kept progress, finished intact (test + live) |
| Network disconnection | NOT TESTED live (automated: reachability tests) |
| Server connection reset (flaky server) | PASS (Build 36/37 live, engine tests) |
| Expired URL | PASS (Build 37 live) |
| Server refusing Range | PASS (Build 36 live: noranges file identical) |
| Invalid Content-Length | PASS (B22 fix, Build 37 live) |
| Browser restart | NOT TESTED this build |
