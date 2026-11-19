# Final keyboard navigation report

**Environment:** Build 70 (1.0.0), commits 43bdee6…f9f97ad; macOS 27.2.1, Apple silicon; 2026-11-20. macOS "Keyboard navigation" (Full Keyboard Access) is **off** (the default; `AppleKeyboardUIMode` = 0). With it off, macOS moves Tab only between lists and text fields, and buttons are reached through their keyboard shortcuts. This is standard macOS behaviour, not a Nexus defect.

## Bugs found and fixed
| ID | Defect | Fix | Verified |
|---|---|---|---|
| K1 | Recent Activity rows could only be used with the mouse | Made into a real List: arrows, ⇧/⌘ selection, Delete removes, Escape clears | Live: ↓ and ⇧↓ selected 2 rows ("Remove Selected (2)"); Escape cleared; ↑ then Delete removed exactly the top entry (activity 161 → 160, downloads 49 → 49) |
| K2 | Rename and Delete Queue were only in a right-click menu | Return opens "Edit Queue"; Delete asks first and never deletes the default queue | Live: Delete on the default queue did nothing; Return opened Edit Queue with the name selected; Escape discarded the typed "XYZ" |
| K3 | A schedule's trash button deleted it immediately | Delete key and trash button both ask first | Code + build; no schedules exist to test live |
| **K4** | **Download pop-ups never received the keyboard**: Return and Escape went to the main window. Root cause (call stack captured): `AppDelegate.route` called `showMainWindow()` after every nexusdm:// link, taking key focus from the pop-up it had just opened | The main window comes forward only when no pop-up opened; the newest pop-up keeps the keyboard | Live: focused window = "Download File"; **Escape** closed it with no record added; **Return** pressed Download and the file completed |

## Live results
| Check | Status |
|---|---|
| Download File pop-up: Escape = Cancel, Return = Download | PASS (after K4) |
| Batch pop-up: Escape = Cancel (no records) | PASS |
| Quality window: Escape = Cancel | PASS |
| Clear All confirmation: Escape = Cancel (activity unchanged) | PASS |
| Edit Queue sheet: Escape discards changes | PASS |
| Settings: Tab moves between text fields (Retries → Connection timeout) | PASS |
| Main window: Tab cycles sidebar ↔ content list; Shift-Tab reverses | PASS |
| Download list: arrows and ⇧-arrow selection | PASS (Build 50) |
| Destructive actions never on Return | PASS: Delete Queue and Clear All need an explicit choice |
| Tab to every button with Full Keyboard Access **on** | NOT TESTED (it is a system setting; not changed) |
| **K5:** pop-up opened by a **browser capture** (browser in front) gets keyboard input | **FAIL (open)**: Return went to Chrome; nothing was added. The pop-up deliberately doesn't activate Nexus (fix B1: activating jumps to Nexus's Space and hides full-screen browsers), so macOS keeps the keyboard in the browser. One click in the pop-up, then Return/Escape work. Fixing it without bringing B1 back needs a full-screen-aware activation; not done in this round |
